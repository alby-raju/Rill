import SwiftUI

/// Ordered workspace destinations shared by the catalog, Search Rill and the macOS Workspace menu.
struct WorkspaceTool: Identifiable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    let example: String
    var aliases: [String] = []
    var requiresRequest = false
    var shortcut: KeyboardShortcut?
    let open: @MainActor (WorkbenchStore) -> Void

    @MainActor func isAvailable(in store: WorkbenchStore) -> Bool {
        store.canEdit && (!requiresRequest || store.selected != nil)
    }

    struct Group: Identifiable {
        let title: String
        let tools: [WorkspaceTool]
        var id: String { title }
        var tint: Color = RillPalette.accent
    }

    @MainActor static let groups: [Group] = [
        Group(
            title: "Request setup",
            tools: [
                WorkspaceTool(
                    id: "openEnvironments", title: "Environments",
                    detail: "Manage shared variables and inheritance.",
                    icon: "square.stack.3d.up",
                    example:
                        "Save a test server address as baseUrl. Use {{baseUrl}} in your requests to switch servers in one place.",
                    shortcut: KeyboardShortcut("e", modifiers: [.command, .shift])
                ) { $0.showEnvironments = true },
                WorkspaceTool(
                    id: "openAuthenticationAndSecrets", title: "Authentication and Secrets",
                    detail: "Manage reusable credentials, OAuth and Keychain secrets.",
                    icon: "key.horizontal",
                    example:
                        "Save a token as a named secret, then choose it in an authentication profile to reuse it across requests."
                ) { $0.showAuthentication = true },
                WorkspaceTool(
                    id: "openTLSProfiles", title: "TLS Profiles",
                    detail: "Configure HTTPS certificate trust and client identities.",
                    icon: "lock.shield",
                    example:
                        "For an internal test server, create a profile with the certificate authority your team provides. Select it in Auth.",
                    aliases: ["mTLS", "SSL", "client certificate", "CA certificate"]
                ) { $0.showTLS = true },
            ]),
        Group(
            title: "Sessions and testing",
            tools: [
                WorkspaceTool(
                    id: "openResponseHistory", title: "Response History",
                    detail: "Inspect captured responses and compare JSON snapshots.",
                    icon: "clock.arrow.circlepath",
                    example:
                        "Send a request twice, then compare the replies to see which values changed."
                ) { $0.showHistory = true },
                WorkspaceTool(
                    id: "openCookieManager", title: "Cookie Manager",
                    detail: "Inspect and remove cookies collected in this session.",
                    icon: "tray.full",
                    example:
                        "After a login request, filter by domain to see which cookies the server set. Values stay hidden until you reveal them.",
                    aliases: ["cookies"]
                ) { $0.showCookies = true },
                WorkspaceTool(
                    id: "openLocalMocks", title: "Local Mocks",
                    detail: "Save mock projects, match requests and inspect calls.",
                    icon: "server.rack",
                    example:
                        "Create a GET /orders route and give it a sample response to test your app before the real API is ready.",
                    aliases: ["mock server", "mock API"]
                ) { $0.showMocks = true },
                WorkspaceTool(
                    id: "openAskRill", title: "Ask Rill",
                    detail: "Ask AI to explain, edit and test your API.",
                    icon: "sparkles",
                    example:
                        "Try asking what a response means. Choose Local tools to inspect a request without an AI provider.",
                    aliases: ["Apple Intelligence", "Gemini", "OpenAI", "IBM Bob"],
                    shortcut: KeyboardShortcut("j", modifiers: [.command, .shift])
                ) { $0.openAgentHome() },
                WorkspaceTool(
                    id: "openCollectionRunner", title: "Collection Runner",
                    detail: "Run collections, environment matrices and load tests.",
                    icon: "play.rectangle",
                    example:
                        "Choose a collection and start with one iteration. Check the environment first because the runner sends real requests."
                ) { $0.showRunner = true },
                WorkspaceTool(
                    id: "openAPIDefinitionsAndTools", title: "API Definitions and Tools",
                    detail:
                        "Import OpenAPI definitions, validate schemas, create mocks and inspect responses.",
                    icon: "doc.text.magnifyingglass",
                    example:
                        "Load an OpenAPI document to see the available operations and create a request from one of them.",
                    aliases: [
                        "test an API spec", "Swagger", "OpenAPI", "import spec", "API explorer",
                        "application URL", "localhost", "OpenShift", "paste spec", "import API",
                        "API docs",
                    ]
                ) { $0.showAPITools = true },
                WorkspaceTool(
                    id: "connectAssistants", title: "AI assistants",
                    detail: "Choose an AI provider in Rill or connect another app for API testing.",
                    icon: "bubble.left.and.text.bubble.right",
                    example:
                        "Open the test folder in Bob Shell or ChatGPT desktop and give the assistant your application URL.",
                    aliases: [
                        "MCP", "Codex", "ChatGPT", "Bob Shell", "assistant setup", "connect AI",
                    ]
                ) { $0.showMCPSetup = true },
            ],
            tint: Color(
                nsColor: RillSyntax.adaptive(dark: (0.39, 0.79, 0.88), light: (0.03, 0.41, 0.53)))),
        Group(
            title: "Protocols",
            tools: [
                WorkspaceTool(
                    id: "openLiveProtocols", title: "Live Protocols",
                    detail:
                        "Use the selected request with WebSocket, SSE or GraphQL subscriptions.",
                    icon: "waveform.path",
                    example:
                        "Select a request for an event feed, then choose server-sent events to watch updates arrive.",
                    aliases: ["server sent events", "server-sent events"],
                    requiresRequest: true
                ) { $0.showLiveStreams = true },
                WorkspaceTool(
                    id: "openGRPC", title: "gRPC",
                    detail: "Discover services and call Protobuf methods.",
                    icon: "point.3.connected.trianglepath.dotted",
                    example:
                        "Load a .proto file or ask a server for its available methods using reflection."
                ) { $0.showGRPC = true },
                WorkspaceTool(
                    id: "openMessageBrokers", title: "Message Brokers",
                    detail: "Connect to MQTT, AMQP and Kafka.",
                    icon: "antenna.radiowaves.left.and.right",
                    example:
                        "Subscribe to an MQTT test topic before publishing a sample message to it."
                ) { $0.showBrokers = true },
            ], tint: .blue),
        Group(
            title: "Files and integrations",
            tools: [
                WorkspaceTool(
                    id: "openImportRillWorkspace", title: "Import Rill Workspace",
                    detail: "Preview and import a workspace file.",
                    icon: "square.and.arrow.down",
                    example:
                        "Choose a workspace file and review the proposed changes before applying them."
                ) { $0.importWorkspace() },
                WorkspaceTool(
                    id: "openExportRillWorkspace", title: "Export Rill Workspace",
                    detail: "Save a portable workspace file.",
                    icon: "square.and.arrow.up",
                    example:
                        "Use this to share requests with a teammate. Check URLs, bodies and environment values for sensitive data first."
                ) { $0.exportWorkspace() },
                WorkspaceTool(
                    id: "openWorkspaceIntegrations", title: "Workspace Integrations",
                    detail: "Use Git, folder sync, read-only sharing and local extensions.",
                    icon: "point.3.connected.trianglepath.dotted",
                    example:
                        "Use a local Git repository to compare a workspace export with a previous revision."
                ) { $0.showWorkspaceTools = true },
                WorkspaceTool(
                    id: "openCreateBackup", title: "Create Backup",
                    detail: "Save a local backup of workspace data.",
                    icon: "archivebox",
                    example:
                        "Take a backup before a large import. Choose Include Drafts if you also need unsaved edits."
                ) { $0.createBackup() },
                WorkspaceTool(
                    id: "openRestoreBackup", title: "Restore Backup",
                    detail: "Review a backup before replacing workspace data.",
                    icon: "arrow.counterclockwise",
                    example:
                        "Choose a backup and review the changes. Back up your current work before replacing it."
                ) { $0.restoreBackup() },
            ], tint: .orange),
    ]

    func matchesName(_ query: String) -> Bool {
        title.localizedCaseInsensitiveContains(query)
            || aliases.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || matchesName(query) || detail.localizedCaseInsensitiveContains(query)
    }

    @MainActor static func search(_ query: String) -> [WorkspaceTool] {
        let tools = groups.flatMap(\.tools)
        guard !query.isEmpty else { return tools }
        return tools.filter { $0.matchesName(query) }
            + tools.filter { !$0.matchesName(query) && $0.matches(query) }
    }
}

struct WorkspaceToolsBrowser: View {
    @AppStorage(ExplanationShortcut.learnedKey) private var learned = false
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState<String> private var filter = ""
    @ViewState<String> private var category = "All"
    @FocusState private var searchFocused: Bool
    let select: (WorkspaceTool) -> Void

    private var groups: [WorkspaceTool.Group] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return WorkspaceTool.groups.compactMap { group in
            guard category == "All" || category == group.title else { return nil }
            let matches =
                group.title.localizedCaseInsensitiveContains(query)
                ? group.tools : group.tools.filter { $0.matches(query) }
            return matches.isEmpty
                ? nil : WorkspaceTool.Group(title: group.title, tools: matches, tint: group.tint)
        }
    }

    var body: some View {
        let matches = groups
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                RillToolHeading(
                    title: "Workspace tools",
                    subtitle: learned
                        ? "Find settings, sessions, protocol workbenches and workspace files."
                        : "Hold ⌥ Option and click a tool to see what it does.",
                    icon: "square.grid.2x2", artwork: .workspace, guide: .tools)
                Spacer()
                RillDialogCloseButton { dismiss() }.keyboardShortcut(.cancelAction)
            }
            search(resultCount: matches.reduce(0) { $0 + $1.tools.count })
            RillTabs(
                titles: ["All"] + WorkspaceTool.groups.map(\.title), selection: $category)
            if matches.isEmpty {
                RillToolEmpty(
                    title: "No matching tools",
                    detail: "Try another search or choose All to search every category.",
                    icon: "magnifyingglass"
                ).rillToolPanel()
            } else {
                RillScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(matches) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(group.title).font(.headline)
                                    Text(group.tools.count.formatted())
                                        .font(.caption.monospacedDigit()).foregroundStyle(
                                            .secondary)
                                }.padding(.leading, 4)
                                    .accessibilityAddTraits(.isHeader)
                                VStack(spacing: 0) {
                                    ForEach(group.tools) { tool in
                                        if tool.id != group.tools.first?.id {
                                            Divider().padding(.leading, 49).padding(.trailing, 10)
                                        }
                                        toolRow(tool, tint: group.tint)
                                    }
                                }
                                .padding(5).rillToolPanel()
                            }
                        }
                    }.padding(.trailing, 4)
                }.id(category)
            }
        }.padding(RillSpacing.sheet).frame(width: 650, height: 575).rillToolControls()
            .onAppear { searchFocused = true }
            .onDisappear {
                category = "All"
                filter = ""
            }
    }

    private func search(resultCount: Int) -> some View {
        RillSearchField(
            "Filter tools", text: $filter, focus: $searchFocused,
            status: filter.isEmpty ? nil : resultCount == 1 ? "1 result" : "\(resultCount) results")
    }

    private func toolRow(_ tool: WorkspaceTool, tint: Color) -> some View {
        let needsRequest = tool.requiresRequest && store.selected == nil
        return Button {
            select(tool)
        } label: {
            HStack(spacing: 12) {
                RillToolIcon(icon: tool.icon, side: 30, tint: tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    ExplainableToolTitle(title: tool.title)
                    Text(needsRequest ? "Select a request in the Workbench first." : tool.detail)
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if let shortcut = tool.shortcut, shortcut.modifiers == [.command, .shift] {
                    Text("⇧⌘" + String(shortcut.key.character).uppercased())
                        .font(.callout.monospaced()).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.caption)
                    .foregroundStyle(.tertiary).accessibilityHidden(true)
            }.contentShape(Rectangle())
        }
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .row))
        .disabled(!tool.isAvailable(in: store))
        .rillExplainTool(tool.title, detail: tool.detail, example: tool.example)
    }
}
