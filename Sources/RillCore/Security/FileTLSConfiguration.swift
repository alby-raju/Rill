import Foundation
import Security
import Synchronization

public enum FileTLSError: Error {
    case invalidOptions, invalidCertificate, invalidIdentity, invalidPassphrase, invalidOrigin
    case duplicateOrigin, unsupportedKeyEncryption, missingKeyPassphrase, unexpectedKeyPassphrase
}

/// A desktop confirmation refers to the peer that actually failed validation.
/// Never retain the failing URL, which can contain credentials or query values.
public final class TLSRetryTarget: Sendable {
    private let origin: HTTPSOrigin
    private let unused = Mutex(true)
    public let displayOrigin: String

    public init?(error: Error) {
        guard let failure = error as? URLError else { return nil }
        switch failure.code {
        case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
            .serverCertificateHasBadDate, .serverCertificateNotYetValid:
            break
        default: return nil
        }
        guard let url = failure.failingURL, let origin = HTTPSOrigin(url: url),
            let displayOrigin = origin.displayOrigin
        else { return nil }
        self.origin = origin
        self.displayOrigin = displayOrigin
    }

    /// Call only after the user explicitly approves this origin.
    public func configuration() throws -> FileTLSConfiguration {
        try FileTLSConfiguration(retryTarget: self)
    }

    func permits(_ url: URL?) -> Bool {
        guard let url else { return false }
        return HTTPSOrigin(url: url) == origin
    }

    func consume(for url: URL?) throws {
        try unused.withLock { available in
            guard available else { throw FileTLSError.invalidOptions }
            available = false
            guard permits(url) else { throw FileTLSError.invalidOrigin }
        }
    }
}

/// Immutable Security objects are retained only in this process. No Keychain imports or lookups.
public final class FileTLSConfiguration: @unchecked Sendable {
    public let profile: TLSProfile
    public let overridesTrust: Bool
    public static let maximumClientIdentities = 16
    public var hasClientIdentity: Bool { !identities.isEmpty }
    private typealias ClientIdentity = (SecIdentity, [SecCertificate])
    private let identities: [HTTPSOrigin: ClientIdentity]
    let retryTarget: TLSRetryTarget?

    fileprivate init(retryTarget: TLSRetryTarget) throws {
        profile = try FileTLSConfiguration(insecure: true).profile
        overridesTrust = true
        identities = [:]
        self.retryTarget = retryTarget
    }

    public static func validateClientOrigins(_ values: [String]) throws {
        let origins = try values.map(HTTPSOrigin.init)
        guard Set(origins).count == origins.count else { throw FileTLSError.duplicateOrigin }
    }

    public init(trust: FileTLSConfiguration, clientIdentities: [FileTLSConfiguration]) throws {
        guard trust.retryTarget == nil, !trust.hasClientIdentity,
            (1...Self.maximumClientIdentities).contains(clientIdentities.count)
        else { throw FileTLSError.invalidOptions }
        var identities: [HTTPSOrigin: ClientIdentity] = [:]
        for configuration in clientIdentities {
            try Task.checkCancellation()
            guard !configuration.overridesTrust, configuration.identities.count == 1,
                let (origin, identity) = configuration.identities.first
            else { throw FileTLSError.invalidOptions }
            guard identities.updateValue(identity, forKey: origin) == nil else {
                throw FileTLSError.duplicateOrigin
            }
        }
        profile = trust.profile
        retryTarget = nil
        overridesTrust = trust.overridesTrust
        self.identities = identities
    }

    public init(
        caCertificates: Data? = nil, clientCertificate: Data? = nil, clientKey: Data? = nil,
        pkcs12: Data? = nil, passphrase: String? = nil, clientOrigin: String? = nil,
        insecure: Bool = false, includeSystemRoots: Bool = false
    ) throws {
        try Task.checkCancellation()
        let hasPEM = clientCertificate != nil || clientKey != nil
        let hasIdentity = hasPEM || pkcs12 != nil
        guard (clientCertificate == nil) == (clientKey == nil),
            pkcs12 == nil || !hasPEM, hasIdentity == (clientOrigin != nil),
            passphrase == nil || hasIdentity,
            !insecure || caCertificates == nil,
            !includeSystemRoots || caCertificates != nil
        else { throw FileTLSError.invalidOptions }
        if let passphrase, passphrase.utf8.count > 4096 || passphrase.contains("\0") {
            throw FileTLSError.invalidPassphrase
        }
        var profile = TLSProfile()
        profile.name = "File-run TLS"
        if let caCertificates {
            profile.mode = .custom
            profile.anchors = try Self.certificates(caCertificates).map {
                SecCertificateCopyData($0) as Data
            }
            profile.includeSystemRoots = includeSystemRoots
        } else if insecure {
            profile.mode = .insecure
        }
        self.profile = profile
        retryTarget = nil
        overridesTrust = caCertificates != nil || insecure
        let origin = try clientOrigin.map(HTTPSOrigin.init)
        let credential: ClientIdentity?
        if let pkcs12 {
            guard pkcs12.count <= 4 * 1024 * 1024 else { throw FileTLSError.invalidIdentity }
            var items: CFArray?
            // macOS 15+: never omit this option or fall back to the default Keychain import.
            guard
                SecPKCS12Import(
                    pkcs12 as CFData,
                    [kSecImportExportPassphrase: passphrase ?? "", kSecImportToMemoryOnly: true]
                        as CFDictionary,
                    &items) == errSecSuccess,
                let entries = items as? [[String: Any]]
            else { throw FileTLSError.invalidIdentity }
            let identities = entries.compactMap { $0[kSecImportItemIdentity as String] }
            guard identities.count == 1, let raw = identities.first,
                CFGetTypeID(raw as CFTypeRef) == SecIdentityGetTypeID(),
                let entry = entries.first(where: { $0[kSecImportItemIdentity as String] != nil })
            else { throw FileTLSError.invalidIdentity }
            // CoreFoundation bridging follows an explicit runtime type check above.
            let identity = raw as! SecIdentity
            var certificate: SecCertificate?
            guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess,
                let certificate
            else {
                throw FileTLSError.invalidIdentity
            }
            var key: SecKey?
            guard SecIdentityCopyPrivateKey(identity, &key) == errSecSuccess, let key else {
                throw FileTLSError.invalidIdentity
            }
            try Self.validateKeyPair(certificate, privateKey: key)
            try Self.validateClientCertificate(certificate)
            let objects = entry[kSecImportItemCertChain as String] as? [Any] ?? []
            guard objects.count <= 16 else { throw FileTLSError.invalidIdentity }
            var chain: [SecCertificate] = []
            for object in objects {
                guard CFGetTypeID(object as CFTypeRef) == SecCertificateGetTypeID() else {
                    throw FileTLSError.invalidIdentity
                }
                let candidate = object as! SecCertificate
                if SecCertificateCopyData(candidate) as Data != SecCertificateCopyData(certificate)
                    as Data
                {
                    chain.append(candidate)
                }
            }
            credential = (identity, chain)
        } else if let clientCertificate, let clientKey {
            let certificates = try Self.certificates(clientCertificate)
            guard let certificate = certificates.first, clientKey.count <= 1024 * 1024,
                let text = String(data: clientKey, encoding: .utf8),
                !text.contains("Proc-Type:"),
                !text.contains("DEK-Info:")
            else { throw FileTLSError.invalidIdentity }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let labels = [
                "PRIVATE KEY", "RSA PRIVATE KEY", "EC PRIVATE KEY", EncryptedPKCS8.pemLabel,
            ]
            guard
                let label = labels.first(where: { trimmed.hasPrefix("-----BEGIN " + $0 + "-----") }
                ),
                trimmed.hasSuffix("-----END " + label + "-----"),
                trimmed.components(separatedBy: "-----BEGIN ").count == 2
            else { throw FileTLSError.invalidIdentity }
            let key: SecKey
            if label == EncryptedPKCS8.pemLabel {
                guard let passphrase else { throw FileTLSError.missingKeyPassphrase }
                let body = trimmed.dropFirst("-----BEGIN \(label)-----".count)
                    .dropLast("-----END \(label)-----".count)
                var decrypted = try EncryptedPKCS8.decrypt(body, passphrase: passphrase)
                defer { decrypted.resetBytes(in: 0..<decrypted.count) }
                key =
                    try EncryptedPKCS8.ecPrivateKey(from: decrypted)
                    ?? Self.importPrivateKey(decrypted, pem: false)
            } else {
                guard passphrase == nil else { throw FileTLSError.unexpectedKeyPassphrase }
                key = try Self.importPrivateKey(clientKey, pem: true)
            }
            try Self.validateKeyPair(certificate, privateKey: key)
            guard let identity = SecIdentityCreate(nil, certificate, key) else {
                throw FileTLSError.invalidIdentity
            }
            try Self.validateClientCertificate(certificate)
            credential = (identity, Array(certificates.dropFirst()))
        } else {
            credential = nil
        }
        if let origin, let credential {
            identities = [origin: credential]
        } else {
            identities = [:]
        }
    }

    private static func importPrivateKey(_ data: Data, pem: Bool) throws -> SecKey {
        var format = SecExternalFormat.formatUnknown
        var type = SecExternalItemType.itemTypePrivateKey
        var parameters = SecItemImportExportKeyParameters()
        let empty = "" as CFString
        parameters.passphrase = Unmanaged.passUnretained(empty)
        var items: CFArray?
        let status = withExtendedLifetime(empty) {
            SecItemImport(
                data as CFData, pem ? "pem" as CFString : nil, &format, &type, [],
                &parameters, nil, &items)
        }
        guard status == errSecSuccess, type == .itemTypePrivateKey,
            let objects = items as? [Any], objects.count == 1, let raw = objects.first,
            CFGetTypeID(raw as CFTypeRef) == SecKeyGetTypeID()
        else { throw FileTLSError.invalidIdentity }
        return raw as! SecKey
    }

    static func validateKeyPair(_ certificate: SecCertificate, privateKey: SecKey) throws {
        // Identity construction alone accepts mismatched keys on some supported macOS versions.
        // Compare only public material; never export the private key to check the pair.
        guard let certificateKey = SecCertificateCopyKey(certificate),
            let publicKey = SecKeyCopyPublicKey(privateKey),
            let certificateBytes = SecKeyCopyExternalRepresentation(certificateKey, nil),
            let publicBytes = SecKeyCopyExternalRepresentation(publicKey, nil),
            certificateBytes as Data == publicBytes as Data
        else { throw FileTLSError.invalidIdentity }
    }

    static func certificates(_ data: Data) throws -> [SecCertificate] {
        guard !data.isEmpty, data.count <= 1024 * 1024 else {
            throw FileTLSError.invalidCertificate
        }
        let begin = "-----BEGIN CERTIFICATE-----"
        let end = "-----END CERTIFICATE-----"
        if var text = String(data: data, encoding: .utf8), text.contains(begin) {
            var certificates: [SecCertificate] = []
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            while !text.isEmpty {
                try Task.checkCancellation()
                guard text.hasPrefix(begin), let boundary = text.range(of: end),
                    certificates.count < 16
                else {
                    throw FileTLSError.invalidCertificate
                }
                let base64 = text[
                    text.index(text.startIndex, offsetBy: begin.count)..<boundary.lowerBound
                ]
                .filter { !$0.isWhitespace }
                guard let der = Data(base64Encoded: String(base64)),
                    let certificate = SecCertificateCreateWithData(nil, der as CFData)
                else { throw FileTLSError.invalidCertificate }
                certificates.append(certificate)
                text = String(text[boundary.upperBound...]).trimmingCharacters(
                    in: .whitespacesAndNewlines)
            }
            return certificates
        }
        guard let certificate = SecCertificateCreateWithData(nil, data as CFData) else {
            throw FileTLSError.invalidCertificate
        }
        return [certificate]
    }

    static func validateClientCertificate(_ certificate: SecCertificate, now: Date = Date()) throws
    {
        guard let before = SecCertificateCopyNotValidBeforeDate(certificate),
            let after = SecCertificateCopyNotValidAfterDate(certificate),
            CFDateGetAbsoluteTime(before) <= now.timeIntervalSinceReferenceDate,
            CFDateGetAbsoluteTime(after) > now.timeIntervalSinceReferenceDate
        else { throw FileTLSError.invalidIdentity }
    }

    func credential(for url: URL?) -> (SecIdentity, [SecCertificate])? {
        guard let url, let origin = HTTPSOrigin(url: url) else { return nil }
        return identities[origin]
    }

    static func matches(_ space: URLProtectionSpace, url: URL?) -> Bool {
        guard !space.isProxy(), space.protocol?.lowercased() == "https", let url,
            let origin = HTTPSOrigin(url: url)
        else { return false }
        return origin.host == HTTPSOrigin.host(space.host) && origin.port == space.port
    }
}

struct HTTPSOrigin: Hashable, Sendable {
    let host: String
    let port: Int
    /// Never carry paths, queries, credentials or control characters into a trust prompt.
    var displayOrigin: String? {
        guard host.utf8.count <= 255,
            host.allSatisfy({
                $0.isASCII && ($0.isLetter || $0.isNumber || ".:-_".contains($0))
            })
        else { return nil }
        let name = host.contains(":") ? "[\(host)]" : host
        return "https://" + name + (port == 443 ? "" : ":\(port)")
    }
    static func host(_ name: String) -> String {
        name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    }
    init(_ text: String) throws {
        guard text.utf8.count <= 4096, let parts = URLComponents(string: text),
            parts.path.isEmpty || parts.path == "/", parts.query == nil, parts.fragment == nil,
            parts.user == nil, parts.password == nil, let url = parts.url,
            let origin = Self(url: url)
        else { throw FileTLSError.invalidOrigin }
        self = origin
    }
    init?(url: URL) {
        guard url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty,
            url.user == nil, url.password == nil, (1...65535).contains(url.port ?? 443)
        else { return nil }
        let normalized = Self.host(host)
        guard !normalized.isEmpty else { return nil }
        self.host = normalized
        port = url.port ?? 443
    }
}
