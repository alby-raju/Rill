import Combine
import RillCore
import SwiftUI

/// Every space owns a separate store, repository revision, editor checkpoint,
/// cookie jar and history archive. Display names never form part of a path.
@MainActor final class LocalSpaces: ObservableObject {
    struct Entry: Identifiable, Codable {
        let id: UUID
        var name: String
    }
    private static let catalogKey = "RillLocalSpaces"
    private static let activeKey = "RillActiveSpace"
    private static var base: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Rill", isDirectory: true)
    }
    private static func location(_ id: UUID) -> URL {
        LocalSpaceStorage(root: base, id: id).directory
    }
    private static var catalog: [Entry] {
        guard let data = UserDefaults.standard.data(forKey: catalogKey),
            let entries = try? JSONDecoder().decode([Entry].self, from: data),
            Set(entries.map(\.id)).count == entries.count
        else { return [] }
        return entries
    }
    private static var last: UUID? {
        guard let raw = UserDefaults.standard.string(forKey: activeKey),
            let id = UUID(uuidString: raw), catalog.contains(where: { $0.id == id })
        else { return nil }
        return id
    }
    static var startupDirectory: URL? { last.map(location) }
    @Published private(set) var store: WorkbenchStore {
        // A plan, its in-flight tasks and attachments must never follow a space switch.
        willSet { store.agentChat.reset() }
    }
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var activeID: UUID?
    private var observation: AnyCancellable?
    init() {
        store = RillPreview.makeStore()
        observe()
        guard store.allowsLocalSpaces else { return }
        entries = Self.catalog
        activeID = Self.last
    }
    private func observe() {
        store.localSpaces = self
        observation = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }
    var title: String {
        activeID.flatMap { id in entries.first { $0.id == id }?.name } ?? store.workspace.name
            ?? "Default workspace"
    }
    func refreshImportedName(_ name: String?) {
        guard let name, let index = entries.firstIndex(where: { $0.id == activeID }),
            entries[index].name != name
        else { return }
        entries[index].name = name
        saveCatalog()
    }

    func applyImportInNewSpace(_ plan: ForeignImportPlan, name: String) async throws {
        guard store.allowsLocalSpaces, store.importing, !store.running else {
            throw WorkspaceError.unavailable
        }
        let id = UUID()
        let target = LocalSpaceStorage(root: Self.base, id: id)
        try await Task.detached { try target.create(name: name) }.value
        let workspace = WorkspaceSession(url: target.workspace)
        let recovery = EditorSessionPersistence(url: target.checkpoint)
        let fresh = try await workspace.open()
        let editor = try await recovery.open(in: fresh)
        let result = try await workspace.applyForeignImport(
            plan, current: fresh, editor: editor, checkpoint: recovery)
        entries.append(Entry(id: id, name: name))
        saveCatalog()
        activeID = id
        UserDefaults.standard.set(id.uuidString, forKey: Self.activeKey)
        store = WorkbenchStore(
            storageDirectory: target.directory, importedCheckpoint: result.editor.checkpointID)
        observe()
    }

    func editName(create: Bool) {
        guard store.canEdit, store.allowsLocalSpaces else { return }
        let alert = NSAlert()
        alert.messageText = create ? "New local workspace" : "Rename workspace"
        let field = NSTextField(string: create ? "" : title)
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: create ? "Create" : "Rename")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 256 else {
            store.error = "Choose a workspace name up to 256 UTF-8 bytes."
            return
        }
        if create {
            activate(UUID(), creating: name)
        } else {
            store.workspace.name = name
            if let index = entries.firstIndex(where: { $0.id == activeID }) {
                entries[index].name = name
                saveCatalog()
            }
        }
    }
    private func saveCatalog() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: Self.catalogKey)
        }
    }
    func activate(_ id: UUID?, creating name: String? = nil) {
        guard store.allowsLocalSpaces, id != activeID, store.canEdit else { return }
        Task {
            guard await store.prepareForSpaceSwitch() else { return }
            let directory = id.map(Self.location) ?? Self.base
            if let id {
                let target = LocalSpaceStorage(root: Self.base, id: id)
                do {
                    try await Task.detached {
                        if let name { try target.create(name: name) }
                        try target.verify()
                    }.value
                } catch {
                    store.importing = false
                    store.error =
                        "Could not open that workspace. Your current workspace remains open. "
                        + error.localizedDescription
                    return
                }
                if let name {
                    entries.append(Entry(id: id, name: name))
                    saveCatalog()
                }
            }
            activeID = id
            UserDefaults.standard.set(id?.uuidString, forKey: Self.activeKey)
            store = WorkbenchStore(storageDirectory: directory)
            observe()
        }
    }
}

struct LocalSpacesMenu: View {
    @EnvironmentObject private var spaces: LocalSpaces
    @EnvironmentObject private var store: WorkbenchStore
    var body: some View {
        RillMenu {
            Button("Open workspace tab") { store.openSpaceTab() }
            Button("New workspace…") { spaces.editName(create: true) }
            Button("Rename workspace…") { spaces.editName(create: false) }
            IconMenus(icon: store.workspace.icon) { store.workspace.icon = $0 }
            Divider()
            Button(
                "Default workspace", systemImage: spaces.activeID == nil ? "checkmark" : "folder"
            ) { spaces.activate(nil) }
            ForEach(spaces.entries) { item in
                Button(item.name, systemImage: spaces.activeID == item.id ? "checkmark" : "folder")
                { spaces.activate(item.id) }
            }
        } label: {
            HStack {
                WorkspaceIconView(icon: store.workspace.icon)
                Text(spaces.title).font(.body.weight(.medium)).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .rillMenu()
        .disabled(!store.canEdit || store.running)
        .accessibilityLabel("Switch local workspace")
        .help("Each workspace has separate requests, tabs, cookies and response history.")
    }
}
