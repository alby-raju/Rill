import CryptoKit
import Darwin
import Foundation
import Synchronization

public enum CookieSessionError: Error {
    case invalid, busy, originMismatch, insecureTransport, explicitCookieHeader, writeFailed,
        invalidHeaders
}

struct CookieSessionOrigin: Codable, Equatable, Sendable {
    let scheme: String
    let host: String
    let port: Int

    init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = url.host?.lowercased(), !host.isEmpty, host.utf8.count <= 255,
            url.user == nil, url.password == nil
        else { return nil }
        let port = url.port ?? (scheme == "https" ? 443 : 80)
        guard (1...65535).contains(port) else { return nil }
        self.scheme = scheme
        self.host = host
        self.port = port
    }

    var isValid: Bool {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        components.port = port
        return components.url.flatMap(Self.init) == self
    }

    func permits(_ domain: String) -> Bool {
        let domain = domain.lowercased()
        if !domain.hasPrefix(".") { return domain == host }
        return host == domain.dropFirst() || host.hasSuffix(domain)
    }
}

package final class CookieSessionScope: Sendable {
    private let bound: Mutex<CookieSessionOrigin?>

    private let headers: Mutex<[String: String]>
    private let persist: Set<String>

    init(_ origin: CookieSessionOrigin?, headers: [String: String], persist: Set<String>) {
        bound = Mutex(origin)
        self.headers = Mutex(headers)
        self.persist = persist
    }

    var storedHeaders: [String: String] { headers.withLock { $0 } }

    fileprivate func replaceHeaders(_ values: [String: String]) throws {
        guard origin?.scheme == "https", Self.validHeaders(values) else {
            throw CookieSessionError.invalidHeaders
        }
        headers.withLock { $0 = values }
    }

    package static func validHeader(_ name: String) -> Bool {
        let blocked: Set<String> = [
            "host", "cookie", "set-cookie", "connection", "keep-alive", "te", "trailer",
            "transfer-encoding", "upgrade", "expect", "range", "if-range", "accept-encoding",
        ]
        return HTTPEncoding.isHeaderName(name) && name == name.lowercased()
            && name.utf8.count <= 128 && !blocked.contains(name)
            && !name.hasPrefix("content-") && !name.hasPrefix("proxy-")
    }

    static func validHeaders(_ headers: [String: String]) -> Bool {
        headers.count <= 32
            && headers.allSatisfy { name, value in
                validHeader(name) && value.utf8.count <= 8192
                    && !value.utf8.contains { $0 < 32 || $0 == 127 }
            }
    }

    var origin: CookieSessionOrigin? { bound.withLock { $0 } }

    func prepare(_ request: inout URLRequest, insecure: Bool) throws {
        guard !insecure else { throw CookieSessionError.insecureTransport }
        guard request.value(forHTTPHeaderField: "Cookie") == nil else {
            throw CookieSessionError.explicitCookieHeader
        }
        guard let url = request.url, let origin = CookieSessionOrigin(url) else {
            throw CookieSessionError.invalid
        }
        try bound.withLock { current in
            guard current == nil || current == origin else {
                throw CookieSessionError.originMismatch
            }
            current = origin
        }
        try headers.withLock { saved in
            guard origin.scheme == "https" || (saved.isEmpty && persist.isEmpty) else {
                throw CookieSessionError.invalidHeaders
            }
            for (name, value) in saved where request.value(forHTTPHeaderField: name) == nil {
                request.setValue(value, forHTTPHeaderField: name)
            }
            for name in persist {
                guard let value = request.value(forHTTPHeaderField: name) else {
                    throw CookieSessionError.invalidHeaders
                }
                saved[name] = value
            }
            guard Self.validHeaders(saved) else { throw CookieSessionError.invalidHeaders }
        }
    }
}

private struct StoredCookie: Codable {
    let name: String
    let value: String
    let domain: String
    let path: String
    let expires: Date?
    let secure: Bool
    let httpOnly: Bool
    let sameSite: String?

    init(_ cookie: HTTPCookie) {
        name = cookie.name
        value = cookie.value
        domain = cookie.domain
        path = cookie.path
        expires = cookie.expiresDate
        secure = cookie.isSecure
        httpOnly = cookie.isHTTPOnly
        sameSite = cookie.sameSitePolicy?.rawValue
    }

    func restore(for origin: CookieSessionOrigin, now: Date) throws -> HTTPCookie? {
        guard HTTPEncoding.isHeaderName(name), path.hasPrefix("/"), origin.permits(domain),
            name.utf8.count + value.utf8.count + domain.utf8.count + path.utf8.count <= 8192,
            ![value, domain, path].contains(where: { text in
                text.utf8.contains { $0 < 32 || $0 == 127 }
            })
        else { throw CookieSessionError.invalid }
        if let expires, expires <= now { return nil }
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name, .value: value, .domain: domain, .path: path,
        ]
        if let expires { properties[.expires] = expires }
        if secure { properties[.secure] = "TRUE" }
        if httpOnly { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        if let sameSite { properties[.sameSitePolicy] = sameSite }
        guard let cookie = HTTPCookie(properties: properties) else {
            throw CookieSessionError.invalid
        }
        return cookie
    }
}

public final class PersistentCookieSession {
    private struct Snapshot: Codable {
        let origin: CookieSessionOrigin
        let cookies: [StoredCookie]
        let headers: [String: String]?
        let digest: String?
        let extraValues: [String: [String]]?
    }

    private static let magic = Data("RillCookieSession/1\n".utf8)
    private static let headersMagic = Data("RillCookieSession/2\n".utf8)
    private static let terminalMagic = Data("RillCookieSession/3\n".utf8)
    private static let maximumBytes = 256 * 1024
    private static let maximumCookies = 128

    public let jar: CookieJar
    private let url: URL
    private let key: SymmetricKey
    private var original: Data?
    private let scope: CookieSessionScope
    private let descriptor: Int32

    private let readOnly: Bool
    package private(set) var digest: String?
    package private(set) var extraValues: [String: [String]]

    public convenience init(file url: URL, keyFile: URL, persistHeaders: Set<String> = []) throws {
        try self.init(
            file: url, keyFile: keyFile, persistHeaders: persistHeaders, terminal: false,
            readOnly: false)
    }

    package init(
        file url: URL, keyFile: URL, persistHeaders: Set<String>, terminal: Bool, readOnly: Bool
    ) throws {
        try Task.checkCancellation()
        guard persistHeaders.count <= 32, persistHeaders.allSatisfy(CookieSessionScope.validHeader)
        else { throw CookieSessionError.invalidHeaders }
        let key = try Self.readKey(keyFile)
        let mode = readOnly ? O_RDONLY : O_RDWR | O_CREAT
        let flags = mode | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC
        var descriptor = Darwin.open(url.appendingPathExtension("lock").path, flags, 0o600)
        // A copied session may have no sidecar. Its ciphertext is an atomic snapshot,
        // so a preview can lock the existing file without creating anything.
        if readOnly && descriptor < 0 && errno == ENOENT {
            descriptor = Darwin.open(url.path, flags)
        }
        guard descriptor >= 0 else { throw CookieSessionError.invalid }
        var initialized = false
        defer { if !initialized { Darwin.close(descriptor) } }
        guard BoundedFileInput.isPrivateRegularFile(descriptor) else {
            throw CookieSessionError.invalid
        }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            throw errno == EWOULDBLOCK ? CookieSessionError.busy : CookieSessionError.invalid
        }

        let original = try BoundedFileInput.readPrivate(url, limit: Self.maximumBytes)
        let snapshot: Snapshot?
        if let original {
            do {
                guard
                    let magic = [Self.magic, Self.headersMagic, Self.terminalMagic].first(where: {
                        original.starts(with: $0)
                    }),
                    terminal || magic != Self.terminalMagic
                else { throw CookieSessionError.invalid }
                let box = try AES.GCM.SealedBox(combined: original.dropFirst(magic.count))
                let clear = try AES.GCM.open(box, using: key, authenticating: magic)
                try WorkspaceFile.checkJSONBounds(clear)
                let decoded = try JSONDecoder().decode(Snapshot.self, from: clear)
                guard decoded.origin.isValid, decoded.cookies.count <= Self.maximumCookies,
                    CookieSessionScope.validHeaders(decoded.headers ?? [:]),
                    decoded.headers?.isEmpty != false
                        || (magic != Self.magic && decoded.origin.scheme == "https"),
                    (decoded.digest != nil || decoded.extraValues != nil)
                        == (magic == Self.terminalMagic),
                    Self.validExtras(
                        decoded.extraValues ?? [:], digest: decoded.digest,
                        headers: decoded.headers ?? [:]),
                    Self.validDigest(
                        decoded.digest, origin: decoded.origin, headers: decoded.headers ?? [:])
                else {
                    throw CookieSessionError.invalid
                }
                snapshot = decoded
            } catch is CancellationError { throw CancellationError() } catch {
                throw CookieSessionError.invalid
            }
        } else {
            snapshot = nil
        }
        let scope = CookieSessionScope(
            snapshot?.origin, headers: snapshot?.headers ?? [:], persist: persistHeaders)
        let jar = CookieJar(scope: scope)
        if let snapshot {
            let now = Date()
            for record in snapshot.cookies {
                try Task.checkCancellation()
                if let cookie = try record.restore(for: snapshot.origin, now: now) {
                    jar.store(cookie)
                }
            }
        }
        self.jar = jar
        self.url = url
        self.key = key
        self.original = original
        self.scope = scope
        self.descriptor = descriptor
        self.readOnly = readOnly
        digest = snapshot?.digest
        extraValues = snapshot?.extraValues ?? [:]
        initialized = true
    }

    deinit { Darwin.close(descriptor) }

    package var hasStoredSession: Bool { original != nil }
    package var editingHeaders: [String: String] { scope.storedHeaders }

    private static func validExtras(
        _ values: [String: [String]], digest: String?, headers: [String: String]
    ) -> Bool {
        guard values.values.reduce(headers.count + (digest == nil ? 0 : 1), { $0 + $1.count }) <= 32
        else { return false }
        return values.allSatisfy { key, items in
            headers[key] != nil && HTTPEncoding.canCombine(key) && !items.isEmpty
                && items.allSatisfy { CookieSessionScope.validHeaders([key: $0]) }
        }
    }

    package func replaceExtras(_ values: [String: [String]]) throws {
        guard Self.validExtras(values, digest: digest, headers: scope.storedHeaders)
        else { throw CookieSessionError.invalidHeaders }
        extraValues = values
    }

    private static func validDigest(
        _ pair: String?, origin: CookieSessionOrigin, headers: [String: String]
    ) -> Bool {
        guard let pair else { return true }
        return origin.scheme == "https" && pair.contains(":") && pair.utf8.count <= 8192
            && !pair.utf8.contains(where: { $0 < 32 || $0 == 127 })
            && headers["authorization"] == nil && headers.count < 32
    }

    package func replaceDigest(_ pair: String?) throws {
        guard let origin = scope.origin,
            Self.validDigest(pair, origin: origin, headers: scope.storedHeaders)
        else { throw CookieSessionError.invalidHeaders }
        digest = pair
    }

    package func replaceHeaders(_ values: [String: String]) throws {
        try scope.replaceHeaders(values)
    }

    /// Reject public, linked and ambiguous plaintext before opening the destination.
    package static func editingInput(_ file: URL, json: Bool) throws -> Data {
        var info = stat()
        guard lstat(file.path, &info) == 0, info.st_mode & 0o7777 == 0o600,
            let data = try BoundedFileInput.readPrivate(file, limit: json ? maximumBytes : 8194)
        else { throw CookieSessionError.invalid }
        if json { _ = try JSONValueParser(data).parse() }
        return data
    }

    public func save() throws {
        try Task.checkCancellation()
        guard !readOnly, let origin = scope.origin else { throw CookieSessionError.invalid }
        let cookies = jar.cookies.filter {
            origin.permits($0.domain) && $0.version == 0 && $0.portList?.isEmpty != false
        }
        guard cookies.count <= Self.maximumCookies else { throw CookieSessionError.writeFailed }
        do {
            let headers = scope.storedHeaders
            guard Self.validDigest(digest, origin: origin, headers: headers) else {
                throw CookieSessionError.invalidHeaders
            }
            guard Self.validExtras(extraValues, digest: digest, headers: headers) else {
                throw CookieSessionError.invalidHeaders
            }
            let magic =
                digest != nil || !extraValues.isEmpty
                ? Self.terminalMagic : headers.isEmpty ? Self.magic : Self.headersMagic
            let snapshot = Snapshot(
                origin: origin, cookies: cookies.map(StoredCookie.init),
                headers: headers.isEmpty ? nil : headers, digest: digest,
                extraValues: extraValues.isEmpty ? nil : extraValues)
            // Verify that every record we write can be reopened with the same validation rules.
            let now = Date()
            for record in snapshot.cookies { _ = try record.restore(for: origin, now: now) }
            let data = try JSONEncoder().encode(snapshot)
            guard
                let sealed = try AES.GCM.seal(data, using: key, authenticating: magic)
                    .combined,
                sealed.count <= Self.maximumBytes - magic.count,
                try BoundedFileInput.readPrivate(url, limit: Self.maximumBytes) == original
            else { throw CookieSessionError.writeFailed }
            try Task.checkCancellation()
            let next = magic + sealed
            try WorkspaceFile.atomicWrite(next, to: url, replaceExisting: original != nil)
            original = next
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CookieSessionError.writeFailed
        }
    }

    private static func readKey(_ url: URL) throws -> SymmetricKey {
        guard var bytes = try BoundedFileInput.readPrivate(url, limit: 66) else {
            throw CookieSessionError.invalid
        }
        if bytes.suffix(2).elementsEqual([13, 10]) {
            bytes.removeLast(2)
        } else if bytes.last == 10 {
            bytes.removeLast()
        }
        guard bytes.count == 64,
            bytes.allSatisfy({
                (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
            })
        else { throw CookieSessionError.invalid }
        let hex = Array(bytes)
        var key = Data()
        key.reserveCapacity(32)
        for offset in stride(from: 0, to: hex.count, by: 2) {
            guard
                let byte = UInt8(
                    String(decoding: hex[offset..<(offset + 2)], as: UTF8.self), radix: 16)
            else { throw CookieSessionError.invalid }
            key.append(byte)
        }
        return SymmetricKey(data: key)
    }
}
