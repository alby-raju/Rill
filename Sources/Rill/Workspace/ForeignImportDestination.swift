import RillCore
import SwiftUI

struct ForeignImportDestination: Sendable {
    let create: String?
    let metadata: WorkspaceMetadataSelection

    func baseline(_ existing: Workspace) -> Workspace {
        guard let create else { return existing }
        var initial = Workspace()
        initial.name = create
        return initial
    }

    var summary: String {
        var changes = [String]()
        if metadata.contains(.name) { changes.append("name") }
        if metadata.contains(.icon) { changes.append("icon") }
        if metadata.contains(.color) { changes.append("color") }
        var text = create.map { "New workspace “\($0)”." } ?? "Current workspace."
        if !changes.isEmpty { text += " Import " + changes.joined(separator: ", ") + "." }
        return text
    }
}

@MainActor private final class DestinationChoice: ObservableObject {
    @Published var newSpace = false
    @Published var name = ""
    @Published var fields: WorkspaceMetadataSelection = []
}

private struct ForeignDestinationPicker: View {
    @ObservedObject var choice: DestinationChoice
    let canCreate: Bool
    let sourceName: String?
    let icon: WorkspaceIcon?

    private func includes(_ field: WorkspaceMetadataSelection) -> Binding<Bool> {
        Binding(
            get: { choice.fields.contains(field) },
            set: { enabled in
                if enabled { choice.fields.insert(field) } else { choice.fields.remove(field) }
            })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if canCreate {
                Picker("Destination", selection: $choice.newSpace) {
                    Text("Current workspace").tag(false)
                    Text("New workspace").tag(true)
                }.pickerStyle(.segmented)
            }
            if choice.newSpace {
                TextField("New workspace name", text: $choice.name)
            }
            if sourceName != nil || icon != nil {
                Text("Space metadata").font(.headline)
                if let sourceName, !choice.newSpace {
                    Toggle("Use name “\(sourceName)”", isOn: includes(.name)).lineLimit(1)
                }
                if let icon {
                    HStack {
                        WorkspaceIconView(icon: icon)
                        Toggle("Use icon “\(icon.name)”", isOn: includes(.icon))
                        Toggle("Use color “\(icon.color)”", isOn: includes(.color))
                    }
                }
            }
        }.frame(width: 460, alignment: .leading)
    }
}

extension WorkbenchStore {
    func chooseDestination(_ source: ForeignWorkspaceImport) throws -> ForeignImportDestination? {
        let choice = DestinationChoice()
        let incoming = source.workspace
        let metadataOnly =
            incoming.collections.isEmpty && incoming.requests.isEmpty
            && incoming.environments.isEmpty && source.drafts.isEmpty
        let canCreate = localSpaces != nil && allowsLocalSpaces && !running
        choice.name = incoming.name ?? "Imported workspace"
        if metadataOnly
            || (workspace.collections.isEmpty && workspace.requests.isEmpty
                && workspace.environments.isEmpty)
        {
            if incoming.name != nil { choice.fields.insert(.name) }
            if incoming.icon != nil { choice.fields.formUnion([.icon, .color]) }
        }
        let alert = NSAlert()
        alert.messageText = "Choose import destination"
        alert.informativeText =
            "Only the selected metadata will change. Review the import before applying."
        alert.accessoryView = NSHostingView(
            rootView: ForeignDestinationPicker(
                choice: choice, canCreate: canCreate, sourceName: incoming.name, icon: incoming.icon
            ).frame(height: 184))
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Review…")
        guard alert.runModal() == .alertSecondButtonReturn else { return nil }
        let name = choice.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if choice.newSpace {
            guard canCreate, !name.isEmpty, name.utf8.count <= 256, !name.contains("\0")
            else { throw EditingError.invalidName }
            choice.fields.remove(.name)
        } else if metadataOnly && choice.fields.isEmpty {
            throw EditingError.missingItem
        }
        return ForeignImportDestination(
            create: choice.newSpace ? name : nil, metadata: choice.fields)
    }
}
