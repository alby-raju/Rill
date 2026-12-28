import AppKit
import RillCore
import SwiftUI

/// Capture the selection once per sidebar update, in visible order. macOS can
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

/// Preserve native List keyboard, range selection and context menus while
/// drawing the selected background with the workbench's own colors.
struct SidebarSelection: View {
    let selected: Bool
    var body: some View {
        ZStack {
            SidebarTableAppearance()
            if selected {
                RoundedRectangle(cornerRadius: 8)
                    .fill(RillPalette.accent.opacity(0.12))
                    .padding(.horizontal, -6)
            }
        }.allowsHitTesting(false)
    }
}

private struct SidebarTableAppearance: NSViewRepresentable {
    final class Marker: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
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

struct UnfiledDropTarget: View {
    @EnvironmentObject private var store: WorkbenchStore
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
            .dropDestination(for: String.self) { values, _ in
                store.handleRequestDrop(values, to: nil)
            } isTargeted: {
                targeted = $0
            }
    }
}
