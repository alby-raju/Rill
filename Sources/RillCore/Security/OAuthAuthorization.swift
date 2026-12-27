import Foundation

/// The client secret and issued tokens never enter request templates or exported variables.
/// Scope this value to a single command. The sequential file runner shares its cache across visits.
public struct OAuthAuthorization: Sendable {
    @TaskLocal public static var current: OAuthAuthorization?

    public enum Failure: Error {
        case wrongOrigin, competingCredentials, unverifiedTransport
    }

    private let origin: HTTPSOrigin
    private let cache: OAuthGrantCache

    public init(
        configuration: OAuthConfiguration, origin: String, secret: String?,
        tokenTrust: FileTLSConfiguration? = nil
    ) throws {
        self.origin = try HTTPSOrigin(origin)
        let endpoint = try OAuthClient.endpoint(configuration.tokenEndpoint)
        guard HTTPSOrigin(url: endpoint) != nil,
            configuration.clientAuthentication != .none,
            configuration.clientID.utf8.count <= 4096,
            configuration.scope.utf8.count <= 4096,
            configuration.tokenEndpoint.utf8.count <= 8192,
            !configuration.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            secret.map({ !$0.isEmpty && $0.utf8.count <= 64 * 1024 }) ?? true
        else { throw OAuthError.invalidConfiguration }
        // A plan has no secret. Its cache cannot acquire a token even if used accidentally.
        let request = try secret.map {
            try OAuthClient.tokenRequest(configuration: configuration, secret: $0)
        }
        cache = OAuthGrantCache {
            guard let request else { throw AuthenticationError.missingSecret }
            return try await OAuthClient.acquire(request, tokenTrust: tokenTrust)
        }
    }

    func validate(_ request: URLRequest, auth: AuthKind) throws {
        guard let url = request.url, HTTPSOrigin(url: url) == origin,
            request.value(forHTTPHeaderField: "Host") == nil
        else { throw Failure.wrongOrigin }
        guard auth == .none, request.value(forHTTPHeaderField: "Authorization") == nil
        else { throw Failure.competingCredentials }
    }

    func bearer(insecure: Bool, persistentSession: Bool) async throws -> String {
        guard !insecure else { throw Failure.unverifiedTransport }
        guard !persistentSession else { throw Failure.competingCredentials }
        return "Bearer " + (try await cache.token())
    }
}

/// Client credentials are renewable through another grant. A refresh token is never retained.
actor OAuthGrantCache {
    private let acquire: @Sendable () async throws -> OAuthToken
    private var cached: (value: String, renewAt: Date)?

    init(acquire: @escaping @Sendable () async throws -> OAuthToken) {
        self.acquire = acquire
    }

    func token(now: @Sendable () -> Date = { Date() }) async throws -> String {
        try Task.checkCancellation()
        if let cached, cached.renewAt > now() { return cached.value }
        cached = nil
        let received = try await acquire()
        try Task.checkCancellation()
        // RFC 6750 section 2.1. Never forward arbitrary provider content as a header.
        let value = received.accessToken
        let bytes = value.utf8
        let base = bytes.prefix(while: { $0 != 61 })
        guard !base.isEmpty,
            base.allSatisfy({
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                    || "-._~+/".utf8.contains($0)
            }), bytes.dropFirst(base.count).allSatisfy({ $0 == 61 })
        else { throw OAuthError.invalidResponse }
        if let expiry = received.expiresAt {
            let remaining = expiry.timeIntervalSince(now())
            guard remaining > 0 else { throw OAuthError.invalidResponse }
            let margin = min(30, remaining / 10)
            cached = (value, expiry.addingTimeInterval(-margin))
        }
        return value
    }
}
