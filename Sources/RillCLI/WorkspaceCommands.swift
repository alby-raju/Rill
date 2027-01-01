import Foundation
import RillCore

extension RillCLI {
    private static func importedSpaceMetadata(_ input: String?) throws
        -> WorkspaceMetadataSelection?
    {
        guard let input else { return nil }
        if input == "all" { return .all }
        if input == "none" { return WorkspaceMetadataSelection() }
        var fields = WorkspaceMetadataSelection()
        for field in input.split(separator: ",", omittingEmptySubsequences: false) {
            switch field {
            case "name": fields.insert(.name)
            case "icon": fields.insert(.icon)
            case "color": fields.insert(.color)
            default: throw CLIError.usage("--space-metadata takes name,icon,color, all, or none.")
            }
        }
        return fields
    }

    static func workspaceCommand(_ args: Arguments) async throws {
        let commands: Set<String> = [
            "list", "search", "run-request", "run-collection", "run-folder", "backup", "restore",
            "diagnostics", "collection-import", "openapi-list", "openapi-import", "openapi-refresh",
            "contract-check", "perf", "history-diff", "git-status", "git-init", "git-commit",
            "plugins", "plugin-enable", "plugin-disable", "plugin-template", "oauth-client",
            "share-serve",
        ]
        guard commands.contains(args.command) else {
            throw CLIError.usage("Unknown command; use --help.")
        }
        let session = WorkspaceSession(url: args.workspaceURL)
        let needsCredentials =
            (args.flags.contains("apply")
                && [
                    "restore", "collection-import", "openapi-import", "openapi-refresh",
                    "plugin-template",
                ].contains(args.command))
            || args.command == "oauth-client"
        let workspace: Workspace
        var planID: String?
        var runData: Data?
        if Arguments.savedCommands.contains(args.command) || args.command == "perf" {
            // Select and check the same bounded snapshot before any credential lookup.
            let data: Data
            do {
                data = try BoundedFileInput.read(
                    args.workspaceURL, limit: ResourceLimits.workspaceBytes)
            } catch is CancellationError { throw CancellationError() } catch {
                throw CLIError.usage(
                    "Could not read the workspace. Check --workspace FILE. No requests sent.")
            }
            runData = data
            planID = try args.checkedPlanID(for: data)
            workspace = try WorkspaceFile.decode(data)
        } else if needsCredentials {
            workspace = try await session.open()
        } else if !FileManager.default.fileExists(atPath: args.workspaceURL.path)
            && ["plugins", "plugin-enable", "plugin-disable", "git-init", "git-status"].contains(
                args.command)
        {
            workspace = Workspace()
        } else {
            guard FileManager.default.fileExists(atPath: args.workspaceURL.path) else {
                throw CLIError.usage("Workspace file is missing; use init or --workspace.")
            }
            workspace = try WorkspaceFile.load(from: args.workspaceURL)
        }
        let environment = try args.environment(workspace)
        func preparedRequests(_ drafts: [RequestDraft]) async throws -> [RequestDraft] {
            guard let runData else { throw WorkspaceError.unavailable }
            do {
                return try await session.credentialsForRun(drafts, matching: runData)
            } catch WorkspaceError.conflict {
                throw CLIError.usage(
                    "Workspace changed before credential access. Review again. No requests sent.")
            }
        }
        var resolver: NamedSecretResolver {
            NamedSecretResolver(catalog: workspace.namedSecrets ?? [])
        }
        switch args.command {
        case "list", "search":
            struct Item: Encodable { let kind: String, id: UUID, name: String }
            let term = args.command == "search" ? try args.operand() : ""
            let requests = workspace.requests.filter {
                term.isEmpty || $0.name.localizedCaseInsensitiveContains(term)
                    || $0.url.localizedCaseInsensitiveContains(term)
            }.map { Item(kind: "request", id: $0.id, name: $0.name) }
            let collections = workspace.collections.filter {
                term.isEmpty || $0.name.localizedCaseInsensitiveContains(term)
            }.map { Item(kind: "collection", id: $0.id, name: $0.name) }
            try args.json(collections + requests)
        case "run-request", "contract-check", "run-collection", "run-folder":
            let requests: [RequestDraft]
            let runTitle: String
            let target: RunReproduction.Target
            if args.command == "run-request" || args.command == "contract-check" {
                let request = try args.request(args.operand(), in: workspace)
                if args.command == "contract-check", request.apiLink?.checkContract != true {
                    throw CLIError.usage(
                        "Select a contract-linked request with contract checks enabled.")
                }
                requests = [request]
                runTitle = request.name
                target =
                    args.command == "contract-check"
                    ? .contractCheck(request.id) : .request(request.id)
            } else if args.flags.contains("all-saved") {
                target = .collection(nil)
                runTitle = "All saved requests"
                requests = try workspace.requests.map {
                    try args.transport($0, workspace: workspace)
                }
            } else {
                let selection = try args.operand()
                let matches = workspace.collections.filter {
                    $0.id.uuidString == selection || $0.name == selection
                }
                guard matches.count == 1 else {
                    throw CLIError.usage("Collection is missing or ambiguous.")
                }
                runTitle = matches[0].name
                target =
                    args.command == "run-folder"
                    ? .folder(matches[0].id) : .collection(matches[0].id)
                requests = try workspace.requests.filter { $0.collectionID == matches[0].id }.map {
                    try args.transport($0, workspace: workspace)
                }
            }
            planID = try args.reviewablePlan(planID, for: requests)
            var config = try args.savedRunConfiguration()
            if planID != nil {
                // A reviewed run defaults to at most one attempt per selected step.
                // A larger budget for a branching workflow must be explicit in both calls.
                guard !requests.isEmpty else {
                    throw CLIError.usage(
                        "The selection is empty. Choose a nonempty collection. No requests sent.")
                }
                if args.value("execution-limit") == nil {
                    config.executionLimit = min(requests.count, config.executionLimit)
                }
            }
            if args.flags.contains("dry-run") {
                return try previewSavedRun(
                    args, requests: requests, workspace: workspace,
                    environment: environment, configuration: config, planID: planID)
            }
            let selected = try await preparedRequests(requests)
            let report = try await CollectionRunner.run(
                requests: selected, environment: environment,
                configuration: config,
                profiles: workspace.authProfiles ?? [], secrets: resolver,
                tlsProfiles: workspace.tlsProfiles ?? [],
                definitions: workspace.apiDefinitions ?? [],
                activity: args.activity(requests, config))
            var reproduction = RunReproduction(
                target: target, configuration: config, environmentID: environment?.id,
                savedRequests: args.value("report-format") == "html" ? workspace.requests : [])
            if args.value("server") != nil { reproduction.inputs.insert(.server) }
            if args.value("tls") != nil { reproduction.tlsProfileID = requests.first?.tlsProfileID }
            if args.value("auth-profile") != nil {
                reproduction.authProfileID = requests.first?.authProfileID
            }
            reproduction.reviewTLS = args.flags.contains("allow-insecure")
            try await reports(report, arguments: args, reproduction: reproduction)
            try exportLastResponse(report, arguments: args)
            if args.flags.contains("json") {
                try args.json([
                    "passed": report.passed, "cancelled": report.cancelled,
                    "exhausted": report.exhausted,
                ])
            } else {
                try args.text(
                    RunConsole.render(
                        report, requests: requests, title: runTitle,
                        detail: args.flags.contains("detail"), color: args.color,
                        live: args.liveProgress))
            }
            try requireSuccessfulRun(report)
        case "perf":
            let request = try args.request(args.operand(), in: workspace)
            planID = try args.reviewablePlan(planID, for: [request])
            var config = LoadConfiguration()
            config.count = try args.integer("count", default: 10)
            config.concurrency = try args.integer("concurrency", default: 1)
            config.rampMilliseconds = try args.integer("ramp", default: 0)
            if args.flags.contains("dry-run") {
                return try previewSavedRun(
                    args, requests: [request], workspace: workspace,
                    environment: environment, load: config, planID: planID)
            }
            guard let selected = try await preparedRequests([request]).first else {
                throw WorkspaceError.invalidStructure
            }
            let report = try await LoadRunner.run(
                request: selected, environment: environment,
                configuration: config,
                profiles: workspace.authProfiles ?? [], secrets: resolver,
                tlsProfiles: workspace.tlsProfiles ?? [],
                definitions: workspace.apiDefinitions ?? [])
            if args.flags.contains("json") {
                try args.json(report)
            } else {
                try args.text(
                    RunConsole.renderLoad(
                        report, title: request.name, detail: args.flags.contains("detail"),
                        color: args.color))
            }
            if report.cancelled { throw CancellationError() }
            if !report.passed { throw CLIError.assertion }
        case "backup":
            try args.write(
                WorkspaceBackup.encode(workspace: workspace, editor: nil),
                to: args.required("output"))
        case "restore":
            let contents = try WorkspaceBackup.load(from: URL(fileURLWithPath: args.operand()))
            guard args.flags.contains("apply") else {
                try args.text(
                    "Validated backup. --apply restores it and retains a pre-restore backup; auth credentials are not restored."
                )
                return
            }
            let retained = args.workspaceURL.deletingLastPathComponent().appendingPathComponent(
                "pre-restore-" + UUID().uuidString + ".rillbackup")
            _ = try await session.restore(contents, retainingPreviousAt: retained, editor: nil)
            try args.text("Restore committed; previous metadata retained")
        case "diagnostics":
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            try args.write(
                encoder.encode(
                    SupportDiagnostics(workspace: workspace, persistence: .saved, lastFailure: nil)),
                to: args.required("output"))
        case "collection-import":
            let url = try URL(fileURLWithPath: args.operand())
            let format = args.value("format") ?? "native"
            if format == "native" {
                let plan = try WorkspaceImportPlan(
                    incoming: WorkspaceFile.load(from: url), current: workspace)
                try args.json([
                    "requests": plan.preview.requests, "collections": plan.preview.collections,
                    "environments": plan.preview.environments,
                ])
                if args.flags.contains("apply") {
                    _ = try await session.applyImport(plan, current: workspace)
                }
            } else {
                var incoming: ForeignWorkspaceImport
                if format == "har" {
                    let entries = try HARImporter.parse(
                        BoundedFileInput.read(url, limit: 32 * 1024 * 1024))
                    var imported = Workspace()
                    imported.requests = entries.map(\.request)
                    incoming = ForeignWorkspaceImport(
                        workspace: imported, warnings: Set(entries.flatMap(\.warnings)).sorted())
                } else {
                    let selected: ForeignImportFormat
                    switch format {
                    case "postman": selected = .postman
                    case "insomnia": selected = .insomnia
                    case "bruno": selected = .bruno
                    case "httpie": selected = .httpieDesktop
                    default: throw CLIError.usage("Unknown import format.")
                    }
                    do {
                        incoming = try selected.load(from: url)
                    } catch let error as HTTPieDesktopImportError {
                        throw CLIError.usage(error.localizedDescription)
                    } catch is PostmanImportError where format == "httpie" {
                        throw CLIError.usage(
                            "Unsupported HTTPie URL, method, credentials, headers or body. No data was applied."
                        )
                    } catch is CommandError where format == "httpie" {
                        throw CLIError.usage(
                            "Invalid HTTPie URL, file reference or conflicting headers. No data was applied."
                        )
                    }
                }
                if args.flags.contains("save-drafts") {
                    incoming.workspace.requests.append(contentsOf: incoming.drafts)
                    incoming.drafts.removeAll()
                }
                let plan = try ForeignImportPlan(
                    incoming, current: workspace,
                    metadata: importedSpaceMetadata(args.value("space-metadata")))
                var preview = [
                    "requests": plan.preview.requests, "collections": plan.preview.collections,
                    "secretDescriptors": plan.preview.secretDescriptors,
                ]
                if format == "httpie" { preview["drafts"] = plan.drafts.count }
                try args.json(preview)
                if args.flags.contains("apply") {
                    if plan.drafts.isEmpty {
                        _ = try await session.applyForeignImport(plan, current: workspace)
                    } else {
                        let target = args.workspaceURL
                        let sidecar =
                            target.lastPathComponent == "workspace.json"
                            ? target.deletingLastPathComponent().appendingPathComponent(
                                "editor-session.json")
                            : target.appendingPathExtension("editor-session.json")
                        guard sidecar.resolvingSymlinksInPath() != url.resolvingSymlinksInPath()
                        else {
                            throw CLIError.usage(
                                "Choose an import file outside the editor checkpoint.")
                        }
                        let checkpoint = EditorSessionPersistence(url: sidecar)
                        let previous = try await checkpoint.open(in: workspace)
                        _ = try await session.applyForeignImport(
                            plan, current: workspace, editor: previous, checkpoint: checkpoint)
                    }
                }
            }
        case "openapi-list":
            struct Source: Encodable { let id: UUID, title: String, operations: Int }
            try args.json(
                try (workspace.apiDefinitions ?? []).map {
                    Source(
                        id: $0.id, title: $0.title,
                        operations: try APIDefinitionLoader.parse(
                            $0.snapshot, location: $0.location, sourceID: $0.id
                        ).operations.count)
                })
        case "openapi-import", "openapi-refresh":
            let sourceID: UUID?
            let location: String
            if args.command == "openapi-refresh" {
                guard let id = UUID(uuidString: try args.operand()),
                    let saved = workspace.apiDefinitions?.first(where: { $0.id == id })
                else { throw CLIError.usage("Definition source ID is missing.") }
                sourceID = id
                location = args.value("source") ?? saved.location
            } else {
                sourceID = nil
                location = try args.operand()
            }
            let definition = try await loadDefinition(location)
            let plan = try APIImportPlan(definition, current: workspace, refreshing: sourceID)
            try args.json(
                Dictionary(grouping: plan.changes, by: { $0.state.rawValue }).mapValues(\.count))
            if args.flags.contains("apply") {
                _ = try await session.applyAPIPlan(plan, current: workspace)
            }
        case "history-diff":
            let entries = try await ExchangeHistory(
                url: args.workspaceURL.deletingLastPathComponent().appendingPathComponent(
                    "exchange-history.json")
            ).open()
            guard let first = entries.first(where: { $0.id.uuidString == (try? args.operand()) }),
                let second = entries.first(where: { $0.id.uuidString == (try? args.operand(1)) })
            else { throw CLIError.usage("History entries are missing.") }
            let result = try ResponseComparator.compare(first, second)
            try args.json([
                "differences": result.differences.count, "limited": result.limited ? 1 : 0,
            ])
            if args.flags.contains("show-messages") { try args.text(result.text) }
        case "git-init":
            try await WorkspaceGit.initialize(URL(fileURLWithPath: args.required("repo")))
            try args.text("Workspace repository initialized")
        case "git-status":
            try args.text(await WorkspaceGit.status(URL(fileURLWithPath: args.required("repo"))))
        case "git-commit":
            let directory = try URL(fileURLWithPath: args.required("repo"))
            try WorkspaceGit.export(workspace, to: directory)
            try args.text(await WorkspaceGit.commit(directory, message: args.required("message")))
        case "plugins", "plugin-enable", "plugin-disable", "plugin-template":
            try await pluginCommand(args, workspace: workspace, session: session)
        case "oauth-client":
            let config = try OAuthOptions.storedConfiguration(args)
            let name = try args.required("save-secret")
            let token = try await OAuthClient.acquire(
                configuration: config, secrets: resolver, tokenTrust: OAuthOptions.tokenTrust(args))
            try Task.checkCancellation()
            var updated = workspace
            let descriptor =
                workspace.namedSecrets?.first(where: { $0.name == name }) ?? NamedSecret(name: name)
            if !(updated.namedSecrets ?? []).contains(where: { $0.id == descriptor.id }) {
                updated.namedSecrets = (updated.namedSecrets ?? []) + [descriptor]
                try await session.save(updated)
            }
            try await NamedSecretVault().set(token.accessToken, for: descriptor)
            if args.flags.contains("json") {
                struct Receipt: Encodable {
                    let schemaVersion = 1
                    let stored = true
                    let expiresAt: String?
                }
                try args.json(Receipt(expiresAt: token.expiresAt?.ISO8601Format()))
            } else {
                try args.text("Token acquired and stored in Keychain. Value omitted.")
            }
        case "share-serve":
            let path = try args.required("token-file")
            let tokenURL = URL(fileURLWithPath: path)
            let token: String
            if FileManager.default.fileExists(atPath: path) {
                token = try tokenFromFile(path)
            } else {
                token = try WorkspaceSharing.token()
                try WorkspaceFile.writeNew(Data(token.utf8), to: tokenURL)
            }
            let port = try args.integer("port", default: 0)
            guard (0...65535).contains(port) else { throw CLIError.usage("Invalid port.") }
            let server = WorkspaceShareServer()
            let url = try await server.start(
                workspace: workspace, token: token, port: UInt16(port),
                allowLAN: args.flags.contains("allow-lan"))
            try args.text(url.absoluteString)
            if args.flags.contains("allow-lan") {
                try args.text(
                    "Listening on all IPv4 interfaces. HTTP/token traffic is plaintext; labels and URL paths remain visible."
                )
            }
            do { try await waitForCancellation() } catch {
                await server.stop()
                throw error
            }
        default: throw CLIError.usage("Unknown command.")
        }
    }
    static func loadDefinition(_ location: String) async throws -> APIDefinition {
        do {
            if location.hasPrefix("https://") || location.hasPrefix("http://") {
                return try await APIDefinitionLoader.fetch(location)
            }
            let url = URL(fileURLWithPath: location).standardizedFileURL
            return try APIDefinitionLoader.parse(
                BoundedFileInput.read(url, limit: 8 * 1024 * 1024), location: url.path)
        } catch is SchemaError {
            throw CLIError.usage(
                "Invalid or unsupported OpenAPI/Swagger definition. Supply an OpenAPI 3.x or Swagger 2.0 JSON/YAML document within supported limits; source content omitted."
            )
        } catch is ComparisonError {
            throw CLIError.usage(
                "Could not parse an OpenAPI/Swagger JSON document within supported limits; source content omitted."
            )
        } catch is YAMLImportError {
            throw CLIError.usage(
                "Could not parse an OpenAPI/Swagger JSON/YAML document within supported limits; source content omitted."
            )
        }
    }

    static func reports(
        _ report: RunReport, arguments args: Arguments, reproduction: RunReproduction
    ) async throws {
        var primary: (String, RunReportFormat)?
        if args.flags.contains("evidence") {
            var output = try RunReportExporter.evidence(report)
            output.append(10)
            try FileHandle.standardError.write(contentsOf: output)
        }
        if let destination = args.value("report"), args.value("report-format") != "recipe" {
            let format: RunReportFormat
            switch args.value("report-format") ?? "json" {
            case "json": format = .json
            case "markdown": format = .markdown
            case "junit": format = .junit
            case "html": format = .html
            case "ndjson": format = .ndjson
            default: throw CLIError.usage("Unknown report format.")
            }
            primary = (destination, format)
        }
        let destination = primary
        // A bounded report flush has its own cancellation context so an interrupted run can
        // still write its explicitly requested cancelled outcome without restarting traffic.
        try await Task.detached {
            if args.value("report-format") == "recipe", let path = args.value("report") {
                try args.write(reproduction.recipe(for: report), to: path)
            } else if let (path, format) = destination {
                try RunReportExporter.writeReport(
                    report, format: format, to: args.outputDestination(path),
                    overwrite: args.flags.contains("overwrite"), reproduction: reproduction)
            }
            if let directory = args.value("allure") {
                let root = URL(fileURLWithPath: directory)
                try RunReportExporter.forEachAllureResult(report) { name, data in
                    try args.write(data, to: root.appendingPathComponent(name).path)
                }
            }
        }.value
    }
    static func tokenFromFile(_ path: String) throws -> String {
        guard
            let value = String(
                data: try BoundedFileInput.read(URL(fileURLWithPath: path), limit: 4096),
                encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
            WorkspaceSharing.validToken(value)
        else { throw CLIError.usage("Invalid token file.") }
        return value
    }
    static func pluginCommand(_ args: Arguments, workspace: Workspace, session: WorkspaceSession)
        async throws
    {
        let trustURL = URL(
            fileURLWithPath: args.value("trust-file")
                ?? args.workspaceURL.deletingLastPathComponent().appendingPathComponent(
                    "plugin-trust.json"
                ).path)
        var trust = try PluginTrust.load(trustURL)
        if args.command == "plugin-disable" {
            guard args.flags.contains("apply") else {
                throw CLIError.usage("Use --apply to revoke this local trust grant.")
            }
            // Older automation shares enable/disable arguments. Revocation must still
            // work if the extension was removed or its manifest is unreadable.
            if args.value("plugins-dir") != nil && !args.quiet {
                try FileHandle.standardError.write(
                    contentsOf: Data(
                        "Revoking trust by ID. The plugin directory is not needed.\n".utf8))
            }
            trust.disable(try args.operand())
            try trust.save(trustURL)
            return
        }
        let plugins = try PluginRegistry.discover(
            URL(fileURLWithPath: args.required("plugins-dir")))
        if args.command == "plugins" {
            struct Item: Encodable {
                let id: String, name: String, version: String
                let enabled: Bool
                let services: [PluginService]
            }
            try args.json(
                plugins.map {
                    Item(
                        id: $0.id, name: $0.descriptor.name, version: $0.descriptor.version,
                        enabled: trust.allows($0), services: $0.descriptor.services)
                })
            return
        }
        if args.command == "plugin-enable" {
            guard args.flags.contains("apply"),
                let selected = plugins.first(where: { $0.id == (try? args.operand()) })
            else {
                throw CLIError.usage(
                    "Select a discovered plugin and use --apply after reviewing its files.")
            }
            trust.enable(selected)
            try trust.save(trustURL)
            return
        }
        guard args.flags.contains("apply") else {
            throw CLIError.usage("Use --apply to insert the trusted template.")
        }
        let registry = PluginRegistry(
            plugins: plugins, trust: trust, context: PluginContext(workspace: workspace))
        let request = try registry.request(
            plugin: args.required("plugin"), service: args.required("service"))
        _ = try await session.importRequest(request, current: workspace)
    }
}
