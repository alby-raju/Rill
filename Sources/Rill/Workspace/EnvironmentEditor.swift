import RillCore
import SwiftUI

struct EnvironmentEditor: View {
    @EnvironmentObject var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var selected: UUID?
    @ViewState private var query = ""
    @ViewState private var comparing = false
    @ViewState private var more = false
    @ViewState private var creation: EnvironmentCreation?
    @ViewState private var deletion: RillCore.Environment?
    @ViewState private var defaultChange: RillCore.Environment?
    @ViewState private var showTable = false
    @ViewState private var previewSelection = false
    @ViewState private var rename: String?
    @FocusState private var nameFocus: Bool
    @ViewState private var problem = ""

    private var sets: [RillCore.Environment] { store.workspace.environments }
    private var active: UUID? { store.workspace.selectedEnvironmentID }
    private var editing: RillCore.Environment? {
        let id = selected ?? store.variableTarget?.environment ?? active
        return sets.first { $0.id == id } ?? sets.first { $0.isDefault != true } ?? sets.first
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let item = editing {
                HStack(spacing: 0) {
                    sidebar(item.id)
                    Divider()
                    VStack(alignment: .leading, spacing: 0) {
                        heading(item)
                        Divider()
                        if !problem.isEmpty {
                            Text(verbatim: problem).foregroundStyle(RillPalette.destructive)
                                .padding(.horizontal, 22).padding(.top, 10)
                        }
                        if comparing {
                            EnvironmentComparison(item: item, showTable: { showTable = true })
                                .padding(22)
                        } else {
                            VStack(alignment: .leading, spacing: 16) {
                                settings(item)
                                EnvironmentVariables(item: item, showTable: { showTable = true })
                            }.padding(22)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .id(item.id)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                footer(item)
            } else {
                RillToolStart(
                    title: "Create your first environment",
                    detail:
                        "Group variables for a server or project. Choose which environment your requests use when you’re ready.",
                    artwork: .environments
                ) { newEnvironmentButton }
                .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .rillSheetFrame(width: sets.isEmpty ? 660 : 980, height: sets.isEmpty ? 420 : 680)
        .rillToolControls()
        .sheet(item: $creation) { form in
            EnvironmentForm(creation: form) { id in
                query = ""
                comparing = false
                select(id)
            }
        }
        .sheet(isPresented: $showTable) {
            EnvironmentTable().environmentObject(store).rillSheetFrame(width: 920, height: 550)
        }
        .sheet(item: $deletion) { item in
            RillDeleteConfirmation(
                title: "Delete environment “\(item.name)”?",
                message: "This removes the environment and its variables from this workspace.",
                actionTitle: "Delete Environment"
            ) {
                if change({ workspace in
                    guard workspace.environments.contains(item),
                        WorkspaceOperations.canDeleteEnvironment(item.id, in: workspace)
                    else { throw EditingError.missingItem }
                    WorkspaceOperations.deleteEnvironment(item.id, in: &workspace)
                }) {
                    selected = nil
                    query = ""
                    comparing = false
                }
            }
        }
        .sheet(item: $defaultChange) { item in confirmDefault(item) }
        .sheet(isPresented: $previewSelection) {
            if let item = editing { reviewSwitch(item) }
        }
        .onDisappear {
            store.variableTarget = nil
            store.persist()
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "water.waves").font(.system(size: 24, weight: .bold))
                .foregroundStyle(RillPalette.accent).accessibilityHidden(true)
            Text("Environments").font(.system(size: 21, weight: .bold, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            RillGuideButton(.environments)
            Spacer()
            if !sets.isEmpty {
                HStack(spacing: 2) {
                    segment("Editor", "rectangle.split.2x1", false)
                    segment("Compare", "arrow.left.arrow.right", true)
                }.padding(3)
                    .background { SelectionTrack() }
            }
            RillDialogCloseButton { dismiss() }
                .keyboardShortcut(rename == nil ? .cancelAction : nil)
        }.padding(.horizontal, 22).padding(.vertical, 14).background(RillPalette.response)
    }

    private func segment(_ name: String, _ symbol: String, _ compare: Bool) -> some View {
        Button {
            comparing = compare
            rename = nil
            problem = ""
        } label: {
            Label(name, systemImage: symbol).padding(.horizontal, 14).frame(height: 32)
                .modifier(EnvironmentSegment(selected: comparing == compare))
        }.buttonStyle(RillInlineButtonStyle(showsGlass: false))
            .accessibilityAddTraits(comparing == compare ? .isSelected : [])
            .rillControlProbe("environment." + name)
    }

    private func select(_ id: UUID) {
        if selected != id {
            rename = nil
            problem = ""
        }
        selected = id
    }

    private func sidebar(_ id: UUID) -> some View {
        let items = sets.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        return VStack(alignment: .leading, spacing: 12) {
            Label(store.workspace.name ?? "Rill workspace", systemImage: "folder")
                .font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                .foregroundStyle(.secondary).padding(.horizontal, 9).padding(.top, 9)
            if sets.count > 5 || !query.isEmpty {
                RillSearchField("Find environment", text: $query, size: .compact)
            }
            ScrollViewReader { reader in
                RillScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(items.filter { $0.isDefault == true }) { item in
                            row(item, current: id)
                            Divider().padding(.vertical, 6)
                        }
                        ForEach(items.filter { $0.isDefault != true }) { item in
                            row(item, current: id)
                        }
                        if items.isEmpty {
                            Text("No matching environments").foregroundStyle(.secondary).padding(
                                .vertical, 16)
                        }
                    }.padding(.trailing, 3)
                }
                .onAppear { reader.scrollTo(id) }
                .onChange(of: id) { _, value in reader.scrollTo(value) }
            }.frame(maxHeight: .infinity)
            newEnvironmentButton.frame(maxWidth: .infinity)
        }.padding(12).frame(width: 248).background(RillPalette.chrome)
    }

    private func row(_ item: RillCore.Environment, current: UUID) -> some View {
        let isSelected = current == item.id
        let count = item.variables.count
        return Button {
            select(item.id)
        } label: {
            HStack(spacing: 9) {
                RillToolIcon(icon: item.editorIcon, side: 32, tint: item.editorColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: item.name).fontWeight(.semibold).lineLimit(2).truncationMode(
                        .middle)
                    Text(
                        item.isDefault == true
                            ? "Workspace default" : count == 1 ? "1 variable" : "\(count) variables"
                    )
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if item.id == active {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark")
                        Text("Active")
                    }.font(.caption.bold()).foregroundStyle(RillPalette.accent).fixedSize()
                } else if item.isDefault == true {
                    Image(systemName: "star.fill").foregroundStyle(.orange).accessibilityLabel(
                        "Default")
                }
            }
            .padding(9).frame(maxWidth: .infinity, alignment: .leading)
            .background(
                item.editorColor.opacity(isSelected ? 0.13 : 0),
                in: RoundedRectangle(cornerRadius: 11)
            )
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 11).strokeBorder(item.editorColor.opacity(0.32))
                }
            }.contentShape(Rectangle())
        }.buttonStyle(RillInlineButtonStyle())
            .simultaneousGesture(TapGesture(count: 2).onEnded { beginRename(item) })
            .accessibilityAction(named: "Rename") { beginRename(item) }
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .help(item.name + " · Double-click to rename")
            .rillControlProbe("editable.row." + item.id.uuidString).id(item.id)
    }

    private var newEnvironmentButton: some View {
        Button("New Environment", systemImage: "plus") { creation = EnvironmentCreation() }
            .buttonStyle(RillButtonStyle(emphasis: sets.isEmpty ? .primary : .secondary))
            .disabled(!store.canEdit)
            .rillControlProbe("environment.new")
    }

    private func heading(_ item: RillCore.Environment) -> some View {
        let inherited = EnvironmentRows(item, sets).inherited.count
        return HStack(spacing: 14) {
            EnvironmentMark(tint: item.editorColor)
            if let draft = rename {
                TextField(
                    "Environment name", text: Binding(get: { rename ?? "" }, set: { rename = $0 })
                )
                .focused($nameFocus).onAppear { nameFocus = true }
                .onSubmit { saveName(item) }
                .onExitCommand {
                    rename = nil
                    problem = ""
                }
                Button("Save") { saveName(item) }.disabled(
                    draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel") {
                    rename = nil
                    problem = ""
                }.keyboardShortcut(.cancelAction).rillControlProbe("environment.cancelRename")
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(verbatim: item.name).font(
                            .system(size: 24, weight: .bold, design: .rounded)
                        )
                        .lineLimit(1).truncationMode(.middle).help(item.name)
                        Button {
                            beginRename(item)
                        } label: {
                            Image(systemName: "pencil").font(.system(size: 15)).foregroundStyle(
                                .secondary
                            ).padding(4)
                        }.buttonStyle(RillInlineButtonStyle()).help("Rename environment")
                            .accessibilityLabel("Rename environment")
                            .disabled(!store.canEdit)
                    }
                    Text("\(item.variables.count) defined here · \(inherited) inherited")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                actionMenu(item)
            }
        }
        .padding(.horizontal, 22).frame(height: 100)
        .background {
            LinearGradient(
                colors: [item.editorColor.opacity(0.09), .clear, item.editorColor.opacity(0.07)],
                startPoint: .leading, endPoint: .trailing)
            EnvironmentWaves(tint: item.editorColor)
        }
    }

    private func beginRename(_ item: RillCore.Environment) {
        guard store.canEdit else { return }
        select(item.id)
        rename = item.name
        nameFocus = true
    }
    private func saveName(_ item: RillCore.Environment) {
        guard let name = rename?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty
        else { return }
        guard
            !sets.contains(where: {
                $0.id != item.id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
            })
        else {
            problem = "An environment with this name already exists."
            return
        }
        if update(item, { $0.name = name }) { rename = nil }
    }

    private func actionMenu(_ item: RillCore.Environment) -> some View {
        let canDelete = WorkspaceOperations.canDeleteEnvironment(item.id, in: store.workspace)
        let note =
            item.isDefault == true
            ? "Remove the default before deleting."
            : item.id == active
                ? "Switch to another environment before deleting."
                : "Another environment inherits from this one."
        return Button {
            more = true
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold))
                .frame(width: 34, height: 34).background(RillPalette.response, in: Circle())
                .overlay { RillOutline(shape: Circle()) }
        }
        .buttonStyle(.plain).accessibilityLabel("Environment actions").help("Environment actions")
        .disabled(!store.canEdit).rillControlProbe("environment.actions")
        .rillDropdown(isPresented: $more, trailing: true) { limit, close in
            ActionList(limit: limit, width: 252, close: close) {
                Button("Rename", systemImage: "pencil") { beginRename(item) }
                Button("Duplicate", systemImage: "square.on.square") {
                    creation = EnvironmentCreation(source: item)
                }.rillControlProbe("environment.duplicate")
                Button(
                    item.isDefault == true ? "Remove Default" : "Make Default",
                    systemImage: item.isDefault == true ? "star.slash" : "star"
                ) { defaultChange = item }
                Divider().padding(.vertical, 4)
                Text("Color").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(
                    .leading, 9)
                EnvironmentColors(selected: item.color, compact: true) { color in
                    close()
                    update(item) { $0.color = color }
                }.padding(.leading, 6).padding(.vertical, 4)
                Divider().padding(.vertical, 4)
                Button("Delete Environment", systemImage: "trash", role: .destructive) {
                    deletion = item
                }
                .disabled(!canDelete).rillControlProbe("environment.delete")
                if !canDelete {
                    Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(
                        horizontal: false, vertical: true
                    ).padding(.horizontal, 9).padding(.bottom, 5)
                }
            }
        }
    }

    private func settings(_ item: RillCore.Environment) -> some View {
        HStack(spacing: 12) {
            if item.isDefault == true {
                Label("Workspace default", systemImage: "star.fill").foregroundStyle(.secondary)
                    .rillExplain("Workspace default")
            } else {
                EnvironmentInheritanceControl(
                    sets: sets, editing: item.id, selection: item.inheritance(in: sets)
                ) { choice in
                    change { try WorkspaceOperations.setInheritance(choice, for: item.id, in: &$0) }
                }
            }
            Spacer(minLength: 0)
            Toggle(
                "Local only",
                isOn: Binding(
                    get: { item.isLocalOnly ?? true },
                    set: { value in update(item) { $0.isLocalOnly = value } })
            )
            .fixedSize().toggleStyle(RillSwitchStyle()).controlSize(.small)
            .help("Exclude from HTTPie space exports unless explicitly selected.")
            .rillExplain("Local only")
        }.disabled(!store.canEdit)
    }

    private func confirmDefault(_ item: RillCore.Environment) -> some View {
        let removing = item.isDefault == true
        let affected = sets.filter { $0.id != item.id && $0.willFollowDefaultChange(in: sets) }.map(
            \.name)
        let message =
            (removing
                ? "Environments following the default will become standalone."
                : "This environment will use only its own variables. Environments following the default will inherit from it.")
            + (affected.isEmpty
                ? "" : "\nAffected environments · " + affected.joined(separator: ", "))
        return RillConfirmation(
            title: removing ? "Remove the workspace default?" : "Make “\(item.name)” the default?",
            message: message, icon: "star"
        ) {
            Spacer()
            Button(removing ? "Remove Default" : "Make Default") {
                defaultChange = nil
                change {
                    try WorkspaceOperations.setDefaultEnvironment(removing ? nil : item.id, in: &$0)
                }
            }.buttonStyle(RillButtonStyle(emphasis: .primary)).disabled(
                !sets.contains(item) || !store.canEdit)
            Button("Cancel") { defaultChange = nil }.keyboardShortcut(.cancelAction)
        }
    }

    private func footer(_ item: RillCore.Environment) -> some View {
        HStack(spacing: 9) {
            Text("Requests use").foregroundStyle(.secondary)
            if let current = sets.first(where: { $0.id == active }) {
                EnvironmentSwatch(color: current.color)
                Text(verbatim: current.name).fontWeight(.semibold).lineLimit(1).truncationMode(
                    .middle)
            } else {
                Text("No environment")
            }
            Spacer()
            if active == item.id {
                Button("Use No Environment") { previewSelection = true }
                    .buttonStyle(RillButtonStyle(emphasis: .quiet)).disabled(!store.canEdit)
            } else {
                Button("Review Switch") { previewSelection = true }
                    .buttonStyle(RillButtonStyle(emphasis: .primary)).disabled(!store.canEdit)
                    .rillControlProbe("environment.switch")
            }
            Button("Close") { dismiss() }
                .rillControlProbe("environment.close")
        }.padding(.horizontal, 22).padding(.vertical, 15).background(RillPalette.response)
    }

    private func reviewSwitch(_ item: RillCore.Environment) -> some View {
        let next: UUID? = active == item.id ? nil : item.id
        return VStack(alignment: .leading, spacing: 16) {
            RillDialogHeading(
                title: next == nil
                    ? "Stop using this environment?" : "Switch to \(RunConsole.label(item.name))?",
                detail: "Current environment · "
                    + RunConsole.label(store.environment?.name ?? "None"),
                icon: "square.stack.3d.up")
            ImpactPreview(change: .environment(next), summaryHeight: 178) { reviewed in
                RillToolFooter {
                    Spacer()
                    Button(next == nil ? "Use No Environment" : "Switch Environment") {
                        guard reviewed, store.canEdit, sets.contains(item) else { return }
                        previewSelection = false
                        store.workspace.selectedEnvironmentID = next
                        store.persist()
                    }.buttonStyle(RillButtonStyle(emphasis: .primary)).disabled(
                        !reviewed || !store.canEdit
                    )
                    .rillControlProbe(reviewed ? "environment.approve" : "environment.pending")
                    Button("Cancel") { previewSelection = false }.keyboardShortcut(.cancelAction)
                        .rillControlProbe("environment.cancelSwitch")
                }
            }
        }.rillDialogFrame(.form, scrolling: true)
    }

    @discardableResult
    private func update(
        _ item: RillCore.Environment, _ operation: (inout RillCore.Environment) -> Void
    ) -> Bool {
        change { workspace in
            guard let index = workspace.environments.firstIndex(of: item) else {
                throw EditingError.missingItem
            }
            operation(&workspace.environments[index])
        }
    }
    @discardableResult
    private func change(_ operation: (inout Workspace) throws -> Void) -> Bool {
        guard store.canEdit else { return false }
        do {
            var snapshot = store.workspace
            try operation(&snapshot)
            try WorkspaceFile.validate(snapshot)
            store.workspace = snapshot
            store.persist()
            problem = ""
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }
}

private struct EnvironmentWaves: View {
    let tint: Color
    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            for index in 0..<21 {
                let t = CGFloat(index) / 20
                var curve = Path()
                curve.move(to: CGPoint(x: w * 0.29, y: h * (0.75 + t * 0.5)))
                curve.addCurve(
                    to: CGPoint(x: w * 1.05, y: h * (0.36 + t * 0.84)),
                    control1: CGPoint(x: w * 0.63, y: h * (1.49 - t * 0.47)),
                    control2: CGPoint(x: w * 0.66 + t * w * 0.18, y: h * (-0.98 + t * 0.76)))
                context.stroke(
                    curve,
                    with: .linearGradient(
                        Gradient(colors: [.clear, tint.opacity(0.32), tint.opacity(0.05)]),
                        startPoint: CGPoint(x: w * 0.42, y: 0), endPoint: CGPoint(x: w, y: 0)),
                    lineWidth: 0.85)
            }
        }.clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
}
