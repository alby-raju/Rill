import Foundation

package enum ReviewedSessionError: String, Error {
    case credentials, contract, session, unsupported, readTransport

    /// Fixed advice for a reviewed native selection. Only the caller knows
    /// whether the failure was observed before the first dispatch.
    package var guidance: String {
        switch self {
        case .credentials:
            "Check the selected local authentication profile or credential. Never put a secret in chat."
        case .contract:
            "Check the request against its linked API contract."
        case .session:
            "Use one origin, login first and stop on failure. A single login JSON field can supply a later Bearer header."
        case .readTransport:
            "Reviewed GET and HEAD require HTTP/1.1 with identity encoding, Connection close and matching Content-Length. Omit Transfer-Encoding and Proxy-Authorization."
        case .unsupported:
            "Review needs a static HTTPS or loopback target, no hooks, general captures, project-selected files or insecure TLS, and at most \(AgentCapabilityCatalog.reviewedCount.upperBound) requests and \(AgentCapabilityCatalog.reviewedConcurrency.upperBound) concurrent. Load tests require GET or HEAD."
        }
    }
}

package struct MissingReviewedInput: Error, Sendable {
    package static let guidance =
        "A required request input is missing. Check the path, query fields and selected environment."
    package let requestID: UUID
    package let location: String
    package let name: String

    package init(requestID: UUID, location: String, name: String) {
        self.requestID = requestID
        self.location = location
        self.name = name
    }

    /// An agent may offer to repair a literal field or a URL segment in one
    /// request. Missing credentials, masked values, server and header templates
    /// always require local configuration, even when the variable has a bland name.
    static func repairable(_ name: String, in request: RequestDraft, environment: Environment?)
        -> Bool
    {
        guard canRequest(name),
            !ReviewedInputDescriptor.originVariables(request.url).contains(name),
            environment?.variables.contains(where: {
                $0.name == name && $0.isMasked == true
            }) != true
        else { return false }
        if ReviewedInputDescriptor.pathSegments(request.url).contains(where: {
            ReviewedInputDescriptor.variableName(String($0)) == name
        }) {
            return true
        }
        return [request.parameters, request.pathParameters ?? [], request.formFields ?? []]
            .contains { fields in
                fields.contains {
                    $0.enabled && $0.isMasked != true
                        && ReviewedInputDescriptor.variableName($0.value) == name
                        && canRequest($0.name)
                }
            }
    }

    package static func allowsQuery(
        _ name: String, request: RequestDraft,
        definitions: [APIDefinitionSource]
    ) throws -> Bool {
        if request.parameters.contains(where: { $0.name == name }) { return true }
        return try APIContractContext.declaresQuery(
            name, request: request, definitions: definitions)
    }

    package static func canRequest(_ name: String) -> Bool {
        ResponseRules.validVariable(name) && !ReviewedInput.sensitive(name)
    }
}

/// An offline plan for one immutable selection. Approvals, credential hydration
/// and output formatting belong to the host. Every network operation still uses
/// the shared HTTP engine and the dispatch permit installed by the host.
package struct ReviewedSessionPlan: Sendable {
    package let preview: SavedRunPreview
    package let reviewRequests: [RequestDraft]
    package var usesBearerCapture: Bool { login?.usesBearerCapture == true }
    private let originals: [RequestDraft]
    private let login: ReviewedLogin?
    private let inputs: Inputs

    package init(
        requests: [RequestDraft], workspace: Workspace, environment: Environment?,
        cookies: Bool = false, cookieName: String? = nil
    ) throws {
        guard AgentCapabilityCatalog.reviewedCount.contains(requests.count),
            Set(requests.map(\.id)).count == requests.count
        else { throw ReviewedSessionError.unsupported }
        try WorkflowEngine.validateVariables(WorkflowEngine.variables(in: environment))
        originals = requests
        let inputs = Inputs(workspace: workspace, environment: environment)
        self.inputs = inputs
        let login: ReviewedLogin?
        do {
            login = try ReviewedLogin(
                requests: requests, environment: environment, profiles: inputs.profiles,
                cookies: cookies, cookieName: cookieName)
        } catch is AuthenticationError { throw ReviewedSessionError.credentials }
        self.login = login
        reviewRequests = try inputs.check(requests, login: login, offline: true, secrets: nil)
        var selection = try SavedRunPreview(
            requests: reviewRequests, workspace: workspace, environment: environment,
            showOrigins: true)
        if cookies { selection.markCookiePrerequisites() }
        preview = selection
        if login != nil {
            guard let origin = preview.steps.first?.origin, origin != "deferred",
                preview.steps.allSatisfy({ $0.origin == origin })
            else { throw ReviewedSessionError.session }
        }
    }

    /// Verify the complete hydrated collection before allowing an earlier write.
    /// WorkspaceSession can populate the direct credential, and nothing else.
    package func validateInputs(
        requests: [RequestDraft], secrets: NamedSecretResolver?
    ) throws {
        guard requests.count == originals.count else { throw ReviewedSessionError.unsupported }
        for (original, hydrated) in zip(originals, requests) {
            var copy = hydrated
            if Self.direct(original) { copy.credential = original.credential }
            guard original == copy else { throw ReviewedSessionError.unsupported }
        }
        _ = try inputs.check(requests, login: login, offline: false, secrets: secrets)
    }

    private static func direct(_ request: RequestDraft) -> Bool {
        request.authProfileID == nil && request.inheritsCollectionAuth != true
            && request.auth != .none
    }

    package func run(
        requests: [RequestDraft], configuration: RunConfiguration,
        secrets: NamedSecretResolver?, identities: any TLSIdentityProvider = SystemTLSIdentities()
    ) async throws -> RunReport {
        guard ReviewedTraffic.current != nil, configuration.iterations == 1,
            configuration.retries == 0, login == nil || configuration.stopOnFailure,
            configuration.cookieSession != true || login?.cookies == true
        else { throw ReviewedSessionError.session }
        try validateInputs(requests: requests, secrets: secrets)
        var config = configuration
        config.requireSuccessWhenUnchecked = true
        config.retentionBytes = 0
        config.retainComparisonHeaders = false
        // Only the authenticated executor owns a jar. Never create a second one.
        config.cookieSession = false
        let executor: CollectionRunner.Executor?
        if let login {
            let session = ReviewedLoginRun(login, environmentID: inputs.environment?.id)
            executor = { draft, values in
                try await session.execute(
                    draft, variables: values, profiles: inputs.profiles, secrets: secrets,
                    tlsProfiles: inputs.tlsProfiles, identities: identities,
                    definitions: inputs.definitions)
            }
        } else {
            executor = nil
        }
        return try await CollectionRunner.run(
            requests: requests, environment: inputs.environment, configuration: config,
            profiles: inputs.profiles, secrets: secrets, tlsProfiles: inputs.tlsProfiles,
            identities: identities,
            definitions: inputs.definitions, executor: executor)
    }
}

extension ReviewedSessionPlan {
    private struct Inputs: Sendable {
        let profiles: [AuthenticationProfile]
        let tlsProfiles: [TLSProfile]
        let definitions: [APIDefinitionSource]
        let environment: Environment?

        init(workspace: Workspace, environment: Environment?) {
            profiles = workspace.authProfiles ?? []
            tlsProfiles = workspace.tlsProfiles ?? []
            definitions = workspace.apiDefinitions ?? []
            self.environment = environment
        }

        func check(
            _ requests: [RequestDraft], login: ReviewedLogin?, offline: Bool,
            secrets: NamedSecretResolver?
        ) throws -> [RequestDraft] {
            var roots: [UUID: JSONValue] = [:]
            return try requests.map { input in
                try Task.checkCancellation()
                let marker = "rill-redacted.invalid"
                var draft = try login?.applying(to: input, token: marker) ?? input
                guard AgentCapabilityCatalog.supportsReview(draft) else {
                    throw ReviewedSessionError.unsupported
                }
                if offline && direct(input) { draft.credential = marker }
                let prepared: URLRequest
                do {
                    var envelope = draft
                    if draft.bodyMode == .multipart {
                        guard draft.method != .GET && draft.method != .HEAD else {
                            throw ReviewedSessionError.unsupported
                        }
                        try UploadBody.validate(draft, environment: environment, secrets: nil)
                        envelope.bodyMode = RequestBodyMode.none
                    }
                    prepared = try ReviewedInput.prepare(
                        envelope, environment: environment, profiles: profiles, policy: .headless
                    ) { name in
                        if offline {
                            try NamedSecretResolver.validateName(name)
                            return marker
                        }
                        guard let secrets else { throw AuthenticationError.missingSecret }
                        return try secrets.resolve(name)
                    }
                } catch is AuthenticationError {
                    throw ReviewedSessionError.credentials
                } catch RillError.missingVariable(let name) {
                    guard offline,
                        MissingReviewedInput.repairable(name, in: draft, environment: environment)
                    else {
                        throw ReviewedSessionError.credentials
                    }
                    throw MissingReviewedInput(
                        requestID: input.id, location: "variable", name: name)
                }
                if login?.cookies == true, prepared.value(forHTTPHeaderField: "Cookie") != nil {
                    throw ReviewedSessionError.session
                }
                if let link = draft.apiLink, link.checkContract {
                    do {
                        if roots[link.sourceID] == nil {
                            guard let source = definitions.first(where: { $0.id == link.sourceID })
                            else { throw ContractError.missingSource }
                            roots[link.sourceID] = try JSONValueParser(source.snapshot).parse()
                        }
                        guard let root = roots[link.sourceID] else {
                            throw ContractError.missingSource
                        }
                        let context = try APIContractContext(
                            root: root, operationKey: link.operationKey)
                        let review = APIContractContext.Review(
                            requestID: input.id,
                            deferredCookies: login?.cookies == true
                                && login?.isLogin(input.id) == false,
                            deferredAuthorization: login?.requiresToken(input.id) == true
                                || (offline && draft.auth != .none))
                        guard
                            try context.requestChecks(prepared, review: review).allSatisfy(\.passed)
                        else { throw ReviewedSessionError.contract }
                    } catch is CancellationError { throw CancellationError() } catch let missing
                        as MissingReviewedInput
                    {
                        let fields =
                            missing.location == "path"
                            ? (draft.pathParameters ?? []) : draft.parameters
                        guard
                            !fields.contains(where: {
                                $0.name == missing.name && $0.isMasked == true
                            })
                        else { throw ReviewedSessionError.credentials }
                        throw missing
                    } catch { throw ReviewedSessionError.contract }
                }
                return draft
            }
        }
    }
}
