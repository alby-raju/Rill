import RillCore
import SwiftUI

struct WorkspaceIconView: View {
    let icon: WorkspaceIcon?
    var body: some View {
        Image(systemName: icon?.symbol ?? "folder").foregroundStyle(icon?.tint ?? Color.secondary)
    }
}
extension WorkspaceIcon {
    var symbol: String {
        switch name {
        case "default": "folder"
        case "thumbUp": "hand.thumbsup"
        case "rocket": "paperplane"
        case "bulb": "lightbulb"
        case "wrench": "wrench.adjustable"
        case "monitor": "display"
        case "mobile": "iphone"
        case "database": "cylinder"
        case "creditCard": "creditcard"
        case "paperPencil": "square.and.pencil"
        case "bubble": "bubble.left"
        default: name
        }
    }
    var tint: Color {
        switch color {
        case "green": .green
        case "pink": .pink
        case "blue": .blue
        case "red": .red
        case "orange": .orange
        case "purple": .purple
        case "aqua": .cyan
        case "yellow": .yellow
        default: .gray
        }
    }
}

struct IconMenus: View {
    let icon: WorkspaceIcon?
    let apply: (WorkspaceIcon) -> Void
    var body: some View {
        RillMenu("Icon") {
            ForEach(WorkspaceIcon.names, id: \.self) { name in
                let item = WorkspaceIcon(name: name, color: icon?.color ?? "gray")
                Button(name, systemImage: item.symbol) { apply(item) }
            }
        }
        RillMenu("Color") {
            ForEach(WorkspaceIcon.colors, id: \.self) { color in
                let item = WorkspaceIcon(name: icon?.name ?? "default", color: color)
                Button {
                    apply(item)
                } label: {
                    Label(color, systemImage: "circle.fill").foregroundStyle(item.tint)
                }
            }
        }
    }
}

/// Share the same commands across the sidebar, the library and collection tabs.
struct CollectionSettingsMenu: View {
    let store: WorkbenchStore
    let collection: RequestCollection
    var showOpen = true
    var nativeMenu = false

    var body: some View {
        if showOpen {
            Button("Open collection", systemImage: "folder") {
                store.openCollectionTab(collection.id)
            }
        }
        Button(nativeMenu ? "New request…" : "New request", systemImage: "plus") {
            store.chooseNewRequest(in: collection.id)
        }
        Divider()
        Button(nativeMenu ? "Rename and edit…" : "Rename and edit", systemImage: "pencil") {
            store.renameCollection(collection)
        }
        Button("Duplicate collection", systemImage: "doc.on.doc") {
            store.duplicateCollection(collection)
        }
        Divider()
        Button("Move collection up", systemImage: "arrow.up") {
            store.moveCollection(collection.id, offset: -1)
        }
        .disabled(store.workspace.collections.first?.id == collection.id)
        Button("Move collection down", systemImage: "arrow.down") {
            store.moveCollection(collection.id, offset: 1)
        }
        .disabled(store.workspace.collections.last?.id == collection.id)
        Divider()
        Button(
            nativeMenu ? "Delete collection…" : "Delete collection", systemImage: "trash",
            role: .destructive
        ) {
            store.deleteCollection(collection)
        }
    }
}

extension WorkbenchStore {
    func moveCollection(_ id: UUID, offset: Int) {
        // Resolve the row at action time. An open menu can outlive the ordering it showed.
        guard canEdit, let source = workspace.collections.firstIndex(where: { $0.id == id }),
            workspace.collections.indices.contains(source + offset)
        else { return }
        workspace.collections.swapAt(source, source + offset)
    }

    func handleCollectionDrop(_ values: [String], on target: UUID) -> Bool {
        guard canEdit else { return false }
        if values.count == 1, let value = values.first, value.hasPrefix("rill.collection."),
            let id = UUID(uuidString: String(value.dropFirst("rill.collection.".count)))
        {
            guard id != target,
                let source = workspace.collections.firstIndex(where: { $0.id == id }),
                let destination = workspace.collections.firstIndex(where: { $0.id == target })
            else { return false }
            var groups = workspace.collections
            groups.insert(groups.remove(at: source), at: destination)
            workspace.collections = groups
            return true
        }
        return handleRequestDrop(values, to: target)
    }

    func saveCollection(_ edit: CollectionEdit) throws {
        guard canEdit else { throw WorkspaceError.unavailable }
        let collection = edit.collection
        var copy = workspace
        if edit.creating { copy.collections.append(collection) }
        try WorkspaceOperations.renameCollection(collection.id, to: collection.name, in: &copy)
        guard let index = copy.collections.firstIndex(where: { $0.id == collection.id }) else {
            throw EditingError.missingItem
        }
        copy.collections[index].icon = collection.icon
        if edit.creating || copy.collections[index].authProfileID != collection.authProfileID {
            try applyCollectionAuth(collection.authProfileID, for: collection.id, in: &copy)
        }
        workspace = copy
        if edit.creating { focusedCollectionID = collection.id }
    }

    func duplicateCollection(_ collection: RequestCollection) {
        guard canEdit else { return }
        attempt {
            var copy = workspace
            let pending = Dictionary(uniqueKeysWithValues: editor.drafts.map { ($0.id, $0) })
            let saved = workspace.requests
            var source = saved.map { pending[$0.id] ?? $0 }
            let known = Set(saved.map(\.id))
            source += editor.drafts.filter { !known.contains($0.id) }
            copy.requests = source
            let group = try WorkspaceOperations.duplicateCollection(collection.id, in: &copy)
            copy.requests = saved + copy.requests.dropFirst(source.count)
            try WorkspaceFile.validate(copy)
            workspace = copy
            if let first = copy.requests.first(where: { $0.collectionID == group.id }) {
                selection = first.id
            }
        }
    }
    func setCollectionAuth(_ profileID: UUID?, for id: UUID) {
        guard canEdit else { return }
        attempt {
            var copy = workspace
            try applyCollectionAuth(profileID, for: id, in: &copy)
            workspace = copy
        }
    }
    private func applyCollectionAuth(_ profileID: UUID?, for id: UUID, in copy: inout Workspace)
        throws
    {
        try WorkspaceOperations.setCollectionProfile(profileID, collection: id, in: &copy)
        var session = editor
        for index in session.drafts.indices where session.drafts[index].collectionID == id {
            session.drafts[index].updateInheritedProfile(profileID)
        }
        if session != editor { editor = session }
    }
}
