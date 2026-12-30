import Foundation

/// Read-only projection of a saved selection. The caller supplies the same ordered drafts
/// and transport overrides as the runner, before opening any credentials or upload files.
public struct SavedRunPreview: Encodable, Sendable {
    public struct Step: Encodable, Sendable {
        public let requestID: UUID
        public let method: String
        public fileprivate(set) var origin: String?
        public fileprivate(set) var runtimeValidationDeferred: Bool
        public fileprivate(set) var authenticationConfigured: Bool
        public let clientIdentityConfigured: Bool
        public let insecureTLS: Bool
        public let contractChecks: Bool
        public let upload: Bool
    }

    public let environmentID: UUID?
    public let dynamicWorkflow: Bool
    public private(set) var steps: [Step]

    mutating func markCookiePrerequisites() {
        for index in steps.indices.dropFirst() {
            steps[index].runtimeValidationDeferred = true
            steps[index].authenticationConfigured = true
        }
    }

    package mutating func hideOrigins() {
        for index in steps.indices { steps[index].origin = nil }
    }

    public init(
        requests: [RequestDraft], workspace: Workspace, environment: Environment?,
        showOrigins: Bool
    ) throws {
        guard (1...10_000).contains(requests.count) else {
            throw WorkflowError.invalidConfiguration
        }
        environmentID = environment?.id
        try WorkflowEngine.validateVariables(WorkflowEngine.variables(in: environment))
        let profiles = workspace.authProfiles ?? []
        let dynamic = requests.contains {
            $0.preHook?.enabled == true || $0.postHook?.enabled == true
                || !($0.extractions ?? []).isEmpty
        }
        dynamicWorkflow = dynamic
        var definitions: [UUID: JSONValue] = [:]
        steps = try requests.map { request in
            try Task.checkCancellation()
            try ResponseRules.validate(request.assertions ?? [], request.extractions ?? [])
            for hook in [request.preHook, request.postHook].compactMap({ $0 }) {
                try HookRuntime.validate(hook)
            }
            if let link = request.apiLink, link.checkContract {
                if definitions[link.sourceID] == nil {
                    guard
                        let source = workspace.apiDefinitions?.first(where: {
                            $0.id == link.sourceID
                        })
                    else { throw ContractError.missingSource }
                    definitions[link.sourceID] = try JSONValueParser(source.snapshot).parse()
                }
                guard let root = definitions[link.sourceID] else {
                    throw ContractError.missingSource
                }
                _ = try APIContractContext(root: root, operationKey: link.operationKey)
            }
            let tls = try TLSProfiles.selected(
                request.tlsProfileID, from: workspace.tlsProfiles ?? [])
            let identity = tls?.requiresClientIdentity == true || tls?.identityReference != nil
            let draft = try AuthenticationProfiles.applying(to: request, profiles: profiles)
            let upload = request.bodyMode == .multipart || request.bodyMode == .binary
            // Hooks and captures can change later steps, including on the next iteration.
            // Never execute them or interpret an empty saved credential as the live value.
            var deferred = dynamic || upload || identity || draft.auth != .none
            if !dynamic && !upload {
                let secrets = try RequestEngine.prepareForPlanning(draft, environment: environment)
                deferred = deferred || secrets
            }
            let origin =
                showOrigins
                ? RunServer.preview(
                    request, environment: environment ?? Environment(name: ""),
                    dynamic: dynamic) : nil
            return Step(
                requestID: request.id, method: request.method.rawValue, origin: origin,
                runtimeValidationDeferred: deferred, authenticationConfigured: draft.auth != .none,
                clientIdentityConfigured: identity, insecureTLS: tls?.mode == .insecure,
                contractChecks: request.apiLink?.checkContract == true, upload: upload)
        }
    }
}
