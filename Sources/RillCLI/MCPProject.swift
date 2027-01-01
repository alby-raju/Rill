import Foundation
import RillCore

/// Own the trusted file, revision and session-limited review tickets. Adapters
/// decode inputs, Core validates and executes, and only the host can approve.
actor MCPProject {
    static let usage = "mcp --project FILE [--native-approval]"
    private struct MockDestinationChanged: Error {}
    private struct Ticket {
        let tool: String
        let selection: ReviewedSelection
        let expires: ContinuousClock.Instant
        let draft: MCPDraft?
        let destination: ReviewedMocks.Destination?
    }
    private let file: URL
    private var snapshot: Data
    private let mocks = MCPMocks()
    private var targets: ProjectAudit.TargetInventory
    private let catalog: MCPToolCatalog
    private var drafts: [UUID: MCPDraft] = [:]
    private var pending: [UUID: Ticket] = [:]
    private static let ttl = 300
    private var lastRun: (id: UUID, rows: [ReviewedRunResult.Outcome])?

    private func findings(_ object: JSONValue) throws -> Data {
        guard let lastRun, let fields = object.object,
            Set(fields.keys).isSubset(of: ["reviewID", "requestID", "source", "offset"]),
            try MCPSelection(object: object).id("reviewID") == lastRun.id,
            object["requestID"] == nil || object["source"] == nil
        else { throw ReviewError.input }
        var rows = lastRun.rows
        if object["requestID"] != nil {
            let request = try MCPSelection(object: object).id("requestID")
            rows = rows.filter { $0.requestID == request }
        } else if let source = object["source"] {
            guard let pointer = source.string, RunSources.valid(pointer) else {
                throw ReviewError.input
            }
            rows = rows.filter { $0.source == pointer }
        }
        var offset = 0
        if let field = object["offset"] {
            guard case .number(let raw) = field, let n = Int(raw), (0...rows.count).contains(n)
            else { throw ReviewError.input }
            offset = n
        }
        struct Page: Encodable {
            let outcomes: [ReviewedRunResult.Outcome]
            let nextOffset: Int?
            let sendsRequests = false
        }
        let page = Array(rows.dropFirst(offset).prefix(25))
        let end = offset + page.count
        return try JSONEncoder().encode(
            Page(outcomes: page, nextOffset: end < rows.count ? end : nil))
    }

    private init(file: URL) throws {
        let bytes = try BoundedFileInput.read(
            file, limit: AgentCapabilityCatalog.discovery.maximumBytes)
        let inventory = try ProjectAudit.targets(bytes)
        self.file = file
        snapshot = bytes
        targets = inventory
        catalog = MCPToolCatalog(inventory)
    }

    static func serve(_ arguments: [String]) async throws {
        let native = arguments.last == "--native-approval"
        guard arguments.count == (native ? 3 : 2), arguments[0] == "--project",
            !arguments[1].isEmpty, !arguments[1].hasPrefix("-")
        else { throw CLIError.usage("Use rill " + usage) }
        let project: MCPProject
        do {
            project = try MCPProject(file: URL(fileURLWithPath: arguments[1]))
        } catch is CancellationError { throw CancellationError() } catch {
            throw CLIError.usage(
                "Choose a readable local Rill or Postman project up to 8 MiB. Check it with project-inspect FILE --targets --json."
            )
        }
        do {
            try await MCPTransport.run(
                tools: project.catalog.tools(), nativeApproval: native,
                fallback: { action, message in
                    guard native else { throw ReviewError.unavailable }
                    try await LocalRunConsent.macOS(action, message)
                }
            ) { name, object, confirm in
                try await project.call(name, object, confirm: confirm)
            }
        } catch {
            await project.mocks.shutdown()
            throw error
        }
        await project.mocks.shutdown()
    }

    private func updateProject(_ bytes: Data) throws {
        targets = try ProjectAudit.targets(bytes)
        snapshot = bytes
        invalidateReviews()
    }

    private func invalidateReviews() {
        pending.removeAll()
        drafts.removeAll()
        lastRun = nil
    }

    private func checkFile() throws {
        guard
            let current = try? BoundedFileInput.read(
                file, limit: AgentCapabilityCatalog.discovery.maximumBytes),
            current == snapshot
        else { throw WorkspaceError.conflict }
    }

    // The mock adapter also throws ReviewError.changed for a lost listener.
    // That invalidates only its own destination, not unrelated project reviews.
    private static func withMockDestination<Value: Sendable>(
        _ operation: @Sendable () async throws -> Value
    ) async throws -> Value {
        do { return try await operation() } catch ReviewError.changed {
            throw MockDestinationChanged()
        }
    }

    private func call(_ name: String, _ object: JSONValue, confirm: MCPTransport.Confirm)
        async throws -> (Data, Bool)
    {
        let encoder = JSONEncoder()
        do {
            drafts = drafts.filter { $0.value.expires > .now }
            pending = pending.filter { $0.value.expires > .now }
            if targets.format == "native", MCPMocks.handles(name) {
                if name != "stop_mock" { try checkFile() }
                let result = try await mocks.call(
                    name, object, file: file, snapshot: snapshot, confirm: confirm)
                if let update = result.updated {
                    try updateProject(update)
                }
                return (result.data, result.failed)
            }
            if name == "findings" {
                try checkFile()
                return (try findings(object), false)
            }
            if name == "reload_project" {
                guard object.object?.isEmpty == true else { throw ReviewError.input }
                invalidateReviews()
                let bytes = try BoundedFileInput.read(
                    file, limit: AgentCapabilityCatalog.discovery.maximumBytes)
                let latest = try ProjectAudit.targets(bytes)
                // The MCP tool schemas are fixed at initialization.
                guard latest.format == targets.format,
                    latest.environments.isEmpty == targets.environments.isEmpty
                else { throw WorkspaceError.conflict }
                targets = latest
                snapshot = bytes
                return (try encoder.encode(["reloaded": true, "sendsRequests": false]), false)
            }
            if name == "list_targets" {
                try checkFile()
                if targets.format == "native" {
                    return (
                        try encoder.encode(MCPTargets(targets, snapshot: snapshot, filter: object)),
                        false
                    )
                }
                guard object.object?.isEmpty == true else { throw ReviewError.input }
                return (try encoder.encode(targets), false)
            }
            if name == "check_path_value", targets.format == "native" {
                try checkFile()
                let evidence = try await MCPPathCheck.check(
                    object, snapshot: snapshot, confirm: confirm)
                try checkFile()
                return (evidence, false)
            }
            if name == "save_draft", targets.format == "native" {
                try checkFile()
                let id = try MCPSelection(object: object).id("draftID")
                guard let draft = drafts.removeValue(forKey: id) else { throw ReviewError.expired }
                let update = try await draft.save(
                    object, file: file, snapshot: snapshot, confirm: confirm)
                try updateProject(update)
                return (try encoder.encode(["savedRequestID": draft.request.id]), false)
            }
            let flow = catalog.workflows.first(where: { $0.operation.previewTool == name })
            if flow != nil || (name == "preview_draft" && targets.format == "native") {
                return try await preview(object, flow: flow)
            }

            return try await execute(name, object, confirm: confirm)
        } catch is CancellationError { throw CancellationError() } catch is MockDestinationChanged {
            return (try encoder.encode(MCPToolFailure.changedMock), true)
        } catch WorkspaceError.conflict, ReviewError.changed {
            // The revision check may fail before or after confirmation. Act on
            // that observation even if another process restores the original bytes.
            invalidateReviews()
            return (try encoder.encode(MCPToolFailure.changedProject), true)
        } catch {
            let offline =
                name.hasPrefix("preview_") || name == "save_draft" || name == "findings"
                || name == "check_path_value" || name == "list_targets" || name == "reload_project"
            var failure = MCPToolFailure.describe(error, offline: offline)
            if error is MCPInputUnavailable {
                failure.pendingReviewCount = pending.count
                failure.unchangedReviewIDs = pending.keys.sorted { $0.uuidString < $1.uuidString }
                failure.inputsApplied = false
            }
            return (try encoder.encode(failure), true)
        }
    }

    private func preview(_ object: JSONValue, flow: AgentWorkflow?) async throws -> (Data, Bool) {
        let encoder = JSONEncoder()
        try checkFile()
        let input = MCPSelection(object: object)
        let destination: ReviewedMocks.Destination?
        if object["mockID"] != nil, targets.format == "native" {
            let id = try input.id("mockID")
            destination = try await Self.withMockDestination { [mocks] in
                try await mocks.destination(id)
            }
        } else {
            destination = nil
        }
        let selection: ReviewedSelection
        let draft: MCPDraft?
        if let flow {
            draft = nil
            let server = try destination.map { try RunServer($0.baseURL.absoluteString) }
            selection = try RunServer.$current.withValue(server) {
                try input.resolve(
                    flow: flow, fields: catalog.inputs(flow),
                    file: file, snapshot: snapshot, targets: targets)
            }
        } else {
            let temporary = try MCPDraft(object)
            if let destination {
                try ReviewedMocks.validateRequest(temporary.request, environment: nil)
                guard let url = URL(string: temporary.request.url),
                    url.scheme == destination.baseURL.scheme,
                    url.host == destination.baseURL.host,
                    url.port == destination.baseURL.port
                else { throw ReviewError.input }
            }
            draft = destination == nil ? temporary : nil
            selection = try temporary.selection(file: file, snapshot: snapshot)
        }
        try Task.checkCancellation()
        let id = UUID()
        let expires = ContinuousClock.now.advanced(by: .seconds(Self.ttl))
        let ticket = Ticket(
            tool: flow?.operation.executionTool ?? "execute_request", selection: selection,
            expires: expires, draft: draft, destination: destination)
        struct Review: Encodable {
            let kind = "rill.review"
            let schemaVersion = 1
            let reviewID: UUID
            let draftID: UUID?
            let expiresInSeconds = MCPProject.ttl
            let sendsRequests = false
            let nextTool: String
            let summary: String
            let plan: ReviewedSelection.Preview
        }
        let response = try encoder.encode(
            Review(
                reviewID: id, draftID: draft?.request.id, nextTool: ticket.tool,
                summary: selection.review.message, plan: selection.preview))
        if pending.count >= 8,
            let oldest = pending.min(by: { $0.value.expires < $1.value.expires })
        {
            pending.removeValue(forKey: oldest.key)
        }
        pending[id] = ticket
        return (response, false)
    }

    private func execute(_ name: String, _ object: JSONValue, confirm: MCPTransport.Confirm)
        async throws -> (Data, Bool)
    {
        let encoder = JSONEncoder()
        // Burn the ticket before any await, including denial, cancellation or a stale file.
        guard let raw = object["reviewID"]?.string, let id = UUID(uuidString: raw),
            let ticket = pending.removeValue(forKey: id)
        else { throw ReviewError.expired }
        guard object.object?.count == 1 else { throw ReviewError.input }
        if name == "cancel_plan" { return (try encoder.encode(["cancelled": true]), false) }
        guard ticket.tool == name else { throw ReviewError.expired }
        try checkFile()
        if let lease = ticket.destination {
            try await Self.withMockDestination { [mocks] in try await mocks.validate(lease) }
        }
        let result = try await ticket.selection.execute(expires: ticket.expires) {
            [mocks] message in
            try await confirm(ticket.selection.review.action, message)
            if let lease = ticket.destination {
                try await Self.withMockDestination { try await mocks.validate(lease) }
            }
            return true
        }
        if let draft = ticket.draft {
            if drafts.count >= 8,
                let oldest = drafts.min(by: { $0.value.expires < $1.value.expires })
            {
                drafts.removeValue(forKey: oldest.key)
            }
            drafts[draft.request.id] = draft
        }
        if case .run(let report) = result {
            lastRun = (id, ReviewedRunResult(report).outcomes)
        }
        return try result.output()

    }
}
