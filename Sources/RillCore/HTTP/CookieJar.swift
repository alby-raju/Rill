import Foundation

/// A private, in-memory cookie store shared only by explicitly participating HTTP requests.
public final class CookieJar: Sendable {
    private let storage = URLSessionConfiguration.ephemeral.httpCookieStorage

    private let scope: CookieSessionScope?

    public init() { scope = nil }

    init(scope: CookieSessionScope) { self.scope = scope }

    var hasSessionScope: Bool { scope != nil }

    package func prepare(_ request: inout URLRequest, insecure: Bool) throws {
        try scope?.prepare(&request, insecure: insecure)
        guard request.value(forHTTPHeaderField: "Cookie") == nil else { return }
        applyCookies(to: &request)
    }

    public enum Match {
        case eligible, expired, differentHost, differentPath, requiresHTTPS, excluded
    }

    private func scopeMatch(_ cookie: HTTPCookie, url: URL) -> Match {
        if let expiry = cookie.expiresDate, expiry <= Date() { return .expired }
        guard let origin = CookieSessionOrigin(url), origin.permits(cookie.domain) else {
            return .differentHost
        }
        if cookie.isSecure && origin.scheme != "https" { return .requiresHTTPS }
        let path = url.path(percentEncoded: true)
        let scope = cookie.path
        guard
            scope == "/" || path == scope
                || path.hasPrefix(scope.hasSuffix("/") ? scope : scope + "/")
        else { return .differentPath }
        return .eligible
    }

    public func match(_ cookie: HTTPCookie, for url: URL) -> Match {
        let result = scopeMatch(cookie, url: url)
        guard result == .eligible else { return result }
        return storage?.cookies(for: url)?.contains(cookie) == true ? .eligible : .excluded
    }

    /// Prepare a fresh header for this URL. Keep URLSession's private store active
    /// for Set-Cookie, including cookies issued or replaced on redirects.
    func applyCookies(to request: inout URLRequest) {
        guard let url = request.url else { return }
        let matches = (storage?.cookies(for: url) ?? []).filter {
            scopeMatch($0, url: url) == .eligible
        }
        let header = matches.isEmpty ? nil : HTTPCookie.requestHeaderFields(with: matches)["Cookie"]
        request.setValue(header, forHTTPHeaderField: "Cookie")
    }

    package func store(_ cookie: HTTPCookie) { storage?.setCookie(cookie) }

    public var cookies: [HTTPCookie] { storage?.cookies ?? [] }

    public func remove(_ cookie: HTTPCookie) {
        storage?.deleteCookie(cookie)
    }

    public func removeAll() {
        for cookie in cookies { remove(cookie) }
    }

    func configure(_ configuration: URLSessionConfiguration) {
        configuration.httpCookieStorage = storage
        configuration.httpShouldSetCookies = true
    }
}
