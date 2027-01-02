import AppKit
import RillCore
import SwiftUI

struct WorkbenchView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @ViewState private var selector: WorkbenchSelector?
    @ViewState private var requestTransfer: RequestTransfer?
    private enum SidebarLayout {
        case empty, unfiled, grouped
    }
    @ViewState private var sidebarLayout = SidebarLayout.empty
    @ViewState private var bulkCollections = Set<UUID>()
    private var selectedRows: Set<UUID> {
        get { store.selectedRequestRows }
        nonmutating set {
            if newValue != store.selectedRequestRows { store.selectedRequestRows = newValue }
        }
    }
    @ViewState private var renaming: WorkspaceRowItem?
    @ViewState private var assistantDestination: MCPSetupView.Destination?
    @ViewState<GlobalSearchResult?> private var pendingResult: GlobalSearchResult?
    @AppStorage("collapsedCollectionIDs") private var collapsedCollectionIDs = ""
    @ViewState private var collapsedSearchCollections: Set<UUID> = []
    var body: some View {
        HStack(spacing: 0) {
            WorkbenchRail()
            Divider()
            columns
        }
        #if DEBUG
            .onReceive(RillPreview.selectors) { selector = $0 }
            .onReceive(RillPreview.selectAllRequests) { _ in selectAllVisibleRequests() }
        #endif
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .rillControls()
        .disabled(store.loading || store.importing || store.closing || store.agentChatExpanded)
        .accessibilityHidden(store.agentChatExpanded)
        .overlay {
            if store.loading { LaunchView(status: store.startupStatus) }
        }
        .sheet(item: $store.newRequestDestination) {
            NewRequestSheet(collectionID: $0.collectionID).environmentObject(store)
        }
        .sheet(item: $store.collectionEdit) {
            CollectionEditor(edit: $0).environmentObject(store)
        }
        .sheet(
            isPresented: Binding(
                get: { store.recoveryPending },
                set: { if !$0 { store.finishRecovery(.cancel) } }
            )
        ) {
            RillConfirmation(
                title: "Recover previous request edits?",
                message:
                    "Recovered changes save automatically. If the workspace changed, Rill keeps both versions. Choose Decide Later to keep the recovery copy for next launch.",
                icon: "clock.arrow.circlepath", onClose: { store.finishRecovery(.cancel) }
            ) {
                Button("Remove Recovery Copy", role: .destructive) { store.finishRecovery(.second) }
                Button("Recover Requests") { store.finishRecovery(.first) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                Button("Decide Later") { store.finishRecovery(.cancel) }.keyboardShortcut(
                    .cancelAction)
            }
        }
        .sheet(isPresented: $store.showSaveFailure) {
            if let failure = store.failedSave {
                RillConfirmation(
                    title: "Couldn’t save changes",
                    message: "Your edits are still in memory. " + failure.message,
                    icon: "exclamationmark.triangle"
                ) {
                    RillConfirmationButton(title: "Retry Saving", kind: .save) {
                        store.retrySaving()
                    }
                    .disabled(!store.canEdit || store.persistenceHealth != .failed)
                    .rillControlProbe("save.retry")
                    RillConfirmationButton(title: "Keep Editing", kind: .cancel) {
                        store.showSaveFailure = false
                    }.rillControlProbe("save.cancel")
                }
            }
        }
        .sheet(item: $store.deletion) { item in
            RillDeleteConfirmation(
                title: item.title, message: item.message, actionTitle: item.actionTitle
            ) { store.confirmDeletion(item) }
        }
        .sheet(item: $requestTransfer) { transfer in
            RequestTransferSheet(transfer: transfer) { destination in
                if let destination { collectionExpansion(destination).wrappedValue = true }
            }.environmentObject(store)
        }
        .sheet(isPresented: $store.showForeignScripts) {
            ForeignScriptReviewView().environmentObject(store)
        }
        .sheet(isPresented: $store.showCommandImport) {
            CommandImportView().environmentObject(store)
        }
        .sheet(
            isPresented: $store.showHelp,
            onDismiss: {
                store.helpTopic = nil
                store.helpQuery = ""
            }
        ) {
            OfflineHelpView(initialTopic: store.helpTopic, initialQuery: store.helpQuery) {
                store.openAgentChat(prompt: $0)
            }
        }
        .sheet(isPresented: $store.showWorkspaceTools) {
            WorkspaceToolsView().environmentObject(store)
        }
        .sheet(isPresented: $store.showGRPC) { GRPCWorkbenchView().environmentObject(store) }
        .sheet(isPresented: $store.showBrokers) { BrokerWorkbenchView().environmentObject(store) }
        .sheet(isPresented: $store.showLiveStreams) { LiveStreamsView().environmentObject(store) }
        .sheet(isPresented: $store.showMocks) { MockWorkbenchView().environmentObject(store) }
        .sheet(
            isPresented: $store.showMCPSetup,
            onDismiss: {
                switch assistantDestination {
                case .chat: store.openAgentHome()
                case .providers: store.settingsSection = .agents
                case nil: break
                }
                assistantDestination = nil
            }
        ) {
            MCPSetupView { assistantDestination = $0 }
        }
        .sheet(isPresented: $store.showAPITools, onDismiss: { store.apiSearchSource = nil }) {
            APIToolsView(savedSourceID: store.apiSearchSource).environmentObject(store)
        }
        .overlay {
            if store.agentChatVisible {
                AgentChatOverlay(chat: store.agentChat)
            }
        }
        .sheet(isPresented: $store.showRunner) { RunnerView().environmentObject(store) }
        .sheet(isPresented: $store.showCommandExport) {
            CommandExportView().environmentObject(store)
        }
        .sheet(isPresented: $store.showTLS) { TLSManagerView().environmentObject(store) }
        .sheet(item: $store.certificateRetry) { retry in
            CertificateRetryView(
                origin: retry.target.displayOrigin,
                cancel: { store.certificateRetry = nil },
                sendOnce: { store.sendOnce(retry) },
                saveProfile: { try store.applyTrustProfile($0, to: retry) })
        }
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
        .sheet(isPresented: $store.showHistory) { HistoryView().environmentObject(store) }
        .sheet(isPresented: $store.showToolBrowser, onDismiss: openPendingResult) {
            WorkspaceToolsBrowser { tool in
                pendingResult = .workspaceTool(tool)
                store.showToolBrowser = false
            }.environmentObject(store)
        }
        .sheet(
            isPresented: Binding(
                get: { store.error != nil }, set: { if !$0 { store.error = nil } }
            )
        ) {
            RillNoticeDialog(title: "Rill needs your attention", message: store.error ?? "") {
                store.error = nil
            }
        }
    }
    private var columns: some View {
        NavigationSplitView {
            let order = sidebarOrder
            let ids = order.ids
            sidebar(order: order).onChange(of: store.search) { _, _ in
                collapsedSearchCollections.removeAll()
            }
            .onChange(of: store.workspace.collections.map(\.id)) { _, ids in
                if !bulkCollections.isSubset(of: ids) { bulkCollections.removeAll() }
            }
            .onChange(of: ids) { _, ids in selectedRows.formIntersection(ids) }
            .onChange(of: store.selection, initial: true) { _, id in
                if !bulkCollections.isEmpty,
                    selectedCollection.map({ bulkCollections.contains($0.id) }) != true
                {
                    bulkCollections.removeAll()
                }
                if id == nil { selector = nil }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 242, max: 360)
            .background(SplitAutosave(name: "rill.sidebar", vertical: true))
        } detail: {
            // Only the flexible canvas participates in NavigationSplitView sizing. A tab's
            // intrinsic size must never expand or shrink the sidebar during a response update.
            RillPalette.canvas
                .frame(minWidth: 730, maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    GeometryReader { viewport in
                        WorkbenchDetail(
                            selector: $selector, requestTransfer: $requestTransfer,
                            inlineRequestTabs: viewport.size.width >= 875 && store.selection != nil
                        )
                        .frame(
                            width: viewport.size.width, height: viewport.size.height,
                            alignment: .topLeading
                        ).clipped()
                    }
                }
        }
    }
    private func sidebar(order: SidebarOrder) -> some View {
        let visibleRequestIDs = order.ids
        return VStack(alignment: .leading, spacing: 0) {
            Group {
                if store.allowsLocalSpaces {
                    LocalSpacesMenu()
                } else {
                    Text(store.workspace.name ?? "Rill")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .frame(height: RillControlSize.standard.height)
                }
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
            if !store.search.isEmpty {
                Button {
                    store.search = ""
                } label: {
                    Label(store.search, systemImage: "xmark.circle.fill").lineLimit(1)
                }
                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                .help("Clear sidebar filter").padding(.horizontal, 14)
            }
            HStack {
                Text("COLLECTIONS").font(.system(size: 10, weight: .semibold)).foregroundStyle(
                    .secondary)
                Spacer()
                RillMenu {
                    Button("New collection", systemImage: "folder.badge.plus") {
                        store.newCollection()
                    }
                    Divider()
                    Button("Select all collections", systemImage: "folder.badge.checkmark") {
                        applySidebarSelection(
                            Set(store.workspace.collections.map { .collection($0.id) }))
                    }.disabled(
                        store.workspace.collections.count < 2
                            || bulkCollections.count == store.workspace.collections.count
                    )
                    .help("Command-click individual collections or Shift-click a range.")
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
                }.rillMenu(size: .icon)
                    .help("Collection actions").accessibilityLabel("Collection actions")
            }
            .padding(.horizontal, 14).padding(.top, RillSpacing.section).padding(.bottom, 4)
            let selectedIDs =
                selectedRows.count <= 1
                ? Array(selectedRows.filter(order.visible.contains))
                : visibleRequestIDs.filter(selectedRows.contains)
            let sidebarSelection = sidebarSelection(visible: order.visible)
            let groups = store.workspace.collections
            // AppKit can reenter row measurement if it must establish the top row
            // and measure a batch of new rows in the same update. Install the first
            // collection or Unfiled first. Keep the list intact for search and reorder.
            let layout: SidebarLayout =
                !groups.isEmpty
                ? .grouped : (store.workspace.requests.isEmpty ? .empty : .unfiled)
            let ready = layout == sidebarLayout
            let showsUnfiled = !store.workspace.requests.isEmpty && (ready || groups.isEmpty)
            SidebarList(
                order: order, ready: ready, showsUnfiled: showsUnfiled,
                store: store, renaming: renaming, bulk: bulkCollections,
                selection: { self.sidebarSelection(visible: order.visible) },
                expansion: collectionExpansion, beginRename: beginRename, finishRename: finishRename
            )
            .equatable()
            .rillControlProbe("sidebar.list")
            .onChange(of: layout, initial: true) { _, value in sidebarLayout = value }
            .contextMenu(forSelectionType: WorkspaceRowItem.self) { items in
                let folders = collectionIDs(in: items)
                if !folders.isEmpty && folders.isSubset(of: bulkCollections) {
                    Button("Delete collections…", systemImage: "trash", role: .destructive) {
                        store.deleteCollections(bulkCollections)
                    }.disabled(!store.canEdit)
                } else if items.count == 1, case .collection(let id) = items.first,
                    let collection = store.workspace.collections.first(where: { $0.id == id })
                {
                    CollectionSettingsMenu(
                        store: store, collection: collection, nativeMenu: true
                    )
                    .disabled(!store.canEdit)
                } else {
                    let clicked = visibleRequestIDs.filter { items.contains(.request($0)) }
                    requestActions(
                        clicked.count == 1 && selectedRows.contains(clicked[0])
                            ? selectedIDs : clicked)
                }
            } primaryAction: { items in
                // Native List double-click keeps single-click selection and drag intact.
                if items.count == 1, let item = items.first { beginRename(item) }
            }
            .onKeyPress(.return) {
                let items = sidebarSelection.wrappedValue
                guard renaming == nil, items.count == 1, let item = items.first, store.canEdit
                else { return .ignored }
                beginRename(item)
                return .handled
            }
            .onDeleteCommand {
                guard renaming == nil else { return }
                if !bulkCollections.isEmpty {
                    store.deleteCollections(bulkCollections)
                } else if let collection = selectedCollection {
                    store.deleteCollection(collection)
                } else {
                    store.deleteRequests(visibleRequestIDs.filter(selectedRows.contains))
                }
            }
            .onKeyPress(keys: ["d"], phases: .down) { key in
                guard key.modifiers == .command, renaming == nil, store.canEdit,
                    bulkCollections.isEmpty
                else { return .ignored }
                if let collection = selectedCollection {
                    store.duplicateCollection(collection)
                } else {
                    guard !selectedIDs.isEmpty else { return .ignored }
                    store.duplicateRequests(selectedIDs)
                }
                return .handled
            }
            .onExitCommand { clearBulkSelection() }
            .overlay {
                if store.workspace.requests.isEmpty && store.workspace.collections.isEmpty {
                    VStack(spacing: 9) {
                        Image(systemName: "folder").font(.title2)
                        Text("Group related requests in a collection.")
                            .font(.callout).multilineTextAlignment(.center)
                        Button("New collection", systemImage: "plus") {
                            store.newCollection()
                        }
                        .buttonStyle(RillButtonStyle(size: .compact))
                        .disabled(!store.canEdit)
                    }.foregroundStyle(.secondary).padding(24).frame(
                        maxHeight: .infinity, alignment: .top
                    ).padding(.top, 22)
                }
            }
            Divider()
            NewRequestControl(emphasis: .secondary).padding(12)
        }
        .background { RillPalette.chrome.ignoresSafeArea(edges: .top) }
    }
    private func openPendingResult() {
        guard let result = pendingResult else { return }
        pendingResult = nil
        result.open(in: store)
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
    private var sidebarOrder: SidebarOrder {
        let expanded = store.workspace.collections.compactMap { collection in
            collectionExpansion(collection.id).wrappedValue ? collection.id : nil
        }
        return store.sidebarOrder(expanded: Set(expanded))
    }

    private var visibleRequestIDs: [UUID] { sidebarOrder.ids }

    private var selectedCollection: RequestCollection? {
        guard store.selected == nil else { return nil }
        return store.editor.collectionTab(store.selection, in: store.workspace)
    }

    private func sidebarSelection(visible ids: Set<UUID>) -> Binding<Set<WorkspaceRowItem>> {
        Binding(
            get: {
                if !bulkCollections.isEmpty {
                    return Set(bulkCollections.map(WorkspaceRowItem.collection))
                }
                if let group = selectedCollection {
                    let item = WorkspaceRowItem.collection(group.id)
                    return renaming == item ? [] : [item]
                }
                // The name owns keyboard focus during a rename. Keep the logical
                // selection so it can return without opening or switching tabs.
                guard !selectedRows.isEmpty else { return [] }
                var visible = selectedRows.intersection(ids)
                if case .request(let id) = renaming { visible.remove(id) }
                return Set(visible.map(WorkspaceRowItem.request))
            },
            set: { items in
                if renaming != nil && items.isEmpty { return }
                // AppKit can deliver selection during a SwiftUI list update. Publish the
                // editor changes afterwards, only if the same workspace and tab remain.
                let generation = store.syncGeneration
                let previous = store.selection
                DispatchQueue.main.async {
                    guard store.syncGeneration == generation, store.selection == previous else {
                        return
                    }
                    applySidebarSelection(items)
                }
            })
    }

    private func collectionIDs(in items: Set<WorkspaceRowItem>) -> Set<UUID> {
        Set(
            items.compactMap { item in
                if case .collection(let id) = item { return id }
                return nil
            })
    }

    private func applySidebarSelection(_ items: Set<WorkspaceRowItem>) {
        let folders = collectionIDs(in: items)
        // A range can cross expanded children. Keep the kind of its anchor so
        // selecting requests never silently includes their parent folders.
        if !folders.isEmpty && (folders.count == items.count || selectedCollection != nil) {
            let ordered = store.workspace.collections.map(\.id).filter(folders.contains)
            guard ordered.count == folders.count, let first = ordered.first else { return }
            selectedRows.removeAll()
            bulkCollections = ordered.count > 1 ? folders : []
            if selectedCollection.map({ folders.contains($0.id) }) != true {
                store.openCollectionTab(first)
            }
            return
        }
        bulkCollections.removeAll()
        if items.count == 1, case .request(let id) = items.first, sidebarOrder.visible.contains(id)
        {
            selectedRows = [id]
            if store.selection != id { store.selection = id }
            return
        }
        let ordered = visibleRequestIDs.filter { items.contains(.request($0)) }
        selectedRows = Set(ordered)
        if let first = ordered.first, store.selection.map({ !selectedRows.contains($0) }) ?? true {
            store.selection = first
        }
    }

    private func selectAllVisibleRequests() {
        applySidebarSelection(Set(visibleRequestIDs.map(WorkspaceRowItem.request)))
    }

    private func clearBulkSelection() {
        bulkCollections.removeAll()
        selectedRows = Set(store.selected.map { [$0.id] } ?? [])
    }

    private func beginRename(_ item: WorkspaceRowItem) {
        guard store.canEdit else { return }
        switch item {
        case .request(let id): guard visibleRequestIDs.contains(id) else { return }
        case .collection(let id):
            guard store.workspace.collections.contains(where: { $0.id == id }) else { return }
        }
        renaming = item
    }

    private func finishRename(_ item: WorkspaceRowItem, name: String?) {
        guard renaming == item else { return }
        renaming = nil
        item.rename(to: name, in: store)
    }

    @ViewBuilder private func requestActions(_ ids: [UUID]) -> some View {
        if !ids.isEmpty {
            if ids.count == 1, let id = ids.first {
                Button("Rename request", systemImage: "pencil") { beginRename(.request(id)) }
                    .disabled(!store.canEdit)
                Button("Test in Ask Rill", systemImage: "sparkles") { store.testInChat(id) }
                Divider()
            }
            Button(ids.count == 1 ? "Duplicate request" : "Duplicate requests") {
                store.duplicateRequests(ids)
            }
            Button("Copy to collection…") {
                requestTransfer = RequestTransfer(requestIDs: ids, copy: true)
            }
            Button("Move to collection…") {
                requestTransfer = RequestTransfer(requestIDs: ids, copy: false)
            }
            Divider()
            Button("Move earlier") { store.shiftRequests(Set(ids), later: false) }
            Button("Move later") { store.shiftRequests(Set(ids), later: true) }
            Divider()
            Button(
                ids.count == 1 ? "Delete request…" : "Delete requests…",
                systemImage: "trash",
                role: .destructive
            ) {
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

}
