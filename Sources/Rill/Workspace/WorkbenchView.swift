import RillCore
import SwiftUI

private let accent = RillPalette.accent
struct WorkbenchView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    private var reduceMotion: Bool {
        #if DEBUG
            if RillPreview.accessibleSelector { return true }
        #endif
        return systemReduceMotion
    }
    @ViewState private var launchIntroductionFinished = false
    private var showingLaunch: Bool { store.loading || !launchIntroductionFinished }
    @ViewState private var selector: WorkbenchSelector?
    @ViewState private var requestTransfer: RequestTransfer?
    @ViewState<Set<UUID>> private var selectedRows: Set<UUID> = []
    @ViewState<WorkspaceTool?> private var pendingTool: WorkspaceTool?
    @AppStorage("collapsedCollectionIDs") private var collapsedCollectionIDs = ""
    @ViewState private var collapsedSearchCollections: Set<UUID> = []
    @AppStorage("requestLayout") private var requestLayout = "automatic"
    var body: some View {
        NavigationSplitView {
            sidebar.onChange(of: store.search) { _, _ in collapsedSearchCollections.removeAll() }
                .onChange(of: visibleRequestIDs) { _, ids in selectedRows.formIntersection(ids) }
                .onChange(of: store.selection, initial: true) { _, id in
                    guard let id else {
                        selectedRows.removeAll()
                        return
                    }
                    if !selectedRows.contains(id) { selectedRows = [id] }
                }
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 360)
                .background(SplitAutosave(name: "rill.sidebar", vertical: true))
        } detail: {
            VStack(spacing: 0) {
                topbar
                if !store.editor.openTabs.isEmpty { tabbar }
                Divider()
                if let request = store.selected {
                    RequestEditor(
                        request: Binding(
                            get: {
                                store.editor.request(request.id, in: store.workspace) ?? request
                            }, set: { store.update($0) })
                    )
                    .id(request.id)
                } else {
                    WelcomeView()
                }
                Divider()
                HStack(spacing: 8) {
                    Circle().fill(accent).frame(width: 6, height: 6)
                    Text("LOCAL WORKSPACE").font(
                        .system(size: 10, weight: .semibold, design: .monospaced))
                    Spacer()
                    Text(store.saveStatus)
                    if store.persistenceHealth == .failed && store.persistenceAvailable {
                        Button("Retry saving") { store.persist() }
                    }
                    Text("·").foregroundStyle(.tertiary)
                    Text("⌘ K  Find request")
                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 20).padding(
                    .vertical, 9)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RillPalette.canvas)
                .overlay {
                    ZStack {
                        if let selector {
                            ContainedWorkbenchSelector(dismiss: { self.selector = nil }) {
                                if selector == .layout {
                                    RequestLayoutSelectionPanel(selection: $requestLayout) {
                                        self.selector = nil
                                    }
                                } else {
                                    EnvironmentSelectionPanel { self.selector = nil }
                                }
                            }
                            .transition(
                                reduceMotion
                                    ? .identity
                                    : .opacity.combined(
                                        with: .scale(scale: 0.98, anchor: .topTrailing)))
                        }
                    }
                    .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: selector)
                }
        }
        #if DEBUG
            .onReceive(RillPreview.selectors) { selector = $0 }
            .onReceive(RillPreview.selectAllRequests) { _ in selectAllVisibleRequests() }
        #endif
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .buttonStyle(RillButtonStyle())
        .textFieldStyle(RillTextFieldStyle())
        .disabled(store.loading || store.importing || store.closing)
        .overlay {
            if showingLaunch {
                LaunchView(
                    status: store.loading ? store.startupStatus : "Ready to explore.",
                    loading: store.loading
                ).transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showingLaunch)
        .task {
            guard !launchIntroductionFinished else { return }
            do {
                try await Task.sleep(for: .milliseconds(350))
                launchIntroductionFinished = true
            } catch { /* A closed window does not need to finish its introduction. */  }
        }
        .tint(accent)
        .sheet(item: $requestTransfer) {
            RequestTransferSheet(transfer: $0).environmentObject(store)
        }
        .sheet(isPresented: $store.showForeignScripts) {
            ForeignScriptReviewView().environmentObject(store)
        }
        .sheet(isPresented: $store.showCommandImport) {
            CommandImportView().environmentObject(store)
        }
        .sheet(isPresented: $store.showHelp) { OfflineHelpView() }
        .sheet(isPresented: $store.showWorkspaceTools) {
            WorkspaceToolsView().environmentObject(store)
        }
        .sheet(isPresented: $store.showGRPC) { GRPCWorkbenchView().environmentObject(store) }
        .sheet(isPresented: $store.showBrokers) { BrokerWorkbenchView().environmentObject(store) }
        .sheet(isPresented: $store.showLiveStreams) { LiveStreamsView().environmentObject(store) }
        .sheet(isPresented: $store.showMocks) { MockWorkbenchView().environmentObject(store) }
        .sheet(isPresented: $store.showAPITools) { APIToolsView().environmentObject(store) }
        .sheet(isPresented: $store.showRunner) { RunnerView().environmentObject(store) }
        .sheet(isPresented: $store.showCommandExport) {
            CommandExportView().environmentObject(store)
        }
        .sheet(isPresented: $store.showTLS) { TLSManagerView().environmentObject(store) }
        .sheet(isPresented: $store.showAuthentication) {
            AuthenticationManager().environmentObject(store)
        }
        .sheet(isPresented: $store.showEnvironments) {
            EnvironmentEditor().environmentObject(store)
        }
        .sheet(isPresented: $store.showCookies) {
            CookieManagerView(
                jar: store.cookieJar, request: store.selected, environment: store.environment)
        }
        .sheet(isPresented: $store.showToolBrowser, onDismiss: openPendingTool) {
            WorkspaceToolsBrowser { tool in
                pendingTool = tool
                store.showToolBrowser = false
            }.environmentObject(store)
        }
        .sheet(isPresented: $store.showHistory) { HistoryView().environmentObject(store) }
        .sheet(isPresented: $store.showPalette) { RequestSearch().environmentObject(store) }
        .alert(
            "Rill needs your attention",
            isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })
        ) {
            Button("OK") { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "water.waves").font(.system(size: 25, weight: .bold))
                    .foregroundStyle(accent)
                Text("rill").font(.system(size: 30, weight: .bold, design: .rounded))
                Spacer()
                Text("API STUDIO").font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.secondary)
            }.padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 22)
            if store.allowsLocalSpaces {
                LocalSpacesMenu().padding(.horizontal, 14).padding(.bottom, 8)
            }
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("Find a request", text: $store.search).textFieldStyle(.plain)
            }
            .font(.callout).padding(.horizontal, RillControlSize.standard.inset)
            .frame(minHeight: RillControlSize.standard.height).background(
                .quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8)
            ).padding(.horizontal, 14)
            HStack {
                Text("COLLECTIONS").font(.system(size: 10, weight: .semibold)).foregroundStyle(
                    .secondary)
                Spacer()
                Menu {
                    Button("New collection", systemImage: "folder.badge.plus") {
                        store.newCollection()
                    }
                    Divider()
                    Button("Select all visible requests", systemImage: "checklist") {
                        selectAllVisibleRequests()
                    }.disabled(
                        visibleRequestIDs.count < 2
                            || visibleRequestIDs.allSatisfy(selectedRows.contains))
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(
                            width: RillControlSize.icon.height, height: RillControlSize.icon.height
                        )
                        .contentShape(Rectangle())
                }.menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .frame(width: RillControlSize.icon.height, height: RillControlSize.icon.height)
                    .help("Collection actions").accessibilityLabel("Collection actions")
            }
            .padding(.horizontal, 14).padding(.top, RillSpacing.section).padding(.bottom, 4)
            List(selection: sidebarSelection) {
                ForEach(store.workspace.collections) { collection in
                    Group {
                        Button {
                            let expanded = collectionExpansion(collection.id)
                            expanded.wrappedValue.toggle()
                        } label: {
                            HStack {
                                Image(
                                    systemName: collectionExpansion(collection.id).wrappedValue
                                        ? "chevron.down" : "chevron.right"
                                )
                                .font(.system(size: 9, weight: .semibold)).frame(width: 12)
                                WorkspaceIconView(icon: collection.icon)
                                Text(collection.name)
                                Spacer()
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(
                            (collectionExpansion(collection.id).wrappedValue
                                ? "Collapse " : "Expand ") + collection.name
                        )
                        .accessibilityValue(
                            collectionExpansion(collection.id).wrappedValue
                                ? "Expanded" : "Collapsed"
                        )
                        .contextMenu {
                            Button("New request") { store.newRequest(in: collection.id) }
                            Button("Rename…") { store.renameCollection(collection) }
                            Button("Duplicate collection") { store.duplicateCollection(collection) }
                            CollectionSettingsMenu(collection: collection)
                            Divider()
                            Button("Delete collection…", role: .destructive) {
                                store.deleteCollection(collection)
                            }
                        }
                        .font(.headline)
                        .foregroundStyle(.secondary)
                        .dropDestination(for: String.self) { values, _ in
                            guard let raw = values.first, let id = UUID(uuidString: raw) else {
                                return false
                            }
                            do {
                                try store.transferRequest(id, to: collection.id, copy: false)
                                return true
                            } catch {
                                store.error = error.localizedDescription
                                return false
                            }
                        }
                        if collectionExpansion(collection.id).wrappedValue {
                            ForEach(filtered(collection.id)) { request in requestRow(request) }
                        }
                    }
                }
                if !filtered(nil).isEmpty {
                    Section("Unfiled") { ForEach(filtered(nil)) { request in requestRow(request) } }
                }
            }.listStyle(.sidebar).scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: UUID.self) { ids in
                    requestActions(visibleRequestIDs.filter(ids.contains))
                }
                .onDeleteCommand {
                    store.deleteRequests(visibleRequestIDs.filter(selectedRows.contains))
                }
                .onExitCommand { clearBulkSelection() }
                .overlay {
                    if store.workspace.requests.isEmpty && store.workspace.collections.isEmpty {
                        VStack(spacing: 9) {
                            Image(systemName: "folder").font(.title2)
                            Text("Your collections live here").font(
                                .system(size: 12, weight: .medium))
                            Text("Create a collection to organize requests.").font(
                                .system(size: 11)
                            ).multilineTextAlignment(.center)
                        }.foregroundStyle(.secondary).padding(24).frame(
                            maxHeight: .infinity, alignment: .top
                        ).padding(.top, 22).allowsHitTesting(false)
                    }
                }
            let selectedIDs = visibleRequestIDs.filter(selectedRows.contains)
            if selectedIDs.count > 1 {
                Divider()
                HStack(spacing: RillSpacing.controls) {
                    Menu {
                        requestActions(selectedIDs)
                    } label: {
                        Label("\(selectedIDs.count) selected", systemImage: "checkmark.circle")
                            .lineLimit(1)
                    }.menuStyle(.borderlessButton)
                        .accessibilityHint("Open actions for the selected requests")
                    Spacer(minLength: 0)
                    Button(action: clearBulkSelection) {
                        Image(systemName: "xmark")
                    }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                        .help("Clear multi-selection").accessibilityLabel("Clear multi-selection")
                }.padding(.horizontal, 12).padding(.vertical, 6)
            }
            Divider()
            VStack(spacing: 6) {
                NewRequestControl()
                Button {
                    store.showToolBrowser = true
                } label: {
                    Label("Workspace tools", systemImage: "square.grid.2x2")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(RillButtonStyle(emphasis: .quiet))
            }.padding(12)
        }.modifier(RillGlassSurface(role: .navigation, cornerRadius: 0))
    }
    private func openPendingTool() {
        guard let tool = pendingTool else { return }
        pendingTool = nil
        if tool.isAvailable(in: store) { tool.open(store) }
    }

    private func collectionExpansion(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: {
                if !store.search.isEmpty { return !collapsedSearchCollections.contains(id) }
                return !collapsedCollectionIDs.split(separator: ",").contains(
                    Substring(id.uuidString))
            },
            set: { expanded in
                store.focusedCollectionID = id
                if !store.search.isEmpty {
                    if expanded {
                        collapsedSearchCollections.remove(id)
                    } else {
                        collapsedSearchCollections.insert(id)
                    }
                } else {
                    let current = Set(store.workspace.collections.map { $0.id.uuidString })
                    var collapsed = Set(
                        collapsedCollectionIDs.split(separator: ",").map(String.init)
                    ).intersection(current)
                    if expanded {
                        collapsed.remove(id.uuidString)
                    } else {
                        collapsed.insert(id.uuidString)
                    }
                    collapsedCollectionIDs = collapsed.sorted().joined(separator: ",")
                }
            })
    }
    private var visibleRequestIDs: [UUID] {
        let visibleCollections = store.workspace.collections.filter {
            collectionExpansion($0.id).wrappedValue
        }.map(\.id)
        let grouped = store.sidebarGroups
        return (visibleCollections.map(Optional.some) + [nil]).flatMap {
            (grouped[$0] ?? []).map(\.id)
        }
    }

    private var sidebarSelection: Binding<Set<UUID>> {
        Binding(
            get: { selectedRows.intersection(visibleRequestIDs) },
            set: { ids in
                let ordered = visibleRequestIDs.filter(ids.contains)
                selectedRows = Set(ordered)
                if let first = ordered.first,
                    store.selection.map({ !selectedRows.contains($0) }) ?? true
                {
                    store.selection = first
                }
            })
    }

    private func selectAllVisibleRequests() {
        sidebarSelection.wrappedValue = Set(visibleRequestIDs)
    }

    private func clearBulkSelection() {
        selectedRows = Set(store.selection.map { [$0] } ?? [])
    }

    @ViewBuilder private func requestActions(_ ids: [UUID]) -> some View {
        if !ids.isEmpty {
            Button(ids.count == 1 ? "Duplicate request" : "Duplicate requests") {
                store.duplicateRequests(ids)
            }
            Button("Copy to collection…") {
                requestTransfer = RequestTransfer(requestIDs: ids, copy: true)
            }
            Button("Move to collection…") {
                requestTransfer = RequestTransfer(requestIDs: ids, copy: false)
            }
            if ids.count == 1, let id = ids.first {
                Divider()
                Button("Move earlier") {
                    store.attempt {
                        try WorkspaceOperations.move(id, offset: -1, in: &store.workspace)
                    }
                }
                Button("Move later") {
                    store.attempt {
                        try WorkspaceOperations.move(id, offset: 1, in: &store.workspace)
                    }
                }
            }
            Divider()
            Button(ids.count == 1 ? "Delete request…" : "Delete requests…", role: .destructive) {
                store.deleteRequests(ids)
            }
        }
        if visibleRequestIDs.count > 1 {
            if !ids.isEmpty { Divider() }
            Button("Select all visible requests") {
                selectAllVisibleRequests()
            }.disabled(ids.count == visibleRequestIDs.count)
        }
    }

    private func filtered(_ collection: UUID?) -> [RequestDraft] {
        store.sidebarGroups[collection] ?? []
    }
    private func requestRow(_ request: RequestDraft) -> some View {
        HStack(spacing: 10) {
            Text(request.method.rawValue).font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(methodColor(request.method)).frame(width: 42, alignment: .leading)
            Text(request.name).font(.system(size: 12)).lineLimit(1)
            if store.editor.isDirty(request.id, in: store.workspace) {
                Circle().frame(width: 5, height: 5).accessibilityLabel("Unsaved draft")
            }
        }.frame(height: 28).padding(.vertical, 5).tag(request.id)
            .draggable(request.id.uuidString)
            .dropDestination(for: String.self) { values, point in
                guard let raw = values.first, let id = UUID(uuidString: raw) else { return false }
                store.reorder(id, target: request.id, after: point.y > 19)
                return true
            }

    }
    private var tabbar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(store.editor.openTabs, id: \.self) { id in
                        if let request = store.editor.request(id, in: store.workspace) {
                            HStack(spacing: 8) {
                                Button {
                                    store.selection = id
                                } label: {
                                    HStack(spacing: 6) {
                                        if store.editor.pinnedTabs.contains(id) {
                                            Image(systemName: "pin.fill")
                                        }
                                        Text(request.method.rawValue)
                                            .font(
                                                .system(
                                                    size: 10, weight: .bold, design: .monospaced)
                                            )
                                            .foregroundStyle(methodColor(request.method))
                                        Text(request.name).lineLimit(1).frame(maxWidth: 200)
                                        if let status = store.lastStatus(id) {
                                            Text(String(status)).monospacedDigit()
                                                .foregroundStyle(
                                                    status < 400 ? RillPalette.accent : .orange
                                                )
                                                .accessibilityLabel("Last HTTP status \(status)")
                                        }
                                        if store.editor.isDirty(id, in: store.workspace) {
                                            Circle().frame(width: 5, height: 5).accessibilityLabel(
                                                "Unsaved draft")
                                        }
                                    }
                                }.buttonStyle(.plain)
                                if !store.editor.pinnedTabs.contains(id) {
                                    Button {
                                        store.closeTab(id)
                                    } label: {
                                        Image(systemName: "xmark").font(.system(size: 9))
                                    }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                                        .help("Close tab")
                                        .accessibilityLabel("Close request tab")
                                }
                            }.font(.caption).padding(.horizontal, 10).padding(.vertical, 4)
                                .background(
                                    store.selection == id ? accent.opacity(0.13) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                                .overlay(
                                    RequestTabMenu(
                                        pinned: store.editor.pinnedTabs.contains(id),
                                        canEdit: store.canEdit,
                                        hasLeft: store.editor.openTabs.first != id,
                                        hasRight: store.editor.openTabs.last != id
                                    ) { action in
                                        guard store.editor.openTabs.contains(id) else { return }
                                        switch action {
                                        case .pin: store.togglePin(id)
                                        case .close: store.closeTab(id, force: true)
                                        case .left: store.closeTabs(.left, relativeTo: id)
                                        case .right: store.closeTabs(.right, relativeTo: id)
                                        case .all: store.closeTabs(.all)
                                        }
                                    }
                                ).id(id).accessibilityAddTraits(
                                    store.selection == id ? .isSelected : [])
                        }
                    }
                }.padding(.horizontal, 16).padding(.bottom, 6)
            }.onChange(of: store.selection, initial: true) { _, id in
                if let id { proxy.scrollTo(id, anchor: nil) }
            }
        }
        // A horizontal lazy stack otherwise competes with the editor for vertical
        // space. Reserve one compact control, 4 pt above and below, and a 6 pt gap.
        .frame(height: RillControlSize.compact.height + 14)
        .modifier(RillGlassSurface(role: .toolbar, cornerRadius: 0))
    }
    private var topbar: some View {
        HStack {
            Image(systemName: "square.split.2x2").foregroundStyle(.secondary)
            Text("Workbench").font(.callout.weight(.medium))
            Spacer()
            Button {
                store.showHistory = true
            } label: {
                Image(systemName: "clock.arrow.circlepath")
            }
            .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon))
            .help("Response history").accessibilityLabel("Response history")
            Button {
                store.showCookies = true
            } label: {
                Image(systemName: "tray.full")
            }
            .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon))
            .help("Cookie Manager").accessibilityLabel("Cookie Manager")
            Divider().frame(height: 20)
            EnvironmentSwitcher { selector = selector == .environment ? nil : .environment }
            RequestLayoutSelector { selector = selector == .layout ? nil : .layout }
            Button {
                store.showPalette = true
            } label: {
                Image(systemName: "command")
            }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon)).help("Find request (⌘K)")
                .accessibilityLabel("Find request")
        }.padding(.horizontal, 20).padding(.vertical, 9)
            .modifier(RillGlassSurface(role: .toolbar, cornerRadius: 0))
    }
}
struct NewRequestControl: View {
    @EnvironmentObject private var store: WorkbenchStore

    var body: some View {
        HStack(spacing: RillSpacing.controls) {
            Button {
                store.newRequest()
            } label: {
                HStack {
                    Image(systemName: "plus")
                    Text("New request").fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                }
            }.buttonStyle(RillButtonStyle(emphasis: .primary))
                .accessibilityLabel("New request")
            Menu {
                ForEach(RequestTemplate.allCases, id: \.self) { template in
                    Button(template.rawValue) { store.newRequest(template: template) }
                }
            } label: {
                Image(systemName: "chevron.down")
                    .frame(width: RillControlSize.icon.height, height: RillControlSize.icon.height)
                    .contentShape(Rectangle())
            }.menuStyle(.borderlessButton).menuIndicator(.hidden)
                .frame(width: RillControlSize.icon.height, height: RillControlSize.icon.height)
                .help("Request templates").accessibilityLabel("Request templates")
        }
    }
}

func methodColor(_ method: HTTPMethod) -> Color {
    switch method {
    case .GET: accent
    case .POST: .orange
    case .DELETE: .red
    case .PUT, .PATCH: .blue
    default: .secondary
    }
}

struct RequestEditor: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var request: RequestDraft
    @FocusState private var urlFocused: Bool
    @ViewState<String> private var section = RillPreview.section
    @AppStorage("requestLayout") private var requestLayout = "automatic"
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("REQUEST").font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    TextField("Request name", text: $request.name).textFieldStyle(.plain).font(
                        .system(size: 23, weight: .semibold))
                }
                Spacer()
                Button {
                    store.saveSelected()
                } label: {
                    Label("Save", systemImage: "checkmark")
                }.buttonStyle(RillButtonStyle()).disabled(
                    !store.editor.isDirty(request.id, in: store.workspace))
                RillSelect(
                    title: "Collection",
                    value: store.workspace.collections.first(where: {
                        $0.id == request.collectionID
                    })?.name ?? "Unfiled", selection: $request.collectionID
                ) {
                    Text("Unfiled").tag(nil as UUID?)
                    ForEach(store.workspace.collections) { Text($0.name).tag(Optional($0.id)) }
                }.frame(width: RillControlWidth.selector)
            }.padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 12)
            HStack(spacing: RillSpacing.controls) {
                HTTPMethodPicker(method: $request.method).frame(width: RillControlWidth.method)
                Button {
                    urlFocused = true
                } label: {
                    Image(systemName: "link")
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut("l")
                .help("Focus URL (⌘L)").accessibilityLabel("Focus request URL")
                .contextMenu {
                    Picker("Default URL scheme", selection: $store.defaultRequestScheme) {
                        Text("HTTPS").tag("https")
                        Text("HTTP").tag("http")
                    }
                }
                if !request.url.isEmpty && !request.url.contains("://")
                    && !request.url.hasPrefix("{{")
                {
                    Menu(store.defaultRequestScheme + "://") {
                        Button("HTTPS") { store.defaultRequestScheme = "https" }
                        Button("HTTP") { store.defaultRequestScheme = "http" }
                    }.menuStyle(.borderlessButton).fixedSize()
                        .help("Choose the default scheme for bare hosts and localhost shortcuts")
                }
                Button("cURL") {
                    store.commandImportText = ""
                    store.showCommandImport = true
                }
                .buttonStyle(.plain).font(.caption)
                .help("Enter a cURL or HTTPie command and review it as a new request")
                .accessibilityLabel("Enter a cURL or HTTPie command")
                TextField(
                    "https://api.example.com/v1/resources",
                    text: Binding(
                        get: { request.url },
                        set: { value in
                            let command = value.trimmingCharacters(in: .whitespacesAndNewlines)
                            if command.range(
                                of: #"^(?:/usr/bin/)?(?:curl|http|https)\s"#,
                                options: .regularExpression) != nil
                            {
                                store.commandImportText = command
                                store.showCommandImport = true
                            } else {
                                var edited = request
                                edited.url = value
                                RequestPathParameters.synchronize(&edited)
                                request = edited
                            }
                        })
                )
                .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced)).onSubmit {
                    store.send()
                }.focused($urlFocused).accessibilityLabel("Request URL")
                VariableNavigator(address: $request.url)
                Divider().frame(height: 20)
                if store.running {
                    Button {
                        store.cancel()
                    } label: {
                        Label("Cancel", systemImage: "stop.fill")
                    }.buttonStyle(RillButtonStyle())
                } else {
                    Button {
                        store.send()
                    } label: {
                        Label("Send", systemImage: "arrow.up.right")
                    }.buttonStyle(RillButtonStyle(emphasis: .primary)).keyboardShortcut(
                        .return, modifiers: .command
                    ).disabled(
                        request.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || !store.canEdit
                    ).help(
                        request.url.isEmpty
                            ? "Enter a URL to send this request" : "Send request (⌘↵)")
                }
            }.padding(10).background(
                Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10)
            ).overlay(
                RoundedRectangle(cornerRadius: 10).strokeBorder(
                    urlFocused ? accent : RillPalette.line, lineWidth: urlFocused ? 1.5 : 1)
            ).padding(.horizontal, 20).padding(.bottom, 12)
            GeometryReader { geometry in
                let horizontal =
                    requestLayout == "horizontal"
                    || (requestLayout == "automatic" && geometry.size.width >= 1050)
                RequestSplitView(
                    vertical: horizontal,
                    leadingMinimum: horizontal ? 350 : min(140, geometry.size.height * 0.35),
                    trailingMinimum: horizontal ? 350 : min(180, geometry.size.height * 0.4),
                    leading: paneStyle(boundedPane { composition }),
                    trailing: paneStyle(
                        boundedPane {
                            ResponseView(
                                exchange: store.response, running: store.running, workbench: true)
                        })
                ).id(horizontal)

            }
        }
        .onAppear {
            if store.reviewTestID == request.id {
                section = "Checks"
                store.reviewTestID = nil
            }
        }
        #if DEBUG
            .onReceive(RillPreview.requestSections) { section = $0 }
        #endif
    }
    private func paneStyle<Content: View>(_ content: Content) -> some View {
        content.environmentObject(store)
            .disabled(store.loading || store.importing || store.closing)
            .defaultAppStorage(RillPreview.preferences)
            .buttonStyle(RillButtonStyle())
            .textFieldStyle(RillTextFieldStyle())
    }

    /// Keep the native split item's sizing identity independent of selected tab content.
    /// macOS 15 can otherwise redistribute space even when nested content is clipped.
    private func boundedPane<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let pane = content()
        return GeometryReader { viewport in
            pane.frame(
                width: max(0, viewport.size.width), height: max(0, viewport.size.height),
                alignment: .topLeading
            ).clipped()
        }
    }
    private var composition: some View {
        VStack(alignment: .leading, spacing: 0) {
            RillTabs(
                titles: ["Parameters", "Headers", "Body", "GraphQL", "Auth", "Checks", "Workflow"],
                selection: $section,
                badges: [
                    "Parameters": request.parameters.filter(\.enabled).count,
                    "Headers": request.headers.filter(\.enabled).count,
                    "Checks": (request.expectedStatus.isEmpty ? 0 : 1)
                        + (request.bodyContains.isEmpty ? 0 : 1),
                ]
            ).padding(.horizontal, 14).padding(.bottom, 4)
            Divider()
            GeometryReader { _ in
                Group {
                    switch section {
                    case "Parameters": RequestParametersView(request: $request)
                    case "Headers": FieldEditor(fields: $request.headers, noun: "header")
                    case "Body": BodyComposer(request: $request)
                    case "Auth":
                        AuthenticationComposer(request: $request)
                    case "GraphQL": GraphQLComposer(request: $request)
                    case "Workflow": WorkflowEditor(request: $request)
                    default:
                        ScrollView {
                            RillSection(
                                title: "Response checks",
                                subtitle: "Validate the result each time you send this request.",
                                icon: "checkmark.seal"
                            ) {
                                TextField(
                                    "Expected status · e.g. 200", text: $request.expectedStatus)
                                TextField("Response body contains", text: $request.bodyContains)
                                HStack {
                                    Text("Timeout")
                                    Spacer()
                                    TextField("Seconds", value: $request.timeout, format: .number)
                                        .frame(width: RillControlWidth.number)
                                    Text("seconds · 1–300").font(.caption).foregroundStyle(
                                        .secondary)
                                }
                                RillNotice(
                                    text:
                                        "Leave a check empty to skip it. For JSON and header rules, open Workflow."
                                )
                            }.padding(20).frame(maxWidth: 740, alignment: .leading)
                        }
                    }

                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }.clipped()

        }
    }
    private func formatBody() {
        do { request.body = try JSONTextFormatter.pretty(request.body) } catch {
            store.error = "The body is not valid JSON: \(error.localizedDescription)"
        }
    }
}
struct FieldEditor: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var fields: [Field]
    var noun: String
    var highlight: UUID?
    var body: some View {
        let headers = noun == "header"
        let names = InputSuggestions.keys(
            prefix: "", headers: headers, workspace: store.workspace,
            drafts: headers ? store.editor.drafts.filter { $0.id != store.selection } : [])
        let variables = InputSuggestions.variables(in: store.environment)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 8) {
                    HStack {
                        Text("KEY").frame(maxWidth: .infinity, alignment: .leading)
                        Text("VALUE").frame(maxWidth: .infinity, alignment: .leading)
                    }.font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(
                        .secondary
                    ).padding(.leading, 28).padding(.trailing, 28)
                    ForEach(fields) { field in
                        let binding = $fields.element(field)
                        let prefix = field.name.lowercased()
                        let keys = names.filter {
                            prefix.isEmpty || $0.lowercased().hasPrefix(prefix)
                        }
                        let values =
                            headers
                            ? InputSuggestions.headerValues(for: field.name, prefix: field.value)
                            : []
                        HStack {
                            Toggle("Enabled", isOn: binding.enabled).labelsHidden().toggleStyle(
                                .checkbox)
                            TextField("Key", text: binding.name)
                                .textInputSuggestions(keys.prefix(headers ? 20 : 0), id: \.self) {
                                    key in
                                    Text(key).textInputCompletion(key)
                                }
                            Menu {
                                ForEach(keys, id: \.self) { value in
                                    Button(value) { binding.wrappedValue.name = value }
                                }
                            } label: {
                                Image(systemName: "chevron.down")
                            }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(
                                width: RillControlSize.compactIcon.height
                            ).help("Key suggestions")
                            if noun == "form field" {
                                TextFileControl(name: binding.fileTextName, value: binding.value)
                                    .frame(maxWidth: 120)
                            }
                            if field.isMasked == true {
                                SecureField("Masked value", text: binding.value)
                            } else {
                                TextField("Value or {{variable}}", text: binding.value)
                                    .textInputSuggestions {
                                        ForEach(values, id: \.self) { value in
                                            Text(value).textInputCompletion(value)
                                        }
                                        ForEach(
                                            variables.filter {
                                                headers && $0.hasPrefix(field.value)
                                            },
                                            id: \.self
                                        ) {
                                            variable in Text(variable).textInputCompletion(variable)
                                        }
                                    }
                                Menu {
                                    ForEach(values, id: \.self) { value in
                                        Button(value) { binding.wrappedValue.value = value }
                                    }
                                    if !values.isEmpty && !variables.isEmpty { Divider() }
                                    ForEach(variables, id: \.self) {
                                        value in
                                        Button(value) { binding.wrappedValue.value = value }
                                    }
                                } label: {
                                    Image(systemName: "curlybraces")
                                }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(
                                    width: RillControlSize.compactIcon.height
                                ).help(
                                    "Value suggestions and environment variables")
                                MessageToolsButton(
                                    text: binding.value, kind: .text, baseURL: store.selected?.url)
                            }
                            if noun == "variable" {
                                Button {
                                    binding.wrappedValue.isMasked =
                                        field.isMasked == true ? nil : true
                                } label: {
                                    Image(systemName: field.isMasked == true ? "eye" : "eye.slash")
                                }
                                .buttonStyle(.plain)
                                .help(
                                    field.isMasked == true
                                        ? "Reveal variable"
                                        : "Mask variable. Values remain plain text in the workspace."
                                )
                                .accessibilityLabel(
                                    field.isMasked == true ? "Reveal variable" : "Mask variable")
                            }
                            Button {
                                fields.removeAll { $0.id == field.id }
                            } label: {
                                Image(systemName: "minus.circle")
                            }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon))
                                .foregroundStyle(.secondary)
                                .help("Remove \(noun)").accessibilityLabel("Remove \(noun)")
                        }.textFieldStyle(RillTextFieldStyle()).font(
                            .system(size: 12, design: .monospaced)
                        )
                        .background {
                            if field.id == highlight {
                                RoundedRectangle(cornerRadius: 9).fill(
                                    RillPalette.accent.opacity(0.14)
                                ).padding(-3)
                            }
                        }.id(field.id)
                    }
                    Button {
                        fields.append(Field())
                    } label: {
                        Label("Add \(noun)", systemImage: "plus")
                    }.buttonStyle(RillButtonStyle()).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                    if fields.isEmpty {
                        RillNotice(
                            text:
                                "Add a key and value, or use {{variables}} from your environment.",
                            icon: "list.bullet.rectangle"
                        ).padding(.top, 12)
                    }
                }.padding(20)
            }.task(id: highlight) {
                if let highlight {
                    await Task.yield()
                    proxy.scrollTo(highlight, anchor: .center)
                }
            }
        }
    }
}
