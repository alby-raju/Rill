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

    func summary(currentName: String) -> String {
        var changes = [String]()
        if metadata.contains(.name) { changes.append("name") }
        if metadata.contains(.icon) { changes.append("icon") }
        if metadata.contains(.color) { changes.append("color") }
        var text = create.map { "New workspace “\($0)”" } ?? "Current workspace “\(currentName)”"
        if !changes.isEmpty { text += " · Import " + changes.formatted() }
        return text
    }
}

@MainActor private final class DestinationChoice: ObservableObject {
    @Published var newSpace = false
    @Published var name: String
    @Published var fields: WorkspaceMetadataSelection = []
    let metadataOnly: Bool

    init(_ source: ForeignWorkspaceImport, current: Workspace) {
        let incoming = source.workspace
        name = incoming.name ?? "Imported workspace"
        metadataOnly =
            incoming.collections.isEmpty && incoming.requests.isEmpty
            && incoming.environments.isEmpty && source.drafts.isEmpty
        if metadataOnly
            || (current.collections.isEmpty && current.requests.isEmpty
                && current.environments.isEmpty)
        {
            if incoming.name != nil { fields.insert(.name) }
            if incoming.icon != nil { fields.formUnion([.icon, .color]) }
        }
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var validation: String? {
        if newSpace {
            if trimmedName.isEmpty { return "Enter a name for the new workspace." }
            if trimmedName.utf8.count > 256 || trimmedName.contains("\0") {
                return "Choose a valid name up to 256 UTF-8 bytes."
            }
        } else if metadataOnly && fields.isEmpty {
            return "Select at least one workspace detail to import."
        }
        return nil
    }
}

private struct ForeignDestinationPicker: View {
    @ObservedObject var choice: DestinationChoice
    let canCreate: Bool
    let currentName: String
    let sourceName: String?
    let icon: WorkspaceIcon?
    let finish: (Bool) -> Void

    private func includes(_ field: WorkspaceMetadataSelection) -> Binding<Bool> {
        Binding(
            get: { choice.fields.contains(field) && !(choice.newSpace && field == .name) },
            set: { enabled in
                if enabled { choice.fields.insert(field) } else { choice.fields.remove(field) }
            })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RillToolHeading(
                title: "Choose import destination",
                subtitle: "You’ll review the changes before anything is saved.",
                icon: "folder.badge.plus", guide: .importReview)
            if canCreate {
                RillSegments(
                    title: "Destination", selection: $choice.newSpace,
                    options: [(false, "Current workspace"), (true, "New workspace")]
                )
                .rillControlProbe("import.destination")
            }
            HStack(spacing: 12) {
                if choice.newSpace {
                    Text("Name").font(.headline)
                    TextField("New workspace name", text: $choice.name)
                        .rillControlProbe("import.name")
                } else {
                    RillToolIcon(icon: "folder", side: 30, tint: RillPalette.accent)
                    Text(verbatim: currentName).font(.body.weight(.medium))
                        .lineLimit(1).truncationMode(.middle).help(currentName)
                    Spacer()
                    RillToolStatus(title: "Current workspace", active: true)
                }
            }.frame(height: RillControlSize.standard.height)
            if sourceName != nil || icon != nil {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Workspace details to import").font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    if let sourceName {
                        Toggle("Use name “\(sourceName)”", isOn: includes(.name))
                            .lineLimit(1).help(sourceName)
                            .disabled(choice.newSpace)
                    }
                    if let icon {
                        HStack {
                            WorkspaceIconView(icon: icon)
                            Toggle("Use icon “\(icon.name)”", isOn: includes(.icon))
                            Toggle("Use color “\(icon.color)”", isOn: includes(.color))
                        }.lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            RillToolFooter {
                if let validation = choice.validation {
                    Label(validation, systemImage: "info.circle")
                        .font(.callout).foregroundStyle(RillPalette.destructive)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button("Review Import") { finish(true) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(choice.validation != nil)
                    .rillControlProbe("import.review")
                Button("Cancel") { finish(false) }.keyboardShortcut(.cancelAction)
            }
        }
        .rillDialogFrame(onClose: { finish(false) })
    }
}

extension WorkbenchStore {
    func chooseDestination(
        _ source: ForeignWorkspaceImport, in window: NSWindow, canCreate: Bool
    ) async -> ForeignImportDestination? {
        let choice = DestinationChoice(source, current: workspace)
        let approved = await presentImportSheet(in: window) { finish in
            ForeignDestinationPicker(
                choice: choice, canCreate: canCreate,
                currentName: localSpaces?.title ?? workspace.name ?? "Default workspace",
                sourceName: source.workspace.name, icon: source.workspace.icon, finish: finish)
        }
        guard approved, choice.validation == nil, canCreate || !choice.newSpace else { return nil }
        return ForeignImportDestination(
            create: choice.newSpace ? choice.trimmedName : nil,
            metadata: choice.newSpace ? choice.fields.subtracting(.name) : choice.fields)
    }
}
