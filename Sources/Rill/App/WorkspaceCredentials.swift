import AppKit
import RillCore

/// Windows on the same document share a credential writer. Each operation gets a
/// fresh resolver, so its per-request cache cannot outlive a credential change.
struct WorkspaceCredentials {
    let vault: NamedSecretVault
    private let storage: any CredentialStore
    private let useProcessEnvironment: Bool

    init(storage: (any CredentialStore)?) {
        let provider = storage ?? KeychainCredentialStore(service: "app.rill.namedsecrets")
        self.storage = provider
        useProcessEnvironment = storage == nil
        vault = NamedSecretVault(credentials: provider)
    }

    func session(at url: URL, requests: any CredentialStore) -> WorkspaceSession {
        WorkspaceSession(url: url, credentials: requests, namedCredentials: storage)
    }

    func resolver(for workspace: Workspace) -> NamedSecretResolver {
        NamedSecretResolver(
            catalog: workspace.namedSecrets ?? [], credentials: storage,
            processEnvironment: useProcessEnvironment ? ProcessInfo.processInfo.environment : [:])
    }
}

/// Bind both stages of authorization to the original named secrets and profile.
/// Other windows can edit or reorder profiles while the browser is open.
struct OAuthProfileGrant: Sendable {
    private let profile: AuthenticationProfile
    private let configuration: OAuthConfiguration
    private let catalog: [NamedSecret]
    let secret: NamedSecret

    init(profile: AuthenticationProfile, catalog: [NamedSecret]) throws {
        guard let configuration = profile.oauth else { throw OAuthError.invalidConfiguration }
        let key = try NamedSecretResolver.environmentKey(for: profile.secretName)
        guard
            !catalog.contains(where: {
                $0.name != profile.secretName
                    && (try? NamedSecretResolver.environmentKey(for: $0.name)) == key
            })
        else { throw OAuthError.invalidConfiguration }
        if configuration.clientAuthentication != .none,
            try NamedSecretResolver.environmentKey(for: configuration.clientSecretName) == key
        {
            throw OAuthError.invalidConfiguration
        }
        self.profile = profile
        self.configuration = configuration
        self.catalog = catalog
        secret =
            catalog.first { $0.name == profile.secretName } ?? NamedSecret(name: profile.secretName)
    }

    func validate(_ workspace: Workspace) throws {
        guard (workspace.namedSecrets ?? []) == catalog,
            workspace.authProfiles?.first(where: { $0.id == profile.id }) == profile
        else { throw OAuthError.invalidConfiguration }
    }

    func applying(_ token: OAuthToken, to workspace: Workspace) throws -> Workspace {
        try validate(workspace)
        guard let index = workspace.authProfiles?.firstIndex(where: { $0.id == profile.id })
        else { throw OAuthError.invalidConfiguration }
        var document = workspace
        if !catalog.contains(secret) { document.namedSecrets = catalog + [secret] }
        document.authProfiles?[index].kind = .bearer
        document.authProfiles?[index].tokenExpiresAt = token.expiresAt
        return document
    }

    // Resolve only the selected client credential off the UI actor. The transport
    // receives an already-built request and cannot pick up a later replacement.
    @concurrent private func prepare(
        secrets: NamedSecretResolver, code: String?, redirect: URL?, verifier: String?
    ) async throws -> URLRequest {
        try Task.checkCancellation()
        let secret =
            configuration.clientAuthentication == .none
            ? nil : try secrets.resolve(configuration.clientSecretName)
        return try OAuthClient.tokenRequest(
            configuration: configuration, secret: secret, code: code,
            redirect: redirect, verifier: verifier)
    }

    @MainActor func exchange(
        secrets: NamedSecretResolver, code: String? = nil, redirect: URL? = nil,
        verifier: String? = nil,
        validate: @MainActor () throws -> Void
    ) async throws -> OAuthToken {
        try validate()
        let request = try await prepare(
            secrets: secrets, code: code, redirect: redirect, verifier: verifier)
        try validate()
        return try await OAuthClient.acquire(request)
    }

    @MainActor func token(
        browser: Bool, secrets: NamedSecretResolver, validate: @MainActor () throws -> Void
    ) async throws -> OAuthToken {
        if !browser {
            return try await exchange(secrets: secrets, validate: validate)
        }
        let pkce = try PKCEChallenge()
        let callback = OAuthCallbackReceiver(expectedState: pkce.state)
        do {
            let redirect = try await callback.start()
            let address = try OAuthClient.authorizationURL(
                configuration: configuration, redirect: redirect, pkce: pkce)
            try validate()
            guard NSWorkspace.shared.open(address) else { throw OAuthError.invalidConfiguration }
            let code = try await callback.waitForCode()
            let token = try await exchange(
                secrets: secrets, code: code,
                redirect: redirect, verifier: pkce.verifier, validate: validate)
            await callback.stop()
            return token
        } catch {
            await callback.stop()
            throw error
        }
    }
}
