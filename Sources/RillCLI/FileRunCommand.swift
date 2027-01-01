import Foundation
import RillCore

extension RillCLI {
    static func runFile(_ input: Arguments) async throws {
        if input.foreignReview {
            guard input.supportsPlanCheck, input.flags.contains("dry-run") else {
                throw CLIError.usage(
                    "Use run FILE --format insomnia|httpie --request NAME --json --dry-run before --expect-plan. To review unsupported features use collection-import first."
                )
            }
            let file = URL(fileURLWithPath: try input.operand())
            do {
                let data = try BoundedFileInput.read(file, limit: ResourceLimits.workspaceBytes)
                guard let id = try input.checkedPlanID(for: data) else { throw ReviewError.input }
                let selection = try input.foreignSelection(file: file, data: data, id: id)
                try input.json(selection.preview)
            } catch is CancellationError { throw CancellationError() } catch {
                throw CLIError.usage(
                    "Preview collection-import and review the conversion notices. Direct selection requires --accept-import-warnings and a single exact name without imported credentials, scripts, drafts or attached files. Otherwise repair a copy before running. No requests sent."
                )
            }
            return
        }
        let tlsOptions = try FileTLSOptions(input)
        let attachments = try AttachmentOptions(input)
        var resolved = input
        if !input.flags.contains("dry-run") {
            resolved.referencedRunInputs =
                tlsOptions.referencedInputs + Array(attachments.files.values)
        }
        let args = resolved
        let dryRun = args.flags.contains("dry-run")
        if let scope = args.value("export-scope") {
            guard scope == "environment", args.value("export-environment") != nil,
                args.flags.contains("translate-scripts"),
                (args.value("format") ?? "postman") == "postman"
            else {
                throw CLIError.usage(
                    "Use --export-scope environment with --translate-scripts and --export-environment FILE."
                )
            }
        }
        guard args.operands.count == 1,
            Set(args.values.keys).isSubset(
                of: FileRunOptions.values.union(["config", "secret-env", "server", "expect-plan"])
                    .union(
                        OAuthOptions.values)),
            args.flags.isSubset(of: FileRunOptions.flags.union(["show-origins", "evidence"])),
            args.value("report-format") == nil || args.value("report") != nil
        else {
            throw CLIError.usage(
                "Use run FILE with --format postman|native, supported selection/environment/data/TLS options, pacing/retry and reports. Saved-workspace options are separate."
            )
        }
        guard args.value("iteration-data-format") == nil || args.value("iteration-data") != nil,
            args.value("iteration-data") == nil || args.value("iterations") == nil
        else {
            throw CLIError.usage(
                "--iteration-data determines the iteration count and cannot be combined with --iterations. --iteration-data-format requires --iteration-data. No requests sent."
            )
        }
        guard
            ["json", "markdown", "junit", "html", "ndjson", "recipe"].contains(
                args.value("report-format") ?? "json")
        else { throw CLIError.usage("Unknown report format. No requests sent.") }
        let format = args.value("format") ?? "postman"
        guard ["postman", "native"].contains(format),
            format != "postman"
                || (args.value("collection") == nil && args.value("environment") == nil
                    && !args.flags.contains("allow-insecure")),
            format != "native"
                || (!args.folderSelected && !args.requestSelected
                    && args.value("environment-file") == nil
                    && args.value("globals") == nil && args.value("attachments") == nil
                    && !args.flags.contains("translate-scripts"))
        else {
            throw CLIError.usage(
                "Postman runs use --folder/--folder-pointer/--request/--request-pointer/--globals/--environment-file/--attachments. Native runs use --collection/--environment and optional --allow-insecure. Choose --format postman|native explicitly. No requests sent."
            )
        }
        var config = RunConfiguration()
        config.iterations = try args.integer("iterations", default: 1)
        config.retries = try args.integer("retries", default: 0)
        config.delayMilliseconds = try args.integer("delay", default: 0)
        config.retryDelayMilliseconds = try args.integer("retry-delay", default: 0)
        guard !args.flags.isSuperset(of: ["fail-fast", "continue-on-failure"]) else {
            throw CLIError.usage("Choose --fail-fast or --continue-on-failure.")
        }
        config.stopOnFailure = !args.flags.contains("continue-on-failure")
        if let value = args.value("seed") {
            guard let seed = UInt64(value) else {
                throw CLIError.usage("--seed requires an unsigned 64-bit integer.")
            }
            config.seed = seed
        }
        if let value = args.value("seed-time") {
            guard let epoch = Int64(value) else {
                throw CLIError.usage("--seed-time requires Unix epoch seconds.")
            }
            config.seedTimestamp = epoch
        }
        if let value = args.value("deadline") {
            guard let seconds = Double(value) else {
                throw CLIError.usage("--deadline requires seconds from 0.01 to 86400.")
            }
            config.totalDeadlineSeconds = seconds
        }
        if args.value("comparison-output") != nil {
            config.retainComparisonHeaders = true
            config.retentionBytes = 8 * 1024 * 1024
        }
        do { try config.validate() } catch { throw CLIError.usage("Run limits are invalid.") }
        let timeout = try args.seconds()
        guard timeout >= 1 else {
            throw CLIError.usage("--timeout must be between 1 and 300 seconds.")
        }
        if !dryRun { try validateFileRunOutputs(args) }
        let inputs: ReviewedFiles
        do { inputs = dryRun ? try ReviewedFiles(args) : .init() } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CLIError.usage(
                "Cannot review the environment, iteration data or CA file. Check file formats and sizes. No requests sent."
            )
        }
        let iterationData: IterationData?
        let iterationFormat: IterationData.Format?
        if let path = args.value("iteration-data") {
            let name =
                args.value("iteration-data-format")
                ?? URL(fileURLWithPath: path).pathExtension.lowercased()
            guard let format = IterationData.Format(rawValue: name) else {
                throw CLIError.usage(
                    "Iteration data needs a .json/.csv extension or --iteration-data-format json|csv. No requests sent; path omitted."
                )
            }
            do {
                let data =
                    try inputs.iterationData
                    ?? IterationData(
                        data: BoundedFileInput.read(
                            URL(fileURLWithPath: path), limit: IterationData.maximumBytes),
                        format: format)
                iterationData = data
                iterationFormat = format
                config.iterations = data.rows.count
            } catch is CancellationError { throw CancellationError() } catch {
                throw CLIError.usage(
                    "Could not read bounded UTF-8 JSON/CSV iteration rows. Check shape, unique variable names, quoting and row/value limits. No requests sent; data content omitted."
                )
            }
        } else {
            iterationData = nil
            iterationFormat = nil
        }
        let planningTLS = dryRun ? try tlsOptions.planningTLS(args) : nil
        let fileTLS = dryRun ? inputs.tls : try tlsOptions.load(args)
        let plan: FileRunPlan
        let planID: String?
        do {
            let data = try BoundedFileInput.read(
                URL(fileURLWithPath: args.operands[0]), limit: ResourceLimits.workspaceBytes)
            planID = try args.checkedPlanID(for: data, inputs: inputs)
            if format == "native" {
                plan = .native(
                    try NativeFileRun.prepare(
                        workspace: data, collection: args.value("collection"),
                        environment: args.value("environment"),
                        overrides: args.variableOverrides(),
                        processEnvironment: dryRun ? [:] : ProcessInfo.processInfo.environment,
                        allowInsecure: args.flags.contains("allow-insecure"),
                        iterationData: iterationData, fileTLS: fileTLS, planningTLS: planningTLS,
                        showOrigins: args.flags.contains("show-origins")))
            } else {
                plan = .postman(
                    try PostmanFileRun.prepare(
                        collection: data,
                        environment: try inputs.environment
                            ?? args.value("environment-file").map {
                                try BoundedFileInput.read(
                                    URL(fileURLWithPath: $0), limit: ResourceLimits.workspaceBytes)
                            }, overrides: args.variableOverrides(), folder: args.value("folder"),
                        folderPointer: args.value("folder-pointer"),
                        request: args.value("request"),
                        requestPointer: args.value("request-pointer"),
                        iterationData: iterationData, fileTLS: fileTLS,
                        globals: try args.value("globals").map {
                            try BoundedFileInput.read(
                                URL(fileURLWithPath: $0), limit: ResourceLimits.workspaceBytes)
                        }, translateScripts: args.flags.contains("translate-scripts"),
                        planningOnly: dryRun, attachmentFiles: attachments.files,
                        boundSecrets: args.secretBindings(readValues: !dryRun),
                        showOrigins: (dryRun && planID != nil)
                            || args.flags.contains("show-origins")))
            }
        } catch is OAuthAuthorization.Failure {
            throw CLIError.usage(
                "OAuth requires one exact HTTPS API origin and no competing authorization or Host header. No requests sent."
            )
        } catch is RunServer.Failure {
            throw CLIError.usage(
                "Invalid --server override. HTTPS cannot be downgraded and explicit Host headers conflict. No requests sent."
            )
        } catch let error as ReviewError { throw error } catch let error as PostmanScriptPlanError {
            throw CLIError.usage(
                "Bounded script translation blocked: \(error.code) at \(error.location), source line \(error.line), UTF-8 column \(error.byteColumn). No requests sent; source omitted."
            )
        } catch let error as NativeFileRunError {
            let reason: String
            switch error {
            case .invalidSelection:
                reason = "Native collection/environment is missing or ambiguous."
            case .emptySelection: reason = "Native selection is empty or exceeds the request limit."
            case .unsupportedScripts:
                reason =
                    "Native file contains foreign script source; only native JSON operations are supported."
            case .unsupportedUpload:
                reason = "Native file runs reject multipart/binary/upload references."
            case .unsupportedIdentity:
                reason =
                    "Native file runs cannot look up saved Keychain client identities; supply scoped PEM or PKCS#12 files instead."
            case .insecureNotAllowed:
                reason = "Native insecure TLS profiles require explicit --allow-insecure."
            }
            throw CLIError.usage(reason + " No requests sent; source content omitted.")
        } catch let error as PostmanFolderSelectionError {
            throw postmanSelectionUsage(error)
        } catch PostmanFileRunError.blocked(let preflight) {
            if args.flags.contains("json") {
                struct Blocked: Encodable {
                    let schemaVersion = 1
                    let passed = false
                    let sendsRequests = false
                    let checks: CollectionPreflight
                }
                try args.json(Blocked(checks: preflight))
            } else {
                for issue in preflight.issues.prefix(20) {
                    try args.text(issue.code + " at " + issue.location)
                }
            }
            throw CLIError.usage(
                "Collection file blocked by offline preflight; no requests sent. Resolve unsupported scripts, variables or representations first."
            )
        } catch let error as PostmanAttachmentError {
            let reason: String
            switch error {
            case .tooMany: reason = "The selected collection exceeds 256 attachment slots."
            case .unknownSlot:
                reason = "The attachment manifest contains a slot outside the selected requests."
            case .missing(let slot):
                reason = "Missing attachment at \(slot). Use --dry-run to list slots."
            case .unavailable(let slot): reason = "Attachment unavailable or too large at \(slot)."
            }
            throw CLIError.usage(reason + " No requests sent; file paths omitted.")
        } catch is CancellationError { throw CancellationError() } catch let error as CLIError {
            throw error
        } catch {
            throw CLIError.usage(
                "Could not prepare bounded collection/environment JSON inputs for the selected format; no requests sent; source content omitted."
            )
        }
        var requests = plan.requests
        if args.value("timeout") != nil {
            for index in requests.indices { requests[index].timeout = timeout }
        }
        guard requests.count * config.iterations <= 10_000 else {
            throw CLIError.usage("Requested run exceeds the execution limit; no requests sent.")
        }
        if dryRun {
            var output = plan.preview(
                args, format: format, configuration: config,
                tlsInputsDeferred: planningTLS?.identityDeclared == true
                    || (args.value("ca-cert") != nil && inputs.ca == nil)
                    || args.value("oauth-ca-cert") != nil)
            let validation = try args.validateReview(planID) { id in
                guard !output.dynamicOrder,
                    (output.attachments?.count ?? 0) == (inputs.chooseAttachment ? 1 : 0),
                    !output.tlsInputsDeferred
                else { throw ReviewError.unsupported }
                return try AgentReview(
                    planID: id,
                    postmanPointer: args.value("request-pointer") ?? args.value("folder-pointer"),
                    isFolder: args.folderSelected, requests: requests,
                    origins: output.steps.map { $0.origins?.count == 1 ? $0.origins?.first : nil },
                    environment: nil, attempts: output.baseSteps,
                    stopOnFailure: output.stopOnFailure, hostAttachment: inputs.chooseAttachment,
                    details: try inputs.details(output.steps.map { $0.origins?.first }))
            }
            if !args.flags.contains("show-origins") {
                for index in output.steps.indices { output.steps[index].origins = nil }
            }
            if inputs.chooseAttachment, validation.id != nil {
                output.passed = true
                output.requiresTerminalFile = true
            }
            output.planID = validation.id
            output.planCheckUnavailable = validation.reason
            if args.flags.contains("json") {
                try args.json(output)
            } else {
                try args.text(output.terminal(detail: args.flags.contains("detail")))
            }
            guard output.passed else {
                throw CLIError.usage("Missing attachment bindings. No requests sent.")
            }
            return
        }
        if !args.flags.contains("json") {
            if fileTLS?.profile.mode == .insecure {
                try args.text(
                    "TLS: insecure for this run; certificate and hostname verification are disabled."
                )
            }
            let scope =
                if args.requestSelected { "selected request" } else if args.folderSelected {
                    "selected folder"
                } else if args.value("collection") != nil { "selected collection" } else {
                    "entire file"
                }
            if !args.liveProgress {
                let count = requests.count == 1 ? "1 request" : "\(requests.count) requests"
                let repeats =
                    config.iterations == 1 ? "1 iteration" : "\(config.iterations) iterations"
                try args.text(
                    "Rill file run · \(format) · \(scope) · \(count) · \(repeats) · \(plan.policy)")
            }
        }
        let environmentExport: CollectionRunner.EnvironmentExport? =
            args.value("export-environment").map { path in
                { @Sendable values in
                    try args.write(try FinalEnvironmentExport.encode(values), to: path)
                }
            }
        config.cookieSession = args.flags.contains("cookies")
        let report = try await plan.run(
            configuration: config, timeout: args.value("timeout") == nil ? nil : timeout,
            activity: args.activity(requests, config, branching: plan.branching),
            exportEnvironment: environmentExport,
            environmentOnly: args.value("export-scope") != nil)
        var reproduction: RunReproduction
        switch plan {
        case .postman(let postman):
            let target: RunReproduction.Target =
                if let indices = postman.requestIndices { .postmanRequest(indices) } else {
                    .postman(folder: postman.folderIndices)
                }
            reproduction = RunReproduction(target: target, configuration: config)
            reproduction.translateScripts = postman.translatesScripts
        case .native(let native):
            reproduction = RunReproduction(
                target: .native(collection: native.selectedCollectionID), configuration: config,
                environmentID: native.selectedEnvironmentID)
        }
        reproduction.inputs = Set(
            RunReproduction.Input.allCases.filter { args.value($0.rawValue) != nil })
        reproduction.iterationFormat = iterationFormat
        reproduction.timeout = args.value("timeout") == nil ? nil : timeout
        reproduction.secretBindings = args.values["secret-env"]?.count ?? 0
        reproduction.configuredOverrides = args.configuredOverrideCount
        reproduction.explicitOverrides =
            (args.values["env-var"]?.count ?? 0) - args.configuredOverrideCount
        reproduction.includeSystemRoots = args.flags.contains("include-system-roots")
        reproduction.reviewTLS = !args.flags.isDisjoint(with: ["allow-insecure", "insecure"])
        try await reports(report, arguments: args, reproduction: reproduction)
        if let output = args.value("comparison-output") {
            try args.write(try RunSnapshotFile.encode(report), to: output)
        }
        if args.flags.contains("github-annotations") && !args.quiet { try annotations(report) }
        try exportLastResponse(report, arguments: args)
        if args.flags.contains("json") {
            struct Summary: Encodable {
                let schemaVersion = 1
                let passed: Bool
                let cancelled: Bool
                let exhausted: Bool
                let timedOut: Bool
                let attempts: Int
                let folderSelected: Bool
                let requestSelected: Bool
                let collectionSelected: Bool
                let inputFormat: String
                let iterationDataRows: Int?
                let globalsSupplied: Bool
                let tlsPolicy: String?
                let clientIdentityConfigured: Bool?
                let scriptTranslation: Bool?
            }
            try args.json(
                Summary(
                    passed: report.passed, cancelled: report.cancelled, exhausted: report.exhausted,
                    timedOut: report.timedOut ?? false,
                    attempts: report.outcomes.filter { $0.state != .notRun }.count,
                    folderSelected: args.folderSelected,
                    requestSelected: args.requestSelected,
                    collectionSelected: args.value("collection") != nil, inputFormat: format,
                    iterationDataRows: iterationData?.rows.count,
                    globalsSupplied: args.value("globals") != nil,
                    tlsPolicy: fileTLS?.overridesTrust == true || format == "postman"
                        ? fileTLS?.profile.mode.rawValue : nil,
                    clientIdentityConfigured: fileTLS?.hasClientIdentity,
                    scriptTranslation: args.flags.contains("translate-scripts") ? true : nil))
        } else {
            try args.text(
                RunConsole.render(
                    report, requests: requests,
                    title: plan.title,
                    detail: args.flags.contains("detail"), color: args.color,
                    live: args.liveProgress))
        }
        try requireSuccessfulRun(report)
    }

    private static func validateFileRunOutputs(_ args: Arguments) throws {
        try args.validateRunOutputTypes()
        guard
            !args.flags.contains("overwrite") || args.value("report") != nil
                || args.value("output") != nil || args.value("allure") != nil
                || args.value("export-environment") != nil || args.value("comparison-output") != nil
        else {
            throw CLIError.usage("--overwrite requires a report/output destination.")
        }
        let destinations = [
            args.value("report"), args.value("output"), args.value("export-environment"),
            args.value("comparison-output"),
        ].compactMap { $0 }
        let normalized = destinations.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() }
        guard Set(normalized).count == normalized.count,
            !normalized.contains(where: args.protectsFileRunInput),
            !normalized.contains(args.workspaceURL.resolvingSymlinksInPath())
        else {
            throw CLIError.usage(
                "Outputs must be distinct and cannot replace run inputs (including data and TLS files) or the desktop workspace."
            )
        }
        for destination in destinations
        where FileManager.default.fileExists(atPath: destination)
            && !args.flags.contains("overwrite")
        {
            throw CLIError.usage("Output exists; choose a new path or --overwrite.")
        }
        if let directory = args.value("allure") {
            var isDirectory: ObjCBool = false
            guard !args.protectsFileRunInput(URL(fileURLWithPath: directory)),
                URL(fileURLWithPath: directory).resolvingSymlinksInPath()
                    != args.workspaceURL.resolvingSymlinksInPath(),
                !FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory)
                    || isDirectory.boolValue
            else {
                throw CLIError.usage("Allure output must be a directory distinct from input files.")
            }
        }
    }

    static func postmanSelectionUsage(_ error: PostmanFolderSelectionError) -> CLIError {
        switch error {
        case .invalidPath:
            .usage(
                "Choose one of --request /Folder/Request, --folder /Parent/Child, --request-pointer /item/1/item/0 or --folder-pointer /item/1. Paths are case-sensitive (escape ~ as ~0 and / as ~1, up to 4096 UTF-8 bytes). Indices start at zero. Up to 32 folders. No requests sent. Path omitted."
            )
        case .missingOrAmbiguous:
            .usage(
                "Selection is missing, ambiguous or the wrong type. Each segment must identify one folder or final request. No requests sent. Path omitted."
            )
        }
    }

    static func exportLastResponse(_ report: RunReport, arguments args: Arguments) throws {
        if let output = args.value("output") {
            guard let body = report.outcomes.last(where: { $0.status != nil })?.retainedBody else {
                try? FileHandle.standardError.write(
                    contentsOf: Data(
                        "Raw response export unavailable: the last response was not retained. No raw output written.\n"
                            .utf8))
                if !report.passed,
                    let tls = report.outcomes.last(where: { $0.state == .failed })?.tlsFailure
                {
                    throw tls
                }
                throw CLIError.runtime
            }
            try args.write(body, to: output)
        }
    }

    static func requireSuccessfulRun(_ report: RunReport) throws {
        if report.cancelled || Task.isCancelled { throw CancellationError() }
        if !report.passed {
            let executed = report.outcomes.filter { $0.state != .notRun }
            for (index, outcome) in executed.enumerated() where outcome.state == .failed {
                if index + 1 < executed.count {
                    let next = executed[index + 1]
                    if next.requestID == outcome.requestID
                        && next.iteration == outcome.iteration
                        && next.attempt == outcome.attempt + 1
                    {
                        continue
                    }
                }
                if let tls = outcome.tlsFailure { throw tls }
                if let failure = outcome.failure {
                    if [
                        "invalidRequest", "invalidConfiguration", "invalidSelector",
                        "invalidBranch",
                    ].contains(failure) {
                        throw CLIError.usage("Invalid request/workflow configuration.")
                    }
                    throw CLIError.runtime
                }
            }
            throw CLIError.assertion
        }
    }
}

private enum FileRunPlan {
    case postman(PostmanFileRun)
    case native(NativeFileRun)
    var requests: [RequestDraft] {
        switch self {
        case .postman(let plan): plan.requests
        case .native(let plan): plan.requests
        }
    }
    var branching: Bool {
        switch self {
        case .postman(let plan): plan.scriptsMayChangeOrder
        case .native(let plan): plan.requests.contains { $0.postHook != nil }
        }
    }
    var title: String {
        switch self {
        case .postman(let plan):
            plan.translatesScripts ? "Postman  ·  Translated checks" : "Postman  ·  HTTP 2xx checks"
        case .native: "Rill  ·  Native checks and HTTP 2xx fallback"
        }
    }
    var policy: String {
        switch self {
        case .postman(let plan):
            plan.translatesScripts
                ? "bounded native script subset; no foreign runtime"
                : "HTTP 2xx checks; no Postman scripts"
        case .native: "native checks; unchecked responses require HTTP 2xx"
        }
    }
    func preview(
        _ args: Arguments, format: String, configuration: RunConfiguration, tlsInputsDeferred: Bool
    ) -> OfflineRunPlan {
        let origins: [Int: Set<String>]
        let sources: [String: String]
        let environment: String
        let attachments: [PostmanAttachmentSlot]
        let deferred: Set<Int>
        let dynamicOrder: Bool
        switch self {
        case .postman(let plan):
            origins = plan.plannedOrigins
            sources = plan.sourceLocations
            attachments = plan.attachmentSlots
            environment = args.value("environment-file") == nil ? "none" : "explicitFile"
            deferred = plan.deferredRequestPositions
            dynamicOrder = plan.scriptsMayChangeOrder
        case .native(let plan):
            origins = plan.plannedOrigins
            attachments = []
            sources = plan.sourceLocations
            environment =
                args.value("environment") != nil
                ? "explicitSelection" : plan.hasSelectedEnvironment ? "workspaceSelection" : "none"
            deferred = plan.deferredRequestPositions
            dynamicOrder = plan.requests.contains { $0.postHook != nil }
        }
        let steps = requests.enumerated().map { position, request in
            OfflineRunPlan.Step(
                position: position + 1, source: sources[request.id.uuidString] ?? "",
                method: request.method.rawValue,
                runtimeValidationDeferred: deferred.contains(position),
                origins: origins[position]?.sorted())
        }
        let selection =
            if args.requestSelected { "request" } else if args.folderSelected {
                "folder"
            } else if args.value("collection") != nil { "collection" } else { "entireFile" }
        return OfflineRunPlan(
            stopOnFailure: configuration.stopOnFailure, passed: attachments.allSatisfy(\.bound),
            inputFormat: format,
            selection: selection,
            environmentSource: environment, iterations: configuration.iterations,
            baseSteps: steps.count * configuration.iterations, retries: configuration.retries,
            dynamicOrder: dynamicOrder, tlsInputsDeferred: tlsInputsDeferred,
            attachments: attachments.isEmpty ? nil : attachments, steps: steps)
    }

    func run(
        configuration: RunConfiguration, timeout: Double?,
        activity: CollectionRunner.Activity?,
        exportEnvironment: CollectionRunner.EnvironmentExport?, environmentOnly: Bool
    ) async throws -> RunReport {
        switch self {
        case .postman(let plan):
            try await plan.run(
                configuration: configuration, timeout: timeout,
                activity: activity, exportEnvironment: exportEnvironment,
                environmentOnly: environmentOnly
            )
        case .native(let plan):
            try await plan.run(
                configuration: configuration, timeout: timeout,
                activity: activity, exportEnvironment: exportEnvironment
            )
        }
    }
}
