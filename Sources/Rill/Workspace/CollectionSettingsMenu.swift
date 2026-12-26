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
        Menu("Icon") {
            ForEach(WorkspaceIcon.names, id: \.self) { name in
                let item = WorkspaceIcon(name: name, color: icon?.color ?? "gray")
                Button(name, systemImage: item.symbol) { apply(item) }
            }
        }
        Menu("Color") {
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

struct CollectionSettingsMenu: View {
    @EnvironmentObject private var store: WorkbenchStore
    let collection: RequestCollection
    var body: some View {
        Menu("Collection authentication") {
            Button("None", systemImage: collection.authProfileID == nil ? "checkmark" : "minus") {
                store.setCollectionAuth(nil, for: collection.id)
            }
            ForEach(store.workspace.authProfiles ?? []) { profile in
                Button(
                    profile.name,
                    systemImage: collection.authProfileID == profile.id ? "checkmark" : "key"
                ) {
                    store.setCollectionAuth(profile.id, for: collection.id)
                }
            }
            Divider()
            Button("Manage profiles…") { store.showAuthentication = true }
        }
        IconMenus(icon: collection.icon) { icon in
            if let index = store.workspace.collections.firstIndex(where: { $0.id == collection.id })
            {
                store.workspace.collections[index].icon = icon
            }
        }
        if let index = store.workspace.collections.firstIndex(where: { $0.id == collection.id }) {
            Button("Move collection up") { store.workspace.collections.swapAt(index, index - 1) }
                .disabled(index == 0)
            Button("Move collection down") { store.workspace.collections.swapAt(index, index + 1) }
                .disabled(index + 1 == store.workspace.collections.count)
        }
    }
}

extension WorkbenchStore {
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
            try WorkspaceOperations.setCollectionProfile(profileID, collection: id, in: &copy)
            var session = editor
            for index in session.drafts.indices where session.drafts[index].collectionID == id {
                session.drafts[index].updateInheritedProfile(profileID)
            }
            if session != editor { editor = session }
            workspace = copy
        }
    }
}
