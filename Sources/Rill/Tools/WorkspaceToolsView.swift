import RillCore
import SwiftUI

struct WorkspaceToolsView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState<String> private var section = "Git"
    @ViewState<String> private var repository = ""
    @ViewState<String> private var commitMessage = ""
    @ViewState<String> private var result = ""
    @ViewState<String?> private var error: String?
    @ViewState<Bool> private var busy = false
    @ViewState<UUID> private var generation = UUID()
    @ViewState<Task<Void, Never>?> private var operation: Task<Void, Never>?
    @ViewState<WorkspaceShareServer> private var server = WorkspaceShareServer()
    @ViewState<String> private var token = ""
    @ViewState<String> private var shareURL = ""
    @ViewState<Bool> private var lan = false
    @ViewState<Int> private var port = 0
    @ViewState<String> private var pullURL = ""
    @ViewState<String> private var pluginDirectory = ""
    @ViewState<[DiscoveredPlugin]> private var plugins = []
    @ViewState<PluginTrust> private var trust = PluginTrust()
    private var transientTrust: Bool { RillPreview.isRendering || InstallationCheck.enabled }
    private var trustURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Application Support/Rill/plugin-trust.json")
    }
    private var guide: RillGuide {
        switch section {
        case "Folder sync": .folder
        case "Read-only sharing": .sharing
        case "Local extensions": .extensions
        default: .git
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                RillToolHeading(
                    title: "Workspace integrations",
                    subtitle: "Version, share and extend your local workspace.",
                    icon: "point.3.connected.trianglepath.dotted", artwork: .files, guide: guide)
                Spacer()
                if busy { ProgressView().controlSize(.small).accessibilityLabel("Working") }
                RillDialogCloseButton {
                    stop()
                    dismiss()
                }.keyboardShortcut(.cancelAction)
            }
            RillTabs(
                titles: ["Git", "Folder sync", "Read-only sharing", "Local extensions"],
                selection: $section)
            if let error { ToolProblem(message: error) }
            Group {
                switch section {
                case "Git": RillScrollView { git.disabled(busy) }
                case "Folder sync": WorkspaceFolderView()
                case "Read-only sharing": RillScrollView { sharing.disabled(busy) }
                default: extensions.disabled(busy)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if section != "Folder sync" && !result.isEmpty {
                RillScrollView {
                    VStack(alignment: .leading, spacing: RillSpacing.controls) {
                        Label("Activity", systemImage: "list.bullet.rectangle").font(.headline)
                        Text(verbatim: result).font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }.frame(height: 105).rillToolPanel()
            }
        }.padding(RillSpacing.sheet).rillSheetFrame(width: 950, height: 680).rillToolControls()
            .onDisappear { stop() }
            .onChange(of: section) { _, _ in stop() }
            .onChange(of: repository) {
                result = ""
                error = nil
            }
            .onChange(of: pluginDirectory) {
                plugins = []
                result = ""
                error = nil
            }
    }
    private var git: some View {
        VStack(alignment: .leading, spacing: 12) {
            RillNotice(
                text:
                    "Exports include URLs, headers, bodies, schemas and ordinary environment values. Review workspace.json for secrets. Keychain values and response history stay out of the export.",
                icon: "lock.doc")
            RillSection(
                title: "Repository",
                subtitle:
                    "Choose a local directory for the portable workspace. Rill runs no remote operations or automatic commits.",
                icon: "folder"
            ) {
                HStack(spacing: RillSpacing.controls) {
                    TextField("Repository directory", text: $repository).font(.body.monospaced())
                    Button("Choose…", systemImage: "folder") {
                        chooseDirectory { repository = $0.path }
                    }
                }
                HStack(spacing: RillSpacing.controls) {
                    Button("Initialize repository") {
                        perform {
                            try await WorkspaceGit.initialize(URL(fileURLWithPath: repository))
                            try Task.checkCancellation()
                            result = "Repository initialized"
                        }
                    }
                    Button("Status", systemImage: "list.bullet") {
                        perform {
                            let status = try await WorkspaceGit.status(
                                URL(fileURLWithPath: repository))
                            try Task.checkCancellation()
                            result = status.isEmpty ? "Working tree clean." : status
                        }
                    }
                    Button("Export current workspace", systemImage: "square.and.arrow.up") {
                        let workspace = store.workspace
                        let directory = URL(fileURLWithPath: repository)
                        perform {
                            try await Task.detached {
                                try WorkspaceGit.export(workspace, to: directory)
                            }.value
                            try Task.checkCancellation()
                            result =
                                "Portable workspace exported. Review workspace.json before committing."
                        }
                    }.buttonStyle(RillButtonStyle(emphasis: .primary))
                }.disabled(busy || repository.isEmpty)
            }
            RillSection(
                title: "Commit reviewed files",
                subtitle:
                    "Only workspace.json and .gitignore are included. Hooks and automatic signing are disabled.",
                icon: "arrow.triangle.branch"
            ) {
                TextField("Commit message", text: $commitMessage)
                Button("Commit reviewed files", systemImage: "checkmark") {
                    perform {
                        let message = try await WorkspaceGit.commit(
                            URL(fileURLWithPath: repository), message: commitMessage)
                        try Task.checkCancellation()
                        result = message
                    }
                }.disabled(busy || repository.isEmpty || commitMessage.isEmpty)
            }
            Spacer()
        }
    }
    private var sharing: some View {
        VStack(alignment: .leading, spacing: 12) {
            RillNotice(
                text:
                    "Review labels, hosts and URL paths before sharing. They stay visible. Rill removes credentials, profiles, history, values, bodies, schemas and hooks. Leaving this tab stops the listener.",
                icon: "lock.shield")
            RillSection(
                title: "Host a snapshot",
                subtitle:
                    "Every request needs an access token. Sharing starts on this Mac only unless you allow LAN access.",
                icon: "network"
            ) {
                SecureField("Access token (generate or paste 32–256 characters)", text: $token)
                    .disabled(!shareURL.isEmpty)
                HStack(spacing: RillSpacing.controls) {
                    Button("Generate token", systemImage: "key") {
                        do { token = try WorkspaceSharing.token() } catch {
                            self.error = error.localizedDescription
                        }
                    }.disabled(!shareURL.isEmpty)
                    CopyButton("Copy token", systemImage: "doc.on.doc") {
                        MessageClipboard.copy(token)
                    }.disabled(token.isEmpty)
                    Spacer()
                    Text("Port").foregroundStyle(.secondary)
                    TextField("Port", value: $port, format: .number).frame(
                        width: RillControlWidth.number
                    ).disabled(
                        !shareURL.isEmpty)
                    Toggle("Allow LAN (plaintext HTTP)", isOn: $lan).disabled(!shareURL.isEmpty)
                        .rillExplain("Allow LAN (plaintext HTTP)")
                }
                HStack(spacing: RillSpacing.controls) {
                    Button("Start read-only share", systemImage: "play.fill") { startSharing() }
                        .buttonStyle(RillButtonStyle(emphasis: .primary)).disabled(
                            busy || !shareURL.isEmpty || token.isEmpty)
                    Button("Stop share") {
                        perform {
                            await server.stop()
                            try Task.checkCancellation()
                            shareURL = ""
                            result = "Sharing stopped."
                        }
                    }.disabled(busy || shareURL.isEmpty)
                    Spacer()
                    if !shareURL.isEmpty {
                        Text(shareURL).font(.system(.callout, design: .monospaced)).textSelection(
                            .enabled)
                    }
                    RillToolStatus(
                        title: shareURL.isEmpty ? "Stopped" : "Listening",
                        active: !shareURL.isEmpty)
                }
            }
            RillSection(
                title: "Import a shared snapshot",
                subtitle:
                    "Enter the sender’s token above, then pull a sanitized copy into a new file.",
                icon: "square.and.arrow.down"
            ) {
                TextField("Share URL to pull", text: $pullURL)
                    .font(.system(.body, design: .monospaced))
                Button("Pull sanitized copy to a new file…") { pull() }.disabled(
                    busy || pullURL.isEmpty || token.isEmpty)
            }
            Spacer()
        }
    }
    private var extensions: some View {
        VStack(alignment: .leading, spacing: 12) {
            RillNotice(
                text:
                    "Extensions supply request templates and mock routes. Rill loads data only. Changes to the manifest or services invalidate approval. Hooks and automatic introspection stay disabled.",
                icon: "puzzlepiece.extension")
            if transientTrust {
                Text("Extension approvals last only while this preview is open.").font(.caption)
                    .foregroundStyle(.secondary)
            }
            RillSection(
                title: "Discover extensions",
                subtitle: "Choose the parent folder containing your local extensions.",
                icon: "puzzlepiece.extension"
            ) {
                HStack(spacing: RillSpacing.controls) {
                    TextField("Extension directory", text: $pluginDirectory).font(
                        .body.monospaced())
                    Button("Choose…", systemImage: "folder") {
                        chooseDirectory { pluginDirectory = $0.path }
                    }
                    Button("Discover") { discover() }
                        .buttonStyle(RillButtonStyle(emphasis: .primary))
                        .disabled(busy || pluginDirectory.isEmpty)
                }
            }
            RillScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if plugins.isEmpty {
                        RillToolEmpty(
                            title: "No extensions discovered",
                            detail:
                                "Choose a directory and discover available templates and route services.",
                            icon: "puzzlepiece.extension")
                    }
                    ForEach(plugins) { plugin in
                        let allowed = trust.allows(plugin)
                        VStack(alignment: .leading, spacing: 10) {
                            Text(
                                plugin.descriptor.name + " · " + plugin.id + " · "
                                    + plugin.descriptor.version
                            ).font(.headline)
                            HStack {
                                RillToolStatus(
                                    title: allowed ? "Enabled for this exact content" : "Disabled",
                                    active: allowed)
                                Spacer()
                                Button(allowed ? "Revoke" : "Review and enable…") {
                                    enable(plugin)
                                }.disabled(busy)
                            }
                            ForEach(plugin.descriptor.services) { service in
                                HStack(spacing: RillSpacing.controls) {
                                    Text(service.id + " · " + service.kind.rawValue).font(.caption)
                                    Spacer()
                                    if service.kind == .mockRoutes {
                                        Button("Export routes…") {
                                            exportRoutes(plugin, service: service.id)
                                        }.disabled(busy || !allowed)
                                    }
                                    if service.kind == .requestTemplate {
                                        Button("Import template") {
                                            importTemplate(plugin, service: service.id)
                                        }.disabled(busy || !allowed)
                                    }
                                }.rillControls(size: .compact)
                            }
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .rillToolPanel()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.defaultScrollAnchor(plugins.isEmpty ? .center : .topLeading, for: .alignment)
        }
    }
    private func chooseDirectory(_ selected: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { selected(url) }
    }
    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        busy = true
        error = nil
        result = ""
        operation?.cancel()
        generation = UUID()
        let id = generation
        operation = Task {
            defer {
                if generation == id {
                    busy = false
                    operation = nil
                }
            }
            do {
                try Task.checkCancellation()
                try await action()
                try Task.checkCancellation()
            } catch {
                if generation == id && !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
    private func startSharing() {
        let owner = NSApp.keyWindow
        guard (0...65535).contains(port) else {
            error = "Choose a valid port."
            return
        }
        let workspace = store.workspace
        let revision = store.syncGeneration
        let token = token
        let port = UInt16(port)
        let lan = lan
        perform {
            if lan {
                guard
                    await confirmRillActionAsync(
                        "Expose this snapshot on the LAN?",
                        message:
                            "All IPv4 interfaces will accept connections. HTTP sends the access token and retained labels and URL paths without encryption. Share only on a trusted network.",
                        action: "Start LAN Share", icon: "network", destructive: true, in: owner)
                else { return }
            }
            try Task.checkCancellation()
            guard revision == store.syncGeneration, self.token == token, self.port == Int(port),
                self.lan == lan
            else {
                error = "The snapshot or sharing settings changed. Review them and try again."
                return
            }
            let url = try await server.start(
                workspace: workspace, token: token, port: port, allowLAN: lan
            )
            try Task.checkCancellation()
            shareURL = url.absoluteString
            result =
                lan
                ? "Listening on all IPv4 interfaces; recipients use this Mac's LAN address and selected port."
                : "Loopback share started."
        }
    }
    private func pull() {
        guard let url = URL(string: pullURL) else {
            error = "Invalid share URL."
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "shared-workspace.json"
        guard panel.runModal() == .OK, let target = panel.url else { return }
        let token = token
        let allow = lan
        perform {
            try await WorkspaceSharing.pull(
                url, token: token, destination: target, allowPlaintextLAN: allow)
            try Task.checkCancellation()
            result = "Sanitized copy saved with fresh identities; no existing file was overwritten."
        }
    }
    private func discover() {
        let root = URL(fileURLWithPath: pluginDirectory)
        let trustURL = trustURL
        perform {
            let found = try await Task.detached { try PluginRegistry.discover(root) }.value
            try Task.checkCancellation()
            if !transientTrust { trust = try PluginTrust.load(trustURL) }
            plugins = found
            result =
                found.count == 1
                ? "1 extension discovered." : "\(found.count) extensions discovered."
        }
    }
    private func enable(_ plugin: DiscoveredPlugin) {
        let owner = NSApp.keyWindow
        let disabling = trust.allows(plugin)
        perform {
            if !disabling {
                guard
                    await confirmRillActionAsync(
                        "Enable this data-only extension?",
                        message:
                            "Review the manifest and JSON service files first. Approval applies only to this fingerprint.\n"
                            + plugin.fingerprint,
                        action: "Enable Reviewed Content", icon: "puzzlepiece.extension",
                        detail: plugin.id, in: owner)
                else { return }
            }
            try Task.checkCancellation()
            guard disabling == trust.allows(plugin),
                plugins.contains(where: {
                    $0.id == plugin.id && $0.fingerprint == plugin.fingerprint
                })
            else { return }
            var updated = trust
            if disabling { updated.disable(plugin.id) } else { updated.enable(plugin) }
            if !transientTrust { try updated.save(trustURL) }
            trust = updated
            result = disabling ? "Extension approval revoked." : "Reviewed extension enabled."
        }
    }
    private func importTemplate(_ plugin: DiscoveredPlugin, service: String) {
        let registry = PluginRegistry(
            plugins: plugins, trust: trust, context: PluginContext(workspace: store.workspace))
        perform {
            let request = try await Task.detached {
                try registry.request(plugin: plugin.id, service: service)
            }.value
            try Task.checkCancellation()
            _ = await store.importCommand(
                CommandImport(
                    request: request,
                    warnings: ["Trusted template imported; hooks remain disabled."]))
        }
    }
    private func exportRoutes(_ plugin: DiscoveredPlugin, service: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "mock-routes.json"
        guard panel.runModal() == .OK, let target = panel.url else { return }
        let registry = PluginRegistry(
            plugins: plugins, trust: trust, context: PluginContext(workspace: store.workspace))
        perform {
            let routes = try await Task.detached {
                try registry.mockRoutes(plugin: plugin.id, service: service)
            }.value
            try Task.checkCancellation()
            try WorkspaceFile.writeNew(MockRouteFile.encode(routes), to: target)
            result = "Validated routes exported; open them in API tools or mock-serve."
        }
    }
    private func stop() {
        generation = UUID()
        let id = generation
        operation?.cancel()
        operation = nil
        result = ""
        error = nil
        token = ""
        lan = false
        busy = true
        Task {
            await server.stop()
            if generation == id {
                shareURL = ""
                busy = false
            }
        }
    }
}
