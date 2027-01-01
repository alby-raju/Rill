import Foundation
import Security

/// This error originates only in the pre-dispatch identity lookup. A later
/// handshake or provider failure cannot establish zero traffic for a collection.
package struct ReviewedIdentityUnavailable: Error {
    package let requestID: UUID
    package let step: Int

    package var message: String {
        "TLS [identityUnavailable] Step \(step) needs a Keychain client identity that could not be loaded before the run. No requests sent, including earlier steps. Check the saved TLS profile and local Keychain access. The server did not evaluate this certificate."
    }
}

private struct IdentityRequirement: Sendable {
    let reference: Data
    let requestID: UUID
    let step: Int
}

/// Offline selection shared by the reviewed terminal and local tool adapters.
/// The source is an immutable workspace revision. An override never changes its file.
package struct ReviewedNativeRun: Sendable {
    package static let specGroupSize = 2...10
    package let requests: [RequestDraft]
    package let environment: Environment?
    package let collection: RequestCollection?
    package let configuration: RunConfiguration
    package let load: LoadConfiguration?
    package let session: ReviewedSessionPlan
    package let trust: [String]
    private let workspace: Workspace
    private let temporary: Bool
    private let identityRequirements: [IdentityRequirement]

    package init(
        workspace: Workspace, requests: [RequestDraft], environment: Environment?,
        collection: RequestCollection?, configuration: RunConfiguration,
        load: LoadConfiguration? = nil, temporary: Bool = false, cookieName: String? = nil
    ) throws {
        try configuration.validate()
        try load?.validate()
        let cookies = configuration.cookieSession == true
        guard AgentCapabilityCatalog.reviewedCount.contains(requests.count),
            configuration.iterations == 1, configuration.retries == 0,
            load == nil || (requests.count == 1 && collection == nil),
            !cookies || collection != nil,
            cookieName == nil || cookies,
            !temporary || (collection == nil && load == nil)
        else { throw ReviewedSessionError.unsupported }
        if temporary, requests.count > 1 {
            guard Self.specGroupSize.contains(requests.count),
                configuration.executionLimit == requests.count,
                let source = requests.first?.apiLink?.sourceID,
                requests.allSatisfy({
                    $0.apiLink?.sourceID == source && $0.apiLink?.checkContract == true
                        && ($0.method == .GET || $0.method == .HEAD)
                })
            else { throw ReviewedSessionError.unsupported }
        }
        if let collection {
            guard requests.allSatisfy({ $0.collectionID == collection.id }) else {
                throw ReviewedSessionError.unsupported
            }
        }
        session = try ReviewedSessionPlan(
            requests: requests, workspace: workspace, environment: environment,
            cookies: cookies, cookieName: cookieName)
        if temporary, requests.count > 1 {
            guard let origin = session.preview.steps.first?.origin,
                session.preview.steps.allSatisfy({ $0.origin == origin })
            else {
                throw ReviewedSessionError.unsupported
            }
        }
        guard
            !(cookies || session.usesBearerCapture)
                || (collection != nil && configuration.stopOnFailure && load == nil)
        else { throw ReviewedSessionError.unsupported }
        var modes = Set<String>()
        var identityOrigins: [Data: String] = [:]
        var requirements: [IdentityRequirement] = []
        for (index, pair) in zip(requests, session.preview.steps).enumerated() {
            let (draft, step) = pair
            let tls = try TLSProfiles.selected(
                draft.tlsProfileID, from: workspace.tlsProfiles ?? [])
            guard !step.insecureTLS, !AgentCapabilityCatalog.requiresFile(draft) else {
                throw ReviewedSessionError.unsupported
            }
            if let tls {
                guard let origin = step.origin, origin.hasPrefix("https://")
                else { throw ReviewedSessionError.unsupported }
                let anchor = tls.mode == .custom ? "private CA" : "system trust"
                if let ref = tls.identityReference {
                    guard !ref.isEmpty, !temporary, RunServer.current == nil,
                        identityOrigins[ref].map({ $0 == origin }) ?? true
                    else { throw ReviewedSessionError.unsupported }
                    if identityOrigins[ref] == nil {
                        identityOrigins[ref] = origin
                        requirements.append(
                            .init(reference: ref, requestID: draft.id, step: index + 1))
                    }
                    modes.insert(
                        "\(origin) · \(anchor) · Rill TLS profile \(tls.id.uuidString) · client identity from Keychain"
                    )
                } else {
                    modes.insert("\(origin) · \(anchor)")
                }
            }
        }
        trust = modes.sorted()
        identityRequirements = requirements
        self.workspace = workspace
        self.requests = requests
        self.environment = environment
        self.collection = collection
        self.configuration = configuration
        self.load = load
        self.temporary = temporary
    }

    package enum Result: Sendable {
        case run(RunReport)
        case load(LoadReport)
    }

    /// The caller has consumed consent and checked the bound revision. Resolve local
    /// credentials and client identities only now, before the first collection step.
    package func run(
        file: URL?, snapshot: Data, temporarySecrets: NamedSecretResolver? = nil,
        identities: any TLSIdentityProvider = SystemTLSIdentities()
    ) async throws -> Result {
        guard ReviewedTraffic.current != nil else { throw ReviewedSessionError.unsupported }
        let selected: [RequestDraft]
        if temporary {
            selected = requests
        } else {
            guard let file, temporarySecrets == nil else { throw ReviewedSessionError.unsupported }
            do {
                selected = try await WorkspaceSession(url: file).credentialsForRun(
                    requests, matching: snapshot)
            } catch WorkspaceError.conflict {
                throw WorkspaceError.conflict
            } catch is CancellationError { throw CancellationError() } catch {
                throw ReviewedSessionError.credentials
            }
        }
        let secrets = temporarySecrets ?? NamedSecretResolver(catalog: workspace.namedSecrets ?? [])
        let frozen = try ReviewedIdentities(
            requirements: identityRequirements, provider: identities)
        if let load {
            try session.validateInputs(requests: selected, secrets: secrets)
            return .load(
                try await LoadRunner.run(
                    request: selected[0], environment: environment, configuration: load,
                    profiles: workspace.authProfiles ?? [], secrets: secrets,
                    tlsProfiles: workspace.tlsProfiles ?? [], identities: frozen,
                    definitions: workspace.apiDefinitions ?? []))
        }
        return .run(
            try await session.run(
                requests: selected, configuration: configuration, secrets: secrets,
                identities: frozen))
    }
}

/// Security.framework identities are immutable, reference-counted objects. Keep
/// them alive only for this run and never look up a replacement between steps.
private struct ReviewedIdentities: TLSIdentityProvider, @unchecked Sendable {
    private let entries: [Data: SecIdentity]

    init(requirements: [IdentityRequirement], provider: any TLSIdentityProvider) throws {
        var resolved: [Data: SecIdentity] = [:]
        for requirement in requirements {
            try Task.checkCancellation()
            do {
                resolved[requirement.reference] = try provider.identity(for: requirement.reference)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                throw ReviewedIdentityUnavailable(
                    requestID: requirement.requestID, step: requirement.step)
            }
        }
        entries = resolved
    }

    func identity(for reference: Data) throws -> SecIdentity {
        guard let identity = entries[reference] else { throw TLSError.unavailableIdentity }
        return identity
    }
}
