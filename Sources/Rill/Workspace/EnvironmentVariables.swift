import RillCore
import SwiftUI

/// Disabled local fields remain editable even when a parent supplies the effective value.
struct EnvironmentRows {
    struct Row: Identifiable {
        let field: Field
        let source: RillCore.Environment
        var id: UUID { field.id }
    }
    let inherited: [Row]
    init(_ item: RillCore.Environment, _ sets: [RillCore.Environment]) {
        var used = Set(item.variables.filter(\.enabled).map(\.name))
        var next = item.parentID
        var rows = [Row]()
        for _ in 0..<64 {
            guard let id = next, let owner = sets.first(where: { $0.id == id }) else { break }
            for field in owner.variables.reversed() where field.enabled && !field.name.isEmpty {
                if used.insert(field.name).inserted {
                    rows.append(Row(field: field, source: owner))
                }
            }
            next = owner.parentID
        }
        inherited = rows.sorted {
            $0.field.name.localizedStandardCompare($1.field.name) == .orderedAscending
        }
    }
}

private struct VariableDraft: Identifiable {
    let id = UUID()
    let target: RillCore.Environment
    var field: Field?
    var parent: Field?
}

struct EnvironmentVariables: View {
    @EnvironmentObject private var store: WorkbenchStore
    let item: RillCore.Environment
    let showTable: () -> Void
    @ViewState private var draft: VariableDraft?
    @ViewState private var query = ""
    @ViewState private var failure = ""
    private var sets: [RillCore.Environment] { store.workspace.environments }

    var body: some View {
        let masked = SharedVariables.maskedNames(in: sets)
        let inherited = EnvironmentRows(item, sets).inherited
        let local = item.variables.filter { matches($0) }
        let linked = inherited.filter { matches($0.field) }
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text("Variables").font(.system(size: 16, weight: .semibold, design: .rounded))
                if item.variables.count + inherited.count > 7 || !query.isEmpty {
                    RillSearchField("Find key", text: $query, size: .compact).frame(width: 150)
                }
                Spacer()
                Button("All Variables", systemImage: "tablecells", action: showTable)
                    .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                    .help("Edit keys and masking across all environments")
                Button("Add Variable", systemImage: "plus") { draft = VariableDraft(target: item) }
                    .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                    .foregroundStyle(RillPalette.accent).disabled(!store.canEdit)
                    .rillControlProbe("environment.addVariable")
            }
            if !failure.isEmpty { Text(failure).foregroundStyle(RillPalette.destructive) }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Color.clear.frame(width: 20, height: 1)
                    Text("Key").frame(width: 160, alignment: .leading)
                    Text("Value").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Source").frame(width: 123, alignment: .leading)
                    Color.clear.frame(width: 28, height: 1)
                }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 14).frame(height: 35).background(
                        Color.primary.opacity(0.04))
                Divider()
                if local.isEmpty && linked.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: query.isEmpty ? "curlybraces" : "magnifyingglass")
                            .font(.system(size: 24, weight: .medium)).foregroundStyle(
                                item.editorColor)
                        Text(query.isEmpty ? "No variables yet" : "No matching keys").fontWeight(
                            .medium)
                        Text(
                            query.isEmpty
                                ? "Add a variable to reuse a value in requests."
                                : "Try another variable name."
                        )
                        .foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { reader in
                        RillScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(local) { field in
                                    row(
                                        field, owner: item,
                                        protected: masked.contains(field.name)
                                            || field.value.contains("{{secret:"))
                                }
                                ForEach(linked) { entry in
                                    row(
                                        entry.field, owner: entry.source,
                                        protected: masked.contains(entry.field.name)
                                            || entry.field.value.contains("{{secret:"))
                                }
                            }
                        }.onAppear {
                            if let id = store.variableTarget?.field {
                                reader.scrollTo(id, anchor: .center)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(RillPalette.response).clipShape(RoundedRectangle(cornerRadius: 13))
            .overlay { RillOutline(shape: RoundedRectangle(cornerRadius: 13)) }
            HStack(spacing: 5) {
                Text("Use")
                Text(
                    "{{"
                        + (item.variables.first(where: { $0.enabled })?.name ?? inherited.first?
                            .field.name ?? "name") + "}}"
                )
                .font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(RillPalette.accent).padding(.horizontal, 5).padding(.vertical, 2)
                .background(RillPalette.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 5))
                Text("in requests. Store credentials as named secrets.").fixedSize()
            }.font(.callout).foregroundStyle(.secondary)
        }
        .sheet(item: $draft) { value in EnvironmentVariableForm(draft: value) }
    }

    private func matches(_ field: Field) -> Bool {
        query.isEmpty || field.name.localizedCaseInsensitiveContains(query)
    }

    private func row(_ field: Field, owner: RillCore.Environment, protected: Bool) -> some View {
        let own = owner.id == item.id
        let disabled = item.variables.first { $0.name == field.name && !$0.enabled }
        let label =
            own ? "Edit variable" : disabled == nil ? "Override variable" : "Edit disabled override"
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                if own {
                    Toggle(
                        "Enable " + field.name,
                        isOn: Binding(get: { field.enabled }, set: { setEnabled($0, field) })
                    )
                    .toggleStyle(RillCheckboxStyle(iconOnly: true)).labelsHidden().frame(width: 20)
                    .disabled(!store.canEdit)
                } else {
                    Image(systemName: "arrow.turn.down.right").frame(width: 20).foregroundStyle(
                        .secondary
                    )
                    .accessibilityLabel("Inherited")
                }
                Text(verbatim: field.name).font(.system(.body, design: .monospaced).weight(.medium))
                    .frame(width: 160, alignment: .leading).help(field.name)
                HStack(spacing: 6) {
                    if protected {
                        Image(systemName: "lock.fill").font(.caption).foregroundStyle(
                            RillPalette.accent)
                    }
                    Text(
                        verbatim: protected
                            ? "••••••••" : field.value.isEmpty ? "Empty" : field.value
                    )
                    .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .foregroundStyle(field.value.isEmpty || !own ? Color.secondary : .primary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    EnvironmentSwatch(color: owner.color)
                    Text(verbatim: owner.name).foregroundStyle(.secondary)
                }.font(.callout).frame(width: 123, alignment: .leading).help(owner.name)
                Button {
                    draft = VariableDraft(
                        target: item, field: own ? field : disabled,
                        parent: own || disabled != nil ? nil : field)
                } label: {
                    Image(systemName: own ? "pencil" : "plus").frame(width: 28, height: 28)
                        .foregroundStyle(.secondary)
                }.buttonStyle(RillInlineButtonStyle()).help(label).accessibilityLabel(
                    label + " " + field.name
                )
                .disabled(!store.canEdit)
            }.lineLimit(1).truncationMode(.middle).padding(.horizontal, 14).frame(minHeight: 43)
                .opacity(field.enabled ? 1 : 0.56)
                .background(
                    item.editorColor.opacity(store.variableTarget?.field == field.id ? 0.13 : 0))
            Divider().padding(.leading, 14)
        }.id(field.id)
    }

    private func setEnabled(_ value: Bool, _ field: Field) {
        guard store.canEdit, let i = sets.firstIndex(of: item),
            let j = item.variables.firstIndex(of: field)
        else { return }
        do {
            var snapshot = store.workspace
            snapshot.environments[i].variables[j].enabled = value
            try WorkspaceFile.validate(snapshot)
            store.workspace = snapshot
            store.persist()
            failure = ""
        } catch { failure = error.localizedDescription }
    }
}

private struct EnvironmentVariableForm: View {
    let draft: VariableDraft
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var field = Field()
    @ViewState private var mask = false
    @ViewState private var problem = ""
    @ViewState private var deleting = false
    @FocusState private var keyFocus: Bool
    private var originalKey: String? { draft.field?.name ?? draft.parent?.name }
    private var key: String {
        field.name == originalKey
            ? field.name : field.name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var protected: Bool {
        let names = SharedVariables.maskedNames(in: store.workspace.environments)
        return names.contains(key) || names.contains(draft.field?.name ?? "")
            || draft.parent?.isMasked == true
    }
    private var conflict: Bool {
        draft.target.variables.contains { $0.id != draft.field?.id && $0.name == key }
    }
    private var valid: Bool {
        (!key.isEmpty && key == originalKey)
            || (ResponseRules.validVariable(key) && !key.hasPrefix("request.")
                && !key.hasPrefix("response."))
    }
    private var detail: String {
        if !problem.isEmpty { return problem }
        if conflict { return "A variable with this key already exists here." }
        if !key.isEmpty && !valid {
            return
                "Use letters, digits, dots, underscores or hyphens. The prefixes request. and response. are reserved."
        }
        return mask || protected
            ? "Masking hides values across environments. Use named secrets for credentials."
            : "Use All Variables to rename a key throughout the workspace."
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            RillDialogHeading(
                title: draft.field != nil
                    ? "Edit variable" : draft.parent == nil ? "Add variable" : "Override variable",
                detail: RunConsole.label(draft.target.name, limit: 50), icon: "curlybraces",
                guide: .environments)
            VStack(alignment: .leading, spacing: 6) {
                Text("Key").fontWeight(.medium)
                TextField("Variable name", text: $field.name).focused($keyFocus).disabled(
                    draft.parent != nil)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Value").fontWeight(.medium)
                if mask || protected || draft.field?.value.contains("{{secret:") == true {
                    SecureField("Value", text: $field.value)
                } else {
                    TextField("Value", text: $field.value)
                }
            }
            HStack(spacing: 20) {
                Toggle("Enabled", isOn: $field.enabled)
                Toggle("Mask value", isOn: Binding(get: { protected || mask }, set: { mask = $0 }))
                    .disabled(protected)
                    .rillExplain("Mask value")
            }.toggleStyle(RillCheckboxStyle())
            Text(detail).font(.callout).foregroundStyle(
                conflict || !problem.isEmpty || (!key.isEmpty && !valid)
                    ? RillPalette.destructive : Color.secondary
            )
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            RillToolFooter {
                Spacer()
                if draft.field != nil {
                    Button("Delete", role: .destructive) { deleting = true }.disabled(
                        !store.canEdit)
                }
                Button("Save Variable") { save(delete: false) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary)).keyboardShortcut(
                        .defaultAction
                    )
                    .disabled(!store.canEdit || !valid || conflict)
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .rillDialogFrame(.form, scrolling: true)
        .onAppear {
            // Never persist an inherited credential by pre-filling an override.
            let parent = draft.parent
            let hidden =
                parent?.isMasked == true || parent?.value.contains("{{secret:") == true
                || SharedVariables.maskedNames(in: store.workspace.environments).contains(
                    parent?.name ?? "")
            field =
                draft.field
                ?? Field(name: parent?.name ?? "", value: hidden ? "" : parent?.value ?? "")
            mask = field.isMasked == true
            keyFocus = draft.parent == nil
        }
        .sheet(isPresented: $deleting) {
            RillDeleteConfirmation(
                title: "Delete “\(draft.field?.name ?? "")”?",
                message:
                    "This removes the local value. Any inherited value will become available again.",
                actionTitle: "Delete Variable"
            ) { save(delete: true) }
        }
    }

    private func save(delete: Bool) {
        var snapshot = store.workspace
        guard store.canEdit, let index = snapshot.environments.firstIndex(of: draft.target)
        else {
            problem = "The environment changed. Reopen the variable to continue."
            return
        }
        var fields = draft.target.variables
        var value = field
        value.name = key
        value.isMasked = protected || mask ? true : nil
        if let original = draft.field, let i = fields.firstIndex(of: original) {
            if delete { fields.remove(at: i) } else { fields[i] = value }
        } else if !delete {
            fields.append(value)
        }
        snapshot.environments[index].variables = fields
        if !delete && value.isMasked == true {
            SharedVariables.mask(key, enabled: true, in: &snapshot)
        }
        do {
            try WorkspaceFile.validate(snapshot)
            store.workspace = snapshot
            store.persist()
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}

struct EnvironmentComparison: View {
    @EnvironmentObject private var store: WorkbenchStore
    let item: RillCore.Environment
    let showTable: () -> Void
    @ViewState private var onlyChanges = false
    private func values(_ id: UUID?) -> [String: Field] {
        guard let id,
            let resolved = try? EnvironmentResolver.resolve(id, in: store.workspace.environments)
        else { return [:] }
        return Dictionary(
            resolved.variables.map { ($0.name, $0) }, uniquingKeysWith: { _, last in last })
    }
    var body: some View {
        let left = values(store.workspace.selectedEnvironmentID)
        let right = values(item.id)
        let keys = Set(left.keys).union(right.keys).sorted()
        let changed = keys.filter { left[$0]?.value != right[$0]?.value }
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(changed.count == 1 ? "1 change" : "\(changed.count) changes").font(.headline)
                Toggle("Changes only", isOn: $onlyChanges).rillExplain("Changes only").toggleStyle(
                    RillSwitchStyle()
                )
                .controlSize(.small)
                Spacer()
                Button("All Variables", systemImage: "tablecells", action: showTable).buttonStyle(
                    RillButtonStyle(emphasis: .quiet, size: .compact))
            }
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("Key").frame(width: 165, alignment: .leading)
                    Text(verbatim: store.environment?.name ?? "No environment").frame(
                        maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: item.name).frame(maxWidth: .infinity, alignment: .leading)
                }.font(.callout.weight(.semibold)).lineLimit(1).padding(12).background(
                    Color.primary.opacity(0.04))
                Divider()
                if keys.isEmpty || (onlyChanges && changed.isEmpty) {
                    Text("No differences in effective values.").foregroundStyle(.secondary).frame(
                        maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    RillScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(onlyChanges ? changed : keys, id: \.self) { key in
                                let different = left[key]?.value != right[key]?.value
                                HStack(spacing: 12) {
                                    HStack(spacing: 6) {
                                        Image(
                                            systemName: different
                                                ? "arrow.left.arrow.right" : "equal"
                                        )
                                        .font(.caption).foregroundStyle(
                                            different ? item.editorColor : Color.secondary
                                        )
                                        .accessibilityLabel(different ? "Changed" : "Same")
                                        Text(verbatim: key).help(key)
                                    }.frame(width: 165, alignment: .leading)
                                    cell(left[key])
                                    cell(right[key])
                                }.font(.system(.body, design: .monospaced)).lineLimit(2)
                                    .truncationMode(.middle)
                                    .padding(12).background(
                                        item.editorColor.opacity(different ? 0.07 : 0))
                                Divider()
                            }
                        }
                    }
                }
            }.frame(maxHeight: .infinity, alignment: .top).background(RillPalette.response)
                .clipShape(RoundedRectangle(cornerRadius: 13)).overlay {
                    RillOutline(shape: RoundedRectangle(cornerRadius: 13))
                }
            Text(
                "Compare effective values with the active environment, including inherited variables."
            ).foregroundStyle(.secondary)
        }
    }
    private func cell(_ field: Field?) -> some View {
        Text(
            verbatim: field.map {
                $0.isMasked == true || $0.value.contains("{{secret:")
                    ? "••••••••" : $0.value.isEmpty ? "Empty" : $0.value
            } ?? "—"
        )
        .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
    }
}
