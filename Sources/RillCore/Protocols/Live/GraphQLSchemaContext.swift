import CryptoKit
import Foundation

/// Only the inputs that affect introspection. Never persist an expanded URL,
/// credential, auth header or secret in the schema's provenance.
public struct GraphQLSchemaContext: Equatable, Sendable {
    private struct Input: Encodable, Equatable, Sendable {
        var address: String
        var headers: [Field]
        var parameters: [Field]
        var paths: [Field]?
        var environment: Environment?
        var auth: AuthKind
        var username: String
        var credential: String
        var key: String?
        var location: APIKeyLocation?
        var inherited: Bool?
        var profile: AuthenticationProfile?
        var tls: TLSProfile?
        var secretRevision: UUID?
    }
    private let input: Input
    private let privateInputs: Bool
    private static let processKey = SymmetricKey(size: .bits256)

    public init(
        _ draft: RequestDraft, environment: Environment?, profiles: [AuthenticationProfile] = [],
        tls: [TLSProfile] = [], secretRevision: UUID? = nil
    ) {
        let profile = profiles.first { $0.id == draft.authProfileID }
        let usesSecrets =
            profile != nil || draft.auth != .none || !draft.credential.isEmpty
            || draft.url.contains("secret:")
            || [
                draft.headers, draft.parameters, draft.pathParameters ?? [],
                environment?.variables ?? [],
            ]
            .contains(where: { rows in
                rows.contains {
                    $0.isMasked == true || $0.value.contains("secret:")
                        || HTTPEncoding.isSensitiveField($0.name)
                }
            })
        privateInputs = usesSecrets
        input = Input(
            address: draft.url, headers: draft.headers, parameters: draft.parameters,
            paths: draft.pathParameters, environment: environment, auth: draft.auth,
            username: draft.username, credential: draft.credential, key: draft.apiKeyName,
            location: draft.apiKeyLocation, inherited: draft.inheritsCollectionAuth,
            profile: profile,
            tls: tls.first { $0.id == draft.tlsProfileID },
            secretRevision: usesSecrets ? secretRevision : nil)
    }

    /// Secret-bearing snapshots can be explicitly rebound after a relaunch.
    /// A persisted tag cannot be used to test a guess about a password.
    public func tag() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(input)
        if privateInputs {
            let value = HMAC<SHA256>.authenticationCode(for: data, using: Self.processKey)
            return "private-v1-" + Data(value).base64EncodedString()
        }
        return "context-v1-" + Data(SHA256.hash(data: data)).base64EncodedString()
    }
}
