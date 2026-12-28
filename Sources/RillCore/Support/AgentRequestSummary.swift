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
        purpose = Self.inferPurpose(draft, path: path)
        configuration = Self.describeConfiguration(draft)
    }

    // A path can include arbitrary account names and credentials even in literal segments.
    // Show only recognized route words. Never substitute variable or path parameter values.
    private static let resources: Set<String> = [
        "users", "accounts", "customers", "orders", "items", "products", "payments", "projects",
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

    /// Only fixed phrases and recognized resource nouns. Used for on-device follow-ups.
    static func purpose(of draft: RequestDraft) -> String {
        inferPurpose(draft, path: displayPath(draft.url))
    }

    private static func inferPurpose(_ draft: RequestDraft, path: String) -> String {
        let route = path.lowercased().split(separator: "/")
        let name = Set(draft.name.prefix(128).lowercased().split { !$0.isLetter })
        let last = route.last
        let unclearRoute = last == nil || last == "…" || last == "api"
        let collection = route.last { resources.contains(String($0)) }
        if draft.graphql != nil {
            return
                "This sends a GraphQL operation. The operation determines what data it reads or changes."
        }
        if draft.method == .POST || draft.method == .GET {
            if last == "login" || last == "signin" || last == "sign-in"
                || (unclearRoute && name.contains("login"))
            {
                return draft.method == .POST
                    ? "This likely submits sign-in details to start a session or obtain an access token."
                    : "This likely opens a sign-in page or starts an authentication flow."
            }
        }
        switch draft.method {
        case .GET:
            if last == "summary" && route.contains("admin")
                || (unclearRoute && name.isSuperset(of: ["admin", "summary"]))
            {
                return
                    "This likely retrieves an overview of administrative data, such as counts or status information."
            }
            if last == "health" || last == "healthcheck" || last == "ready" {
                return "This likely checks whether the service is ready to handle requests."
            }
            if last == "me" || last == "profile" {
                return "This likely retrieves profile information for the selected account."
            }
            if last == "search" {
                return "This likely searches for records matching the supplied criteria."
            }
            if last == "version" || last == "build" || (unclearRoute && name.contains("build")) {
                return "This likely identifies which version of the service is running."
            }
            if let collection {
                if collection == last {
                    return "This likely retrieves a list of \(collection)."
                }
                if last == "…" || last == "details" {
                    return "This likely retrieves details of a specific \(collection.dropLast())."
                }
            }
            if let last, ["summary", "status", "settings", "metrics", "info"].contains(last) {
                return "This likely retrieves the service’s \(last)."
            }
            return
                "This asks the server for data. The route alone doesn’t identify what it returns."
        case .POST:
            if let collection, collection == last {
                return "This likely submits data to create a new \(collection.dropLast())."
            }
            return "This submits data for processing and may create a record or trigger an action."
        case .PUT: return "This likely creates or replaces the resource at this endpoint."
        case .PATCH: return "This likely changes selected fields on an existing resource."
        case .DELETE:
            return
                "This asks the server to remove the target resource. Verify the target carefully."
        case .HEAD:
            return
                "This requests status and response headers without downloading the response body."
        case .OPTIONS: return "This asks which operations the server supports for this endpoint."
        default: return "Check the API documentation for the behavior of this custom method."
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
        var description = facts.joined(separator: " · ")
        if hasBody && (draft.method == .GET || draft.method == .HEAD) {
            description += "\nVerify that the server accepts a body with \(draft.method.rawValue)."
        }
        return description
    }
}
