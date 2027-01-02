import Foundation
import Synchronization

public enum AuthenticationError: LocalizedError {
    case missingProfile, invalidName, missingSecret, expiredToken, readOnlyProvider
    public var errorDescription: String? {
        switch self {
        case .missingProfile:
            "The selected authentication profile is missing. Select another profile or choose request-specific auth."
        case .invalidName:
            "Secret names must be 1–128 ASCII letters, digits, dots, hyphens or underscores."
        case .missingSecret:
            "The referenced secret is missing or empty. Update the native secret or the RILL_SECRET_ process provider."
        case .expiredToken: "The OAuth access token expired. Acquire a new token before sending."
        case .readOnlyProvider:
            "Process-environment secrets are read-only. Change them before starting Rill."
        }
    }
}
public struct NamedSecret: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name: String
    public init(name: String) { self.name = name }
}
public struct AuthenticationProfile: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var name = "New profile"
    public var kind: AuthKind = .bearer
    public var oauth: OAuthConfiguration?
    public var tokenExpiresAt: Date?
    public var username = ""
    public var secretName = ""
    public var credentialVariable: String?
    public var apiKeyName = ""
    public var apiKeyLocation: APIKeyLocation = .header
    public init() {}
}
public enum AuthenticationProfiles {
    public static func applying(to draft: RequestDraft, profiles: [AuthenticationProfile]) throws
        -> RequestDraft
    {
        guard let id = draft.authProfileID else {
            guard draft.inheritsCollectionAuth == true else { return draft }
            var result = draft
            result.auth = .none
            result.credential = ""
            return result
        }
        guard let profile = profiles.first(where: { $0.id == id }) else {
            throw AuthenticationError.missingProfile
        }
        if profile.kind == .bearer, profile.oauth != nil, let expiration = profile.tokenExpiresAt,
            expiration <= Date()
        {
            throw AuthenticationError.expiredToken
        }
        var result = draft
        result.authProfileID = nil
        if result.inheritsCollectionAuth == true { result.inheritsCollectionAuth = false }
        result.auth = profile.kind
        result.username = profile.username
        result.apiKeyName = profile.apiKeyName
        result.apiKeyLocation = profile.apiKeyLocation
        if profile.kind == .none {
            result.credential = ""
        } else if profile.oauth == nil, let variable = profile.credentialVariable {
            guard ResponseRules.validVariable(variable) else {
                throw AuthenticationError.invalidName
            }
            result.credential = "{{" + variable + "}}"
        } else {
            try NamedSecretResolver.validateName(profile.secretName)
            result.credential = "{{secret:" + profile.secretName + "}}"
        }
        return result
    }
}

private final class SecretValueCache: Sendable {
    private let values = Mutex<[String: String]>([:])
    func value(_ name: String, load: () throws -> String) throws -> String {
        try values.withLock { values in
            if let value = values[name] { return value }
            let value = try load()
            values[name] = value
            return value
        }
    }
}
public struct NamedSecretResolver: Sendable {
    public let catalog: [NamedSecret]
    private let credentials: any CredentialStore
    private let processEnvironment: [String: String]
    private let cache = SecretValueCache()
    public init(
        catalog: [NamedSecret],
        credentials: any CredentialStore = KeychainCredentialStore(
            service: "app.rill.namedsecrets"),
        processEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.catalog = catalog
        self.credentials = credentials
        self.processEnvironment = processEnvironment
    }
    public static func validateName(_ name: String) throws {
        let allowed = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-")
        guard (1...128).contains(name.utf8.count),
            name.unicodeScalars.allSatisfy({ allowed.contains($0) })
        else { throw AuthenticationError.invalidName }
    }
    public static func environmentKey(for name: String) throws -> String {
        try validateName(name)
        return "RILL_SECRET_"
            + name.uppercased().replacingOccurrences(of: ".", with: "_").replacingOccurrences(
                of: "-", with: "_")
    }
    public func resolve(_ name: String) throws -> String {
        try Self.validateName(name)
        return try cache.value(name) {
            let value: String
            if let native = catalog.first(where: { $0.name == name }) {
                // Present native metadata owns this name. Denied/deleted keys never fall back.
                value = try credentials.read(native.id)
            } else {
                value = processEnvironment[try Self.environmentKey(for: name)] ?? ""
            }
            guard !value.isEmpty else { throw AuthenticationError.missingSecret }
            guard value.utf8.count <= 1024 * 1024 else { throw EditingError.expansionLimit }
            return value
        }
    }
}

public actor NamedSecretVault {
    private let credentials: any CredentialStore
    private var pending = Set<UUID>()
    public init(
        credentials: any CredentialStore = KeychainCredentialStore(service: "app.rill.namedsecrets")
    ) { self.credentials = credentials }
    public func set(_ value: String, for secret: NamedSecret) throws {
        guard !pending.contains(secret.id) else { throw WorkspaceError.conflict }
        try NamedSecretResolver.validateName(secret.name)
        guard !value.isEmpty else { throw AuthenticationError.missingSecret }
        guard value.utf8.count <= 1024 * 1024 else { throw EditingError.expansionLimit }
        try credentials.write(value, id: secret.id)
    }
    /// The owner must revalidate the metadata on its own actor before publishing it.
    /// Keep the previous value inside the vault, including during cancellation.
    package func set(
        _ value: String, for secret: NamedSecret,
        committing publish: @Sendable () async throws -> Void
    ) async throws {
        try Task.checkCancellation()
        guard !pending.contains(secret.id) else { throw WorkspaceError.conflict }
        let original = try credentials.read(secret.id)
        try Task.checkCancellation()
        try set(value, for: secret)
        pending.insert(secret.id)
        defer { pending.remove(secret.id) }
        do {
            try Task.checkCancellation()
            try await publish()
        } catch {
            // An absent Keychain entry reads as empty. Writing it back deletes a new item.
            do { try credentials.write(original, id: secret.id) } catch {
                throw WorkspaceError.companionRollback
            }
            throw error
        }
    }

    public func delete(_ secret: NamedSecret) throws {
        guard !pending.contains(secret.id) else { throw WorkspaceError.conflict }
        try credentials.write("", id: secret.id)
    }
}
