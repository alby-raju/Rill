import RillCore
import SwiftUI

/// Resolve only visible cells. A large inherited environment must not be copied
/// into every child each time the table handles a keystroke.
private struct VariableIndex {
    let parents: [UUID: UUID]
    let active: [UUID: [String: Field]]
    init(_ scopes: [RillCore.Environment]) {
        parents = Dictionary(
            uniqueKeysWithValues: scopes.compactMap { scope in scope.parentID.map { (scope.id, $0) }
            })
        active = Dictionary(
            uniqueKeysWithValues: scopes.map { scope in
                (
                    scope.id,
                    Dictionary(
                        scope.variables.filter(\.enabled).map { ($0.name, $0) },
                        uniquingKeysWith: { _, last in last })
                )
            })
    }
    func effective(_ name: String, in id: UUID) -> Field? {
        var current = id
        for _ in 0..<64 {
            if let field = active[current]?[name] { return field }
            guard let next = parents[current] else { break }
            current = next
        }
        return nil
    }
}

struct EnvironmentTable: View {
    var embedded = false
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var query = ""
    @ViewState private var newName = ""
    @ViewState private var masked = false
    @ViewState private var problem = ""
    private func change(_ operation: () throws -> Void) {
        guard store.canEdit else { return }
        do {
            try operation()
            problem = ""
        } catch { problem = error.localizedDescription }
    }
    private func rename(_ name: String) {
        let dialog = NSAlert()
        dialog.messageText = "Rename \(name) across this workspace?"
        dialog.informativeText =
            "Renames definitions and references in saved requests, profiles and open drafts. History and foreign scripts stay unchanged."
        let input = NSTextField(string: name)
        input.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
        dialog.accessoryView = input
        dialog.addButton(withTitle: "Cancel")
        dialog.addButton(withTitle: "Rename")
        guard dialog.runModal() == .alertSecondButtonReturn else { return }
        change {
            let result = try VariableRefactoring.rename(
                name, to: input.stringValue, in: store.workspace, editor: store.editor)
            store.workspace = result.workspace
            store.editor = result.editor
            query = ""
        }
    }
    var body: some View {
        let sets = store.workspace.environments
        let protected = SharedVariables.maskedNames(in: sets)
        let index = VariableIndex(sets)
        let names = Set(sets.flatMap { $0.variables.map(\.name) }).sorted().filter {
            !$0.isEmpty && (query.isEmpty || $0.localizedCaseInsensitiveContains(query))
        }
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            HStack(spacing: RillSpacing.controls) {
                RillToolHeading(
                    title: "All variables",
                    subtitle: "Manage shared values and environment overrides.",
                    icon: "tablecells")
                Spacer()
                TextField("Filter variables", text: $query).frame(width: RillControlWidth.search)
                if !embedded {
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
            Text(
                "Blank cells without an override inherit the parent value. Remove an override with the minus button. Secret values stay in Keychain."
            )
            .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: RillSpacing.controls) {
                TextField("New shared variable", text: $newName)
                Toggle("Masked", isOn: $masked)
                Button("Add variable", systemImage: "plus") {
                    change {
                        try SharedVariables.add(newName, masked: masked, in: &store.workspace)
                        query = newName
                        newName = ""
                        masked = false
                    }
                }.buttonStyle(RillButtonStyle(emphasis: .primary)).disabled(newName.isEmpty)
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(.orange) }
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(names, id: \.self) { name in
                            HStack(spacing: 12) {
                                HStack(spacing: RillSpacing.controls) {
                                    Text(name).lineLimit(1).textSelection(.enabled)
                                    Spacer()
                                    RillMenu {
                                        Button("Rename everywhere…") { rename(name) }
                                        Button(
                                            protected.contains(name)
                                                ? "Reveal all values" : "Mask all values"
                                        ) {
                                            SharedVariables.mask(
                                                name, enabled: !protected.contains(name),
                                                in: &store.workspace)
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis.circle")
                                    }
                                    .rillMenu(size: .compactIcon)
                                    .disabled(!store.canEdit)
                                    .accessibilityLabel("Actions for " + name)
                                }.frame(width: 155, alignment: .leading)
                                ForEach(sets) { set in
                                    cell(
                                        name, environment: set, masked: protected.contains(name),
                                        effective: index.effective(name, in: set.id)
                                    ).frame(width: 210)
                                }
                            }
                        }
                    } header: {
                        HStack(spacing: 12) {
                            Text("Variable").frame(width: 155, alignment: .leading)
                            ForEach(sets) { set in
                                Text(set.name).lineLimit(1).frame(width: 210, alignment: .leading)
                            }
                        }.font(.headline).padding(.vertical, 8).background(RillPalette.surface)
                    }
                }
            }.rillControls(size: .compact)
        }.frame(minWidth: embedded ? 0 : 700, minHeight: embedded ? 0 : 400)
            .padding(embedded ? RillSpacing.section : RillSpacing.sheet).rillToolControls()
    }
    @ViewBuilder private func cell(
        _ name: String, environment: RillCore.Environment, masked: Bool, effective: Field?
    ) -> some View {
        let field = environment.variables.last { $0.name == name }
        let secret = (field ?? effective)?.value.contains("{{secret:") == true
        let hide = masked || secret
        let prompt =
            effective == nil
            ? "Not set"
            : hide ? "Inherited ••••" : "Inherited: " + String((effective?.value ?? "").prefix(64))
        let binding = Binding<String>(
            get: { field?.value ?? "" },
            set: { value in
                change {
                    try SharedVariables.set(
                        name, value: value, environment: environment.id, in: &store.workspace)
                }
            })
        HStack(spacing: RillSpacing.controls) {
            Group {
                if secret && field != nil {
                    Label("Named secret", systemImage: "lock")
                } else if hide {
                    SecureField(field == nil ? prompt : "Masked", text: binding)
                } else {
                    TextField(field == nil ? prompt : "Empty override", text: binding)
                }
            }.disabled(field?.enabled == false).accessibilityLabel(environment.name + " " + name)
            Button {
                change {
                    try SharedVariables.set(
                        name, value: nil, environment: environment.id, in: &store.workspace)
                }
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
            .disabled(field == nil).help("Remove local value").accessibilityLabel(
                "Remove local value")
        }
    }
}
