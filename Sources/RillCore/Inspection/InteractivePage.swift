import Foundation

/// A separately reviewed GET. Rendered snapshots never become executable code.
/// Cookies, request headers and post bodies from the API client are not inputs.
public struct InteractivePage: Sendable, Equatable {
    public let url: URL
    public let origin: String
    public let hasQuery: Bool

    public init?(_ address: String, includeQuery: Bool = false) {
        guard let candidate = MessageLink.resolve(address, against: nil),
            var parts = URLComponents(url: candidate, resolvingAgainstBaseURL: true),
            let scheme = parts.scheme?.lowercased(),
            let host = parts.percentEncodedHost?.lowercased(), !host.contains("%"),
            scheme == "https" || (scheme == "http" && ["127.0.0.1", "[::1]"].contains(host)),
            host != "rill-redacted.invalid", !parts.path.contains("[redacted]")
        else { return nil }
        hasQuery = parts.percentEncodedQuery != nil
        parts.fragment = nil
        if !includeQuery { parts.percentEncodedQuery = nil }
        guard let url = parts.url else { return nil }
        self.url = url
        let port = parts.port ?? (scheme == "https" ? 443 : 80)
        origin = "\(scheme)://\(host):\(port)"
    }

    public func allows(_ destination: URL?, mainFrame: Bool) -> Bool {
        guard let destination else { return false }
        if !mainFrame && destination.absoluteString == "about:blank" { return true }
        guard let next = Self(destination.absoluteString) else { return false }
        return next.origin == origin || (!mainFrame && next.url.scheme?.lowercased() == "https")
    }

    public var request: URLRequest {
        var result = URLRequest(
            url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        result.httpMethod = "GET"
        return result
    }
}
