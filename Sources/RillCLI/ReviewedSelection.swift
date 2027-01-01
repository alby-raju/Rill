import Foundation
import RillCore

/// A reviewed operation has no dependency on command-line syntax or the RPC transport.
/// Only this boundary can turn consent into a single dispatch of the immutable plan.
struct ReviewedSelection: Sendable {
    typealias Confirm = @Sendable (String) async throws -> Bool

    struct Postman: Sendable {
        let pointer: String
        let folder: Bool
        let stopOnFailure: Bool
        var inputs = ReviewedFiles()
        var bindings: @Sendable (Bool) throws -> [String: String] = { _ in [:] }

        func prepare(_ data: Data, planning: Bool, files: [String: URL] = [:]) throws
            -> PostmanFileRun
        {
            try PostmanFileRun.prepare(
                collection: data, environment: inputs.environment,
                folderPointer: folder ? pointer : nil,
                requestPointer: folder ? nil : pointer, iterationData: inputs.iterationData,
                fileTLS: inputs.tls, planningOnly: planning, attachmentFiles: files,
                boundSecrets: bindings(!planning), showOrigins: planning)
        }
    }

    private enum Source: Sendable {
        case native(ReviewedNativeRun)
        case postman(Postman)
    }
    enum Preview: Encodable, Sendable {
        case native(SavedPlan)
        case postman(OfflineRunPlan)

        func encode(to encoder: Encoder) throws {
            switch self {
            case .native(let plan): try plan.encode(to: encoder)
            case .postman(let plan): try plan.encode(to: encoder)
            }
        }
    }

    private let source: Source
    private let file: URL?
    private let specSecrets: (@Sendable () async throws -> NamedSecretResolver)?
    private let snapshot: Data
    private let server: RunServer?
    private let permit = AgentExecutionPermit()
    let review: AgentReview
    let preview: Preview

    init(
        native: ReviewedNativeRun, file: URL?, snapshot: Data, planID: String,
        command: String, changes: [String] = [], showOrigins: Bool = true,
        specSecrets: (@Sendable () async throws -> NamedSecretResolver)? = nil
    ) throws {
        source = .native(native)
        self.specSecrets = specSecrets
        self.file = file
        self.snapshot = snapshot
        server = RunServer.current
        review = try AgentReview(native: native, planID: planID, changes: changes)
        var selection = native.session.preview
        if !showOrigins { selection.hideOrigins() }
        var plan = SavedPlan(
            command: command, selection: selection,
            configuration: native.configuration, load: native.load, id: planID)
        plan.inputs = ReviewedInputDescriptor.describe(
            native.requests, environment: native.environment)
        preview = .native(plan)
    }

    init(postman: Postman, file: URL, snapshot: Data, planID: String) throws {
        source = .postman(postman)
        specSecrets = nil
        self.file = file
        self.snapshot = snapshot
        server = RunServer.current
        let plan = try postman.prepare(snapshot, planning: true)
        guard !plan.scriptsMayChangeOrder,
            plan.attachmentSlots.count == (postman.inputs.chooseAttachment ? 1 : 0)
        else {
            throw ReviewError.unsupported
        }
        let steps = plan.requests.enumerated().map { index, draft in
            OfflineRunPlan.Step(
                position: index + 1, source: plan.sourceLocations[draft.id.uuidString] ?? "",
                method: draft.method.rawValue,
                runtimeValidationDeferred: plan.deferredRequestPositions.contains(index),
                origins: plan.plannedOrigins[index]?.sorted())
        }
        review = try AgentReview(
            planID: planID, postmanPointer: postman.pointer, isFolder: postman.folder,
            requests: plan.requests,
            origins: steps.map { $0.origins?.count == 1 ? $0.origins?.first : nil },
            environment: nil, attempts: steps.count * postman.inputs.count,
            stopOnFailure: postman.stopOnFailure, hostAttachment: postman.inputs.chooseAttachment,
            details: try postman.inputs.details(steps.map { $0.origins?.first }))
        preview = .postman(
            OfflineRunPlan(
                planID: planID, stopOnFailure: postman.stopOnFailure, passed: true,
                inputFormat: "postman", selection: postman.folder ? "folder" : "request",
                environmentSource: postman.inputs.environment == nil ? "none" : "file",
                iterations: postman.inputs.count, baseSteps: steps.count * postman.inputs.count,
                retries: 0,
                dynamicOrder: false, tlsInputsDeferred: false,
                attachments: plan.attachmentSlots.isEmpty ? nil : plan.attachmentSlots, steps: steps
            ))
    }

    func execute(
        chooseFile: (@Sendable (String) async throws -> URL)? = nil,
        expires: ContinuousClock.Instant? = nil, confirm: Confirm
    )
        async throws -> ReviewedNativeRun.Result
    {
        try Task.checkCancellation()
        guard permit.claim() else { throw ReviewError.expired }
        let attachment: ReviewedAttachment?
        if case .postman(let plan) = preview, let slot = plan.attachments?.first {
            guard let chooseFile else { throw ReviewError.unsupported }
            let url = try await chooseFile(review.message)
            do {
                attachment = try ReviewedAttachment(slot: slot.slot, url: url)
            } catch is CancellationError { throw CancellationError() } catch {
                throw CLIError.usage(
                    "Select a readable regular file up to 8 MiB. No requests sent.")
            }
        } else {
            attachment = nil
        }
        guard try await confirm(review.message + (attachment.map { "\n" + $0.detail } ?? "")) else {
            throw ReviewError.denied
        }
        try Task.checkCancellation()
        func validateRevision() throws {
            try Task.checkCancellation()
            if let expires, ContinuousClock.now >= expires { throw ReviewError.expired }
            if let file {
                guard
                    let current = try? BoundedFileInput.read(
                        file, limit: ResourceLimits.workspaceBytes),
                    current == snapshot
                else { throw ReviewError.changed }
            } else if specSecrets == nil {
                throw ReviewError.unsupported
            }
        }
        try validateRevision()
        // A local sign-in dialog can outlive the ticket or the selected file revision.
        let temporary = try await specSecrets?()
        if temporary != nil { try validateRevision() }
        return try await ReviewedTraffic.$current.withValue(review.traffic) {
            try await RunServer.$current.withValue(server) {
                try await RunEvidence.recording {
                    switch source {
                    case .native(let native):
                        return try await native.run(
                            file: file, snapshot: snapshot, temporarySecrets: temporary)
                    case .postman(let selection):
                        try selection.inputs.check()
                        func dispatch(_ files: [String: URL]) async throws
                            -> ReviewedNativeRun.Result
                        {
                            try Task.checkCancellation()
                            let plan = try selection.prepare(
                                snapshot, planning: false, files: files)
                            var configuration = RunConfiguration()
                            configuration.iterations = selection.inputs.count
                            configuration.executionLimit =
                                plan.requests.count * selection.inputs.count
                            configuration.stopOnFailure = selection.stopOnFailure
                            return .run(try await plan.run(configuration: configuration))
                        }
                        if let attachment { return try await attachment.withFile(dispatch) }
                        return try await dispatch([:])
                    }
                }
            }
        }
    }
}

extension ReviewedNativeRun.Result {
    func output() throws -> (Data, Bool) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        switch self {
        case .run(let report):
            return (try encoder.encode(ReviewedRunResult(report)), !report.passed)
        case .load(let report):
            struct LoadResult: Encodable {
                let kind = "rill.load-result"
                let schemaVersion = 1
                let passed: Bool
                let cancelled: Bool
                let duration: Double
                let samples: [LatencySample]
            }
            return (
                try encoder.encode(
                    LoadResult(
                        passed: report.passed, cancelled: report.cancelled,
                        duration: report.duration,
                        samples: report.samples)), !report.passed
            )
        }
    }
}
