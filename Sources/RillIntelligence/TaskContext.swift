import Foundation
import RillCore

/// A window owns its task. The facts actor never contains a transcript, draft or credential.
/// A fresh epoch makes delayed publications harmless after reset, restore or provider change.
public struct TaskScope: Sendable, Hashable {
    public let workspace: UUID
    public let window: UUID
    public let thread: UUID

    public init(workspace: UUID, window: UUID, thread: UUID = UUID()) {
        self.workspace = workspace
        self.window = window
        self.thread = thread
    }
}

public struct TaskReceipt: Sendable, Equatable, Identifiable {
    public enum Source: String, Sendable { case workbench, review }
    public let id: UUID
    public let request: UUID?
    public let revision: UUID
    public let source: Source
    public let codes: [Int: Int]
    public let completed: Int
    public let planned: Int
    public let failedChecks: Int
    public let checks: Int
    public let failed: Int
    public let uncertain: Int
    public let observation: String?
    public let nextCheck: String?

    // Only enumerated rule metadata and status codes can enter the projection.
    // A finding's detailed summary may include a local slot or an attempt ID.
    private static func describe(_ finding: RunFinding, trace: AttemptEvidence?) -> (
        String?, String?
    ) {
        let rule = trace?.rules.first { !$0.passed }
        var facts = [String]()
        if let rule {
            facts.append("Failed rule · " + rule.label)
            if let code = rule.expectedStatus, (100...599).contains(code) {
                facts.append("Expected HTTP \(code)")
            }
        }
        if trace?.captures.contains(where: { $0.decision == .skippedAfterFailedCheck }) == true {
            facts.append("A failed check prevented capture")
        }
        if trace?.incomplete == true { facts.append("Partial trace") }
        let next: String?
        switch finding.code {
        case .statusMismatch:
            next = "Check the documented status in Checks before changing the expectation."
        case .graphQLErrors:
            next = "Inspect the GraphQL errors in the response body."
        case .failedCheck:
            next = "Open Checks and compare the failed rule with the recorded response."
        case .noResponse, .outcomeUnknown, .cancelled:
            next = "Confirm the outcome with the service before retrying."
        case .incomplete: next = "Open the original report to see which checks ran."
        case .unchecked: next = "Add a check to distinguish a response from a verified result."
        default: next = nil
        }
        return (facts.isEmpty ? nil : facts.joined(separator: " · "), next)
    }

    public init(_ exchange: Exchange, revision: UUID) {
        id = exchange.id
        request = exchange.requestID
        self.revision = revision
        source = .workbench
        codes = (100...599).contains(exchange.status) ? [exchange.status: 1] : [:]
        completed = 1
        planned = 1
        checks = exchange.checks.count
        failedChecks = exchange.checks.count { !$0.passed }
        failed = failedChecks > 0 ? 1 : 0
        uncertain = codes.isEmpty ? 1 : 0
        (observation, nextCheck) = Self.describe(exchange.finding, trace: exchange.evidence)
    }

    public init(_ receipt: AgentReceipt, request: UUID?, revision: UUID) {
        id = UUID()
        self.request = request
        self.revision = revision
        source = .review
        codes = receipt.statuses
        completed = receipt.failed + receipt.passed
        planned = receipt.total
        failedChecks = receipt.failedChecks
        checks = receipt.checkCount
        failed = receipt.failed
        uncertain = receipt.uncertain
        if let sample = receipt.samples.first(where: {
            $0.finding.failedChecks > 0 || $0.state == .failed
        }) {
            observation = "First failing sample · " + String(sample.ordinal)
            nextCheck = Self.describe(sample.finding, trace: nil).1
        } else {
            observation = nil
            nextCheck = nil
        }
    }

    public var summary: String {
        let http = codes.keys.sorted().prefix(12).map { "HTTP \($0) × \(codes[$0] ?? 0)" }
        var lines = [http.isEmpty ? "No HTTP status recorded" : http.joined(separator: ", ")]
        lines.append("\(completed) of \(planned) finished")
        lines.append(
            checks == 0 ? "No checks recorded" : "\(failedChecks) of \(checks) checks failed")
        if let observation { lines.append(observation) }
        if uncertain > 0 {
            lines.append("\(uncertain) outcomes unknown. Check the service before retrying.")
        }
        return lines.joined(separator: " · ")
    }
}

public actor WorkspaceFacts {
    private let workspace: UUID
    private var threads: [UUID: UUID] = [:]
    private var receipts: [TaskScope: [TaskReceipt]] = [:]

    public init(workspace: UUID) { self.workspace = workspace }

    public func begin(_ scope: TaskScope) {
        guard scope.workspace == workspace else { return }
        receipts = receipts.filter { $0.key.window != scope.window }
        threads[scope.window] = scope.thread
        receipts[scope] = []
    }

    public func record(_ receipt: TaskReceipt, in scope: TaskScope) {
        guard var rows = receipts[scope], !rows.contains(where: { $0.id == receipt.id }) else {
            return
        }
        rows.append(receipt)
        receipts[scope] = Array(rows.suffix(32))
    }

    public func snapshot(in scope: TaskScope) -> [TaskReceipt] { receipts[scope] ?? [] }

    public func end(_ scope: TaskScope) {
        receipts[scope] = nil
        if threads[scope.window] == scope.thread { threads[scope.window] = nil }
    }
}

/// Short-lived references are regenerated for each turn. IDs never cross the model boundary.
public struct TaskContext: Sendable {
    public enum Reference: Sendable, Equatable {
        case focus, discussed, attachment, pending, receipt(UUID)
    }

    /// Local identities are used for equality only. The model receives the role and scope.
    public enum Subject: Sendable, Equatable {
        case saved(AgentWorkspaceContext.Target, serverOverride: Bool = false)
        case allCollections, attachment, address

        var label: String {
            switch self {
            case .saved(let item, let serverOverride):
                item.kind.rawValue + (serverOverride ? " with a server override" : "")
            case .allCollections: "all saved collections"
            case .attachment: "attached operation"
            case .address: "pasted URL"
            }
        }
    }

    public enum EditField: String, Sendable {
        case method, header, body, tlsProfile

        public init(_ edit: AgentDraftEdit) {
            switch edit.change {
            case .method: self = .method
            case .header: self = .header
            case .body, .removeBody: self = .body
            case .tlsProfile, .chooseTLSProfile: self = .tlsProfile
            }
        }
    }

    /// A follow-up can concern an unapproved proposal after an unrelated inspection.
    /// Keep its subject separate from the last discussed item and the open tab.
    public enum Review: Sendable {
        case traffic(Subject, AgentIntent)
        case edit(UUID, EditField)
        case application(AgentCapability, AgentWorkspaceContext.Target?)

        /// A later run would use the old request, environment or credentials
        /// while this review is outstanding. A traffic review itself can be revised.
        package var affectsExecution: Bool {
            switch self {
            case .traffic: false
            case .edit: true
            case .application(let tool, _):
                tool.effect == .change
                    && (tool.referenceKind == .request || tool.creation == .request
                        || ["selectEnvironment", "clearEnvironment", "setFollowRedirects"]
                            .contains(tool.id))
            }
        }

        func describe(active: Subject?, discussed: Subject?) -> String {
            func role(_ target: Subject) -> String {
                if target == discussed { return target.label + " (discussed)" }
                if target == active { return target.label + " (active tab)" }
                return target.label + " (separate target)"
            }
            switch self {
            case .traffic(let subject, let intent):
                return
                    "\(intent.kind.rawValue) on \(role(subject)), \(intent.count) per request, concurrency \(intent.concurrency)"
            case .edit(let id, let field):
                return "edit \(field.rawValue) on " + role(.saved(.request(id)))
            case .application(let tool, let target):
                return tool.id + (target.map { " on " + role(.saved($0)) } ?? "")
            }
        }
    }

    public enum Choice: Sendable {
        case workspace(Int, AgentWorkspaceContext.Kind?, AgentWorkspaceAction.Operation)
        case attachment(AgentWorkspaceAction.Operation)

        var description: String {
            switch self {
            case .workspace(let count, let kind, let operation):
                "Awaiting local choice of \(count) \(kind?.rawValue ?? "item")\(count == 1 ? "" : "s") for \(operation.rawValue)"
            case .attachment(let operation):
                "Awaiting attached operation choice for \(operation.rawValue)"
            }
        }
    }

    public let receipts: [TaskReceipt]
    public let topic: String?
    public let missing: String?
    public let review: Review?
    let canWithdraw: Bool
    let hasPrevious: Bool
    let discussedMock: Bool
    let canReviseRun: Bool
    let discussedItem: AgentWorkspaceContext.Target?
    var discussedKind: AgentWorkspaceContext.Kind? { discussedItem?.kind }
    let discussedAllCollections: Bool
    public let fileOperations: Int?
    public let visibleCount: Int?
    public let references: [String: Reference]
    private let facts: [String]
    // A reference to the same opaque, turn-local key shown in the receipt list.
    // Keep recency separate from the subject. Several runs can have identical statuses.
    var latestReceiptHandle: String? {
        guard let id = receipts.last?.id else { return nil }
        return references.first { $0.value == .receipt(id) }?.key
    }
    /// A first decision needs the roles of items in view. Rotating handles and
    /// response details are available separately for generating the actual proposal.
    let orientation: String
    /// Omit unrelated inventory, lookup and receipt counts from sample extraction.
    let runContext: String

    public init(
        receipts: [TaskReceipt] = [], focus: AgentWorkspaceContext.Target? = nil,
        discussed: Subject? = nil, revision: UUID? = nil,
        topic: String? = nil, missing: String? = nil, review: Review? = nil,
        lastAppliedTool: String? = nil, choice: Choice? = nil,
        fileOperations: Int? = nil, visibleCount: Int? = nil,
        lastObservation: ToolObservation? = nil, awaitingStep: Bool = false,
        discussedMock: Bool = false
    ) {
        self.receipts = Array(receipts.suffix(32))
        self.topic = topic
        self.missing = missing
        self.review = review
        self.canWithdraw = awaitingStep || review != nil || choice != nil || missing != nil
        self.hasPrevious = discussed != nil
        self.discussedMock = discussedMock && discussed == nil
        self.discussedAllCollections = discussed == .allCollections
        if case .traffic(let subject, _) = review {
            canReviseRun = subject == discussed
        } else {
            canReviseRun = false
        }
        if case .saved(let item, _) = discussed {
            discussedItem = item
        } else {
            discussedItem = nil
        }
        self.fileOperations = fileOperations
        self.visibleCount = visibleCount
        var map = [String: Reference]()
        var lines = [String]()
        var roles = [String]()
        func include(_ reference: Reference, _ text: String) {
            let handle = String(UUID().uuidString.prefix(12))
            map[handle] = reference
            lines.append("\(handle) \(text)")
            if case .receipt = reference { return }
            roles.append(text)
        }
        let active = focus.map { Subject.saved($0) }
        if let active { include(.focus, "Active tab: " + active.label) }
        if let discussed {
            let relation =
                active == nil
                ? "" : active == discussed ? " (active tab)" : " (different from active tab)"
            include(.discussed, "Discussed item: " + discussed.label + relation)
        }
        var controls = roles
        if let review {
            controls.append(
                "Unapproved review: " + review.describe(active: active, discussed: discussed))
        }
        runContext = controls.joined(separator: "\n")
        if let fileOperations {
            include(.attachment, "granted snapshot, \(fileOperations) operations")
        }
        if let missing { include(.pending, "awaiting \(missing)") }
        let firstNote = lines.count
        if let lastObservation { lines.append("Last local lookup: " + lastObservation.summary) }
        if let lastAppliedTool { lines.append("Completed local action: \(lastAppliedTool)") }
        if self.discussedMock {
            lines.append(
                "The discussed item is a local mock project, separate from the active tab.")
        }
        if let choice { lines.append(choice.description) }
        if let topic { lines.append("Last Help topic: \(topic)") }
        if let review {
            lines.append(
                "Unapproved review: " + review.describe(active: active, discussed: discussed))
        }
        if awaitingStep { lines.append("Pending ordered task") }
        if let visibleCount { lines.append("Visible requests: \(visibleCount)") }
        if !self.receipts.isEmpty {
            let older = self.receipts.count { revision != nil && $0.revision != revision }
            lines.append(
                "Recorded runs: \(self.receipts.count)"
                    + (older == 0 ? "" : " (\(older) from earlier revisions)"))
        }
        roles.append(contentsOf: lines.dropFirst(firstNote))
        orientation = roles.joined(separator: "\n")
        for (index, item) in self.receipts.enumerated() {
            let role: String
            if let revision, item.revision != revision {
                role = " earlier workspace revision"
            } else if let request = item.request, focus == .request(request) {
                role = " active"
            } else if let request = item.request, discussed == .saved(.request(request)) {
                role = " discussed"
            } else {
                role = ""
            }
            let recency = index == self.receipts.count - 1 ? " latest" : ""
            include(
                .receipt(item.id),
                "receipt \(index + 1)\(role)\(recency) \(item.source.rawValue) \(item.summary)")
        }
        references = map
        facts = lines
    }

    var summary: String {
        if receipts.count <= 6 { return facts.joined(separator: "\n") }
        return
            (facts.dropLast(receipts.count) + [
                facts[facts.count - receipts.count], "More receipts available",
            ] + facts.suffix(5)).joined(separator: "\n")
    }

    /// The response tab can outlive a chat reset, a provider switch or a workspace revision.
    /// Only repeat metadata from the newest scoped result for this request.
    public func currentResponse(_ exchange: Exchange?, revision: UUID) -> Exchange? {
        guard let exchange,
            let receipt = receipts.last(where: { $0.request == exchange.requestID }),
            receipt.source == .workbench, receipt.revision == revision, receipt.id == exchange.id
        else { return nil }
        return exchange
    }

    func page(_ index: Int) throws -> String {
        guard (0..<4).contains(index), index * 8 < receipts.count else {
            throw ProposalFailure.response
        }
        return facts.suffix(receipts.count).dropFirst(index * 8).prefix(8).joined(separator: "\n")
    }
}
