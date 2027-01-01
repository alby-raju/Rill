import Foundation

public enum NativeFileRunError: Error {
    case invalidSelection
    case emptySelection
    case unsupportedScripts
    case unsupportedUpload
    case unsupportedIdentity
    case insecureNotAllowed
}

/// Read-only native file execution. No WorkspaceSession, personal credentials or TLS identities.
public struct NativeFileRun: Sendable {
    public let requests: [RequestDraft]
    public let selectedCollectionID: UUID?
    public let selectedEnvironmentID: UUID?
    public var hasSelectedEnvironment: Bool { selectedEnvironmentID != nil }
    public let deferredRequestPositions: Set<Int>
    public let plannedOrigins: [Int: Set<String>]
    private let planningOnly: Bool
    public let sourceLocations: [String: String]
    public let environment: Environment
    public let secrets: NamedSecretResolver
    private let profiles: [AuthenticationProfile]
    private let tlsProfiles: [TLSProfile]
    private let definitions: [APIDefinitionSource]
    private let iterationData: IterationData?
    private let iterationOverrides: [String: String]
    private let overrideNames: Set<String>
    private let fileTLS: FileTLSConfiguration?

    public static func prepare(
        workspace data: Data, collection: String? = nil, environment selection: String? = nil,
        overrides: [String: String] = [:], processEnvironment: [String: String] = [:],
        allowInsecure: Bool = false, iterationData: IterationData? = nil,
        fileTLS: FileTLSConfiguration? = nil,
        planningTLS: (identityDeclared: Bool, overridesTrust: Bool)? = nil,
        showOrigins: Bool = false
    ) throws -> Self {
        try Task.checkCancellation()
        let workspace = try WorkspaceFile.decode(data)
        func selectedID<T: Identifiable>(
            _ selection: String, in values: [T], name: (T) -> String
        ) throws -> UUID where T.ID == UUID {
            let matches = values.filter {
                $0.id == UUID(uuidString: selection) || name($0) == selection
            }
            guard matches.count == 1, let match = matches.first else {
                throw NativeFileRunError.invalidSelection
            }
            return match.id
        }
        let collectionID = try collection.map {
            try selectedID($0, in: workspace.collections, name: { $0.name })
        }
        let requests = workspace.requests.filter {
            collectionID == nil || $0.collectionID == collectionID
        }
        guard !requests.isEmpty, requests.count <= 10_000 else {
            throw NativeFileRunError.emptySelection
        }
        guard requests.count * (iterationData?.rows.count ?? 1) <= 10_000 else {
            throw WorkflowError.invalidConfiguration
        }
        let environmentID =
            try selection.map {
                try selectedID($0, in: workspace.environments, name: { $0.name })
            } ?? workspace.selectedEnvironmentID
        let inherited = try environmentID.map {
            try EnvironmentResolver.resolve($0, in: workspace.environments)
        }
        var variables = WorkflowEngine.variables(in: inherited)
        for (name, value) in overrides {
            guard !name.isEmpty else { throw WorkflowError.invalidConfiguration }
            variables[name] = value
        }
        try WorkflowEngine.validateVariables(variables)
        if let iterationData {
            for index in iterationData.rows.indices {
                try Task.checkCancellation()
                _ = try iterationData.variables(at: index, base: variables, overrides: overrides)
            }
        }
        let identityAvailable =
            planningTLS?.identityDeclared ?? (fileTLS?.hasClientIdentity == true)
        let overridesTrust = planningTLS?.overridesTrust ?? (fileTLS?.overridesTrust == true)
        let profiles = workspace.authProfiles ?? []
        let tlsProfiles = workspace.tlsProfiles ?? []
        let definitions = workspace.apiDefinitions ?? []
        for request in requests {
            try Task.checkCancellation()
            guard !(request.foreignScripts ?? []).contains(where: { !$0.source.isEmpty }) else {
                throw NativeFileRunError.unsupportedScripts
            }
            guard request.bodyMode != .binary, request.bodyMode != .multipart,
                request.binaryFile == nil,
                !(request.multipartParts ?? []).contains(where: { $0.file != nil })
            else { throw NativeFileRunError.unsupportedUpload }
            for hook in [request.preHook, request.postHook].compactMap({ $0 }) {
                try HookRuntime.validate(hook)
            }
            _ = try AuthenticationProfiles.applying(to: request, profiles: profiles)
            if let tls = try TLSProfiles.selected(
                request.tlsProfileID, from: tlsProfiles,
                fileIdentityAvailable: identityAvailable)
            {
                guard
                    (!tls.requiresClientIdentity && tls.identityReference == nil)
                        || identityAvailable
                else {
                    throw NativeFileRunError.unsupportedIdentity
                }
                guard tls.mode != .insecure || allowInsecure || overridesTrust
                else {
                    throw NativeFileRunError.insecureNotAllowed
                }
            }
            _ = try APIContractContext(request.apiLink, definitions: definitions)
        }
        var origins: [Int: Set<String>] = [:]
        var deferredRequestPositions = Set<Int>()
        if planningTLS != nil || RunServer.current != nil || OAuthAuthorization.current != nil {
            var changesVariables = false
            for (position, request) in requests.enumerated() {
                try ResponseRules.validate(request.assertions ?? [], request.extractions ?? [])
                if changesVariables || request.preHook != nil {
                    deferredRequestPositions.insert(position)
                }
                changesVariables =
                    changesVariables || request.preHook != nil || request.postHook != nil
                    || !(request.extractions ?? []).isEmpty
            }
            // Only workflow-dependent steps must wait for earlier requests. A credential
            // deferred in one row must never hide a later row's invalid server override.
            let workflowDependent = deferredRequestPositions
            for index in 0..<(iterationData?.rows.count ?? 1) {
                let values =
                    try iterationData?.variables(at: index, base: variables, overrides: overrides)
                    ?? variables
                let environment = WorkflowEngine.environment(values, id: environmentID)
                if showOrigins {
                    let masked = (inherited?.variables ?? []).contains {
                        $0.enabled && $0.isMasked == true
                    }
                    for (position, request) in requests.enumerated() {
                        try Task.checkCancellation()
                        origins[position, default: []].insert(
                            RunServer.preview(
                                request, environment: environment,
                                dynamic: masked || changesVariables))
                    }
                }
                for (position, request) in requests.enumerated()
                where !workflowDependent.contains(position) {
                    try Task.checkCancellation()
                    if try RequestEngine.prepareForPlanning(
                        request, environment: environment, profiles: profiles)
                    {
                        deferredRequestPositions.insert(position)
                    }
                }
            }
            if changesVariables { deferredRequestPositions.formUnion(requests.indices) }
        }
        // Bind only explicitly supplied process values to this file's descriptors. Never consult
        // the native provider or change its normal catalog-before-process precedence.
        let catalog = workspace.namedSecrets ?? []
        var values: [UUID: String] = [:]
        for secret in catalog {
            if let value = processEnvironment[
                try NamedSecretResolver.environmentKey(for: secret.name)]
            {
                values[secret.id] = value
            }
        }
        let secrets = NamedSecretResolver(
            catalog: catalog, credentials: TransientCredentials(values: values),
            processEnvironment: processEnvironment.filter { $0.key.hasPrefix("RILL_SECRET_") })
        // Flattening variables for execution loses field metadata. Keep mask flags on
        // the public snapshot used by Ask Rill's credential warning and HTTPS policy.
        var environment = WorkflowEngine.environment(variables, id: environmentID)
        if let inherited {
            let masked = SharedVariables.maskedNames(in: [inherited])
            for i in environment.variables.indices
            where masked.contains(environment.variables[i].name) {
                environment.variables[i].isMasked = true
            }
        }
        return Self(
            requests: requests, selectedCollectionID: collectionID,
            selectedEnvironmentID: environmentID,
            deferredRequestPositions: deferredRequestPositions,
            plannedOrigins: origins, planningOnly: planningTLS != nil,
            sourceLocations: Dictionary(
                uniqueKeysWithValues: workspace.requests.enumerated().map {
                    ($0.element.id.uuidString, "/requests/\($0.offset)")
                }),
            environment: environment,
            secrets: secrets,
            profiles: profiles, tlsProfiles: tlsProfiles, definitions: definitions,
            iterationData: iterationData,
            iterationOverrides: iterationData == nil ? [:] : overrides,
            overrideNames: Set(overrides.keys),
            fileTLS: fileTLS
        )
    }

    /// Native checks retain their semantics; unchecked responses receive an explicit 2xx check.
    public func run(
        configuration: RunConfiguration, timeout: Double? = nil,
        activity: CollectionRunner.Activity? = nil,
        exportEnvironment: CollectionRunner.EnvironmentExport? = nil, cookieJar: CookieJar? = nil
    ) async throws -> RunReport {
        guard !planningOnly else { throw WorkflowError.invalidConfiguration }
        var report = try await FileRunHTTPConnections.withSession {
            try await executeRun(
                configuration: configuration, timeout: timeout,
                activity: activity, exportEnvironment: exportEnvironment,
                cookieJar: cookieJar)
        }
        let ids = Set(requests.map { $0.id.uuidString })
        report.sources = sourceLocations.filter { ids.contains($0.key) }
        report.sourceFormat = "native-id-v1"
        return report
    }
    private func executeRun(
        configuration: RunConfiguration, timeout: Double? = nil,
        activity: CollectionRunner.Activity? = nil,
        exportEnvironment: CollectionRunner.EnvironmentExport? = nil, cookieJar: CookieJar? = nil
    ) async throws -> RunReport {
        var requests = self.requests
        if let timeout {
            guard timeout.isFinite, (1...300).contains(timeout) else {
                throw RillError.invalidTimeout
            }
            for index in requests.indices { requests[index].timeout = timeout }
        }
        let profiles = self.profiles
        let secrets = self.secrets
        let tlsProfiles = self.tlsProfiles
        let definitions = self.definitions
        let fileTLS = self.fileTLS
        let cookieJar = cookieJar ?? (configuration.cookieSession == true ? CookieJar() : nil)
        return try await CollectionRunner.run(
            requests: requests, environment: environment, configuration: configuration,
            iterationData: iterationData, iterationOverrides: iterationOverrides,
            activity: activity, exportEnvironment: exportEnvironment,
            executor: { request, variables in
                AttemptTrace.current?.inputLayers(overrides: overrideNames, merged: false)
                var result: WorkflowStepResult
                do {
                    result = try await WorkflowEngine.execute(
                        request, variables: variables, environmentID: self.selectedEnvironmentID,
                        profiles: profiles, secrets: secrets,
                        tlsProfiles: tlsProfiles, definitions: definitions, fileTLS: fileTLS,
                        cookieJar: cookieJar)
                } catch {
                    if error is AuthenticationError || error is TLSError || error is ContractError
                        || error is FileTLSError
                    {
                        throw WorkflowError.invalidConfiguration
                    }
                    throw error
                }
                result.requireSuccessWhenUnchecked()
                return result
            })
    }
}
