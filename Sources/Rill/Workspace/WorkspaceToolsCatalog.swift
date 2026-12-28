import SwiftUI

/// Ordered workspace destinations shared by the tools browser and the macOS Workspace menu.
struct WorkspaceTool: Identifiable {
    let id: String
    let title: String
    let detail: String
    let icon: String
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
    }

    @MainActor static let groups: [Group] = [
        Group(
            title: "Request setup",
            tools: [
                WorkspaceTool(
                    id: "openEnvironments", title: "Environments",
                    detail: "Manage shared variables and inheritance.",
                    icon: "square.stack.3d.up",
                    shortcut: KeyboardShortcut("e", modifiers: [.command, .shift])
                ) { $0.showEnvironments = true },
                WorkspaceTool(
                    id: "openAuthenticationAndSecrets", title: "Authentication and Secrets",
                    detail: "Manage reusable credentials and Keychain values.",
                    icon: "key.horizontal"
                ) { $0.showAuthentication = true },
                WorkspaceTool(
                    id: "openTLSProfiles", title: "TLS Profiles",
                    detail: "Configure certificate trust and client identities.",
                    icon: "lock.shield"
                ) { $0.showTLS = true },
            ]),
        Group(
            title: "Sessions and testing",
            tools: [
                WorkspaceTool(
                    id: "openResponseHistory", title: "Response History",
                    detail: "Inspect captured responses and compare JSON snapshots.",
                    icon: "clock.arrow.circlepath"
                ) { $0.showHistory = true },
                WorkspaceTool(
                    id: "openCookieManager", title: "Cookie Manager",
                    detail: "Inspect and remove cookies collected in this session.",
                    icon: "tray.full"
                ) { $0.showCookies = true },
                WorkspaceTool(
                    id: "openLocalMocks", title: "Local Mocks",
                    detail: "Save mock projects, match requests and inspect calls.",
                    icon: "server.rack"
                ) { $0.showMocks = true },
                WorkspaceTool(
                    id: "openAskRill", title: "Ask Rill",
                    detail: "Ask AI to explain, edit and test your API.",
                    icon: "sparkles",
                    shortcut: KeyboardShortcut("j", modifiers: [.command, .shift])
                ) { $0.openAgentChat() },
                WorkspaceTool(
                    id: "openCollectionRunner", title: "Collection Runner",
                    detail: "Run collections, environment matrices and load tests.",
                    icon: "play.rectangle"
                ) { $0.showRunner = true },
                WorkspaceTool(
                    id: "openAPIDefinitionsAndTools", title: "API Definitions and Tools",
                    detail:
                        "Import definitions, validate schemas, create mocks and inspect responses.",
                    icon: "doc.text.magnifyingglass"
                ) { $0.showAPITools = true },
            ]),
        Group(
            title: "Protocols",
            tools: [
                WorkspaceTool(
                    id: "openLiveProtocols", title: "Live Protocols",
                    detail:
                        "Use the selected request with WebSocket, SSE or GraphQL subscriptions.",
                    icon: "waveform.path", requiresRequest: true
                ) { $0.showLiveStreams = true },
                WorkspaceTool(
                    id: "openGRPC", title: "gRPC",
                    detail: "Discover services and call Protobuf methods.",
                    icon: "point.3.connected.trianglepath.dotted"
                ) { $0.showGRPC = true },
                WorkspaceTool(
                    id: "openMessageBrokers", title: "Message Brokers",
                    detail: "Connect to MQTT, AMQP and Kafka.",
                    icon: "antenna.radiowaves.left.and.right"
                ) { $0.showBrokers = true },
            ]),
        Group(
            title: "Files and integrations",
            tools: [
                WorkspaceTool(
                    id: "openImportRillWorkspace", title: "Import Rill Workspace",
                    detail: "Preview and import a workspace file.",
                    icon: "square.and.arrow.down"
                ) { $0.importWorkspace() },
                WorkspaceTool(
                    id: "openExportRillWorkspace", title: "Export Rill Workspace",
                    detail: "Save a portable workspace file.",
                    icon: "square.and.arrow.up"
                ) { $0.exportWorkspace() },
                WorkspaceTool(
                    id: "openWorkspaceIntegrations", title: "Workspace Integrations",
                    detail: "Use Git, folder sync, read-only sharing and local extensions.",
                    icon: "point.3.connected.trianglepath.dotted"
                ) { $0.showWorkspaceTools = true },
                WorkspaceTool(
                    id: "openCreateBackup", title: "Create Backup",
                    detail: "Save a local backup of workspace data.",
                    icon: "archivebox"
                ) { $0.createBackup() },
                WorkspaceTool(
                    id: "openRestoreBackup", title: "Restore Backup",
                    detail: "Review a backup before replacing workspace data.",
                    icon: "arrow.counterclockwise"
                ) { $0.restoreBackup() },
            ]),
    ]

    func matches(_ query: String) -> Bool {
        query.isEmpty || title.localizedCaseInsensitiveContains(query)
            || detail.localizedCaseInsensitiveContains(query)
    }
}

struct WorkspaceToolsBrowser: View {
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
            return matches.isEmpty ? nil : WorkspaceTool.Group(title: group.title, tools: matches)
        }
    }

    var body: some View {
        let matches = groups
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                RillToolHeading(
                    title: "Workspace tools",
                    subtitle: "Find settings, sessions, protocol workbenches and workspace files.",
                    icon: "square.grid.2x2")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            search(resultCount: matches.reduce(0) { $0 + $1.tools.count })
            RillTabs(
                titles: ["All"] + WorkspaceTool.groups.map(\.title), selection: $category)
            if matches.isEmpty {
                RillToolEmpty(
                    title: "No matching tools",
                    detail: "Try another search or choose All to search every category.",
                    icon: "magnifyingglass")
            } else {
                RillScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(matches) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(group.title).font(.headline).padding(.leading, 4)
                                    .accessibilityAddTraits(.isHeader)
                                VStack(spacing: 0) {
                                    ForEach(group.tools) { tool in
                                        if tool.id != group.tools.first?.id {
                                            Divider().padding(.leading, 49).padding(.trailing, 10)
                                        }
                                        toolRow(tool)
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
        HStack(spacing: RillSpacing.controls) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Find a workspace tool", text: $filter)
                .textFieldStyle(.plain).focused($searchFocused)
                .accessibilityLabel("Find a workspace tool")
            if !filter.isEmpty {
                Text(resultCount == 1 ? "1 result" : "\(resultCount) results")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Button("Clear search", systemImage: "xmark.circle.fill") {
                    filter = ""
                    searchFocused = true
                }.labelStyle(.iconOnly)
                    .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                    .help("Clear search")
            }
        }
        .padding(.leading, 12).padding(.trailing, 4)
        .frame(minHeight: RillControlSize.standard.height)
        .modifier(RillFieldSurface(focused: searchFocused))
    }

    private func toolRow(_ tool: WorkspaceTool) -> some View {
        let needsRequest = tool.requiresRequest && store.selected == nil
        return Button {
            select(tool)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: tool.icon).font(.system(size: 16, weight: .medium))
                    .foregroundStyle(RillPalette.accent).frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tool.title).font(.body.weight(.medium))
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
    }
}
