import RillCore
import SwiftUI

struct WorkspaceOverview: View {
    @EnvironmentObject private var store: WorkbenchStore
    @ViewState private var showVariables = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: RillSpacing.controls) {
                WorkspaceIconView(icon: store.workspace.icon).font(.title)
                Text(store.workspace.name ?? "Default workspace").font(.title2.bold()).lineLimit(1)
                Spacer()
                if store.allowsLocalSpaces {
                    LocalSpacesMenu().frame(maxWidth: 180)
                }
                Button("Environments…") { store.showEnvironments = true }
            }.padding(.horizontal, 20)
            RillSegments(
                title: "Show", selection: $showVariables,
                options: [(false, "Library"), (true, "Variables")]
            )
            .frame(width: 250).padding(.horizontal, 20)
            Divider()
            if showVariables {
                EnvironmentTable(embedded: true)
            } else {
                RillScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        AskRillHero()
                        HStack {
                            Text("Collections").font(.headline)
                            Spacer()
                            Button("New collection…", systemImage: "folder.badge.plus") {
                                store.newCollection()
                            }.buttonStyle(RillButtonStyle(emphasis: .primary))
                        }
                        let counts = Dictionary(
                            grouping: store.workspace.requests, by: \.collectionID)
                        ForEach(store.workspace.collections) { group in
                            HStack {
                                Button {
                                    store.openCollectionTab(group.id)
                                } label: {
                                    HStack {
                                        WorkspaceIconView(icon: group.icon)
                                        Text(group.name).lineLimit(1)
                                        Spacer()
                                        let count = counts[group.id]?.count ?? 0
                                        Text(count == 1 ? "1 request" : "\(count) requests")
                                            .foregroundStyle(.secondary).monospacedDigit()
                                    }.contentShape(Rectangle())
                                }.buttonStyle(RillInlineButtonStyle())
                                RillMenu("Settings") {
                                    CollectionSettingsMenu(store: store, collection: group)
                                }.rillMenu(size: .compact).fixedSize().disabled(!store.canEdit)
                            }
                            .padding(10).rillToolPanel().contentShape(Rectangle())
                            .contextMenu {
                                CollectionSettingsMenu(store: store, collection: group)
                                    .disabled(!store.canEdit)
                            }
                        }
                        if store.workspace.collections.isEmpty {
                            Text("Create a collection to group requests and share authentication.")
                                .foregroundStyle(.secondary)
                        }
                        if let unfiled = counts[nil], !unfiled.isEmpty {
                            Divider()
                            Text("Unfiled").font(.headline)
                            ForEach(unfiled) { item in
                                OverviewRequestRow(request: item)
                            }
                        }
                        Divider()
                        autosave
                    }.padding(.horizontal, 20).padding(.bottom, 20)
                }
            }
        }.padding(.top, 20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

struct CollectionOverview: View {
    @EnvironmentObject private var store: WorkbenchStore
    let collection: RequestCollection
    @ViewState private var search = ""

    private var requests: [RequestDraft] {
        store.workspace.requests.filter {
            $0.collectionID == collection.id
                && (search.isEmpty
                    || $0.name.localizedCaseInsensitiveContains(search)
                    || $0.method.rawValue.localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: RillSpacing.controls) {
                WorkspaceIconView(icon: collection.icon).font(.title)
                Text(collection.name).font(.title2.bold()).lineLimit(1)
                Spacer()
                Button("Edit", systemImage: "pencil") {
                    store.renameCollection(collection)
                }.disabled(!store.canEdit).help("Rename or edit this collection")
                RillMenu {
                    CollectionSettingsMenu(store: store, collection: collection, showOpen: false)
                } label: {
                    Image(systemName: "ellipsis")
                }.rillMenu(size: .icon).disabled(!store.canEdit)
                    .accessibilityLabel("Collection actions").help("Collection actions")
            }
            .contentShape(Rectangle())
            .contextMenu {
                CollectionSettingsMenu(store: store, collection: collection, showOpen: false)
                    .disabled(!store.canEdit)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Inherited authentication").font(.headline)
                HStack(spacing: RillSpacing.controls) {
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
                    ).frame(maxWidth: 340)
                    Button("Manage profiles…") { store.showAuthentication = true }
                }
                Text(
                    "Changes apply to requests that inherit this collection’s profile. Request-specific settings stay unchanged."
                )
                .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(RillSpacing.section).rillToolPanel()
            HStack(spacing: RillSpacing.controls) {
                TextField("Filter by name or method", text: $search)
                NewRequestControl(collectionID: collection.id).fixedSize()
            }
            let visible = requests
            if visible.isEmpty {
                Text(
                    search.isEmpty
                        ? "No requests in this collection yet." : "No requests match your filter."
                )
                .foregroundStyle(.secondary)
            }
            RillScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(visible) { item in OverviewRequestRow(request: item) }
                }
            }
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct OverviewRequestRow: View {
    @EnvironmentObject private var store: WorkbenchStore
    let request: RequestDraft
    var body: some View {
        HStack {
            Button {
                store.selection = request.id
            } label: {
                HStack(spacing: 12) {
                    Text(request.method.rawValue).font(
                        .system(.caption, design: .monospaced).bold()
                    )
                    .foregroundStyle(methodColor(request.method)).frame(
                        width: 82, alignment: .leading)
                    Text(request.name).lineLimit(1)
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(RillInlineButtonStyle())
            TestWithAIButton(compact: true) { store.testInChat(request.id) }
                .accessibilityLabel("Test \(request.name) in Ask Rill")
            RillMenu {
                Button("Duplicate request") { store.duplicateRequests([request.id]) }
                Button("Delete…", systemImage: "trash", role: .destructive) {
                    store.deleteRequests([request.id])
                }
            } label: {
                Image(systemName: "ellipsis")
            }.rillMenu(size: .compactIcon).accessibilityLabel("Request actions")
        }.padding(.horizontal, 10).padding(.vertical, 6)
    }
}
