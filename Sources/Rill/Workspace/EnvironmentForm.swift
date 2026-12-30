import RillCore
import SwiftUI

struct EnvironmentCreation: Identifiable {
    let id = UUID()
    var source: RillCore.Environment?
}

struct EnvironmentForm: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    let creation: EnvironmentCreation
    let created: (UUID) -> Void
    @ViewState private var name = ""
    @ViewState private var color = "green"
    @ViewState private var mode: EnvironmentInheritance = .standalone
    @ViewState private var problem = ""
    @FocusState private var focused: Bool
    private var sets: [RillCore.Environment] { store.workspace.environments }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var taken: Bool {
        sets.contains { $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }
    }
    private var explanation: String {
        switch mode {
        case .standalone: "This environment has no inherited variables."
        case .workspaceDefault: "Variables follow the workspace default if it changes."
        case .pinned: "The parent stays the same when the workspace default changes."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RillDialogHeading(
                title: creation.source == nil ? "New environment" : "Duplicate environment",
                detail: RunConsole.label(store.workspace.name ?? "Rill workspace", limit: 50),
                icon: "square.stack.3d.up", guide: .inheritance)
            VStack(alignment: .leading, spacing: 6) {
                Text("Name").fontWeight(.medium)
                TextField("Environment name", text: $name).focused($focused)
                    .rillControlProbe("environment.name")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Color").fontWeight(.medium)
                EnvironmentColors(selected: color) { color = $0 }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Inheritance").fontWeight(.medium)
                EnvironmentInheritanceControl(sets: sets, selection: mode) { mode = $0 }
                Text(
                    taken
                        ? "An environment with this name already exists."
                        : problem.isEmpty ? explanation : problem
                )
                .font(.callout).foregroundStyle(
                    taken || !problem.isEmpty ? RillPalette.destructive : .secondary
                )
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            RillToolFooter {
                Spacer()
                Button(
                    creation.source == nil ? "Create Environment" : "Duplicate Environment",
                    action: save
                )
                .buttonStyle(RillButtonStyle(emphasis: .primary)).keyboardShortcut(.defaultAction)
                .disabled(trimmed.isEmpty || taken || !store.canEdit)
                .rillControlProbe("environment.create")
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .rillDialogFrame(.form, scrolling: true)
        .onAppear {
            if let source = creation.source {
                var snapshot = store.workspace
                name =
                    (try? WorkspaceOperations.duplicateEnvironment(source.id, in: &snapshot))?.name
                    ?? ""
                color = source.color ?? "green"
                mode = source.inheritance(in: sets)
            }
            focused = true
        }
    }

    private func save() {
        guard store.canEdit, !trimmed.isEmpty, !taken else { return }
        do {
            var snapshot = store.workspace
            let id: UUID
            if let source = creation.source {
                guard sets.contains(source) else {
                    problem = "The environment changed. Reopen it to duplicate it."
                    return
                }
                id = try WorkspaceOperations.duplicateEnvironment(source.id, in: &snapshot).id
                try WorkspaceOperations.setInheritance(mode, for: id, in: &snapshot)
            } else {
                id = try SharedVariables.createEnvironment(
                    named: trimmed, inheritance: mode, in: &snapshot)
            }
            guard let index = snapshot.environments.firstIndex(where: { $0.id == id }) else {
                return
            }
            snapshot.environments[index].color = color
            snapshot.environments[index].name = trimmed
            try WorkspaceFile.validate(snapshot)
            store.workspace = snapshot
            store.persist()
            created(id)
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}
