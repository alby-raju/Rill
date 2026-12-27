import RillCore
import SwiftUI

struct CollectionEdit: Identifiable {
    let creating: Bool
    var collection: RequestCollection
    var id: UUID { collection.id }
}

/// Keep changes local until Save. Cancelling creation leaves no placeholder collection.
struct CollectionEditor: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState var edit: CollectionEdit
    @FocusState private var nameFocused: Bool
    @ViewState private var failure: String?
    private var icon: WorkspaceIcon { edit.collection.icon ?? WorkspaceIcon() }

    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            Text(edit.creating ? "New collection" : "Edit collection")
                .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            HStack(spacing: 12) {
                WorkspaceIconView(icon: icon).font(.title2).frame(width: 32)
                TextField("Collection name", text: $edit.collection.name)
                    .accessibilityLabel("Collection name")
                    .focused($nameFocused)
                    .onAppear { nameFocused = true }
            }
            VStack(alignment: .leading, spacing: RillSpacing.controls) {
                Text("Icon").font(.headline)
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 12),
                    spacing: 4
                ) {
                    ForEach(WorkspaceIcon.names, id: \.self) { name in
                        let item = WorkspaceIcon(name: name, color: icon.color)
                        choice(item, selected: name == icon.name, title: name) {
                            Image(systemName: item.symbol)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: RillSpacing.controls) {
                Text("Color").font(.headline)
                HStack(spacing: 4) {
                    ForEach(WorkspaceIcon.colors, id: \.self) { color in
                        let item = WorkspaceIcon(name: icon.name, color: color)
                        choice(item, selected: color == icon.color, title: color) {
                            Image(systemName: "circle.fill").foregroundStyle(item.tint)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: RillSpacing.controls) {
                Text("Inherited authentication").font(.headline)
                let profiles = store.workspace.authProfiles ?? []
                RillSelect(
                    title: "Profile",
                    value: profiles.first(where: { $0.id == edit.collection.authProfileID })?.name
                        ?? "None",
                    selection: $edit.collection.authProfileID,
                    options: [(nil, "None")] + profiles.map { (Optional($0.id), $0.name) }
                )
                Text("Only requests that inherit this collection’s profile will change.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let failure {
                Text(failure).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            RillToolFooter {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(
                    edit.creating ? "Create" : "Save",
                    systemImage: edit.creating ? "plus" : "checkmark"
                ) {
                    do {
                        try store.saveCollection(edit)
                        dismiss()
                    } catch { failure = error.localizedDescription }
                }
                .buttonStyle(RillButtonStyle(emphasis: .primary))
                .disabled(
                    !store.canEdit
                        || edit.collection.name.trimmingCharacters(in: .whitespacesAndNewlines)
                            .isEmpty
                )
                .keyboardShortcut(.defaultAction)
                #if DEBUG
                    .background {
                        if RillPreview.checkingControls {
                            ControlProbe(name: "collectionEdit.save")
                        }
                    }
                #endif
            }
        }
        .padding(RillSpacing.sheet).frame(width: 476)
        .rillToolControls()
    }

    private func choice<Label: View>(
        _ item: WorkspaceIcon, selected: Bool, title: String,
        @ViewBuilder label: () -> Label
    ) -> some View {
        Button {
            edit.collection.icon = item
        } label: {
            label()
                .font(.body.weight(.medium)).frame(width: 32, height: 32)
                .background(
                    selected ? RillPalette.accent.opacity(0.14) : Color.primary.opacity(0.035),
                    in: RoundedRectangle(cornerRadius: 9)
                )
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(RillPalette.accent, lineWidth: 1.5)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle())
        .accessibilityLabel(title.capitalized)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(title.capitalized)
    }
}
