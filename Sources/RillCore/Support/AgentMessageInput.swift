import Foundation

/// Resolve the source and destination locally after a model proposes a test.
public enum AgentMessageInput {
    public enum Failure: LocalizedError {
        case attachment, conflict, current, changed
        public var errorDescription: String? {
            switch self {
            case .attachment:
                "Attach the collection JSON file, then send your message again."
            case .conflict:
                "Remove the attachments before working with saved items or app settings."
            case .current:
                "Name a saved request, open one in Workbench or send a URL for a GET."
            case .changed:
                "The request or workspace changed. Ask again to review the latest configuration."
            }
        }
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
