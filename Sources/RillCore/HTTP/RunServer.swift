import Foundation

/// An explicit, invocation-local target, applied after variable expansion and before
/// authentication, cookie scoping, client identity selection or any socket opens.
public struct RunServer: Sendable {
    @TaskLocal public static var current: RunServer?
    public enum Failure: Error { case invalidOrigin, downgrade, conflictingHost }
    private let destination: URLComponents
    var scheme: String { destination.scheme?.lowercased() ?? "https" }

    public init(_ text: String) throws {
        guard text.utf8.count <= 1024, !text.contains("%"), !text.contains("\\"),
            let parts = URLComponents(string: text, encodingInvalidCharacters: false),
            parts.percentEncodedPath == "" || parts.percentEncodedPath == "/",
            parts.query == nil, parts.fragment == nil,
            !text.hasSuffix(":"), !text.hasSuffix(":/"),
            let url = parts.url, let origin = CookieSessionOrigin(url), origin.isValid
        else { throw Failure.invalidOrigin }
        destination = parts
    }

    func apply(to parts: inout URLComponents) throws {
        guard parts.scheme?.lowercased() != "https" || destination.scheme?.lowercased() == "https"
        else {
            throw Failure.downgrade
        }
        parts.scheme = destination.scheme?.lowercased()
        parts.percentEncodedHost = destination.percentEncodedHost
        parts.port = destination.port
        guard let url = parts.url,
            CookieSessionOrigin(url) == destination.url.flatMap(CookieSessionOrigin.init)
        else {
            throw Failure.invalidOrigin
        }
    }

    /// Only called on explicit offline origin review. Never resolve a credential or emit
    /// paths, user information, fragments, queries, or the placeholder for a masked value.
    static func preview(_ input: RequestDraft, environment: Environment, dynamic: Bool) -> String {
        let components: URLComponents
        if let target = current {
            components = target.destination
        } else {
            guard !dynamic else { return "deferred" }
            // Only defer when the URL actually depends on a masked variable,
            // including indirectly. Unrelated masked headers do not hide the origin.
            let protected = Set(
                environment.variables.compactMap {
                    $0.enabled && $0.isMasked == true ? $0.name : nil
                })
            let values = VariableExpansion.previewValues(environment)
            guard
                let address = try? RequestPathParameters.resolve(
                    input,
                    expand: {
                        try VariableExpansion.resolve(
                            $0, values: values, protected: protected, allowDynamic: false)
                    }),
                let parsed = URLComponents(
                    string: address.trimmingCharacters(in: .whitespacesAndNewlines))
            else { return "deferred" }
            components = parsed
        }
        guard let url = components.url, let origin = CookieSessionOrigin(url), origin.isValid,
            !origin.host.contains("rill-redacted.invalid"),
            origin.host.utf8.allSatisfy({ (33...126).contains($0) })
        else { return "deferred" }
        let host =
            origin.host.contains(":") && !origin.host.hasPrefix("[")
            ? "[\(origin.host)]" : origin.host
        return "\(origin.scheme)://\(host):\(origin.port)"
    }
}
