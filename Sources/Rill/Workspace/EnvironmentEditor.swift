import RillCore
import SwiftUI

struct EnvironmentEditor: View {
    @EnvironmentObject var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) var dismiss
    @ViewState private var selected: UUID?
    @ViewState private var pendingDeletion: RillCore.Environment?
    @ViewState private var showTable = false
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                RillToolHeading(
                    title: "Environments", subtitle: "Manage reusable variables and inheritance.",
                    icon: "square.stack.3d.up")
                Spacer()
                Button("All variables…") { showTable = true }
                    .sheet(isPresented: $showTable) { EnvironmentTable().environmentObject(store) }
                Button("Done") {
                    store.persist()
                    dismiss()
                }
                .buttonStyle(RillButtonStyle()).keyboardShortcut(.defaultAction)
            }
            HSplitView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("VARIABLE SETS · \(store.workspace.environments.count)")
                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    RillScrollView {
                        LazyVStack(spacing: 5) {
                            ForEach(store.workspace.environments) { environment in
                                SelectionRow(
                                    title: environment.name
                                        + (environment.isDefault == true ? " · Default" : ""),
                                    detail: environment.variables.count == 1
                                        ? "1 variable" : "\(environment.variables.count) variables",
                                    icon: "square.stack.3d.up", selected: selected == environment.id
                                ) { selected = environment.id }
                            }
                            if store.workspace.environments.isEmpty {
                                Text("No environments yet").font(.callout).foregroundStyle(
                                    .secondary
                                ).padding(.vertical, 20)
                            }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    Button("New environment", systemImage: "plus", action: create)
                        .buttonStyle(RillButtonStyle(emphasis: .primary))
                }.padding(14).frame(
                    minWidth: 210, idealWidth: 235, maxWidth: 270, maxHeight: .infinity
                )
                .rillToolPanel()
                Group {
                    if let environment = store.workspace.environments.first(where: {
                        $0.id == selected
                    }) {
                        editor(environment).id(environment.id)
                    } else {
                        VStack(spacing: 15) {
                            Image(systemName: "square.stack.3d.up").font(.system(size: 38))
                                .foregroundStyle(RillPalette.accent)
                            Text("Your API, in every environment").font(.title3.weight(.semibold))
                            Text(
                                store.workspace.environments.isEmpty
                                    ? "Create a variable set, then select it from the Workbench."
                                    : "Select a variable set to edit its name, parent and values."
                            )
                            .foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button(
                                "New environment", systemImage: "plus", action: create
                            )
                            .buttonStyle(RillButtonStyle(emphasis: .primary))
                        }.padding(26).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }.frame(minWidth: 430, maxWidth: .infinity, maxHeight: .infinity)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.padding(RillSpacing.sheet).rillSheetFrame(width: 900, height: 650).rillToolControls()
            .alert(
                "Delete environment?",
                isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: { if !$0 { pendingDeletion = nil } }),
                presenting: pendingDeletion
            ) { environment in
                Button("Delete", role: .destructive) { delete(environment.id) }
                Button("Cancel", role: .cancel) {}
            } message: { environment in
                Text(
                    "“\(environment.name)” and its variables will be removed. Environments that inherit from it will lose that parent."
                )
            }
            .onAppear {
                selected =
                    store.variableTarget?.environment ?? store.workspace.selectedEnvironmentID
                    ?? store.workspace.environments.first?.id
            }
            .onDisappear {
                store.variableTarget = nil
                store.persist()
            }
    }
    private func create() {
        var suffix = 1
        let names = Set(store.workspace.environments.map(\.name))
        var name = "New environment"
        while names.contains(name) {
            suffix += 1
            name = "New environment \(suffix)"
        }
        store.attempt {
            selected = try SharedVariables.createEnvironment(named: name, in: &store.workspace)
            store.persist()
        }
    }
    private func delete(_ id: UUID) {
        selected = store.workspace.environments.first { $0.id != id }?.id
        WorkspaceOperations.deleteEnvironment(id, in: &store.workspace)
        store.persist()
    }

    private func editor(_ original: RillCore.Environment) -> some View {
        let environment = $store.workspace.environments.element(original)
        return VStack(alignment: .leading, spacing: 14) {
            RillSection(
                title: "Variable set", subtitle: "Child values override variables from the parent.",
                icon: "square.stack.3d.up"
            ) {
                TextField("Environment name", text: environment.name)
                    .accessibilityLabel("Environment name")
                HStack {
                    Toggle(
                        "Default",
                        isOn: Binding(
                            get: { original.isDefault == true },
                            set: { value in
                                store.attempt {
                                    try WorkspaceOperations.setDefaultEnvironment(
                                        value ? original.id : nil, in: &store.workspace)
                                }
                            })
                    ).help("New and unparented environments inherit the default.")
                    Toggle(
                        "Local only",
                        isOn: Binding(
                            get: { original.isLocalOnly ?? true },
                            set: { environment.wrappedValue.isLocalOnly = $0 })
                    )
                    .help("Exclude from HTTPie space exports unless explicitly selected.")
                    Spacer(minLength: 0)
                    RillSelect(
                        title: "Color", value: original.color?.capitalized ?? "Color",
                        selection: environment.color, size: .compact,
                        options: WorkspaceIcon.colors.map { (Optional($0), $0.capitalized) }
                    ).frame(width: 94)
                    Button("Duplicate") {
                        store.attempt {
                            selected = try WorkspaceOperations.duplicateEnvironment(
                                original.id, in: &store.workspace
                            ).id
                        }
                    }
                }.rillControls(size: .compact)
                RillSelect(
                    title: "Inherits from",
                    value: store.workspace.environments.first {
                        $0.id == original.parentID
                    }?.name ?? "No parent environment",
                    selection: environment.parentID,
                    options: [(nil, "No parent environment")]
                        + EnvironmentResolver.validParents(
                            for: original.id, in: store.workspace.environments
                        ).map { (Optional($0.id), $0.name) }
                ).disabled(original.isDefault == true)
            }
            FieldEditor(
                fields: Binding(
                    get: { environment.wrappedValue.variables },
                    set: { rows in
                        let masked = SharedVariables.maskedNames(in: store.workspace.environments)
                        environment.wrappedValue.variables = rows.map { row in
                            var value = row
                            if masked.contains(value.name) { value.isMasked = true }
                            return value
                        }
                    }), noun: "variable",
                highlight: store.variableTarget?.field
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .rillToolPanel()
            RillNotice(
                text:
                    "Use {{name}} in URLs, headers, bodies or auth. Masking hides the display only. Use named secrets for credentials.",
                icon: "curlybraces")
            Button("Delete environment", systemImage: "trash", role: .destructive) {
                pendingDeletion = original
            }.foregroundStyle(.red)
        }.padding(.leading, 16).padding(.vertical, 2)
    }
}
