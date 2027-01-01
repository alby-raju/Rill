import AppKit
import RillCore
import RillProviders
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
    @ViewState private var selector: WorkbenchSelector?
    @FocusState private var layoutFocused: Bool
    @ViewState private var restoringPointerFocus = false
    @ViewState private var tabStripWidth: CGFloat?

    private func binding(for request: RequestDraft) -> Binding<RequestDraft> {
        Binding(
            get: { store.editor.request(request.id, in: store.workspace) ?? request },
            set: { store.update($0) })
    }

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
    @AppStorage("requestLayout") private var requestLayout = "automatic"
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
        .sheet(isPresented: $store.showPalette, onDismiss: openPendingResult) {
            GlobalSearch { result in
                pendingResult = result
                store.showPalette = false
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
            sidebar.onChange(of: store.search) { _, _ in collapsedSearchCollections.removeAll() }
                .onChange(of: store.workspace.collections.map(\.id)) { _, ids in
                    if !bulkCollections.isSubset(of: ids) { bulkCollections.removeAll() }
                }
                .onChange(of: visibleRequestIDs) { _, ids in selectedRows.formIntersection(ids) }
                .onChange(of: store.selection, initial: true) { _, id in
                    if selectedCollection.map({ bulkCollections.contains($0.id) }) != true {
                        bulkCollections.removeAll()
                    }
                    if id == nil { selector = nil }
                    guard let id, store.selected != nil else {
                        selectedRows.removeAll()
                        return
                    }
                    if !selectedRows.contains(id) { selectedRows = [id] }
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
                        detail(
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
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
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
            let selectedIDs = visibleRequestIDs.filter(selectedRows.contains)
            let drag = SidebarRequestDrag(ids: selectedIDs, generation: store.syncGeneration)
            let groups = store.workspace.collections
            // AppKit can reenter row measurement if it must establish the top row
            // and measure a batch of new rows in the same update. Install the first
            // collection or Unfiled first. Keep the list intact for search and reorder.
            let layout: SidebarLayout =
                !groups.isEmpty
                ? .grouped : (store.workspace.requests.isEmpty ? .empty : .unfiled)
            let ready = layout == sidebarLayout
            List(selection: sidebarSelection) {
                ForEach(groups.prefix(ready ? groups.count : 1)) { collection in
                    let expanded = collectionExpansion(collection.id)
                    let item = WorkspaceRowItem.collection(collection.id)
                    SidebarCollectionRow(
                        collection: collection, expanded: expanded, editing: renaming == item,
                        bulk: bulkCollections,
                        rename: { beginRename(item) }, finish: { finishRename(item, name: $0) }
                    ).tag(item)
                    if ready && expanded.wrappedValue {
                        let members = filtered(collection.id)
                        ForEach(members) { request in
                            requestRow(
                                request, drag: drag, lastChild: request.id == members.last?.id)
                        }
                    }
                }
                if !store.workspace.requests.isEmpty && (ready || groups.isEmpty) {
                    UnfiledDropTarget(empty: filtered(nil).isEmpty)
                        .selectionDisabled()
                    if ready {
                        ForEach(filtered(nil)) { request in requestRow(request, drag: drag) }
                    }
                }
            }.listStyle(.sidebar).scrollContentBackground(.hidden)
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
            if bulkCollections.isEmpty && selectedIDs.count > 1 {
                Divider()
                HStack(spacing: RillSpacing.controls) {
                    RillMenu {
                        requestActions(selectedIDs, nativeMenu: false)
                    } label: {
                        Label("\(selectedIDs.count) selected", systemImage: "checkmark.circle")
                            .lineLimit(1)
                    }.rillMenu(size: .compact)
                        .accessibilityHint("Open actions for the selected requests")
                    Spacer(minLength: 0)
                    Button(action: clearBulkSelection) {
                        Image(systemName: "xmark")
                    }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                        .help("Clear multi-selection").accessibilityLabel("Clear multi-selection")
                }.padding(.horizontal, 12).padding(.vertical, 6)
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
    private var visibleRequestIDs: [UUID] {
        let visibleCollections = store.workspace.collections.filter {
            collectionExpansion($0.id).wrappedValue
        }.map(\.id)
        let grouped = store.sidebarGroups
        return (visibleCollections.map(Optional.some) + [nil]).flatMap {
            (grouped[$0] ?? []).map(\.id)
        }
    }

    private var selectedCollection: RequestCollection? {
        guard store.selected == nil else { return nil }
        return store.editor.collectionTab(store.selection, in: store.workspace)
    }

    private var sidebarSelection: Binding<Set<WorkspaceRowItem>> {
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
                var visible = selectedRows.intersection(visibleRequestIDs)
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

    @ViewBuilder private func requestActions(_ ids: [UUID], nativeMenu: Bool = true) -> some View {
        let suffix = nativeMenu ? "…" : ""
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
            Button("Copy to collection" + suffix) {
                requestTransfer = RequestTransfer(requestIDs: ids, copy: true)
            }
            Button("Move to collection" + suffix) {
                requestTransfer = RequestTransfer(requestIDs: ids, copy: false)
            }
            Divider()
            Button("Move earlier") { store.shiftRequests(Set(ids), later: false) }
            Button("Move later") { store.shiftRequests(Set(ids), later: true) }
            Divider()
            Button(
                (ids.count == 1 ? "Delete request" : "Delete requests") + suffix,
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

    private func filtered(_ collection: UUID?) -> [RequestDraft] {
        store.sidebarGroups[collection] ?? []
    }
    @ViewBuilder private func requestRow(
        _ request: RequestDraft, drag: SidebarRequestDrag, lastChild: Bool = false
    )
        -> some View
    {
        let item = WorkspaceRowItem.request(request.id)
        let editing = renaming == item
        let selected = !editing && selectedRows.contains(request.id)
        let row = HStack(spacing: 10) {
            Text(request.method.rawValue).font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(methodColor(request.method)).lineLimit(1)
                .minimumScaleFactor(0.9).truncationMode(.middle)
                .frame(width: 42, alignment: .leading).help(request.method.rawValue)
                .rillControlProbe("sidebar.method." + request.id.uuidString)
            if editing {
                WorkspaceRowName(item: item, name: request.name) { newName in
                    finishRename(item, name: newName)
                }
                .onDisappear { finishRename(item, name: nil) }
                .rillControlProbe("request.renaming")
                Image(systemName: "return")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary).accessibilityHidden(true)
                    .allowsHitTesting(false)
            } else {
                Text(request.name)
                    .font(.system(size: 12, weight: selected ? .medium : .regular)).lineLimit(1)
                    .foregroundStyle(Color(nsColor: .labelColor))
                if selected && selectedRows.count > 1 {
                    Spacer(minLength: 0)
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(RillPalette.accent).accessibilityHidden(true)
                }
            }
        }
        // Align methods with the folder and keep the whole row selectable and draggable.
        .padding(.leading, request.collectionID == nil ? 0 : 24)
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .padding(.vertical, 5)
        .overlay(alignment: .leading) {
            if request.collectionID != nil {
                SidebarBranch(last: lastChild)
            }
        }
        .contentShape(Rectangle())
        // Keep a single draggable List row per request so only visible rows need
        // rendering. Its field editor owns the text selection during a rename.
        row.draggable(drag.value(for: request.id))
            .accessibilityElement(children: editing ? .contain : .combine)
            .accessibilityActions {
                if !editing {
                    Button("Rename request") { beginRename(item) }
                }
            }
            .help(
                editing
                    ? "Return to save · Escape to cancel"
                    : request.name + " · Double-click to rename"
            )
            .tag(item)
            .modifier(SidebarSelection(selected: selected, editing: editing))
            .dropDestination(for: String.self) { values, point in
                store.handleRequestDrop(
                    values, to: request.collectionID, relativeTo: request.id, after: point.y > 19)
            }
            #if DEBUG
                .background {
                    if RillPreview.checkingControls {
                        ControlProbe(name: "sidebar." + request.id.uuidString, selected: selected)
                    }
                }
            #endif
    }
    private func detail(inlineRequestTabs: Bool) -> some View {
        VStack(spacing: 0) {
            if store.selection != nil || !store.editor.openTabs.isEmpty {
                VStack(spacing: 0) {
                    if store.selection != nil { topbar(inlineRequestTabs: inlineRequestTabs) }
                    if !inlineRequestTabs && !store.editor.openTabs.isEmpty {
                        requestTabs.padding(.trailing, 16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .background { RillPalette.chrome.ignoresSafeArea(edges: .top) }
                .onDisappear { selector = nil }
                Divider()
            }
            if let request = store.selected {
                RequestEditor(request: binding(for: request))
                    .id(request.id)
            } else if let selection = store.selection, store.editor.spaceTabID == selection {
                WorkspaceOverview()
            } else if let collection = store.editor.collectionTab(
                store.selection, in: store.workspace)
            {
                CollectionOverview(collection: collection).id(collection.id)
            } else {
                WelcomeView()
            }
            Divider()
            HStack(spacing: 8) {
                if store.failedSave != nil, store.persistenceAvailable {
                    Button("Save failed", systemImage: "exclamationmark.triangle") {
                        store.showSaveFailure = true
                    }
                    .buttonStyle(RillInlineButtonStyle())
                    .foregroundStyle(RillPalette.destructive)
                    .rillControlProbe("save.review")
                } else {
                    if store.persistenceHealth == .saved && !store.checkpointFailed {
                        Image(systemName: "checkmark.circle").foregroundStyle(accent)
                    }
                    Text(store.saveStatus).layoutPriority(1)
                }
                Spacer(minLength: 0)
                if store.failedSave == nil && store.persistenceAvailable {
                    ExplanationShortcut()
                    Spacer(minLength: 0)
                }
                Button("⌘K  Search") { store.showPalette = true }
                    .buttonStyle(RillInlineButtonStyle()).fixedSize()
                    .help("Search requests, tools and help").rillExplain("Search Rill")
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 20).padding(
                .vertical, 9
            )
            .background(RillPalette.chrome)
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
                                    with: .scale(scale: 0.84, anchor: .topTrailing)))
                    }
                }
                .animation(RillMotion.selection(reduceMotion), value: selector)
            }
    }

    private var requestTabs: some View {
        let options: [(RequestTabFilter, String)] =
            [(.all, "All collections"), (.unfiled, "Unfiled")]
            + store.workspace.collections.map { (.collection($0.id), $0.name) }
        return HStack(spacing: RillSpacing.controls) {
            tabbar.frame(maxWidth: tabStripWidth)
            if store.selected != nil || store.tabFilter != .all {
                RequestChoice(
                    title: "Filter open tabs",
                    value: options.first { $0.0 == store.tabFilter }?.1 ?? "All collections",
                    selection: Binding(get: { store.tabFilter }, set: { store.filterTabs($0) }),
                    options: options
                ).frame(width: 148).disabled(store.running)
            }
            if let request = store.selected {
                Button {
                    store.testInChat(request.id)
                } label: {
                    Image(systemName: "flask.fill").foregroundStyle(RillPalette.accent)
                }
                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                .help("Test with AI").accessibilityLabel("Test with AI")
                .rillControlProbe("chat.test")
            }
        }
    }

    private func tabLabel(_ id: UUID) -> some View {
        HStack(spacing: 6) {
            if store.editor.pinnedTabs.contains(id) {
                Image(systemName: "pin.fill")
            }
            if let request = store.editor.request(id, in: store.workspace) {
                Text(request.method.rawValue)
                    .font(
                        .system(
                            size: 10, weight: .bold, design: .monospaced)
                    )
                    .foregroundStyle(methodColor(request.method))
                if store.selection == id {
                    // The active tab doubles as the title field. Bound long names
                    // so editing can never push the adjacent actions offscreen.
                    Text(request.name.isEmpty ? "Request name" : request.name)
                        .lineLimit(1).frame(minWidth: 88, maxWidth: 194)
                        .hidden().overlay {
                            TextField("Request name", text: binding(for: request).name)
                                .textFieldStyle(.plain).lineLimit(1)
                                .accessibilityLabel("Request name")
                                .help("Rename this request")
                                .rillControlProbe("request.name")
                        }
                } else {
                    Text(request.name).lineLimit(1).frame(maxWidth: 200)
                }
                if let status = store.lastStatus(id) {
                    Text(String(status)).monospacedDigit()
                        .foregroundStyle(
                            status < 400 ? RillPalette.accent : .orange
                        )
                        .accessibilityLabel("Last HTTP status \(status)")
                }
            } else if id == store.editor.spaceTabID {
                Label(
                    store.workspace.name ?? "Workspace",
                    systemImage: "square.grid.2x2"
                )
                .lineLimit(1).frame(maxWidth: 200)
            } else if let group = store.editor.collectionTab(
                id, in: store.workspace)
            {
                Label(
                    group.name, systemImage: group.icon?.symbol ?? "folder"
                )
                .lineLimit(1).frame(maxWidth: 200)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, store.editor.pinnedTabs.contains(id) ? 12 : 8)
        .frame(minHeight: 36)
        .contentShape(Rectangle())
    }

    private func closeTabLabel(_ id: UUID) -> String {
        if id == store.editor.spaceTabID { return "Close workspace tab" }
        if let group = store.editor.collectionTab(id, in: store.workspace) {
            return "Close collection tab \(group.name)"
        }
        let name = store.editor.request(id, in: store.workspace)?.name ?? ""
        return name.isEmpty ? "Close untitled request tab" : "Close request tab \(name)"
    }

    private var tabbar: some View {
        let tabs = store.visibleTabs
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(tabs, id: \.self) { id in
                        HStack(spacing: 0) {
                            if store.selection == id && store.selected != nil {
                                tabLabel(id)
                            } else {
                                Button {
                                    store.selection = id
                                } label: {
                                    tabLabel(id)
                                }.buttonStyle(RillInlineButtonStyle(showsGlass: false))
                            }
                            if !store.editor.pinnedTabs.contains(id) {
                                Button {
                                    store.closeTab(id)
                                } label: {
                                    Image(systemName: "xmark").font(.system(size: 9))
                                }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                                    .help("Close tab")
                                    .accessibilityLabel(closeTabLabel(id))
                            }
                        }.font(.callout.weight(.medium))
                            .padding(.trailing, store.editor.pinnedTabs.contains(id) ? 0 : 4)
                            .rillSelection(store.selection == id)
                            .overlay(
                                RequestTabMenu(
                                    request: store.editor.request(id, in: store.workspace) != nil,
                                    pinned: store.editor.pinnedTabs.contains(id),
                                    canEdit: store.canEdit,
                                    hasLeft: tabs.first != id,
                                    hasRight: tabs.last != id
                                ) { action in
                                    guard store.editor.openTabs.contains(id) else { return }
                                    switch action {
                                    case .pin: store.togglePin(id)
                                    case .close: store.closeTab(id, force: true)
                                    case .left: store.closeTabs(.left, relativeTo: id)
                                    case .right: store.closeTabs(.right, relativeTo: id)
                                    case .all: store.closeTabs(.all)
                                    case .askRill: store.testInChat(id)
                                    case .duplicate: store.duplicateRequests([id])
                                    case .move:
                                        requestTransfer = RequestTransfer(
                                            requestIDs: [id], copy: false)
                                    }
                                }
                            ).id(id).accessibilityAddTraits(
                                store.selection == id ? .isSelected : [])
                    }
                }.padding(.leading, 16).padding(.trailing, store.selected == nil ? 16 : 2)
                    .modifier(GlassSelectionGroup(selection: store.selection, radius: 18))
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.width
                    } action: {
                        tabStripWidth = $0
                    }
            }.onChange(of: store.tabFilter) {
                if let id = store.selection { proxy.scrollTo(id, anchor: nil) }
            }.onChange(of: store.selection, initial: true) { _, id in
                if let id { proxy.scrollTo(id, anchor: nil) }
            }
        }
        // A horizontal lazy stack otherwise competes with the editor for vertical
        // space. Reserve the same height for requests and collections.
        .frame(height: RillControlSize.compact.height + 14)
    }
    private func topbar(inlineRequestTabs: Bool) -> some View {
        HStack(spacing: RillSpacing.controls) {
            if inlineRequestTabs {
                requestTabs
                Button {
                    store.openSpaceTab()
                } label: {
                    Image(systemName: "square.split.2x2")
                }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                    .help("Open workspace tab").accessibilityLabel("Open workspace tab")
            } else {
                Button {
                    store.openSpaceTab()
                } label: {
                    Label("Workbench", systemImage: "square.split.2x2").font(
                        .callout.weight(.medium))
                }.buttonStyle(RillButtonStyle(emphasis: .quiet)).help(
                    "Open workspace tab"
                )
                .accessibilityLabel("Open workspace tab")
            }
            Spacer()
            AskRillButton(chatVisible: store.agentChatVisible) { store.openAgentHome() }
            Divider().frame(height: 20)
            EnvironmentSwitcher { selector = selector == .environment ? nil : .environment }
                .environment(\.rillExpanded, selector == .environment)
            RequestLayoutSelector { selector = selector == .layout ? nil : .layout }
                .environment(\.rillExpanded, selector == .layout)
                .focusable()
                .focused($layoutFocused)
                .focusEffectDisabled(restoringPointerFocus)
                .onChange(of: layoutFocused) { _, focused in
                    if !focused { restoringPointerFocus = false }
                }
                .onChange(of: selector) { previous, current in
                    // When the focused row disappears, AppKit can otherwise select the
                    // first editable field in the newly arranged workbench (the title).
                    if previous == .layout && current == nil {
                        let event = NSApp.currentEvent?.type
                        restoringPointerFocus = event != .keyDown && event != .keyUp
                        layoutFocused = true
                    }
                }
                .rillControlProbe("layout.button")
            Button {
                store.showPalette = true
            } label: {
                Image(systemName: "command")
            }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon)).help("Search Rill (⌘K)")
                .accessibilityLabel("Search Rill")
        }.padding(.leading, inlineRequestTabs ? 0 : 20).padding(.trailing, 20)
            .padding(.vertical, inlineRequestTabs ? 12 : 9)
    }
}

private struct SidebarCollectionRow: View {
    @EnvironmentObject private var store: WorkbenchStore
    let collection: RequestCollection
    @Binding var expanded: Bool
    let editing: Bool
    let bulk: Set<UUID>
    let rename: () -> Void
    let finish: (String?) -> Void
    @ViewState private var targeted = false

    private var selected: Bool {
        if !bulk.isEmpty { return !editing && bulk.contains(collection.id) }
        return !editing && store.selected == nil
            && store.editor.collectionTab(store.selection, in: store.workspace)?.id == collection.id
    }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                expanded.toggle()
            } label: {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(RillInlineButtonStyle(radius: 7, showsGlass: false))
            .accessibilityLabel((expanded ? "Collapse " : "Expand ") + collection.name)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            HStack(spacing: 8) {
                WorkspaceIconView(icon: collection.icon)
                if editing {
                    WorkspaceRowName(
                        item: .collection(collection.id), name: collection.name, finish: finish
                    )
                    .onDisappear { finish(nil) }
                    .rillControlProbe("collection.renaming")
                    Image(systemName: "return")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                        .allowsHitTesting(false)
                } else {
                    Text(collection.name).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(selected ? Color(nsColor: .labelColor) : .primary)
                    Spacer(minLength: 0)
                }
            }
            .font(.headline)
            .frame(minHeight: RillControlSize.standard.height)
            .contentShape(Rectangle())
            .accessibilityElement(children: editing ? .contain : .combine)
            .accessibilityActions {
                if !editing { Button("Rename collection", action: rename) }
            }
            .help(
                editing
                    ? "Return to save · Escape to cancel"
                    : collection.name
                        + " · Command-click to select multiple · Shift-click a range · Double-click to rename · Drag to reorder"
            )
            RillMenu {
                if bulk.contains(collection.id) {
                    Button(
                        "Delete \(bulk.count) collections", systemImage: "trash", role: .destructive
                    ) {
                        store.deleteCollections(bulk)
                    }
                } else {
                    CollectionSettingsMenu(store: store, collection: collection)
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .rillMenu(size: .compactIcon)
            .disabled(!store.canEdit)
            .help("Actions for " + collection.name)
            .accessibilityLabel("Actions for " + collection.name)
            #if DEBUG
                .background {
                    if RillPreview.checkingControls {
                        ControlProbe(name: "collectionActions." + collection.name)
                    }
                }
            #endif
        }
        .contentShape(Rectangle())
        // Install the drag source at the same level as the native row. A drag
        // gesture nested on the title can swallow the List's selection click.
        .draggable("rill.collection." + collection.id.uuidString)
        .modifier(SidebarSelection(selected: selected, editing: editing, targeted: targeted))
        .dropDestination(for: String.self) { values, _ in
            guard store.handleCollectionDrop(values, on: collection.id) else { return false }
            if !expanded, values.first?.hasPrefix("rill.collection.") != true { expanded = true }
            return true
        } isTargeted: {
            targeted = $0
        }
        #if DEBUG
            .background {
                if RillPreview.checkingControls {
                    ControlProbe(name: "collection." + collection.name, selected: selected)
                }
            }
        #endif
    }
}

struct RequestEditor: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var request: RequestDraft
    @FocusState private var urlFocused: Bool
    @ViewState private var prompt = ""
    @ViewState private var beforeTyping: RequestDraft?
    @ViewState private var assistantTarget: RequestDraft?
    private var prompting: Bool { store.composingDescription == request.id }
    private func endPrompt() {
        prompt = ""
        store.composingDescription = nil
        beforeTyping = nil
    }
    private func submitAddress() {
        if prompting {
            if !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                assistantTarget = request
            }
        } else {
            store.send()
        }
    }
    private var address: Binding<String> {
        Binding(
            get: { prompting ? prompt : request.url },
            set: { value in
                if prompting {
                    prompt = value
                    return
                }
                let command = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if command.range(
                    of: #"^(?:/usr/bin/)?(?:curl|http|https)\s"#, options: .regularExpression)
                    != nil
                {
                    store.commandImportText = command
                    store.showCommandImport = true
                } else if let description = RequestSuggestion.inlinePrompt(value) {
                    if let previous = beforeTyping, previous.id == request.id {
                        var original = request
                        original.url = previous.url
                        original.pathParameters = previous.pathParameters
                        request = original
                    }
                    prompt = description
                    store.composingDescription = request.id
                } else {
                    var edited = request
                    edited.url = value
                    RequestPathParameters.synchronize(&edited)
                    request = edited
                }
            })
    }
    @ViewState<String> private var section = RillPreview.section
    @AppStorage("requestLayout") private var requestLayout = "automatic"
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: RillSpacing.controls) {
                HStack(spacing: RillSpacing.controls) {
                    HTTPMethodPicker(method: $request.method).frame(width: RillControlWidth.method)
                    Divider().frame(height: 18)
                    if !prompting && !request.url.isEmpty && !request.url.contains("://")
                        && !request.url.hasPrefix("{{")
                    {
                        RillSelect(
                            title: "Default URL scheme", value: store.defaultRequestScheme + "://",
                            selection: $store.defaultRequestScheme, size: .compact,
                            options: [("https", "HTTPS"), ("http", "HTTP")]
                        ).fixedSize()
                            .help(
                                "Choose the default scheme for bare hosts and localhost shortcuts")
                    }
                    RequestAddressField(
                        text: address, prompting: prompting, focused: urlFocused,
                        submit: submitAddress
                    )
                    .focused($urlFocused)
                    .onChange(of: urlFocused) { _, focused in
                        if focused && !prompting { beforeTyping = request }
                    }
                    .sheet(item: $assistantTarget) { original in
                        RequestSuggestionView(
                            prompt: prompt, replacing: original, onApplied: { endPrompt() }
                        )
                        .environmentObject(store)
                    }
                    .frame(maxWidth: .infinity)
                    Button {
                        urlFocused = true
                    } label: {
                        Image(systemName: "link")
                    }
                    .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                    .keyboardShortcut("l")
                    .help("Focus URL (⌘L)").accessibilityLabel("Focus request URL")
                    .contextMenu {
                        Picker("Default URL scheme", selection: $store.defaultRequestScheme) {
                            Text("HTTPS").tag("https")
                            Text("HTTP").tag("http")
                        }
                    }
                    Button("cURL") {
                        store.commandImportText = ""
                        store.showCommandImport = true
                    }
                    .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                    .help("Enter a cURL or HTTPie command and review it as a new request")
                    .accessibilityLabel("Enter a cURL or HTTPie command")
                    Button {
                        if prompting {
                            endPrompt()
                        } else {
                            store.composingDescription = request.id
                        }
                        urlFocused = true
                    } label: {
                        if prompting {
                            Image(systemName: "xmark.circle.fill")
                        } else {
                            Image(systemName: "wand.and.stars").foregroundStyle(RillPalette.info)
                        }
                    }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                        .accessibilityLabel(
                            prompting ? "Cancel description" : "Describe this request"
                        )
                        .help(
                            prompting
                                ? "Return to URL"
                                : "Describe a request in this field, then review it before applying"
                        )
                    if !prompting { VariableNavigator(address: $request.url) }
                }
                .padding(5)
                .modifier(RillFieldSurface(focused: urlFocused, radius: 22))
                .overlay {
                    RequestActivity(
                        running: store.running, responseID: store.response?.id, focused: urlFocused,
                        visible: !store.agentChatVisible)
                }
                if prompting {
                    Button("Review") { submitAddress() }
                        .buttonStyle(RillButtonStyle(emphasis: .primary, size: .send))
                        .keyboardShortcut(
                            store.agentChatVisible
                                ? nil : KeyboardShortcut(.return, modifiers: .command)
                        )
                        .disabled(
                            prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || !store.canEdit)
                } else if store.welcomeDemoNeedsRestart && !store.running {
                    Button("Restart sample", systemImage: "arrow.clockwise") {
                        store.runWelcomeDemo()
                    }
                    .buttonStyle(RillButtonStyle(emphasis: .primary, size: .send))
                    .keyboardShortcut(
                        store.agentChatVisible
                            ? nil : KeyboardShortcut(.return, modifiers: .command)
                    )
                    .disabled(!store.canRunWelcomeDemo)
                    .help("Restart the sample API on this Mac and send this request.")
                } else if store.running {
                    Button {
                        store.cancel()
                    } label: {
                        Label("Cancel", systemImage: "stop.fill")
                    }.buttonStyle(RillButtonStyle(size: .send))
                        .rillControlProbe("request.cancel")
                } else {
                    Button {
                        store.send()
                    } label: {
                        Label("Send", systemImage: "arrow.up.right")
                    }
                    .buttonStyle(
                        RillButtonStyle(
                            emphasis: .primary, size: .send,
                            primaryFill: methodColor(request.method))
                    )
                    .rillControlProbe("request.send")
                    .keyboardShortcut(
                        store.agentChatVisible
                            ? nil : KeyboardShortcut(.return, modifiers: .command)
                    ).disabled(
                        request.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || !store.canEdit
                    ).help(
                        request.url.isEmpty
                            ? "Enter a URL to send this request" : "Send request (⌘↵)")
                }
            }.padding(.horizontal, RillSpacing.section).padding(.vertical, 12)
                .background(RillPalette.request)
            Divider()
            GeometryReader { geometry in
                let horizontal =
                    requestLayout == "horizontal"
                    || (requestLayout == "automatic" && geometry.size.width >= 1050)
                // The header can first be measured with no height left for the editor.
                // Wait for a real viewport before AppKit seeds the divider position.
                if geometry.size.width > 0 && geometry.size.height > 0 {
                    RequestSplitView(
                        vertical: horizontal,
                        size: geometry.size,
                        leading: paneStyle(
                            boundedPane { composition }.background(RillPalette.request)
                        ).environment(\.rillRequestAccent, methodColor(request.method)),
                        trailing: paneStyle(
                            boundedPane {
                                // Reset response navigation for each exchange without rebuilding the split view.
                                ResponseView(
                                    exchange: store.response, running: store.running,
                                    workbench: true
                                )
                                .id(store.response?.id)
                                .overlay(alignment: .top) {
                                    ResponseArrival(id: store.running ? nil : store.response?.id)
                                        .frame(height: 34)
                                }
                            }.background(RillPalette.response))
                    ).id(horizontal)
                }
            }
        }
        .onAppear {
            if let focus = store.importedRequestFocus, focus.id == request.id {
                section = focus.section
                store.importedRequestFocus = nil
            } else if store.reviewTestID == request.id {
                section = "Checks"
                store.reviewTestID = nil
            } else if store.isWelcomeDemo {
                section = "Checks"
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
            .rillControls()
            #if DEBUG
                .background(AppearanceProbe(.pane))
            #endif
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
            HStack(spacing: 4) {
                RillTabs(
                    titles: [
                        "Parameters", "Headers", "Body", "GraphQL", "Auth", "Checks", "Workflow",
                    ],
                    selection: $section,
                    badges: [
                        "Parameters": request.parameters.filter(\.enabled).count
                            + (request.pathParameters?.filter(\.enabled).count ?? 0),
                        "Headers": request.headers.filter(\.enabled).count,
                        "Checks": (request.expectedStatus.isEmpty ? 0 : 1)
                            + (request.bodyContains.isEmpty ? 0 : 1),
                    ]
                )
                RillGuideButton(.requestSection(section))
            }.padding(.horizontal, RillSpacing.section).padding(.vertical, 2)
            Divider()
            GeometryReader { _ in
                Group {
                    switch section {
                    case "Parameters": RequestParametersView(request: $request)
                    case "Headers":
                        FieldEditor(fields: $request.headers, noun: "header", requestHeaders: true)
                    case "Body": BodyComposer(request: $request)
                    case "Auth":
                        AuthenticationComposer(request: $request)
                    case "GraphQL": GraphQLComposer(request: $request)
                    case "Workflow": WorkflowEditor(request: $request)
                    default: ResponseChecksEditor(request: $request) { section = "Workflow" }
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
    @SwiftUI.Environment(\.rillControlAccent) private var controlAccent
    @Binding var fields: [Field]
    var noun: String
    var highlight: UUID?
    var pathRequest: Binding<RequestDraft>?
    var requestHeaders = false
    private var requestRow: Bool { pathRequest != nil || requestHeaders || noun == "form field" }
    @FocusState private var editingKey: UUID?

    private func appendField() {
        let field = Field()
        fields.append(field)
        if requestRow { editingKey = field.id }
    }
    private var addField: some View {
        Button("Add \(noun)", systemImage: "plus", action: appendField)
            .buttonStyle(RillButtonStyle(size: .compact))
    }
    var body: some View {
        GeometryReader { viewport in editor(width: viewport.size.width) }
    }

    private func editor(width: CGFloat) -> some View {
        let narrow = width < (noun == "form field" ? 560 : requestRow ? 500 : 470)
        let layout =
            narrow
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 4))
        // Variable rows need room for both the URL and the extra masking button.
        let keyFraction: CGFloat = noun == "variable" ? 0.27 : 0.34
        let keyWidth = min(280, max(76, (width - 2 * RillSpacing.section) * keyFraction))
        // The path rows have no key menu. Keep the start of both value columns aligned.
        let keyColumn = keyWidth + RillControlSize.compactIcon.height + 4
        let headers = noun == "header"
        let protected =
            noun == "variable"
            ? SharedVariables.maskedNames(in: store.workspace.environments) : []
        let names = InputSuggestions.keys(
            prefix: "", headers: headers, workspace: store.workspace,
            drafts: headers ? store.editor.drafts : [],
            excludingRequest: requestHeaders || pathRequest != nil ? store.selection : nil)
        let variables = InputSuggestions.variables(in: store.environment)
        let baseURL = store.editorLinkBase
        return ScrollViewReader { proxy in
            RillScrollView {
                VStack(alignment: .leading, spacing: RillSpacing.controls) {
                    if let pathRequest {
                        PathParameterFields(
                            request: pathRequest, keyColumn: keyColumn, narrow: narrow)
                    }
                    if pathRequest != nil || requestHeaders {
                        HStack(spacing: 12) {
                            RequestFieldHeading(
                                title: requestHeaders ? "Request headers" : "Query parameters",
                                icon: requestHeaders ? "list.bullet.indent" : "list.bullet")
                            addField
                            if requestHeaders {
                                Spacer(minLength: 0)
                                Button {
                                    store.showEnvironments = true
                                } label: {
                                    ViewThatFits(in: .horizontal) {
                                        Label("Variables", systemImage: "curlybraces").fixedSize()
                                        Image(systemName: "curlybraces")
                                    }
                                }
                                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                                .help("Manage environment variables").accessibilityLabel(
                                    "Manage environment variables")
                            }
                        }
                    }
                    if !narrow && !fields.isEmpty && requestRow {
                        RequestFieldColumns(key: "Key", keyWidth: keyColumn)
                    } else if !narrow && !fields.isEmpty {
                        HStack(spacing: 4) {
                            Text("Key").frame(width: keyColumn, alignment: .leading)
                            Text("Value")
                        }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            .padding(.leading, 26 + RillControlSize.standard.inset)
                    }
                    ForEach(Array(fields.enumerated()), id: \.element.id) { index, field in
                        let binding = $fields.element(field)
                        let hidden = field.isMasked == true || protected.contains(field.name)
                        // A key can be blank, duplicated or private. Use the same row
                        // number for the editable fields and their immediate actions.
                        let row = "\(noun) \(index + 1)"
                        let values =
                            headers
                            ? InputSuggestions.headerValues(for: field.name, prefix: "") : []
                        layout {
                            HStack(spacing: 4) {
                                Toggle("Enable \(noun)", isOn: binding.enabled)
                                    .toggleStyle(RillCheckboxStyle(iconOnly: true))
                                    .accessibilityLabel("Enable \(row)")
                                SuggestedField(
                                    placeholder: "Key", text: binding.name, items: names,
                                    headers: headers, grouped: requestRow
                                )
                                .focused($editingKey, equals: field.id)
                                .accessibilityLabel("Key for \(row)")
                                .frame(width: narrow ? nil : keyWidth)
                                .rillControlProbe("suggest.key")
                                FieldSuggestions(
                                    title: headers ? "Header names" : "Key suggestions",
                                    icon: "chevron.down", selection: binding.name, items: names,
                                    headerNames: headers
                                )
                                .help(headers ? "Browse headers and their uses" : "Key suggestions")
                                .rillControlProbe("suggest.keys")
                                if noun == "form field" {
                                    TextFileControl(
                                        name: binding.fileTextName, value: binding.value
                                    )
                                    .labelStyle(.iconOnly).fixedSize()
                                }
                            }
                            HStack(spacing: 4) {
                                if requestRow && !narrow {
                                    Divider().frame(height: 18).padding(.trailing, 6)
                                }
                                if hidden {
                                    SecureField("Masked value", text: binding.value)
                                        .accessibilityLabel("Masked value for \(row)")
                                } else {
                                    SuggestedField(
                                        placeholder: "Value or {{variable}}", text: binding.value,
                                        items: values, variables: variables, headers: headers,
                                        grouped: requestRow
                                    )
                                    .accessibilityLabel("Value for \(row)")
                                    .rillControlProbe("suggest.value")
                                    FieldSuggestions(
                                        title: "Value suggestions", icon: "curlybraces",
                                        selection: binding.value, items: values,
                                        variables: variables
                                    )
                                    .help("Value suggestions and environment variables")
                                    MessageToolsButton(
                                        text: binding.value, kind: .text, baseURL: baseURL)
                                }
                                if requestRow {
                                    Button {
                                        binding.wrappedValue.isMasked = hidden ? nil : true
                                    } label: {
                                        Image(systemName: hidden ? "eye" : "eye.slash")
                                    }
                                    .buttonStyle(
                                        RillButtonStyle(emphasis: .quiet, size: .compactIcon)
                                    )
                                    .accessibilityLabel(
                                        hidden ? "Reveal value for \(row)" : "Mask value for \(row)"
                                    )
                                    .help(
                                        hidden
                                            ? "Reveal value"
                                            : "Hide this value in the editor. The value stays in plain text in the workspace."
                                    )
                                }
                                if noun == "variable" {
                                    Button {
                                        if field.name.isEmpty {
                                            binding.wrappedValue.isMasked = hidden ? nil : true
                                        } else {
                                            SharedVariables.mask(
                                                field.name, enabled: !hidden, in: &store.workspace)
                                        }
                                    } label: {
                                        Image(systemName: hidden ? "eye" : "eye.slash")
                                    }
                                    .buttonStyle(
                                        RillButtonStyle(emphasis: .quiet, size: .compactIcon)
                                    )
                                    .help(
                                        hidden
                                            ? "Reveal this variable in all environments"
                                            : "Mask this variable in all environments. Workspace values remain plain text."
                                    )
                                    .accessibilityLabel(
                                        hidden ? "Reveal \(row)" : "Mask \(row)")
                                }
                                Button {
                                    fields.removeAll { $0.id == field.id }
                                } label: {
                                    Image(systemName: requestRow ? "xmark" : "minus.circle")
                                }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                                    .foregroundStyle(.secondary)
                                    .help("Remove \(noun)").accessibilityLabel("Remove \(row)")
                            }.padding(.leading, narrow ? 26 : 0)
                        }
                        .modifier(RequestFieldRow(grouped: requestRow, enabled: field.enabled))
                        .background {
                            if field.id == highlight {
                                RoundedRectangle(cornerRadius: 9).fill(
                                    controlAccent.opacity(0.14)
                                ).padding(-3)
                            }
                        }.id(field.id)
                    }
                    if pathRequest == nil && !requestHeaders {
                        addField.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                    }
                    if fields.isEmpty {
                        let notice = RillNotice(
                            text: requestHeaders
                                ? "Add a header name and value."
                                : "Add a key and value, or use {{variables}} from your environment.",
                            icon: "list.bullet.rectangle"
                        )
                        if requestRow {
                            Button(action: appendField) { notice.contentShape(Rectangle()) }
                                .buttonStyle(RillInlineButtonStyle(radius: 12))
                                .accessibilityHint("Add \(noun)")
                        } else {
                            notice
                        }
                    }
                }.padding(RillSpacing.section)
            }.onChange(of: editingKey) { _, id in
                if let id, requestRow { proxy.scrollTo(id) }
            }.task(id: highlight) {
                if let highlight {
                    await Task.yield()
                    proxy.scrollTo(highlight, anchor: .center)
                }
            }
        }
    }
}
