import Foundation

/// For the live conversation and approval panel only. Keep the destination out of
/// provider context, saved conversations and diagnostics.
public struct AgentRequestSummary: Sendable {
    public let endpoint: String
    public let purpose: String
    public let configuration: String

    public init(_ draft: RequestDraft, environment: Environment?, origin: String? = nil) {
        let server: String?
        if let origin {
            server = try? AgentTarget(instruction: "", address: origin, allowPath: false).origin
        } else if draft.url.utf8.count <= 8192 {
            server = AgentMessageInput.currentOrigin(draft, environment: environment)
        } else {
            server = nil
        }
        let path = Self.displayPath(draft.url)
        endpoint = "\(draft.method.rawValue) \(server ?? "[server unavailable]")\(path)"
        purpose = Self.methodSummary(draft) + " The team’s reason for using it is undocumented."
        configuration = Self.describeConfiguration(draft)
    }

    // A path can include arbitrary account names and credentials even in literal segments.
    // Show only recognized route words. Never substitute variable or path parameter values.
    private static let resources: Set<String> = [
        "users", "invoices", "accounts", "customers", "orders", "items", "products", "payments",
        "projects",
        "teams", "reports", "events", "sessions", "posts", "comments", "messages", "files",
        "tasks", "devices", "notifications", "transactions", "reservations", "resources",
    ]
    private static let routeWords: Set<String> = resources.union([
        "api", "rest", "auth", "login", "signin", "sign-in", "logout", "graphql",
        "admin", "summary", "status", "health", "healthcheck", "ready", "version", "build",
        "user", "profile", "me", "settings", "search", "list", "details", "metrics", "info",
    ])

    private static func displayPath(_ url: String) -> String {
        guard url.utf8.count <= 8192 else { return "/…" }
        let base = url.trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix { $0 != "?" && $0 != "#" }
        let start = base.range(of: "://")?.upperBound ?? base.startIndex
        let end = base[start...].firstIndex(of: "/") ?? base.endIndex
        // A templated base URL may also supply a private path prefix.
        let prefix = base[..<end].contains("{{") ? "/…" : ""
        let segments = base[end...].split(separator: "/", omittingEmptySubsequences: false)
        let path = segments.prefix(12).map { segment -> String in
            if segment.isEmpty { return "" }
            if routeWords.contains(segment.lowercased())
                || segment.wholeMatch(of: #/v[0-9]{1,3}/#) != nil
            {
                return String(segment)
            }
            return "…"
        }
        return prefix + path.joined(separator: "/") + (segments.count > 12 ? "/…" : "")
    }

    private static func methodSummary(_ draft: RequestDraft) -> String {
        if draft.graphql != nil {
            return "A GraphQL operation determines the requested data or changes."
        }
        switch draft.method {
        case .GET: return "GET requests a representation of the resource."
        case .POST: return "POST submits data for processing and may change server state."
        case .PUT: return "PUT requests creation or replacement of the resource."
        case .PATCH: return "PATCH requests changes to the resource."
        case .DELETE: return "DELETE requests removal of the resource."
        case .HEAD: return "HEAD requests status and headers without the response body."
        case .OPTIONS: return "OPTIONS requests information about supported operations."
        default: return "Check the API documentation for this method."
        }
    }

    private static func describeConfiguration(_ draft: RequestDraft) -> String {
        var facts = [String]()
        if draft.authProfileID != nil {
            facts.append("Authentication profile")
        } else if draft.auth != .none {
            facts.append(draft.auth.rawValue)
        } else if draft.headers.contains(where: {
            $0.enabled && $0.name.lowercased() == "authorization"
        }) {
            facts.append("Authorization header")
        }
        let mode = draft.bodyMode ?? (draft.body.isEmpty ? .none : .text)
        let hasBody = draft.graphql != nil || mode != .none
        if hasBody {
            if draft.graphql != nil {
                facts.append("GraphQL")
            } else if mode == .text && draft.contentType == "application/json" {
                facts.append("JSON body")
            } else {
                facts.append(mode.rawValue)
            }
        }
        facts.append(contentsOf: timeoutAndChecks(draft))
        var description = facts.joined(separator: " · ")
        if hasBody && (draft.method == .GET || draft.method == .HEAD) {
            description += "\nVerify that the server accepts a body with \(draft.method.rawValue)."
        }
        return description
    }

    /// Local display facts shared by request explanations and inventory inspections.
    package static func timeoutAndChecks(_ draft: RequestDraft) -> [String] {
        var facts = [String]()
        if draft.timeout.isFinite && draft.timeout > 0 {
            facts.append("Configured timeout \(draft.timeout.formatted()) s")
        }
        if let status = Int(draft.expectedStatus), (100...599).contains(status) {
            facts.append("Expects HTTP \(status)")
        } else if !draft.expectedStatus.isEmpty {
            facts.append("Check the expected HTTP status")
        }
        let checks =
            (draft.assertions?.count(where: \.enabled) ?? 0) + (draft.bodyContains.isEmpty ? 0 : 1)
        if checks > 0 {
            facts.append(checks == 1 ? "1 response check" : "\(checks) response checks")
        } else if draft.expectedStatus.isEmpty && draft.apiLink == nil {
            facts.append("Ask Rill expects HTTP 2xx")
        }
        if draft.apiLink != nil { facts.append("API contract") }
        return facts
    }
}
