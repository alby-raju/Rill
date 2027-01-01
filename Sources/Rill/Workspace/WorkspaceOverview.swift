import RillCore
import SwiftUI

struct WorkspaceOverview: View {
    @EnvironmentObject private var store: WorkbenchStore
    @ViewState private var showVariables = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if store.allowsLocalSpaces {
                    LocalSpacesMenu().frame(maxWidth: 220)
                } else {
                    WorkspaceIconView(icon: store.workspace.icon).font(.title2)
                    Text(store.workspace.name ?? "Default workspace")
                        .font(.headline).lineLimit(1)
                }
                RillGuideButton(showVariables ? .environments : .collection)
                Spacer(minLength: 0)
                RillSegments(
                    title: "Show", selection: $showVariables,
                    options: [(false, "Library"), (true, "Variables")],
                    icons: [false: "books.vertical", true: "curlybraces"]
                ).frame(width: 244)
                Button("Environments") { store.showEnvironments = true }
            }
            .frame(maxWidth: 920)
            .padding(.horizontal, 28).padding(.vertical, 14)
            Divider()
            if showVariables {
                EnvironmentTable(embedded: true)
            } else {
                RillScrollView {
                    library
                        .frame(maxWidth: 920)
                        .padding(.horizontal, 28).padding(.vertical, 20)
                        .frame(maxWidth: .infinity)
                }
                .background(RillPalette.request)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var library: some View {
        let groups = Dictionary(grouping: store.workspace.requests, by: \.collectionID)
        return LazyVStack(alignment: .leading, spacing: 10) {
            LibraryAssistant().padding(.bottom, 10)
            HStack {
                sectionTitle("Collections")
                Spacer()
                Button("New collection", systemImage: "plus") {
                    store.newCollection()
                }
                .buttonStyle(RillButtonStyle())
                .disabled(!store.canEdit)
            }
            ForEach(store.workspace.collections) { group in
                collectionRow(group, count: groups[group.id]?.count ?? 0)
            }
            if store.workspace.collections.isEmpty {
                Text("Create a collection to group requests and share authentication.")
                    .foregroundStyle(.secondary)
            }
            if let unfiled = groups[nil], !unfiled.isEmpty {
                sectionTitle("Unfiled").padding(.top, 10)
                ForEach(unfiled) { item in
                    OverviewRequestRow(request: item)
                }
            }
            Divider().padding(.top, 10)
            autosave
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 19, weight: .semibold, design: .rounded))
            .accessibilityAddTraits(.isHeader)
    }

    private func collectionRow(_ group: RequestCollection, count: Int) -> some View {
        LibraryRow(height: 54, item: .collection(group.id), name: group.name) {
            WorkspaceIconView(icon: group.icon)
                .font(.system(size: 17, weight: .medium))
                .frame(width: 34, height: 34)
                .background(
                    RillPalette.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            Text(group.name).font(.headline).lineLimit(1)
            Spacer()
            Text(count == 1 ? "1 request" : "\(count) requests")
                .foregroundStyle(.secondary).monospacedDigit()
        } actions: {
            RillMenu("Settings") {
                CollectionSettingsMenu(store: store, collection: group)
            }.rillMenu(size: .compact).fixedSize().disabled(!store.canEdit)
                .accessibilityLabel("Settings for \(group.name)")
                .rillControlProbe("row.settings")
        }
        .rillControlProbe("library.collection." + group.id.uuidString)
        .contextMenu {
            CollectionSettingsMenu(store: store, collection: group, nativeMenu: true)
                .disabled(!store.canEdit)
        }
    }

    private var autosave: some View {
        let problem =
            !store.persistenceAvailable || store.persistenceHealth == .failed
            || store.checkpointFailed
        let pending = store.hasUnsavedChanges || store.loading || store.dirtyCount > 0
        return HStack(spacing: 10) {
            Image(
                systemName: problem
                    ? "exclamationmark.triangle"
                    : pending ? "arrow.triangle.2.circlepath" : "checkmark.circle"
            )
            .font(.title3)
            .foregroundStyle(
                problem ? RillPalette.destructive : pending ? RillPalette.info : RillPalette.accent
            )
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Autosave").font(.headline)
                Text(store.saveStatus).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if store.failedSave != nil, store.persistenceAvailable,
                store.persistenceHealth == .failed
            {
                Button("Retry saving") { store.retrySaving() }
                    .buttonStyle(RillButtonStyle(size: .compact)).disabled(!store.canEdit)
            }
        }
        .padding(.vertical, 4)
    }
}

/// The row owns the highlight. Its menu and AI actions remain separate buttons.
private struct LibraryRow<Label: View, Actions: View>: View {
    @EnvironmentObject private var store: WorkbenchStore
    let height: CGFloat
    let item: WorkspaceRowItem
    let name: String
    @ViewBuilder let label: Label
    @ViewBuilder let actions: Actions
    @ViewState private var hovered = false
    @ViewState private var editing = false
    @FocusState private var focused: Bool
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func beginRename() {
        guard store.canEdit else { return }
        editing = true
    }

    private func finishRename(_ value: String?) {
        guard editing else { return }
        editing = false
        item.rename(to: value, in: store)
    }

    var body: some View {
        HStack(spacing: 0) {
            if editing {
                WorkspaceRowName(item: item, name: name, finish: finishRename)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: height)
                    .onDisappear { finishRename(nil) }
                    .rillControlProbe("library.renaming")
            } else {
                // Opening navigates away from this list. Resolve the click
                // count before opening so the second click stays on this row.
                HStack(spacing: 12) { label }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                    .contentShape(Rectangle())
                    .gesture(
                        TapGesture(count: 2).onEnded { beginRename() }
                            .exclusively(before: TapGesture().onEnded { item.open(in: store) })
                    )
                    .focusable().focusEffectDisabled().focused($focused)
                    .onKeyPress(.space) {
                        item.open(in: store)
                        return .handled
                    }
                    .onKeyPress(.return) {
                        beginRename()
                        return .handled
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { item.open(in: store) }
                    .accessibilityAction(named: "Rename") { beginRename() }
                    .help(name + " · Double-click to rename")
            }
            HStack(spacing: RillSpacing.controls) { actions }
                .padding(.trailing, 12)
        }
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .onHover { hovered = $0 }
        .background {
            LibrarySurface(hovered: hovered, focused: focused)
                .animation(RillMotion.transition(reduceMotion), value: hovered)
        }
    }
}

private struct LibrarySurface: View {
    var hovered = false
    var focused = false
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let accent = RillPalette.accent
        shape.fill(RillPalette.response)
            .overlay { RillOutline(shape: shape) }
            .overlay {
                if hovered || focused {
                    shape.fill(
                        LinearGradient(
                            colors: [accent.opacity(0.14), accent.opacity(0.055)],
                            startPoint: .leading, endPoint: .trailing))
                    shape.strokeBorder(
                        accent.opacity(focused || contrast == .increased ? 1 : 0.48),
                        lineWidth: focused ? 2 : 1)
                }
            }
            .allowsHitTesting(false)
    }
}

private struct LibraryAssistant: View {
    @EnvironmentObject private var store: WorkbenchStore

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("What are you testing today?")
                    .font(.system(size: 29, weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Text("Explain a request, draft JSON or get ideas for checks.")
                    .font(.system(size: 15)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Ask Rill", systemImage: "sparkles") {
                        store.openAgentHome()
                    }
                    .buttonStyle(AskRillActionStyle.launcher(chatVisible: store.agentChatVisible))
                    .help("Open Ask Rill (⇧⌘J)")
                    .accessibilityHint("Open your AI assistant for API testing.")
                    .rillControlProbe("library.ask")
                    Button("What can you do?") {
                        store.openAgentChat(prompt: "What can you do?")
                    }
                    .help("Ask about API testing and editing")
                    .rillControlProbe("library.explore")
                    Button("Plan a load test", systemImage: "waveform.path.ecg") {
                        store.openAgentChat(prompt: "Load test 20 requests with concurrency 2")
                    }
                    .help("Prepare a prompt for 20 requests, up to 2 at once")
                    .rillControlProbe("library.load")
                }
                .buttonStyle(RillButtonStyle())
                .padding(.top, 8)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            LibraryIllustration()
                .aspectRatio(1.52, contentMode: .fit)
                .frame(maxWidth: 266)
        }
    }
}

struct CollectionOverview: View {
    @EnvironmentObject private var store: WorkbenchStore
    let collection: RequestCollection
    @ViewState private var search = ""

    var body: some View {
        let members = store.workspace.requests.filter { $0.collectionID == collection.id }
        let visible =
            search.isEmpty
            ? members
            : members.filter {
                $0.name.localizedCaseInsensitiveContains(search)
                    || $0.method.rawValue.localizedCaseInsensitiveContains(search)
            }
        return RillScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                header(count: members.count)
                authentication
                if !members.isEmpty {
                    HStack(spacing: RillSpacing.controls) {
                        RillSearchField(
                            "Filter by name or method", text: $search, probe: "collection.filter")
                        NewRequestControl(collectionID: collection.id, emphasis: .secondary)
                            .fixedSize()
                    }.padding(.top, 6)
                    if visible.isEmpty {
                        Text("No requests match your filter.").foregroundStyle(.secondary)
                    }
                    ForEach(visible) { item in
                        OverviewRequestRow(request: item)
                    }
                }
            }
            .frame(maxWidth: 920)
            .padding(.horizontal, 28).padding(.vertical, 20)
            .frame(maxWidth: .infinity)
        }
        .background(RillPalette.request)
    }

    private func header(count: Int) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    WorkspaceIconView(icon: collection.icon)
                    Text(collection.name)
                        .font(.system(size: 29, weight: .bold, design: .rounded))
                        .lineLimit(1).truncationMode(.middle)
                        .accessibilityAddTraits(.isHeader).help(collection.name)
                    RillGuideButton(.collection)
                }
                .font(.title2)
                Text(summary(count: count))
                    .font(.system(size: 15)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if count == 0 {
                        NewRequestControl(collectionID: collection.id).fixedSize()
                    } else {
                        CollectionTestButton(chat: store.agentChat, collectionID: collection.id)
                    }
                    Button("Edit", systemImage: "pencil") {
                        store.renameCollection(collection)
                    }.disabled(!store.canEdit).help("Rename or edit this collection")
                    RillMenu {
                        CollectionSettingsMenu(
                            store: store, collection: collection, showOpen: false)
                    } label: {
                        Image(systemName: "ellipsis")
                    }.rillMenu(size: .icon).disabled(!store.canEdit)
                        .accessibilityLabel("Collection actions").help("Collection actions")
                }
                .padding(.top, 7)
            }
            .frame(maxWidth: 426, alignment: .leading)
            .layoutPriority(1)
            Spacer(minLength: 0)
            CollectionIllustration()
                .aspectRatio(1.52, contentMode: .fit)
                .frame(maxWidth: 266)
        }
        .contentShape(Rectangle())
        .contextMenu {
            CollectionSettingsMenu(
                store: store, collection: collection, showOpen: false, nativeMenu: true
            )
            .disabled(!store.canEdit)
        }
    }

    private func summary(count: Int) -> String {
        switch count {
        case 0: "Add a request to start testing this collection."
        case 1: "Review this request before you run it."
        case 2: "Review both requests before you run them."
        default: "Review all \(count) requests before you run them."
        }
    }

    private var authentication: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: RillSpacing.controls) {
                Label("Inherited authentication", systemImage: "lock")
                    .font(.headline).fixedSize()
                Spacer(minLength: 0)
                RillSelect(
                    title: "Profile",
                    value: store.workspace.authProfiles?.first {
                        $0.id == collection.authProfileID
                    }?.name ?? "None",
                    selection: Binding(
                        get: { collection.authProfileID },
                        set: { store.setCollectionAuth($0, for: collection.id) }
                    ),
                    options: [(nil, "None")]
                        + (store.workspace.authProfiles ?? []).map {
                            (Optional($0.id), $0.name)
                        }
                ).frame(maxWidth: 280)
                Button("Manage profiles") { store.showAuthentication = true }.fixedSize()
            }
            Text("Applies only to requests that inherit this collection’s profile.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(14).background { LibrarySurface() }
    }
}

private struct CollectionTestButton: View {
    @EnvironmentObject private var store: WorkbenchStore
    @ObservedObject var chat: AgentChat
    let collectionID: UUID

    var body: some View {
        Button(
            chat.canReviewCollection ? "Test collection with Ask Rill" : "Resume Ask Rill",
            systemImage: "sparkles"
        ) {
            chat.reviewCollection(collectionID, in: store)
        }
        .buttonStyle(AskRillActionStyle.launcher(chatVisible: store.agentChatVisible))
        .disabled(!store.canEdit)
        .help(
            chat.canReviewCollection
                ? "Review every request, including any hidden by the filter. Nothing runs until you approve."
                : "Finish your current draft or review in Ask Rill before testing this collection."
        )
        .rillControlProbe("collection.test")
    }
}

private struct OverviewRequestRow: View {
    @EnvironmentObject private var store: WorkbenchStore
    let request: RequestDraft
    var body: some View {
        LibraryRow(height: 46, item: .request(request.id), name: request.name) {
            Text(request.method.rawValue)
                .font(.system(.caption, design: .monospaced).bold())
                .foregroundStyle(methodColor(request.method))
                .frame(width: 82, alignment: .leading)
            Text(request.name).lineLimit(1)
            Spacer()
        } actions: {
            TestWithAIButton { store.testInChat(request.id) }
                .accessibilityLabel("Test \(request.name) in Ask Rill")
            RillMenu(width: 188) {
                Button("Duplicate request", systemImage: "plus.square.on.square") {
                    store.duplicateRequests([request.id])
                }
                Button("Delete request", systemImage: "trash", role: .destructive) {
                    store.deleteRequests([request.id])
                }
            } label: {
                Image(systemName: "ellipsis")
            }.rillMenu(size: .compactIcon).accessibilityLabel("Actions for \(request.name)")
                .rillControlProbe("row.actions")
        }
        .rillControlProbe("collection.item." + request.id.uuidString)
    }
}
