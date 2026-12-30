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
        var bindings: @Sendable (Bool) throws -> [String: String] = { _ in [:] }

        func prepare(_ data: Data, planning: Bool) throws -> PostmanFileRun {
            try PostmanFileRun.prepare(
                collection: data, folderPointer: folder ? pointer : nil,
                requestPointer: folder ? nil : pointer, planningOnly: planning,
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
    private let file: URL
    private let snapshot: Data
    private let server: RunServer?
    private let permit = AgentExecutionPermit()
    let review: AgentReview
    let preview: Preview

    init(
        native: ReviewedNativeRun, file: URL, snapshot: Data, planID: String,
        command: String, changes: [String] = []
    ) throws {
        source = .native(native)
        self.file = file
        self.snapshot = snapshot
        server = RunServer.current
        review = try AgentReview(native: native, planID: planID, changes: changes)
        var plan = SavedPlan(
            command: command, selection: native.session.preview,
            configuration: native.configuration, load: native.load, id: planID)
        plan.inputs = ReviewedInputDescriptor.describe(
            native.requests, environment: native.environment)
        preview = .native(plan)
    }

    init(postman: Postman, file: URL, snapshot: Data, planID: String) throws {
        source = .postman(postman)
        self.file = file
        self.snapshot = snapshot
        server = RunServer.current
        let plan = try postman.prepare(snapshot, planning: true)
        guard !plan.scriptsMayChangeOrder, plan.attachmentSlots.isEmpty else {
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
            environment: nil, attempts: steps.count, stopOnFailure: postman.stopOnFailure)
        preview = .postman(
            OfflineRunPlan(
                planID: planID, stopOnFailure: postman.stopOnFailure, passed: true,
                inputFormat: "postman", selection: postman.folder ? "folder" : "request",
                environmentSource: "none", iterations: 1, baseSteps: steps.count, retries: 0,
                dynamicOrder: false, tlsInputsDeferred: false, attachments: nil, steps: steps))
    }

    func execute(expires: ContinuousClock.Instant? = nil, confirm: Confirm)
        async throws -> ReviewedNativeRun.Result
    {
        try Task.checkCancellation()
        guard permit.claim() else { throw ReviewError.expired }
        guard try await confirm(review.message) else { throw ReviewError.denied }
        try Task.checkCancellation()
        if let expires, ContinuousClock.now >= expires { throw ReviewError.expired }
        guard let current = try? BoundedFileInput.read(file, limit: ResourceLimits.workspaceBytes),
            current == snapshot
        else { throw ReviewError.changed }
        return try await ReviewedTraffic.$current.withValue(review.traffic) {
            try await RunServer.$current.withValue(server) {
                try await RunEvidence.recording {
                    switch source {
                    case .native(let native):
                        return try await native.run(file: file, snapshot: snapshot)
                    case .postman(let selection):
                        let plan = try selection.prepare(snapshot, planning: false)
                        var configuration = RunConfiguration()
                        configuration.executionLimit = plan.requests.count
                        configuration.stopOnFailure = selection.stopOnFailure
                        return .run(try await plan.run(configuration: configuration))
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
