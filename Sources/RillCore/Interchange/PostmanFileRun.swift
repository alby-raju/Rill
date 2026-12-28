import Foundation

public enum PostmanFileRunError: Error {
    case blocked(CollectionPreflight)
    case invalidOverrides
}

/// A transient execution input: no workspace repository or native credential store is opened.
public struct PostmanFileRun: Sendable {
    public let requests: [RequestDraft]
    public let deferredRequestPositions: Set<Int>
    public let attachmentSlots: [PostmanAttachmentSlot]
    public let plannedOrigins: [Int: Set<String>]
    private let planningOnly: Bool
    public let sourceLocations: [String: String]
    public let folderIndices: [Int]
    public let requestIndices: [Int]?
    public let environment: Environment
    public let secrets: NamedSecretResolver
    public var scriptsMayChangeOrder: Bool {
        scriptPlan?.programs.contains(where: \.changesOrder) == true
    }
    public var translatesScripts: Bool { scriptPlan != nil }
    private let iterationData: IterationData?
    private let iterationOverrides: [String: String]
    private let fileTLS: FileTLSConfiguration?
    private let scriptPlan: PostmanScriptPlan?
    private let scriptVariables: ScriptVariables?
    private let scriptOverrides: [String: String]

    public static func prepare(
        collection: Data, environment inputEnvironment: Data? = nil,
        overrides inputOverrides: [String: String] = [:], folder: String? = nil,
        folderPointer: String? = nil,
        request: String? = nil, requestPointer: String? = nil,
        iterationData: IterationData? = nil, fileTLS: FileTLSConfiguration? = nil,
        globals: Data? = nil, translateScripts: Bool = false, planningOnly: Bool = false,
        attachmentFiles: [String: URL] = [:], boundSecrets: [String: String] = [:],
        showOrigins: Bool = false
    ) throws -> Self {
        guard boundSecrets.count <= 256,
            Set(boundSecrets.keys).isDisjoint(with: inputOverrides.keys),
            boundSecrets.allSatisfy({
                ResponseRules.validVariable($0.key) && !$0.value.isEmpty
                    && $0.value.utf8.count <= 1024 * 1024
            }),
            boundSecrets.values.reduce(0, { $0 + $1.utf8.count }) <= 4 * 1024 * 1024
        else { throw PostmanFileRunError.invalidOverrides }
        var overrides = inputOverrides
        for key in boundSecrets.keys { overrides[key] = "deferred" }
        var origins: [Int: Set<String>] = [:]
        try Task.checkCancellation()
        guard overrides.count <= 10_000,
            overrides.allSatisfy({
                !$0.key.isEmpty && $0.key.utf8.count <= 4096 && $0.value.utf8.count <= 1024 * 1024
            }),
            overrides.reduce(0, { $0 + $1.key.utf8.count + $1.value.utf8.count })
                <= ResourceLimits.workspaceBytes
        else { throw PostmanFileRunError.invalidOverrides }
        let selection = try PostmanFolderSelection.prepare(
            collection, folder: folder, folderPointer: folderPointer,
            request: request, requestPointer: requestPointer)
        let scriptPlan = translateScripts ? try PostmanScriptPlan.prepare(selection) : nil
        if let scriptPlan, !scriptPlan.writes.isDisjoint(with: overrides.keys) {
            throw PostmanScriptPlanError(
                code: "script.overrideMutation", location: "/options/env-var", line: 1,
                byteColumn: 1)
        }
        var preflightOverrides = iterationData?.rows.first ?? [:]
        preflightOverrides.merge(overrides) { _, override in override }
        let preflight = try CollectionPreflight.inspect(
            selection, environment: inputEnvironment, overrides: preflightOverrides,
            globals: globals, translateScripts: translateScripts, preparedScripts: scriptPlan,
            discardUploadPaths: true)
        guard preflight.passed else { throw PostmanFileRunError.blocked(preflight) }
        let imported = try PostmanImporter.parse(selection.data, discardUploadPaths: true)
        guard imported.workspace.requests.count * (iterationData?.rows.count ?? 1) <= 10_000 else {
            throw WorkflowError.invalidConfiguration
        }
        var requests = imported.workspace.requests
        let locations = try RunSources.postman(selection)
        guard locations.count == requests.count else { throw WorkflowError.invalidConfiguration }
        let attachmentSlots = try PostmanAttachments.bind(
            &requests, locations: locations, files: attachmentFiles, planningOnly: planningOnly)
        var fields: [String: Field] = [:]
        var layers: [ScriptVariableScope: [String: String]] = [:]
        var currentScope = ScriptVariableScope.collection
        var catalog: [NamedSecret] = []
        var secretValues: [UUID: String] = [:]
        func apply(_ environments: [Environment]) {
            for environment in environments {
                for field in environment.variables where field.enabled {
                    fields[field.name] = field
                    layers[currentScope, default: [:]][field.name] = field.value
                }
            }
        }
        func applyImport(_ imported: ForeignWorkspaceImport) {
            apply(imported.workspace.environments)
            catalog += imported.workspace.namedSecrets ?? []
            if !planningOnly { secretValues.merge(imported.secretValues) { _, new in new } }
        }
        if let globals {
            currentScope = .globals
            applyImport(try PostmanImporter.parseGlobals(globals))
        }
        currentScope = .collection
        applyImport(imported)
        if let inputEnvironment {
            currentScope = .environment
            let importedEnvironment = try PostmanImporter.parse(inputEnvironment)
            applyImport(importedEnvironment)
        }
        // Opaque references participate in precedence and iteration resets. Secret
        // contents never enter preflight, recursive templates or the ordinary variable map.
        for (key, value) in boundSecrets {
            let descriptor = NamedSecret(name: "cli-" + UUID().uuidString)
            catalog.append(descriptor)
            if !planningOnly { secretValues[descriptor.id] = value }
            overrides[key] = "{{secret:\(descriptor.name)}}"
        }
        for (name, value) in overrides { fields[name] = Field(name: name, value: value) }
        for (name, value) in overrides { layers[.environment, default: [:]][name] = value }
        layers[.local] = overrides
        let scopedVariables = ScriptVariables(
            layers: layers, opaqueReferences: Set(boundSecrets.keys.compactMap { overrides[$0] }))
        if scriptPlan != nil { try scopedVariables.validate() }
        var environment = Environment(name: "Collection file")
        environment.variables = fields.keys.sorted().compactMap { fields[$0] }
        try WorkflowEngine.validateVariables(WorkflowEngine.variables(in: environment))
        let secrets = NamedSecretResolver(
            catalog: catalog, credentials: TransientCredentials(values: secretValues),
            processEnvironment: [:])
        let baseVariables = WorkflowEngine.variables(in: environment)
        var deferredRequestPositions = Set<Int>()
        if planningOnly, scriptPlan?.writes.isEmpty == false {
            deferredRequestPositions.formUnion(imported.workspace.requests.indices)
        }
        if planningOnly, let scriptPlan {
            for (position, step) in scriptPlan.requests.enumerated()
            where step.pre.contains(where: { scriptPlan.programs[$0].editsHeaders }) {
                deferredRequestPositions.insert(position)
            }
        }
        for index in 0..<(iterationData?.rows.count ?? 1) {
            let values =
                try iterationData?.variables(at: index, base: baseVariables, overrides: overrides)
                ?? baseVariables
            let rowEnvironment =
                iterationData == nil ? environment : WorkflowEngine.environment(values)
            var validationValues = values
            for name in scriptPlan?.writes ?? [] where validationValues[name] == nil {
                // Only the live script can determine the source scheme. Do not manufacture
                // an HTTPS downgrade during static validation of a synthetic address.
                let scheme = RunServer.current?.scheme ?? "https"
                validationValues[name] = "\(scheme)://rill-dynamic.invalid"
            }
            let validationEnvironment =
                scriptPlan == nil ? rowEnvironment : WorkflowEngine.environment(validationValues)
            for (position, input) in requests.enumerated() {
                var request = input
                try Task.checkCancellation()
                if request.bodyMode == .binary || request.bodyMode == .multipart {
                    if planningOnly {
                        deferredRequestPositions.insert(position)
                    } else {
                        try UploadBody.validate(
                            request, environment: validationEnvironment, secrets: secrets)
                    }
                    request.bodyMode = RequestBodyMode.none
                }
                if planningOnly {
                    if showOrigins {
                        origins[position, default: []].insert(
                            RunServer.preview(
                                request, environment: validationEnvironment,
                                dynamic: scriptPlan?.writes.isEmpty == false))
                    }
                    if try RequestEngine.prepareForPlanning(
                        request, environment: validationEnvironment)
                    {
                        deferredRequestPositions.insert(position)
                    }
                } else {
                    _ = try RequestEngine.prepare(
                        request, environment: validationEnvironment, secrets: secrets)
                }
            }
        }
        for index in requests.indices { requests[index].id = RunSources.id(locations[index]) }
        let sourceLocations = Dictionary(
            uniqueKeysWithValues: zip(requests, locations).map { ($0.id.uuidString, $1) })
        if let scriptPlan {
            guard scriptPlan.requests.count == requests.count else {
                throw WorkflowError.invalidConfiguration
            }
            let collectionID = UUID()
            for index in requests.indices { requests[index].collectionID = collectionID }
        }
        return Self(
            requests: requests, deferredRequestPositions: deferredRequestPositions,
            attachmentSlots: attachmentSlots,
            plannedOrigins: origins, planningOnly: planningOnly, sourceLocations: sourceLocations,
            folderIndices: selection.requestSelected ? [] : selection.originalIndices,
            requestIndices: selection.requestSelected ? selection.originalIndices : nil,
            environment: environment,
            secrets: secrets,
            iterationData: iterationData,
            iterationOverrides: iterationData == nil ? [:] : overrides,
            fileTLS: fileTLS, scriptPlan: scriptPlan,
            scriptVariables: scriptPlan == nil ? nil : scopedVariables,
            scriptOverrides: overrides
        )
    }

    /// File-run success explicitly requires HTTP 2xx, not unexecuted Postman assertions.
    public func run(
        configuration: RunConfiguration, timeout: Double? = nil,
        activity: CollectionRunner.Activity? = nil,
        exportEnvironment: CollectionRunner.EnvironmentExport? = nil, cookieJar: CookieJar? = nil,
        environmentOnly: Bool = false
    ) async throws -> RunReport {
        guard !planningOnly, !environmentOnly || (scriptPlan != nil && exportEnvironment != nil)
        else { throw WorkflowError.invalidConfiguration }
        var report = try await FileRunHTTPConnections.withSession {
            try await executeRun(
                configuration: configuration, timeout: timeout,
                activity: activity, exportEnvironment: exportEnvironment,
                cookieJar: cookieJar, environmentOnly: environmentOnly)
        }
        report.sources = sourceLocations
        report.sourceFormat = "postman-position-v1"
        return report
    }
    private func executeRun(
        configuration: RunConfiguration, timeout: Double? = nil,
        activity: CollectionRunner.Activity? = nil,
        exportEnvironment: CollectionRunner.EnvironmentExport? = nil, cookieJar: CookieJar? = nil,
        environmentOnly: Bool
    ) async throws -> RunReport {
        var requests = self.requests
        if let timeout {
            guard timeout.isFinite, (1...300).contains(timeout) else {
                throw RillError.invalidTimeout
            }
            for index in requests.indices { requests[index].timeout = timeout }
        }
        let secrets = self.secrets
        let fileTLS = self.fileTLS
        let cookieJar = cookieJar ?? (configuration.cookieSession == true ? CookieJar() : nil)
        if let scriptPlan, let scriptVariables {
            let session = PostmanScriptSession(
                plan: scriptPlan, requests: requests, initial: scriptVariables, data: iterationData,
                overrides: scriptOverrides, secrets: secrets)
            let report = try await CollectionRunner.run(
                requests: requests, environment: environment, configuration: configuration,
                iterationData: iterationData, iterationOverrides: iterationOverrides,
                activity: activity,
                contextualExecutor: { request, _, context in
                    try await session.run(
                        request, context: context, fileTLS: fileTLS, cookieJar: cookieJar)
                })
            if !report.cancelled {
                try Task.checkCancellation()
                if let exportEnvironment {
                    let values = await session.snapshot(environmentOnly: environmentOnly)
                    try await exportEnvironment(values)
                }
            }
            return report
        }
        let overrideNames: Set<String> = RunEvidence.enabled ? Set(scriptOverrides.keys) : []
        return try await CollectionRunner.run(
            requests: requests, environment: environment, configuration: configuration,
            iterationData: iterationData, iterationOverrides: iterationOverrides,
            activity: activity, exportEnvironment: exportEnvironment,
            executor: { request, variables in
                AttemptTrace.current?.inputLayers(overrides: overrideNames, merged: true)
                var result = try await WorkflowEngine.execute(
                    request, variables: variables, secrets: secrets, fileTLS: fileTLS,
                    cookieJar: cookieJar)
                AttemptTrace.current?.check(
                    .defaultStatus, (200...299).contains(result.exchange.status))
                result.exchange.checks.append(
                    CheckResult(
                        title: "HTTP status is 2xx",
                        passed: (200...299).contains(result.exchange.status)))
                return result
            })
    }

}

struct TransientCredentials: CredentialStore {
    let values: [UUID: String]
    func read(_ id: UUID) throws -> String { values[id] ?? "" }
    func write(_ value: String, id: UUID) throws { throw CocoaError(.featureUnsupported) }
}
