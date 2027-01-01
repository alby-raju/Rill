import CryptoKit
import Foundation
import RillCore

extension Arguments {
    /// Bind each file to its bytes. Only a local operator can supply an upload.
    var supportsPlanCheck: Bool {
        if foreignReview {
            return flags.contains("json")
                && flags.isSubset(of: ["json", "dry-run", "show-origins", "accept-import-warnings"])
                && Set(values.keys).isSubset(of: ["format", "request", "expect-plan"])
                && value("request")?.isEmpty == false && operands.count == 1
        }
        var allowed: Set<String> = [
            "workspace", "environment", "server", "count", "concurrency", "ramp",
            "request-pointer", "folder-pointer", "secret-env", "expect-plan", "execution-limit",
        ]
        if command == "run" {
            guard value("request-pointer") != nil || value("folder-pointer") != nil,
                flags.contains("review-ca") == (value("ca-cert") != nil),
                value("iteration-data-format") == nil || value("iteration-data") != nil
            else { return false }
            allowed = [
                "server", "secret-env", "expect-plan", "request-pointer", "folder-pointer",
                "environment-file", "iteration-data", "iteration-data-format", "ca-cert",
            ]
        }
        return (!flags.contains("cookies") || ["run-collection", "run-folder"].contains(command))
            && flags.contains("json")
            && flags.isSubset(of: [
                "json", "dry-run", "show-origins", "choose-attachment", "review-ca",
                "continue-on-failure", "cookies",
            ])
            && Set(values.keys).isSubset(of: allowed)
            && ((command == "run" && (requestSelected || folderSelected))
                || ((Self.savedCommands.contains(command) || command == "perf")
                    && value("workspace")?.isEmpty == false))
    }

    static let noPlanCheck =
        "This command, its extra options or an upload falls outside --expect-plan. Use a workflow from rill help --json or stop for manual review. Never remove required inputs or protections to obtain a plan ID."

    func reviewablePlan(_ id: String?, for requests: [RequestDraft]) throws -> String? {
        guard id != nil,
            requests.contains(where: AgentCapabilityCatalog.requiresFile)
        else {
            return id
        }
        if value("expect-plan") != nil { throw CLIError.usage(Self.noPlanCheck) }
        return nil
    }

    /// A general dry run can describe a larger scope than we can safely approve.
    /// Only advertise a digest when the same workflow can reach a confirmation.
    func validateReview(_ candidate: String?, make: (String) throws -> AgentReview) throws -> (
        id: String?, reason: String?
    ) {
        guard let candidate else {
            return (nil, Self.noPlanCheck)
        }
        do {
            _ = try make(candidate)
            return (candidate, nil)
        } catch is CancellationError { throw CancellationError() } catch let error as ReviewError {
            return (nil, error.message)
        } catch let error as ReviewedSessionError {
            return (nil, error.guidance + " No requests sent.")
        } catch is MissingReviewedInput {
            return (nil, MissingReviewedInput.guidance + " No requests sent.")
        } catch {
            return (nil, ReviewError.unsupported.message)
        }
    }

    /// Verify the exact bytes on every dispatch, before looking up any credentials.
    func checkedPlanID(for data: Data, inputs: ReviewedFiles = .init()) throws -> String? {
        let expected = value("expect-plan")
        guard supportsPlanCheck, flags.contains("dry-run") || expected != nil else { return nil }
        struct Selection: Encodable {
            let schemaVersion = 1
            let version = RillVersion.number
            let build = RillVersion.build
            let directory = FileManager.default.currentDirectoryPath
            let command: String
            let operands: [String]
            let flags: [String]
            let options: [String: [String]]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let selection = Selection(
            command: command, operands: operands,
            flags: flags.subtracting(["dry-run", "show-origins"]).sorted(),
            options: values.filter { $0.key != "expect-plan" }
        )
        var hash = SHA256()
        hash.update(data: try encoder.encode(selection))
        for bytes in [data, inputs.environment, inputs.rows, inputs.ca] {
            var length = (bytes.map { UInt64($0.count) } ?? UInt64.max).bigEndian
            withUnsafeBytes(of: &length) { hash.update(bufferPointer: $0) }
            if let bytes { hash.update(data: bytes) }
        }
        let id = hash.finalize().map { String(format: "%02x", $0) }.joined()
        if let expected, expected != id {
            throw CLIError.usage(
                "The project or run options changed. Preview again and ask for fresh approval. No requests sent."
            )
        }
        return id
    }
}

/// Give callers enough evidence to explain an unsuccessful run without exporting a file.
/// Reuse the same redacted findings used in the workbench, never the original response.
struct ReviewedRunResult: Encodable {
    struct Outcome: Encodable {
        let requestID: UUID
        let source: String?
        let state: RunState
        let failureKind: RunFailureKind?
        let tlsFailure: TLSFailure?
        let guidance: String?
        let finding: RunFinding
    }
    let kind = "rill.run-result"
    let schemaVersion = 1
    let passed: Bool
    let cancelled: Bool
    let exhausted: Bool
    let timedOut: Bool
    let attempts: Int
    let outcomes: [Outcome]
    let omittedOutcomes: Int
    let evidenceLimits: String?

    init(_ report: RunReport) {
        passed = report.passed
        cancelled = report.cancelled
        exhausted = report.exhausted
        timedOut = report.timedOut ?? false
        attempts = report.outcomes.filter { $0.state != .notRun }.count
        outcomes = report.outcomes.prefix(2_000).map {
            Outcome(
                requestID: $0.requestID,
                source: report.sources?[$0.requestID.uuidString].flatMap {
                    RunSources.valid($0) ? $0 : nil
                },
                state: $0.state, failureKind: $0.failureKind, tlsFailure: $0.tlsFailure,
                guidance: $0.tlsFailure?.message,
                finding: $0.finding)
        }
        omittedOutcomes = report.outcomes.count - outcomes.count
        evidenceLimits =
            report.passed
            ? nil
            : "Template inputs may supply only the destination. This report cannot establish credential provenance or why a server responded as it did. A repeat run still omits raw headers and bodies. Do not request secrets or retry automatically."
    }
}

extension Arguments {
    /// Translate the terminal's parsed options once. No CLI dispatch during confirmation.
    func reviewedSelection() throws -> ReviewedSelection {
        guard supportsPlanCheck, value("expect-plan") != nil else { throw ReviewError.input }
        let file = command == "run" ? try URL(fileURLWithPath: operand()) : workspaceURL
        do {
            let data = try BoundedFileInput.read(file, limit: ResourceLimits.workspaceBytes)
            let inputs = try ReviewedFiles(self)
            guard let id = try checkedPlanID(for: data, inputs: inputs) else {
                throw ReviewError.changed
            }
            if foreignReview { return try foreignSelection(file: file, data: data, id: id) }
            if command == "run" {
                guard operands.count == 1,
                    let pointer = value("request-pointer") ?? value("folder-pointer")
                else { throw ReviewError.input }
                return try ReviewedSelection(
                    postman: .init(
                        pointer: pointer, folder: folderSelected,
                        stopOnFailure: !flags.contains("continue-on-failure"),
                        inputs: inputs, bindings: { try self.secretBindings(readValues: $0) }),
                    file: file, snapshot: data, planID: id)
            }
            let workspace = try WorkspaceFile.decode(data)
            let environment = try environment(workspace)
            let target = try operand()
            let collection: RequestCollection?
            let requests: [RequestDraft]
            if command == "run-collection" || command == "run-folder" {
                let matches = workspace.collections.filter {
                    $0.name == target || $0.id.uuidString == target
                }
                guard matches.count == 1 else { throw ReviewError.input }
                collection = matches[0]
                requests = try workspace.requests.filter { $0.collectionID == matches[0].id }.map {
                    try transport($0, workspace: workspace)
                }
            } else {
                collection = nil
                requests = [try request(target, in: workspace)]
                if command == "contract-check", requests[0].apiLink?.checkContract != true {
                    throw ReviewError.input
                }
            }
            var config = try savedRunConfiguration()
            if value("execution-limit") == nil { config.executionLimit = requests.count }
            var load: LoadConfiguration?
            if command == "perf" {
                var limits = LoadConfiguration()
                limits.count = try integer("count", default: limits.count)
                limits.concurrency = try integer("concurrency", default: limits.concurrency)
                limits.rampMilliseconds = try integer("ramp", default: limits.rampMilliseconds)
                load = limits
            }
            let native = try ReviewedNativeRun(
                workspace: workspace, requests: requests,
                environment: environment, collection: collection, configuration: config, load: load)
            return try ReviewedSelection(
                native: native, file: file, snapshot: data, planID: id, command: command)
        } catch is CancellationError { throw CancellationError() } catch let error as CLIError {
            throw error
        } catch let error as ReviewError { throw error } catch let error as ReviewedSessionError {
            throw CLIError.usage(error.guidance + " No requests sent.")
        } catch is MissingReviewedInput {
            throw CLIError.usage(MissingReviewedInput.guidance + " No requests sent.")
        } catch { throw ReviewError.unsupported }
    }
}
