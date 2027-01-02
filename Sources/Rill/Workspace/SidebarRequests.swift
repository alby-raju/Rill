import AppKit
import RillCore
import SwiftUI

/// Capture the selection at lift, in visible order. macOS can
/// deliver one drag provider for the pressed row or one per selected row.
struct SidebarRequestDrag {
    private let prefix: String
    private let selected: Set<UUID>
    private let batch: String

    init(ids: [UUID], generation: UUID) {
        prefix = Self.prefix(generation)
        selected = Set(ids)
        batch = prefix + ids.map(\.uuidString).joined(separator: ",")
    }

    func value(for item: WorkspaceRowItem) -> String {
        switch item {
        case .request(let id): value(for: id)
        case .collection(let id): "rill.collection." + id.uuidString
        }
    }

    func value(for id: UUID) -> String {
        selected.contains(id) ? batch : prefix + id.uuidString
    }

    static func ids(in values: [String], generation: UUID) -> [UUID]? {
        let marker = prefix(generation)
        var seen = Set<UUID>()
        var ids: [UUID] = []
        var providers = Set<String>()
        for value in values where providers.insert(value).inserted {
            guard value.hasPrefix(marker) else { return nil }
            for raw in value.dropFirst(marker.count).split(
                separator: ",", omittingEmptySubsequences: false)
            {
                guard let id = UUID(uuidString: String(raw)) else { return nil }
                if seen.insert(id).inserted { ids.append(id) }
            }
        }
        return ids.isEmpty ? nil : ids
    }

    private static func prefix(_ generation: UUID) -> String {
        "rill.requests." + generation.uuidString + "."
    }
}

extension WorkbenchStore {
    func handleRequestDrop(
        _ values: [String], to collection: UUID?, relativeTo anchor: UUID? = nil,
        after: Bool = false
    ) -> Bool {
        guard canEdit, let ids = SidebarRequestDrag.ids(in: values, generation: syncGeneration)
        else { return false }
        do {
            if let anchor {
                guard !ids.contains(anchor) else { return false }
                try placeRequests(ids, relativeTo: anchor, after: after)
            } else {
                try transferRequests(ids, to: collection, copy: false)
            }
            selectedRequestRows = Set(ids)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}

/// Give List a stable selection tag and one concrete view per request. Keep
/// the controls and drag providers lazy, even when every folder is expanded.
struct SidebarRequestRow: View, Equatable {
    let store: WorkbenchStore
    @ViewState private var targeted = false
    let id: UUID
    let name: String
    let method: HTTPMethod
    let collectionID: UUID?
    let selected: Bool
    let checked: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.store === rhs.store && lhs.id == rhs.id && lhs.name.utf8.elementsEqual(rhs.name.utf8)
            && lhs.method == rhs.method && lhs.collectionID == rhs.collectionID
            && lhs.selected == rhs.selected && lhs.checked == rhs.checked
            && lhs.lastChild == rhs.lastChild && lhs.renaming == rhs.renaming
    }

    let lastChild: Bool
    let renaming: WorkspaceRowItem?
    let beginRename: (WorkspaceRowItem) -> Void
    let finishRename: (WorkspaceRowItem, String?) -> Void

    var body: some View {
        let item = WorkspaceRowItem.request(id)
        let editing = renaming == item
        let row = HStack(spacing: 10) {
            Text(method.rawValue).font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(methodColor(method)).lineLimit(1)
                .minimumScaleFactor(0.9).truncationMode(.middle)
                .frame(width: 42, alignment: .leading).help(method.rawValue)
                .rillControlProbe("sidebar.method." + id.uuidString)
            if editing {
                WorkspaceRowName(item: item, name: name) { newName in
                    finishRename(item, newName)
                }
                .onDisappear { finishRename(item, nil) }
                .rillControlProbe("request.renaming")
                Image(systemName: "return")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary).accessibilityHidden(true)
                    .allowsHitTesting(false)
            } else {
                Text(name)
                    .font(.system(size: 12, weight: selected ? .medium : .regular)).lineLimit(1)
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .padding(.trailing, checked ? 18 : 0)
            }
        }
        // Align methods with the folder and keep the whole row selectable and draggable.
        .padding(.leading, collectionID == nil ? 0 : 24)
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .padding(.vertical, 5)
        .overlay(alignment: .trailing) { SidebarCheckmark(visible: checked) }
        .overlay(alignment: .leading) {
            if collectionID != nil {
                SidebarBranch(last: lastChild)
            }
        }
        .contentShape(Rectangle())
        // Keep a single draggable List row per request so only visible rows need
        // rendering. Its field editor owns the text selection during a rename.
        row
            .accessibilityElement(children: editing ? .contain : .combine)
            .accessibilityActions {
                if !editing {
                    Button("Rename request") { beginRename(item) }
                }
            }
            .help(
                editing
                    ? "Return to save · Escape to cancel"
                    : name + " · Double-click to rename"
            )
            .modifier(SidebarSelection(selected: selected, editing: editing, targeted: targeted))
            .dropDestination(for: String.self) { values, point in
                store.handleRequestDrop(
                    values, to: collectionID, relativeTo: id, after: point.y > 19)
            } isTargeted: {
                targeted = $0
            }
            #if DEBUG
                .background {
                    if RillPreview.checkingControls {
                        ControlProbe(name: "sidebar." + id.uuidString, selected: selected)
                    }
                }
            #endif
    }
}

/// Keep the mark mounted so both adding and removing a selection settle
/// without moving the title, changing row height or intercepting a drag.
struct SidebarCheckmark: View {
    let visible: Bool
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
            .foregroundStyle(RillPalette.accent)
            .opacity(visible ? 1 : 0)
            .scaleEffect(visible || !RillMotion.enabled(reduceMotion) ? 1 : 0.65)
            .animation(RillMotion.selection(reduceMotion), value: visible)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Leave range selection, drag and keyboard events with the native List.
/// Hover is local to each row and never changes the workbench selection.
struct SidebarSelection: ViewModifier {
    let selected: Bool
    var editing = false
    var targeted = false
    @ViewState private var hovered = false
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    private var fill: Color {
        if editing { return .clear }
        if targeted { return RillPalette.accent.opacity(0.20) }
        if selected { return RillPalette.info.opacity(contrast == .increased ? 0.30 : 0.18) }
        return hovered ? Color.primary.opacity(0.05) : .clear
    }

    func body(content: Content) -> some View {
        let moves = RillMotion.enabled(reduceMotion)
        let emphasized = selected || editing || targeted
        content
            .onHover { hovered = $0 }
            .background {
                SidebarTableAppearance()
                    .background {
                        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                        shape.fill(fill)
                            .overlay {
                                shape.strokeBorder(
                                    RillPalette.accent.opacity(editing || targeted ? 0.85 : 0),
                                    lineWidth: 1.5)
                            }
                            .scaleEffect(
                                x: !moves ? 1 : targeted ? 1.015 : emphasized ? 1 : 0.97,
                                y: !moves ? 1 : targeted ? 1.04 : emphasized ? 1 : 0.91
                            )
                            .animation(RillMotion.selection(reduceMotion), value: selected)
                            .animation(RillMotion.transition(reduceMotion), value: editing)
                            .animation(RillMotion.selection(reduceMotion), value: targeted)
                    }
                    .padding(.horizontal, -6)
                    .allowsHitTesting(false)
                    .animation(RillMotion.transition(reduceMotion), value: hovered)
            }
    }
}

private struct SidebarTableAppearance: NSViewRepresentable {
    final class Marker: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // Changing the table style forces a constraint pass. Wait for SwiftUI
            // to finish installing this row, then resolve its current table.
            DispatchQueue.main.async { [weak self] in self?.applySelectionStyle() }
        }
        private func applySelectionStyle() {
            guard window != nil else { return }
            var parent = superview
            while let view = parent {
                if let table = view as? NSTableView {
                    if table.selectionHighlightStyle != .none {
                        table.selectionHighlightStyle = .none
                    }
                    return
                }
                parent = view.superview
            }
        }
    }
    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) {}
}

/// A hairline joins the visible children underneath the disclosure chevron.
/// The list supplies four points of space above and below each row.
struct SidebarBranch: View {
    let last: Bool

    var body: some View {
        Canvas { context, size in
            let middle = size.height / 2
            var branch = Path()
            branch.move(to: CGPoint(x: 10, y: 0))
            if last {
                branch.addLine(to: CGPoint(x: 10, y: middle - 5))
                branch.addQuadCurve(
                    to: CGPoint(x: 15, y: middle), control: CGPoint(x: 10, y: middle))
            } else {
                branch.addLine(to: CGPoint(x: 10, y: size.height))
                branch.move(to: CGPoint(x: 10, y: middle))
            }
            branch.addLine(to: CGPoint(x: 17, y: middle))
            context.stroke(branch, with: .color(.secondary.opacity(0.32)), lineWidth: 1)
        }
        .frame(width: 24)
        .padding(.vertical, -4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct UnfiledDropTarget: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var targeted = false
    let empty: Bool

    var body: some View {
        Text(empty ? "Unfiled · Drop requests here" : "Unfiled")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(targeted ? RillPalette.accent : Color.secondary)
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .contentShape(Rectangle())
            .background(
                targeted ? RillPalette.accent.opacity(0.12) : .clear,
                in: RoundedRectangle(cornerRadius: 8)
            )
            .animation(RillMotion.selection(reduceMotion), value: targeted)
            .dropDestination(for: String.self) { values, _ in
                store.handleRequestDrop(values, to: nil)
            } isTargeted: {
                targeted = $0
            }
    }
}

// Legacy workspaces may reuse a UUID across requests and collections. Give List
// a distinct tag for each kind so secondary clicks always address the right row.
enum WorkspaceRowItem: Hashable {
    case collection(UUID), request(UUID)

    var nameLabel: String {
        switch self {
        case .collection: "Collection name"
        case .request: "Request name"
        }
    }

    @MainActor func open(in store: WorkbenchStore) {
        switch self {
        case .collection(let id): store.openCollectionTab(id)
        case .request(let id):
            guard store.library.request(id) != nil else { return }
            store.selection = id
        }
    }

    // Resolve by kind and ID at commit time. Editing the name must never
    // restore a stale icon, authentication profile, order or request body.
    @MainActor func rename(to name: String?, in store: WorkbenchStore) {
        guard store.canEdit, let value = name?.trimmingCharacters(in: .whitespacesAndNewlines),
            !value.isEmpty
        else { return }
        switch self {
        case .collection(let id):
            guard let current = store.workspace.collections.first(where: { $0.id == id }),
                current.name != value
            else { return }
            store.attempt {
                try WorkspaceOperations.renameCollection(id, to: value, in: &store.workspace)
            }
        case .request(let id):
            guard let index = store.workspace.requests.firstIndex(where: { $0.id == id }),
                store.workspace.requests[index].name != value
            else { return }
            store.workspace.requests[index].name = value
        }
    }
}

/// A plain SwiftUI field still paints a rectangle while editing in a sidebar.
/// Let AppKit edit the label in place, keeping the draft local until focus leaves
/// so searching cannot filter out the row while its name is being typed.
struct WorkspaceRowName: NSViewRepresentable {
    let item: WorkspaceRowItem
    let name: String
    var finish: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish) }

    func makeNSView(context: Context) -> InitialFocusField {
        let field = InitialFocusField(string: name)
        field.delegate = context.coordinator
        field.font = .systemFont(ofSize: 12)
        field.isBezeled = false
        field.isBordered = false
        field.backgroundColor = .clear
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel(item.nameLabel)
        field.setAccessibilityHelp("Press Return to rename or Escape to cancel")
        field.requestInitialFocus(selectName: true)
        return field
    }

    func updateNSView(_ field: InitialFocusField, context: Context) {
        field.isEnabled = context.environment.isEnabled
        context.coordinator.finish = finish
    }

    static func dismantleNSView(_ field: InitialFocusField, coordinator: Coordinator) {
        field.cancelInitialFocus()
        field.delegate = nil
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var finish: (String?) -> Void
        init(_ finish: @escaping (String?) -> Void) { self.finish = finish }

        func controlTextDidEndEditing(_ notification: Notification) {
            finish((notification.object as? NSTextField)?.stringValue)
        }

        func control(
            _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
        ) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            let cancel = selector == #selector(NSResponder.cancelOperation(_:))
            guard cancel || selector == #selector(NSResponder.insertNewline(_:)) else {
                return false
            }
            let value = cancel ? nil : textView.string
            control.abortEditing()
            finish(value)
            return true
        }
    }
}
