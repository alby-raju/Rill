import RillCore
import SwiftUI

struct WorkspaceOverview: View {
    @EnvironmentObject private var store: WorkbenchStore
    @ViewState private var showVariables = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                WorkspaceIconView(icon: store.workspace.icon).font(.title)
                Text(store.workspace.name ?? "Default workspace").font(.title2.bold()).lineLimit(1)
                Spacer()
                if store.allowsLocalSpaces {
                    LocalSpacesMenu().frame(maxWidth: 180)
                }
                Button("Environments…") { store.showEnvironments = true }
            }.padding(.horizontal, 20)
            Picker("Show", selection: $showVariables) {
                Text("Library").tag(false)
                Text("Variables").tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width: 250).padding(.horizontal, 20)
            Divider()
            if showVariables {
                EnvironmentTable(embedded: true)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Collections").font(.headline)
                            Spacer()
                            Button("New collection", systemImage: "folder.badge.plus") {
                                store.newCollection()
                            }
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
                                        Text("\(counts[group.id]?.count ?? 0) saved")
                                            .foregroundStyle(.secondary).monospacedDigit()
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                Menu("Settings") {
                                    Button("Rename…") { store.renameCollection(group) }
                                    CollectionSettingsMenu(collection: group)
                                    Button("Duplicate") { store.duplicateCollection(group) }
                                    Button("Delete…", role: .destructive) {
                                        store.deleteCollection(group)
                                    }
                                }.fixedSize()
                            }.padding(10).background(
                                RillPalette.surface, in: RoundedRectangle(cornerRadius: 9))
                        }
                        if store.workspace.collections.isEmpty {
                            Text("Create a collection to group requests and share authentication.")
                                .foregroundStyle(.secondary)
                        }
                        Divider()
                        Text("Open drafts").font(.headline)
                        if store.editor.drafts.isEmpty {
                            Text("No unsaved changes.").foregroundStyle(.secondary)
                        }
                        ForEach(store.editor.drafts) { draft in
                            OverviewRequestRow(request: draft)
                        }
                        if let unfiled = counts[nil], !unfiled.isEmpty {
                            Divider()
                            Text("Unfiled").font(.headline)
                            ForEach(unfiled) { item in
                                OverviewRequestRow(request: item)
                            }
                        }
                    }.padding(.horizontal, 20).padding(.bottom, 20)
                }
            }
        }.padding(.top, 20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct CollectionOverview: View {
    @EnvironmentObject private var store: WorkbenchStore
    let collection: RequestCollection
    @ViewState private var search = ""

    private var requests: [RequestDraft] {
        let drafts = Dictionary(uniqueKeysWithValues: store.editor.drafts.map { ($0.id, $0) })
        let saved = Set(store.workspace.requests.map(\.id))
        let all =
            store.workspace.requests.map { drafts[$0.id] ?? $0 }
            + store.editor.drafts.filter { !saved.contains($0.id) }
        return all.filter {
            $0.collectionID == collection.id
                && (search.isEmpty
                    || $0.name.localizedCaseInsensitiveContains(search)
                    || $0.method.rawValue.localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                WorkspaceIconView(icon: collection.icon).font(.title)
                Text(collection.name).font(.title2.bold()).lineLimit(1)
                Spacer()
                Menu("Collection settings") {
                    Button("Rename…") { store.renameCollection(collection) }
                    CollectionSettingsMenu(collection: collection)
                    Button("Duplicate") { store.duplicateCollection(collection) }
                    Button("Delete…", role: .destructive) { store.deleteCollection(collection) }
                }.fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Inherited authentication").font(.headline)
                HStack {
                    Picker(
                        "Profile",
                        selection: Binding(
                            get: { collection.authProfileID },
                            set: { store.setCollectionAuth($0, for: collection.id) }
                        )
                    ) {
                        Text("None").tag(nil as UUID?)
                        ForEach(store.workspace.authProfiles ?? []) { profile in
                            Text(profile.name).tag(Optional(profile.id))
                        }
                    }.frame(maxWidth: 340)
                    Button("Manage profiles…") { store.showAuthentication = true }
                }
                Text(
                    "Changes apply to requests that inherit this collection’s profile. Request-specific settings stay unchanged."
                )
                .font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(14).background(RillPalette.surface, in: RoundedRectangle(cornerRadius: 10))
            HStack {
                TextField("Filter by name or method", text: $search)
                Button("New request", systemImage: "plus") { store.newRequest(in: collection.id) }
            }
            let visible = requests
            if visible.isEmpty {
                Text(
                    search.isEmpty
                        ? "No requests in this collection yet." : "No requests match your filter."
                )
                .foregroundStyle(.secondary)
            }
            ScrollView {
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
                    if store.editor.isDirty(request.id, in: store.workspace) {
                        Circle().fill(RillPalette.accent).frame(width: 6, height: 6)
                            .accessibilityLabel("Unsaved draft")
                    }
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Menu {
                Button("Duplicate as draft") { store.duplicateDrafts([request.id]) }
                Button("Duplicate request") { store.duplicateRequests([request.id]) }
                Button("Delete…", role: .destructive) { store.deleteRequests([request.id]) }
            } label: {
                Image(systemName: "ellipsis")
            }.menuIndicator(.hidden).fixedSize().accessibilityLabel("Request actions")
        }.padding(.horizontal, 10).padding(.vertical, 6)
    }
}
