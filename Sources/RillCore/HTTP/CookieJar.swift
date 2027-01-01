import Foundation
import Synchronization

/// A private, in-memory cookie store shared only by explicitly participating HTTP requests.
public final class CookieJar: Sendable {
    private let storage = URLSessionConfiguration.ephemeral.httpCookieStorage

    // Serialize interactive edits with reviewed runs. Even clearing an empty
    // jar while a login is in flight must prevent it from repopulating the jar.
    private let revision = Mutex(0)
    private let scope: CookieSessionScope?
    // Only a Secure cookie issued on this exact localhost HTTP port can return
    // there. Never downgrade an HTTPS session, or extend this to a LAN host.
    private let localPorts = Mutex<[Review.Stamp: Int]>([:])

    func observeLocalCookies(_ response: HTTPURLResponse) {
        guard scope == nil, let url = response.url, let origin = CookieSessionOrigin(url),
            origin.host == "localhost", let field = response.value(forHTTPHeaderField: "Set-Cookie")
        else { return }
        let issued = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": field], for: url)
        let live = Set(cookies.map(Review.Stamp.init))
        localPorts.withLock { ports in
            ports = ports.filter { live.contains($0.key) }
            for cookie in issued where cookie.isSecure && cookie.domain.lowercased() == "localhost"
            {
                let stamp = Review.Stamp(cookie)
                guard live.contains(stamp) else { continue }
                ports[stamp] = origin.scheme == "http" ? origin.port : nil
            }
        }
    }

    private func candidates(for url: URL) -> [HTTPCookie] {
        var matches = storage?.cookies(for: url) ?? []
        guard scope == nil, let origin = CookieSessionOrigin(url), origin.host == "localhost",
            origin.scheme == "http",
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return matches }
        // Ask Foundation to apply its path, domain, port and expiry rules while
        // preserving Secure on the stored cookie and HTTP on the actual request.
        parts.scheme = "https"
        parts.port = origin.port
        if let lookup = parts.url {
            matches.removeAll(where: \.isSecure)
            matches += (storage?.cookies(for: lookup) ?? []).filter(\.isSecure)
        }
        return matches
    }
    private let requiredLoginCookies = Mutex<Set<String>>([])

    public init() { scope = nil }

    init(scope: CookieSessionScope) { self.scope = scope }

    var hasSessionScope: Bool { scope != nil }

    package func prepare(_ request: inout URLRequest, insecure: Bool) throws {
        try scope?.prepare(&request, insecure: insecure)
        let required = requiredLoginCookies.withLock { $0 }
        guard request.value(forHTTPHeaderField: "Cookie") == nil else {
            guard required.isEmpty else { throw AuthenticationError.missingSecret }
            return
        }
        let matches = applyCookies(to: &request)
        guard
            required.isEmpty
                || matches.contains(where: {
                    required.contains($0.name) && !$0.value.isEmpty
                })
        else { throw AuthenticationError.missingSecret }
    }

    /// Only the private jar of a reviewed login can opt in. Bind names, never
    /// values, so rotation works but expiry or a path mismatch prevents the send.
    func requireLoginCookie(named name: String?) throws {
        let live = Set(
            cookies.compactMap { cookie -> String? in
                guard !cookie.value.isEmpty, (cookie.expiresDate ?? .distantFuture) > Date()
                else { return nil }
                return cookie.name
            })
        guard !live.isEmpty else { throw AuthenticationError.missingSecret }
        if let name {
            guard live.contains(name) else { throw AuthenticationError.missingSecret }
            requiredLoginCookies.withLock { $0 = [name] }
        } else {
            requiredLoginCookies.withLock {
                $0 = live.contains("JSESSIONID") ? ["JSESSIONID"] : live
            }
        }
    }

    public enum Match {
        case eligible, expired, differentHost, differentPath, requiresHTTPS, excluded
    }

    private func scopeMatch(_ cookie: HTTPCookie, url: URL) -> Match {
        if let expiry = cookie.expiresDate, expiry <= Date() { return .expired }
        guard let origin = CookieSessionOrigin(url), origin.permits(cookie.domain) else {
            return .differentHost
        }
        if cookie.isSecure && origin.scheme != "https" {
            guard origin.host == "localhost",
                localPorts.withLock({ $0[Review.Stamp(cookie)] == origin.port })
            else { return .requiresHTTPS }
        }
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
        return candidates(for: url).contains(cookie) ? .eligible : .excluded
    }

    /// Prepare a fresh header for this URL. Keep URLSession's private store active
    /// for Set-Cookie, including cookies issued or replaced on redirects.
    @discardableResult
    func applyCookies(to request: inout URLRequest) -> [HTTPCookie] {
        guard let url = request.url else { return [] }
        let matches = candidates(for: url).filter {
            scopeMatch($0, url: url) == .eligible
        }
        let header = matches.isEmpty ? nil : HTTPCookie.requestHeaderFields(with: matches)["Cookie"]
        request.setValue(header, forHTTPHeaderField: "Cookie")
        return matches
    }

    package func store(_ cookie: HTTPCookie) {
        revision.withLock {
            storage?.setCookie(cookie)
            $0 &+= 1
        }
    }

    public var cookies: [HTTPCookie] { storage?.cookies ?? [] }

    public func remove(_ cookie: HTTPCookie) {
        revision.withLock {
            storage?.deleteCookie(cookie)
            localPorts.withLock { $0[Review.Stamp(cookie)] = nil }
            $0 &+= 1
        }
    }

    public func removeAll() {
        revision.withLock {
            for cookie in cookies { storage?.deleteCookie(cookie) }
            localPorts.withLock { $0.removeAll() }
            $0 &+= 1
        }
    }

    func configure(_ configuration: URLSessionConfiguration) {
        configuration.httpCookieStorage = storage
        configuration.httpShouldSetCookies = true
    }
}

extension CookieJar {
    /// Local only. Compare the account between steps without sharing cookie data
    /// with a model or equating two different jars with identical contents.
    package struct Checkpoint: Sendable, Equatable {
        fileprivate let owner: ObjectIdentifier
        fileprivate let revision: Int
        fileprivate let cookies: Set<Review.Stamp>
    }

    package var checkpoint: Checkpoint {
        revision.withLock { version in
            Checkpoint(
                owner: ObjectIdentifier(self), revision: version,
                cookies: Set(Review.live(cookies).map(Review.Stamp.init)))
        }
    }

    /// Use an isolated copy while a reviewed chain is in flight. Manual edits can
    /// invalidate that chain but cannot change the account used by its next step.
    struct Review: Sendable {
        fileprivate struct Stamp: Hashable, Sendable {
            let name: String
            let domain: String
            let path: String
            let value: String
            let expiry: Date?
            let secure: Bool
            let httpOnly: Bool
            let sameSite: String?
            let ports: [Int]?

            init(_ cookie: HTTPCookie) {
                name = cookie.name
                domain = cookie.domain
                path = cookie.path
                value = cookie.value
                expiry = cookie.expiresDate
                secure = cookie.isSecure
                httpOnly = cookie.isHTTPOnly
                sameSite = cookie.sameSitePolicy?.rawValue
                ports = cookie.portList?.map(\.intValue)
            }
        }

        let jar = CookieJar()
        private let owner: CookieJar
        private let revision: Int
        private let original: Set<Stamp>

        fileprivate static func live(_ cookies: [HTTPCookie], at now: Date = Date()) -> [HTTPCookie]
        {
            return cookies.filter { ($0.expiresDate ?? .distantFuture) > now }
        }

        init(_ owner: CookieJar) {
            self.owner = owner
            let (version, cookies) = owner.revision.withLock { ($0, Self.live(owner.cookies)) }
            revision = version
            for cookie in cookies { jar.store(cookie) }
            let ports = owner.localPorts.withLock { $0 }
            jar.localPorts.withLock { $0 = ports }
            original = Set(jar.cookies.map(Stamp.init))
        }

        func isCurrent(at now: Date = Date()) -> Bool {
            owner.revision.withLock {
                $0 == revision && Set(Self.live(owner.cookies, at: now).map(Stamp.init)) == original
            }
        }

        /// Publish additions, replacements and deletions as one decision.
        /// A conflicting edit leaves the newer Workbench session untouched.
        func publish() -> Bool {
            owner.revision.withLock { version in
                let old = Self.live(owner.cookies)
                guard version == revision, Set(old.map(Stamp.init)) == original else {
                    return false
                }
                let updated = Self.live(jar.cookies)
                let final = Set(updated.map(Stamp.init))
                guard final != original else { return true }
                for cookie in old where !final.contains(Stamp(cookie)) {
                    owner.storage?.deleteCookie(cookie)
                }
                for cookie in updated where !original.contains(Stamp(cookie)) {
                    owner.storage?.setCookie(cookie)
                }
                let ports = jar.localPorts.withLock { $0 }
                owner.localPorts.withLock { $0 = ports }
                version &+= 1
                return true
            }
        }
    }
}
