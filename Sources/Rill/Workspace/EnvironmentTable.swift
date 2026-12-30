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
    private func rename(_ name: String) async {
        let generation = store.syncGeneration
        let drafts = store.draftRevision
        guard
            let input = await promptRillName(
                "Rename variable",
                detail:
                    "Updates environments, requests and profiles in this workspace. History and foreign scripts stay unchanged.",
                initial: name, action: "Rename Variable")
        else { return }
        guard generation == store.syncGeneration, drafts == store.draftRevision else {
            problem = "The workspace changed. Review the variable and try again."
            return
        }
        change {
            let result = try VariableRefactoring.rename(
                name, to: input, in: store.workspace, editor: store.editor)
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
                    icon: "tablecells", guide: .environments)
                Spacer()
                RillSearchField("Filter variables", text: $query)
                    .frame(width: RillControlWidth.search)
                if !embedded {
                    RillDialogCloseButton { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
            HStack(spacing: 12) {
                TextField("New shared variable", text: $newName)
                Toggle("Masked", isOn: $masked)
                    .toggleStyle(RillSwitchStyle()).controlSize(.small)
                    .help(
                        "Mask values in the editor. Use named secrets to store credentials in Keychain."
                    )
                    .rillExplain("Mask value")
                Button("Add variable", systemImage: "plus") {
                    change {
                        try SharedVariables.add(newName, masked: masked, in: &store.workspace)
                        query = newName
                        newName = ""
                        masked = false
                    }
                }.buttonStyle(RillButtonStyle(emphasis: .primary)).disabled(newName.isEmpty)
            }
            if !problem.isEmpty {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(RillPalette.destructive)
            }
            if names.isEmpty {
                RillToolEmpty(
                    title: query.isEmpty ? "No variables yet" : "No matching variables",
                    detail: query.isEmpty
                        ? "Add a shared variable above to use it across environments."
                        : "Try a different variable name or clear the filter.",
                    icon: query.isEmpty ? "curlybraces" : "magnifyingglass"
                ).rillToolPanel()
            } else {
                table(names, sets: sets, index: index, protected: protected)
            }
            Label(
                "Use the minus button to remove an override and inherit its parent value. Masking hides the display only. Use named secrets for credentials.",
                systemImage: "info.circle"
            ).font(.callout).foregroundStyle(.secondary).fixedSize(
                horizontal: false, vertical: true)
        }.frame(minWidth: embedded ? 0 : 700, minHeight: embedded ? 0 : 400)
            .padding(embedded ? RillSpacing.section : RillSpacing.sheet).rillToolControls()
    }

    private func table(
        _ names: [String], sets: [RillCore.Environment], index: VariableIndex,
        protected: Set<String>
    ) -> some View {
        let nameWidth: CGFloat = 155
        let gap: CGFloat = 12
        let columns = Array(sets.enumerated())
        let count = CGFloat(max(sets.count, 1))
        // Fill the viewport for small sets, and let wider tables scroll horizontally.
        let columnWidth: @Sendable (CGFloat, Axis) -> CGFloat = { width, _ in
            max(210, floor((width - nameWidth) / count - gap))
        }
        return ScrollView([.horizontal, .vertical]) {
            LazyVStack(alignment: .leading, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(Array(names.enumerated()), id: \.element) { row, name in
                        HStack(spacing: gap) {
                            HStack(spacing: RillSpacing.controls) {
                                Text(name).font(.system(.callout, design: .monospaced))
                                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                                    .help(name)
                                Spacer()
                                RillMenu {
                                    Button("Rename everywhere…") { Task { await rename(name) } }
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
                            }.frame(width: nameWidth, alignment: .leading)
                            ForEach(columns, id: \.element.id) { column, set in
                                cell(
                                    name, environment: set, row: row + 1, column: column + 1,
                                    masked: protected.contains(name),
                                    effective: index.effective(name, in: set.id)
                                ).containerRelativeFrame(
                                    .horizontal, alignment: .leading, columnWidth)
                            }
                        }
                    }
                } header: {
                    HStack(spacing: gap) {
                        Label("Variable", systemImage: "curlybraces")
                            .foregroundStyle(RillPalette.info).frame(
                                width: nameWidth, alignment: .leading)
                        ForEach(sets) { set in
                            HStack(spacing: 7) {
                                EnvironmentSwatch(color: set.color)
                                Text(set.name).lineLimit(1).truncationMode(.middle).help(set.name)
                                if set.id == store.workspace.selectedEnvironmentID {
                                    Image(systemName: "checkmark.circle")
                                        .foregroundStyle(RillPalette.accent)
                                        .accessibilityLabel("Active in Workbench")
                                        .help("Active in Workbench")
                                }
                            }.containerRelativeFrame(.horizontal, alignment: .leading, columnWidth)
                        }
                    }.font(.headline).padding(.vertical, 10).background(RillPalette.surface)
                        .overlay(alignment: .bottom) { Divider() }
                }
            }
        }.defaultScrollAnchor(.topLeading, for: .alignment)
            .rillControls(size: .compact).padding(.horizontal, 12).padding(.vertical, 6)
            .rillToolPanel()
    }
    @ViewBuilder private func cell(
        _ name: String, environment: RillCore.Environment, row: Int, column: Int,
        masked: Bool, effective: Field?
    ) -> some View {
        let field = environment.variables.last { $0.name == name }
        let secret = (field ?? effective)?.value.contains("{{secret:") == true
        let hide = masked || secret
        let target =
            hide
            ? "variable \(row) in environment \(column)" : "\(name) in \(environment.name)"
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
                    Label("Named secret", systemImage: "lock").foregroundStyle(RillPalette.info)
                } else if hide {
                    SecureField(field == nil ? prompt : "Masked", text: binding)
                } else {
                    TextField(field == nil ? prompt : "Empty override", text: binding)
                }
            }.disabled(field?.enabled == false).accessibilityLabel(target)
            Button {
                change {
                    try SharedVariables.set(
                        name, value: nil, environment: environment.id, in: &store.workspace)
                }
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
            .disabled(field == nil).help("Remove local value")
            .accessibilityLabel("Remove local value for \(target)")
        }
    }
}
