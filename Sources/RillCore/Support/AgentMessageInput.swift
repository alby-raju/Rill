import Foundation

/// Resolve the source and destination locally after a model proposes a test.
public struct AgentMessageInput: Sendable {
    public enum Source: Equatable, Sendable { case address, current, file }

    public enum Failure: LocalizedError {
        case attachment, conflict, current, changed, method
        public var errorDescription: String? {
            switch self {
            case .attachment:
                "Attach the collection JSON file, then send your message again."
            case .conflict:
                "Remove the collection attachment to test a single request."
            case .current:
                "Open a request in Workbench first, or send a URL for a GET."
            case .changed:
                "The active request changed. Choose the request again before continuing."
            case .method:
                "A URL alone sends a GET. For another method, open the request in Workbench and ask to run the current request."
            }
        }
    }

    public let source: Source
    public let target: AgentTarget
    public let resumed: Bool
    private let requestID: UUID?
    private let originalOrigin: String?

    public init(
        message: String, hasCollection: Bool, current: RequestDraft? = nil,
        environment: Environment? = nil, pending: String? = nil, last: Self? = nil
    ) throws {
        let incoming = try AgentTarget.split(message)
        let onlyURL = incoming.address != nil && incoming.instruction == "the selected server"
        let resumed = onlyURL && pending != nil
        var input = incoming
        // A bare address can complete an unanswered question. A fresh instruction replaces it.
        if onlyURL, let pending {
            input = try AgentTarget.split(pending)
            guard input.address == nil else { throw AgentTarget.Failure.ambiguous }
        }

        let words = input.instruction.lowercased()
        let file =
            words.contains(
                #/\b(?:collections?|files?|workspace|attachment|attached)\b/#)
            || (words.contains(#/\bjson\b/#)
                && !words.contains(#/\b(?:requests?|api|body|payload)\b/#))
        let get = words.contains(#/\bget +the selected server\b/#) || words == "get"
        let selected =
            words.contains(
                #/\b(?:current|open|active|selected|this|my) +(?:(?:particular|single|specific|json|get|head|post|put|patch|delete|options) +)?(?:request|req)\b/#
            ) || words.contains(#/\b(?:current|open|active|selected) +(?:api|endpoint)\b/#)
        let request =
            !file && !get && input.address == nil
            && words.contains(
                #/\b(?:run|send|execute|test|repeat|rerun) +(?:the +)?(?:request|req)\b/#)
        if file && !hasCollection { throw Failure.attachment }
        if hasCollection && (selected || get || request) { throw Failure.conflict }

        let followUp = incoming.address == nil && !selected && !request && !get && !file
        let source: Source
        if hasCollection {
            source = .file
        } else if selected || request {
            source = .current
        } else if followUp, let last {
            guard last.source != .file else { throw Failure.attachment }
            source = last.source
        } else if incoming.address == nil, current != nil, !get {
            // With no other target or prior turn, the visible draft is the implicit subject.
            // The planner must still establish intent and the user must review that draft.
            source = .current
        } else {
            source = .address
        }
        if source == .current, let draft = current,
            let method = words.firstMatch(
                of: #/\b(get|post|put|delete|patch|head|options) +(?:request|endpoint|api)\b/#),
            method.1.uppercased() != draft.method.rawValue
        {
            throw Failure.changed
        }
        if source == .address && words.contains(#/\b(?:post|put|delete|patch|head|options)\b/#) {
            throw Failure.method
        }

        let requestID = source == .current ? current?.id : nil
        let originalOrigin =
            source == .current ? Self.currentOrigin(current, environment: environment) : nil
        if source == .current && current == nil { throw Failure.current }
        var address = incoming.address ?? originalOrigin ?? ""
        // The chat also clears last when the attachment changes. Never reuse a URL across sources.
        if incoming.address == nil, let last, source == last.source,
            followUp || source == .file
        {
            guard requestID == last.requestID, originalOrigin == last.originalOrigin else {
                throw Failure.changed
            }
            address = last.target.address
        }

        // Keep conversational wording for external planners. Only a bare URL needs an action.
        let instruction =
            onlyURL && !resumed
            ? (source == .file ? "Run this collection" : "Run this request")
            : input.instruction
        self.source = source
        self.resumed = resumed
        self.requestID = requestID
        self.originalOrigin = originalOrigin
        target = try AgentTarget(
            instruction: instruction, address: address, allowPath: source == .address)
    }

    public static func displayText(_ message: String) -> String {
        guard let text = try? AgentTarget.split(message, replacement: "[server]") else {
            return "[private message]"
        }
        return text.instruction
    }

    /// Resolve only the authority. Paths, query values, dynamic templates and credentials do not
    /// belong in the destination prompt. A masked variable is protected even through another key.
    public static func currentOrigin(_ request: RequestDraft?, environment: Environment?) -> String?
    {
        guard let request else { return nil }
        let url = request.url.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = url.prefix { $0 != "?" && $0 != "#" }
        let start = prefix.range(of: "://")?.upperBound ?? prefix.startIndex
        let end = prefix[start...].firstIndex(of: "/") ?? prefix.endIndex
        let masked = (environment?.variables ?? []).filter { $0.enabled && $0.isMasked == true }
        guard
            let expanded = try? VariableExpansion.resolve(
                String(prefix[..<end]), values: WorkflowEngine.variables(in: environment),
                protected: Set(masked.map(\.name)), allowDynamic: false),
            var parts = URLComponents(string: expanded, encodingInvalidCharacters: false),
            parts.user == nil, parts.password == nil
        else { return nil }
        // A baseUrl variable may itself include a path and query.
        parts.percentEncodedPath = ""
        parts.percentEncodedQuery = nil
        parts.percentEncodedFragment = nil
        guard let origin = parts.string, (try? RunServer(origin)) != nil else { return nil }
        return origin
    }
}
