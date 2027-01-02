import Foundation
import RillCore

extension RillCLI {
    static func reviewOpenAPI(_ args: Arguments) throws {
        if args.operands.isEmpty { return try inspectOperations(args) }
        guard args.operands.count == 1, let id = UUID(uuidString: try args.operand()),
            Set(args.values.keys).isSubset(of: ["source", "workspace", "output", "format"]),
            (args.value("output") == nil && args.value("format") == nil)
                || (args.value("output") != nil
                    && ["examples", "mock"].contains(args.value("format") ?? "")),
            args.flags.isSubset(of: ["json", "quiet", "show-messages"])
        else {
            throw CLIError.usage("Use openapi-review SOURCE_ID --source FILE [--workspace FILE].")
        }
        let source = URL(fileURLWithPath: try args.required("source"))
        let workspace: Workspace
        do {
            workspace = try WorkspaceFile.decode(
                BoundedFileInput.read(args.workspaceURL, limit: ResourceLimits.workspaceBytes))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CLIError.usage("Could not read the workspace for review. Input content omitted.")
        }
        guard (workspace.apiDefinitions ?? []).contains(where: { $0.id == id }) else {
            throw CLIError.usage("Definition source ID is missing from the workspace.")
        }
        let plan: APIImportPlan
        do {
            let definition = try APIDefinitionLoader.load(source)
            plan = try APIImportPlan(definition, current: workspace, refreshing: id)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CLIError.usage(
                "Could not prepare an offline refresh plan. Check the local definition and workspace limits. Input content omitted."
            )
        }
        if let path = args.value("output") {
            let bytes: Data
            do {
                bytes =
                    try args.value("format") == "mock"
                    ? MockProjectFile.encode(plan.impactedMocks())
                    : WorkspaceFile.encode(plan.impactedExamples())
            } catch is CancellationError { throw CancellationError() } catch {
                throw CLIError.usage(
                    "No impacted operations with supported examples or mocks. Removed operations cannot be generated."
                )
            }
            try args.write(bytes, to: path)
        }
        struct Row: Encodable {
            let method: HTTPMethod
            let baselinePosition: Int?
            let candidatePosition: Int?
            let definitionState: APIDrift
            let workspaceState: APIDrift?
            let linkedRequestID: UUID?
            let operation: String?
        }
        let showOperations = args.flags.contains("show-messages")
        let rows = plan.review.compactMap { item -> Row? in
            guard
                item.definitionState != .unchanged
                    || (item.workspaceState != nil && item.workspaceState != .unchanged)
            else { return nil }
            return Row(
                method: item.method, baselinePosition: item.baselinePosition,
                candidatePosition: item.candidatePosition, definitionState: item.definitionState,
                workspaceState: item.workspaceState, linkedRequestID: item.linkedRequestID,
                operation: showOperations ? item.key : nil)
        }
        if args.flags.contains("json") {
            struct Report: Encodable {
                let schemaVersion = 1
                let sourceID: UUID
                let summary: APIImportSummary
                let operations: [Row]
            }
            try args.json(Report(sourceID: id, summary: plan.summary, operations: rows))
        } else {
            var lines = ["OpenAPI refresh review · \(rows.count) operations to review"]
            for row in rows {
                let before = row.baselinePosition.map(String.init) ?? "—"
                let after = row.candidatePosition.map(String.init) ?? "—"
                let workspace = row.workspaceState?.rawValue ?? "no linked change"
                let request = row.linkedRequestID.map { " · request " + $0.uuidString } ?? ""
                let operation = row.operation.map { " · " + RunConsole.label($0, limit: 128) } ?? ""
                lines.append(
                    "\(row.method.rawValue) \(before) → \(after) · \(row.definitionState.rawValue) · \(workspace)\(request)\(operation)"
                )
            }
            try args.text(lines.joined(separator: "\n"))
        }
    }
}

extension RillCLI {
    /// A local file never falls through to the saved refresh or URL-loading paths.
    private static func inspectOperations(_ args: Arguments) throws {
        guard Set(args.values.keys).isSubset(of: ["source", "operation-id", "operation-index"]),
            args.value("operation-id") == nil || args.value("operation-index") == nil,
            args.flags.isSubset(of: ["json", "quiet", "show-messages"])
        else {
            throw CLIError.usage(
                "Use openapi-review --source FILE [--operation-id NAME | --operation-index N].")
        }
        let file = URL(fileURLWithPath: try args.required("source"))
        let api: APIDefinition
        do {
            api = try APIDefinitionLoader.load(file)
        } catch is CancellationError { throw CancellationError() } catch {
            throw CLIError.usage("Supply a supported local OpenAPI or Swagger file up to 8 MiB.")
        }
        let position: Int?
        if let id = args.value("operation-id") {
            let matches = api.operations.indices.filter { api.operations[$0].operationID == id }
            guard !id.isEmpty, matches.count == 1 else {
                throw CLIError.usage(
                    "Operation ID missing or ambiguous. Select a zero-based index.")
            }
            position = matches.first
        } else if args.value("operation-index") != nil {
            let index = try args.integer("operation-index", default: -1)
            guard api.operations.indices.contains(index) else {
                throw CLIError.usage("Operation index outside the supported selection.")
            }
            position = index
        } else {
            position = nil
        }

        struct Row: Encodable {
            let position: Int
            let method: String
            let gaps: Int
            let operation: String?
            let operationID: String?
            let sampleStatus: Int?
            let checks: Int?
            let failedChecks: Int?
            let passed: Bool?
        }
        struct Report: Encodable {
            let kind = "rill.openapi-samples"
            let schemaVersion = 1
            let sendsRequests = false
            let summary: APIImportSummary
            let operations: [Row]
        }
        let show = args.flags.contains("show-messages")
        let rows = try (position.map { [$0] } ?? Array(api.operations.indices)).map { index in
            try Task.checkCancellation()
            let operation = api.operations[index]
            let test: APIOperationTest?
            do {
                test = position == nil ? nil : try api.checkOperation(operation.key)
            } catch is CancellationError { throw CancellationError() } catch {
                throw CLIError.usage("Could not generate a supported sample for this operation.")
            }
            return Row(
                position: index, method: operation.request.method.rawValue,
                gaps: operation.gaps.count, operation: show ? operation.key : nil,
                operationID: show ? operation.operationID : nil, sampleStatus: test?.status,
                checks: test?.checks.count, failedChecks: test?.checks.filter { !$0.passed }.count,
                passed: test?.passed)
        }
        if args.flags.contains("json") {
            try args.json(Report(summary: api.summary, operations: rows))
        } else {
            try args.text("Offline OpenAPI examples · no requests sent")
            let summary = api.summary
            if summary.skipped > 0
                || api.operations.contains(where: { !$0.parameterIssues.isEmpty })
            {
                try args.text(
                    "\(summary.ready) ready · \(summary.warnings) with warnings · \(summary.needsSetup) need setup · \(summary.skipped) skipped"
                )
                try args.text("Review parameter declarations. Affected fields start disabled.")
            }
            for row in rows {
                let name = row.operation.map { RunConsole.label($0, limit: 128) } ?? row.method
                let id = row.operationID.map { " · " + RunConsole.label($0, limit: 128) } ?? ""
                let result = row.passed.map { $0 ? " · sample passed" : " · sample failed" } ?? ""
                try args.text("\(row.position)  \(name)\(id) · \(row.gaps) gaps\(result)")
            }
        }
        if rows.contains(where: { $0.passed == false }) { throw CLIError.assertion }
    }
}
