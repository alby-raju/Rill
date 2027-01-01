import Combine
import Darwin
import RillCore
import SwiftUI

/// Every space owns a separate store, repository revision, editor checkpoint,
/// cookie jar and history archive. Display names never form part of a path.
@MainActor final class LocalSpaces: ObservableObject {
    struct Entry: Identifiable, Codable {
        let id: UUID
        var name: String
    }
    private static let defaultTitle = "Default workspace"
    private static let catalogKey = "RillLocalSpaces"
    private static let activeKey = "RillActiveSpace"
    private static var base: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Rill", isDirectory: true)
    }
    private static func location(_ id: UUID) -> URL {
        LocalSpaceStorage(root: base, id: id).directory
    }
    private static let hosts = NSHashTable<LocalSpaces>.weakObjects()
    private var catalogHosts: [LocalSpaces] {
        Self.hosts.allObjects.filter { $0.root == root && $0.preferences === preferences }
    }
    private static func catalog(in preferences: UserDefaults) -> [Entry] {
        guard let data = preferences.data(forKey: catalogKey),
            let entries = try? JSONDecoder().decode([Entry].self, from: data),
            Set(entries.map(\.id)).count == entries.count
        else { return [] }
        return entries
    }
    private static var last: UUID? {
        guard let raw = UserDefaults.standard.string(forKey: activeKey),
            let id = UUID(uuidString: raw), catalog(in: .standard).contains(where: { $0.id == id })
        else { return nil }
        return id
    }
    static var startupDirectory: URL? { last.map(location) }
    @Published private(set) var store: WorkbenchStore {
        // A plan, its in-flight tasks and attachments must never follow a space switch.
        willSet {
            store.agentChat.reset()
            store.leaveWorkspace()
        }
    }
    @Published private(set) var entries: [Entry] = [] {
        didSet { updateMenuEntries() }
    }
    @Published private(set) var activeID: UUID?
    @Published private var defaultName: String? {
        didSet { updateMenuEntries() }
    }
    private(set) var menuEntries: [Entry] = []
    private var creatingName: String?
    private var nameObservation: AnyCancellable?
    private var observation: AnyCancellable?
    private let root: URL
    private let preferences: UserDefaults
    init() {
        root = Self.base
        preferences = .standard
        store = RillPreview.makeStore()
        if store.allowsLocalSpaces {
            activeID = Self.last
            register()
        }
        observe()
    }
    #if DEBUG
        /// Exercise real save and switch behavior without using the user's catalog or files.
        init(disposableRoot: URL, preferences: UserDefaults) {
            precondition(RillPreview.capturing && preferences !== UserDefaults.standard)
            root = disposableRoot
            self.preferences = preferences
            store = WorkbenchStore(storageDirectory: root, preferences: preferences)
            register()
            observe()
        }
    #endif
    private func register() {
        defaultName = catalogHosts.first?.defaultName
        entries = Self.catalog(in: preferences)
        Self.hosts.add(self)
    }
    private func observe() {
        store.localSpaces = self
        observation = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        // Remember the default's name only once it has opened. Never read another document
        // just to populate the menu or check for duplicates.
        nameObservation = nil
        guard activeID == nil, store.allowsLocalSpaces else { return }
        nameObservation = store.$workspace.map(\.name).combineLatest(store.$loading)
            .filter { !$0.1 }.map { $0.0 }.removeDuplicates()
            .sink { [weak self] name in
                guard let self else { return }
                for host in self.catalogHosts where host.defaultName != name {
                    host.defaultName = name
                }
            }
    }
    var title: String {
        activeID.flatMap { id in entries.first { $0.id == id }?.name } ?? store.workspace.name
            ?? Self.defaultTitle
    }
    private nonisolated static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: .caseInsensitive, locale: nil)
    }
    func hasWorkspace(named name: String, excludingCurrent: Bool = false) -> Bool {
        let key = Self.nameKey(name)
        if !excludingCurrent || activeID != nil {
            if key == Self.nameKey(Self.defaultTitle) || key == defaultName.map(Self.nameKey) {
                return true
            }
        }
        return catalogHosts.contains { $0.creatingName == key }
            || entries.contains {
                (!excludingCurrent || $0.id != activeID) && Self.nameKey($0.name) == key
            }
    }
    var defaultMenuTitle: String {
        guard store.allowsLocalSpaces else { return title }
        guard let defaultName, Self.nameKey(defaultName) != Self.nameKey(Self.defaultTitle)
        else { return Self.defaultTitle }
        return "\(defaultName) · \(Self.defaultTitle)"
    }
    // Disambiguate legacy or imported duplicates without changing saved names or identities.
    private func updateMenuEntries() {
        let counts = Dictionary(grouping: entries) { Self.nameKey($0.name) }
        let reserved = [Self.defaultTitle, defaultMenuTitle, defaultName].compactMap { $0 }
            .map(Self.nameKey)
        var used = Set(counts.keys).union(reserved)
        var ordinal = 0
        menuEntries = entries.map { entry in
            let key = Self.nameKey(entry.name)
            guard reserved.contains(key) || counts[key]?.count != 1 else { return entry }
            // An imported name may already be exactly the label we'd generate.
            var label: String
            repeat {
                ordinal += 1
                label = "Workspace \(ordinal) · \(entry.name)"
            } while !used.insert(Self.nameKey(label)).inserted
            return Entry(id: entry.id, name: label)
        }
    }
    func refreshImportedName(_ name: String?) {
        guard let name, let activeID, entries.first(where: { $0.id == activeID })?.name != name
        else { return }
        saveEntry(id: activeID, name: name)
    }

    func applyImportInNewSpace(_ plan: ForeignImportPlan, name: String) async throws {
        guard store.allowsLocalSpaces, store.importing, !store.running else {
            throw WorkspaceError.unavailable
        }
        let id = UUID()
        let target = LocalSpaceStorage(root: root, id: id)
        try await Task.detached { try target.create(name: name) }.value
        let workspace = WorkspaceSession(url: target.workspace)
        let recovery = EditorSessionPersistence(url: target.checkpoint)
        let fresh = try await workspace.open()
        let editor = try await recovery.open(in: fresh)
        let result = try await workspace.applyForeignImport(
            plan, current: fresh, editor: editor, checkpoint: recovery)
        saveEntry(id: id, name: name)
        activeID = id
        preferences.set(id.uuidString, forKey: Self.activeKey)
        store = WorkbenchStore(
            storageDirectory: target.directory, preferences: preferences,
            importedCheckpoint: result.editor.checkpointID)
        observe()
    }

    func editName(create: Bool) async {
        guard store.canEdit, store.allowsLocalSpaces else { return }
        let original = store
        guard
            let input = await promptRillName(
                create ? "New local workspace" : "Rename workspace",
                detail: create
                    ? "Start a separate workspace for requests, cookies and history on this Mac."
                    : "Only the workspace name will change.",
                initial: create ? "" : title,
                action: create ? "Create Workspace" : "Rename Workspace"),
            original === store, store.canEdit
        else { return }
        applyName(input, create: create)
    }
    func applyName(_ input: String, create: Bool) {
        guard store.canEdit, store.allowsLocalSpaces else { return }
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 256, !name.contains("\0") else {
            store.error = "Choose a workspace name up to 256 UTF-8 bytes."
            return
        }
        guard !hasWorkspace(named: name, excludingCurrent: !create) else {
            store.error = "A workspace with that name already exists. Choose a different name."
            return
        }
        if create {
            activate(UUID(), creating: name)
        } else {
            store.workspace.name = name
            refreshImportedName(name)
        }
    }
    // Merge only the changed ID into the latest catalog. Other windows keep their active
    // workspace and editor, even when the user creates or renames a space elsewhere.
    private func saveEntry(id: UUID, name: String) {
        var catalog = Self.catalog(in: preferences)
        if let index = catalog.firstIndex(where: { $0.id == id }) {
            catalog[index].name = name
        } else {
            catalog.append(Entry(id: id, name: name))
        }
        guard let data = try? JSONEncoder().encode(catalog) else { return }
        preferences.set(data, forKey: Self.catalogKey)
        for host in catalogHosts {
            host.entries = catalog
        }
    }
    func activate(_ id: UUID?, creating name: String? = nil) {
        let current = store
        guard current.allowsLocalSpaces, id != activeID, current.canEdit else { return }
        Task {
            guard store === current, current.canEdit, !current.running else { return }
            do {
                try await switchSpace(id, creating: name, from: current) {}
            } catch {
                guard store === current, current.error == nil else { return }
                current.error =
                    "Could not open that workspace. Your current workspace remains open. "
                    + error.localizedDescription
            }
        }
    }

    func createAndSwitch(to name: String, from current: WorkbenchStore, validate: () throws -> Void)
        async throws
    {
        try await switchSpace(UUID(), creating: name, from: current, validate: validate)
    }

    private func switchSpace(
        _ id: UUID?, creating name: String?, from current: WorkbenchStore,
        validate: () throws -> Void
    ) async throws {
        try Task.checkCancellation()
        if let name {
            guard creatingName == nil, !hasWorkspace(named: name) else {
                throw EditingError.invalidName
            }
            creatingName = Self.nameKey(name)
        }
        defer { if name != nil { creatingName = nil } }
        guard store === current, id != activeID, await current.prepareForSpaceSwitch()
        else { throw EditingError.unsavedChanges }
        defer { current.importing = false }
        func checkCurrent() throws {
            try Task.checkCancellation()
            guard store === current, current.importing, !current.closing, !current.running,
                !current.hasUnsavedChanges
            else { throw EditingError.unsavedChanges }
            try validate()
        }
        try checkCurrent()
        let target = id.map { LocalSpaceStorage(root: root, id: $0) }
        if let target {
            try await Task.detached {
                if let name { try target.create(name: name) }
                try target.verify()
            }.value
        }
        let next: WorkbenchStore
        var pending: WorkbenchStore?
        do {
            try checkCurrent()
            next = WorkbenchStore(
                storageDirectory: target?.directory ?? root, preferences: preferences)
            pending = next
            if let name {
                // Keep the old workspace usable until the new, empty document really opens.
                for await opening in next.$loading.values {
                    if !opening { break }
                }
                try checkCurrent()
                var expected = Workspace()
                expected.name = name
                guard next.canEdit, next.persistenceAvailable, next.error == nil,
                    next.workspace == expected
                else { throw WorkspaceError.unavailable }
            }
            await current.stopLocalListeners()
            try checkCurrent()
        } catch {
            pending?.beginWindowClose()
            pending?.leaveWorkspace()
            if let target, let name {
                // Only roll back an untouched, freshly created workspace. Never clean an
                // existing space, or a directory that gained any unrecognized data.
                await Task.detached {
                    var empty = Workspace()
                    empty.name = name
                    let allowed = [
                        "workspace.json", "workspace.json.lock", "editor-session.json.lock",
                    ]
                    let files = FileManager.default
                    guard (try? target.verify()) != nil,
                        (try? WorkspaceFile.load(from: target.workspace)) == empty,
                        let contents = try? files.contentsOfDirectory(
                            atPath: target.directory.path),
                        Set(contents).isSubset(of: allowed)
                    else { return }
                    for file in contents {
                        _ = Darwin.unlink(target.directory.appendingPathComponent(file).path)
                    }
                    _ = Darwin.rmdir(target.directory.path)
                }.value
            }
            throw error
        }
        // Commit only after the last cancellable check. Switching clears the old chat and
        // cancels its tasks, including the one that approved the switch.
        if let id, let name {
            saveEntry(id: id, name: name)
        }
        activeID = id
        preferences.set(id?.uuidString, forKey: Self.activeKey)
        store = next
        observe()
    }
}

struct LocalSpacesMenu: View {
    @EnvironmentObject private var spaces: LocalSpaces
    @EnvironmentObject private var store: WorkbenchStore
    var body: some View {
        let entries = spaces.menuEntries
        let current = entries.first { $0.id == spaces.activeID }?.name ?? spaces.defaultMenuTitle
        RillMenu {
            Button("Open workspace tab") { store.openSpaceTab() }
            Button("New workspace") { Task { await spaces.editName(create: true) } }
            Button("Rename workspace") { Task { await spaces.editName(create: false) } }
            IconMenus(icon: store.workspace.icon) { store.workspace.icon = $0 }
            Divider()
            Button(
                spaces.defaultMenuTitle,
                systemImage: spaces.activeID == nil ? "checkmark" : "folder"
            ) { spaces.activate(nil) }
            .accessibilityAddTraits(spaces.activeID == nil ? .isSelected : [])
            ForEach(entries) { item in
                Button(item.name, systemImage: spaces.activeID == item.id ? "checkmark" : "folder")
                { spaces.activate(item.id) }
                .accessibilityAddTraits(spaces.activeID == item.id ? .isSelected : [])
            }
        } label: {
            HStack {
                WorkspaceIconView(icon: store.workspace.icon)
                Text(current).font(.body.weight(.medium)).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .rillMenu()
        .disabled(!store.canEdit || store.running)
        .accessibilityLabel("Switch local workspace")
        .accessibilityValue(current)
        .help("Each workspace has separate requests, tabs, cookies and response history.")
    }
}
