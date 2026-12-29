import RillCore
import SwiftUI

struct EnvironmentEditor: View {
    @EnvironmentObject var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) var dismiss
    @ViewState private var selected: UUID?
    @FocusState private var nameFocus: UUID?
    @ViewState private var pendingDeletion: RillCore.Environment?
    @ViewState private var showTable = false
    @ViewState private var previewSelection = false
    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            HStack(spacing: RillSpacing.controls) {
                RillToolHeading(
                    title: "Environments", subtitle: "Manage reusable variables and inheritance.",
                    icon: "square.stack.3d.up")
                Spacer()
                Button("All variables…", systemImage: "tablecells") { showTable = true }
                    .buttonStyle(RillButtonStyle(emphasis: .quiet))
                    .sheet(isPresented: $showTable) { EnvironmentTable().environmentObject(store) }
                Button("Done") {
                    store.persist()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            if let editing {
                HSplitView {
                    sidebar(editing: editing.id)
                    editor(editing)
                        .onAppear { selected = editing.id }
                        .id(editing.id)
                        .frame(minWidth: 430, maxWidth: .infinity, maxHeight: .infinity)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                RillToolFooter {
                    newEnvironmentButton
                    if store.workspace.selectedEnvironmentID != editing.id {
                        Button("Preview switch…", systemImage: "arrow.triangle.branch") {
                            previewSelection = true
                        }
                        .sheet(isPresented: $previewSelection) {
                            VStack(alignment: .leading, spacing: RillSpacing.section) {
                                Text("Switch to " + RunConsole.label(editing.name)).font(
                                    .title2.bold())
                                ImpactPreview(change: .environment(editing.id)) { reviewed in
                                    RillToolFooter {
                                        Spacer()
                                        Button("Cancel") { previewSelection = false }
                                            .keyboardShortcut(.cancelAction)
                                        Button("Switch environment") {
                                            previewSelection = false
                                            store.workspace.selectedEnvironmentID = editing.id
                                        }
                                        .disabled(!reviewed || !store.canEdit)
                                        .buttonStyle(RillButtonStyle(emphasis: .primary))
                                    }
                                }
                            }.rillDialogFrame(.form, scrolling: true)
                        }
                    }
                    Spacer()
                    Button("Delete environment", systemImage: "trash", role: .destructive) {
                        pendingDeletion = editing
                    }.rillControlProbe("environment.delete")
                }
            } else {
                RillToolStart(
                    title: "Create your first environment",
                    detail:
                        "Group variables for a server or project, then choose the environment in the Workbench to use it.",
                    icon: "square.stack.3d.up"
                ) {
                    newEnvironmentButton
                }
            }
        }.rillToolSheet(empty: store.workspace.environments.isEmpty, width: 900, height: 650)
            .sheet(item: $pendingDeletion) { environment in
                RillDeleteConfirmation(
                    title: "Delete environment “\(environment.name)”?",
                    message:
                        "This removes the environment and its variables. Environments that inherit from it will lose that parent.",
                    actionTitle: "Delete environment"
                ) { delete(environment.id) }
            }
            .onDisappear {
                store.variableTarget = nil
                store.persist()
            }
    }

    // Editing a set must not switch which variables the Workbench uses.
    private var editing: RillCore.Environment? {
        let sets = store.workspace.environments
        let id =
            selected ?? store.variableTarget?.environment ?? store.workspace.selectedEnvironmentID
        return sets.first { $0.id == id } ?? sets.first { $0.isDefault != true } ?? sets.first
    }

    private func sidebar(editing: UUID) -> some View {
        VStack(alignment: .leading, spacing: RillSpacing.controls) {
            HStack {
                Text("Variable sets").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(store.workspace.environments.count, format: .number)
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }.padding(.horizontal, 6)
            Divider()
            RillScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(store.workspace.environments) { environment in
                        SelectionRow(
                            title: environment.name, detail: detail(environment),
                            icon: environment.parentID == nil
                                ? "square.stack.3d.up" : "arrow.turn.down.right",
                            selected: editing == environment.id
                        ) { selected = environment.id }
                        .renamable(environment.id, focus: $nameFocus)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.padding(12).frame(
            minWidth: 210, idealWidth: 235, maxWidth: 270, maxHeight: .infinity
        ).rillToolPanel()
    }

    private func detail(_ environment: RillCore.Environment) -> String {
        let count = environment.variables.count
        var text = count == 1 ? "1 variable" : "\(count) variables"
        if environment.isDefault == true { text += " · Default" }
        if store.workspace.selectedEnvironmentID == environment.id { text += " · Active" }
        return text
    }

    private var newEnvironmentButton: some View {
        Button("New environment", systemImage: "plus", action: create)
            .buttonStyle(RillButtonStyle(emphasis: .primary))
            .rillControlProbe("environment.new")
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
        selected = nil
        WorkspaceOperations.deleteEnvironment(id, in: &store.workspace)
        store.persist()
    }

    private func editor(_ original: RillCore.Environment) -> some View {
        let environment = $store.workspace.environments.element(original)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "square.stack.3d.up")
                        .foregroundStyle(RillPalette.info).accessibilityHidden(true)
                    Text("Variable set").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Duplicate", systemImage: "plus.square.on.square") {
                        store.attempt {
                            selected = try WorkspaceOperations.duplicateEnvironment(
                                original.id, in: &store.workspace
                            ).id
                        }
                    }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                }
                HStack(spacing: RillSpacing.controls) {
                    TextField("Environment name", text: environment.name)
                        .focused($nameFocus, equals: original.id)
                        .accessibilityLabel("Environment name")
                    RillChoiceButton(
                        title: "Color", selection: environment.color,
                        options: WorkspaceIcon.colors.map { (Optional($0), $0.capitalized) }
                    ) {
                        HStack(spacing: 7) {
                            EnvironmentSwatch(color: original.color)
                            Text(original.color?.capitalized ?? "Color").lineLimit(1)
                            Spacer(minLength: 0)
                            RillChevron().font(.caption.bold()).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(RillButtonStyle(emphasis: .quiet))
                    .modifier(RillFieldSurface(focused: false, radius: 11))
                    .accessibilityValue(original.color?.capitalized ?? "Unset")
                    .frame(width: 119)
                }
                HStack(spacing: 10) {
                    Label("Inherits from", systemImage: "arrow.turn.down.right")
                        .font(.callout).foregroundStyle(.secondary)
                    RequestChoice(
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
                }.help("Child values override variables from the parent.")
                HStack(spacing: RillSpacing.section) {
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
                    if store.workspace.selectedEnvironmentID == original.id {
                        Label("Active in Workbench", systemImage: "checkmark.circle")
                            .font(.callout.weight(.medium)).foregroundStyle(RillPalette.accent)
                    }
                }.toggleStyle(.switch).controlSize(.small)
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
        }.padding(.leading, RillSpacing.section).padding(.vertical, 2)
    }
}

struct EnvironmentSwatch: View {
    let color: String?

    var body: some View {
        Circle().fill(
            color.map { WorkspaceIcon(name: "default", color: $0).tint } ?? RillPalette.info
        )
        .overlay { RillOutline(shape: Circle()) }
        .frame(width: 9, height: 9).accessibilityHidden(true)
    }
}
