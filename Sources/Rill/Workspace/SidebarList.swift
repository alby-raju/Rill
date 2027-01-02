import AppKit
import RillCore
import SwiftUI

/// Keep the native selection binding live without rebuilding every drag provider
/// when the editor changes. Visible rows observe their own display state.
struct SidebarList: View, Equatable {
    let order: SidebarOrder
    let ready: Bool
    let showsUnfiled: Bool
    let store: WorkbenchStore
    let renaming: WorkspaceRowItem?
    let bulk: Set<UUID>
    let selection: () -> Binding<Set<WorkspaceRowItem>>
    let expansion: (UUID) -> Binding<Bool>
    let beginRename: (WorkspaceRowItem) -> Void
    let finishRename: (WorkspaceRowItem, String?) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.renaming == rhs.renaming && lhs.bulk == rhs.bulk && lhs.store === rhs.store
            && lhs.showsUnfiled == rhs.showsUnfiled && lhs.ready == rhs.ready
            && lhs.order.expanded == rhs.order.expanded && lhs.order.grouped == rhs.order.grouped
            && lhs.order.unfiled == rhs.order.unfiled
    }

    var body: some View {
        let grouped = ready ? order.grouped : Array(order.grouped.prefix(1))
        SidebarTable(store: store, selection: selection) {
            ForEach(grouped, id: \.self) { item in row(item) }
            if showsUnfiled {
                UnfiledDropTarget(empty: order.unfiled.isEmpty).selectionDisabled()
                ForEach(ready ? order.unfiled : [], id: \.self) { item in row(item) }
            }
        }
    }

    private func row(_ item: WorkspaceRowItem) -> some View {
        #if DEBUG
            RillPreview.sidebarRowsBuilt += 1
        #endif
        return HStack(spacing: 0) {
            SidebarRow(
                item: item, renaming: renaming, bulk: bulk,
                expansion: expansion, beginRename: beginRename, finishRename: finishRename)
        }
        .contentShape(Rectangle())
        .draggable(store.sidebarDragValue(for: item))
    }
}

/// Observe the selection here so List reconciles native keys and clicks
/// without re-evaluating the ForEach builders for unchanged row identities.
private struct SidebarTable<Rows: View>: View {
    @ObservedObject var store: WorkbenchStore
    let selection: () -> Binding<Set<WorkspaceRowItem>>
    @ViewBuilder let rows: Rows
    var body: some View {
        List(selection: selection()) { rows }.listStyle(.sidebar).scrollContentBackground(.hidden)
    }
}

private struct SidebarRow: View {
    @EnvironmentObject private var store: WorkbenchStore
    let item: WorkspaceRowItem
    let renaming: WorkspaceRowItem?
    let bulk: Set<UUID>
    let expansion: (UUID) -> Binding<Bool>
    let beginRename: (WorkspaceRowItem) -> Void
    let finishRename: (WorkspaceRowItem, String?) -> Void

    var body: some View {
        switch item {
        case .collection(let id):
            if let group = store.workspace.collections.first(where: { $0.id == id }) {
                SidebarCollectionRow(
                    collection: group, expanded: expansion(id), editing: renaming == item,
                    bulk: bulk, rename: { beginRename(item) }, finish: { finishRename(item, $0) })
            }
        case .request(let id):
            if let request = store.sidebar.request(id) {
                let selected = renaming != item && store.selectedRequestRows.contains(id)
                SidebarRequestRow(
                    store: store, id: id, name: request.name, method: request.method,
                    collectionID: request.collectionID,
                    selected: selected, checked: selected && store.selectedRequestRows.count > 1,
                    lastChild: store.sidebar.ids[request.collectionID]?.last == id,
                    renaming: renaming, beginRename: beginRename, finishRename: finishRename
                ).equatable()
            }
        }
    }
}

private struct SidebarCollectionRow: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.Environment(\.layoutDirection) private var direction
    let collection: RequestCollection
    @Binding var expanded: Bool
    let editing: Bool
    let bulk: Set<UUID>
    let rename: () -> Void
    let finish: (String?) -> Void
    @ViewState private var targeted = false

    private var selected: Bool {
        if !bulk.isEmpty { return !editing && bulk.contains(collection.id) }
        return !editing && store.selected == nil
            && store.editor.collectionTab(store.selection, in: store.workspace)?.id == collection.id
    }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                expanded.toggle()
            } label: {
                Image(systemName: "chevron.forward")
                    .font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(expanded ? (direction == .leftToRight ? 90 : -90) : 0))
                    .animation(RillMotion.selection(reduceMotion), value: expanded)
                    .frame(width: 20, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(RillInlineButtonStyle(radius: 7, showsGlass: false))
            .accessibilityLabel((expanded ? "Collapse " : "Expand ") + collection.name)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            HStack(spacing: 8) {
                WorkspaceIconView(icon: collection.icon)
                if editing {
                    WorkspaceRowName(
                        item: .collection(collection.id), name: collection.name, finish: finish
                    )
                    .onDisappear { finish(nil) }
                    .rillControlProbe("collection.renaming")
                    Image(systemName: "return")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                        .allowsHitTesting(false)
                } else {
                    Text(collection.name).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(selected ? Color(nsColor: .labelColor) : .primary)
                    Spacer(minLength: 0)
                        .frame(minWidth: selected && !bulk.isEmpty ? 14 : 0)
                        .overlay(alignment: .trailing) {
                            SidebarCheckmark(visible: selected && !bulk.isEmpty)
                        }
                }
            }
            .font(.headline)
            .frame(minHeight: RillControlSize.standard.height)
            .contentShape(Rectangle())
            .accessibilityElement(children: editing ? .contain : .combine)
            .accessibilityActions {
                if !editing { Button("Rename collection", action: rename) }
            }
            .help(
                editing
                    ? "Return to save · Escape to cancel"
                    : collection.name
                        + " · Command-click to select multiple · Shift-click a range · Double-click to rename · Drag to reorder"
            )
            RillMenu {
                if bulk.contains(collection.id) {
                    Button(
                        "Delete \(bulk.count) collections", systemImage: "trash", role: .destructive
                    ) {
                        store.deleteCollections(bulk)
                    }
                } else {
                    CollectionSettingsMenu(store: store, collection: collection)
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .rillMenu(size: .compactIcon)
            .disabled(!store.canEdit)
            .help("Actions for " + collection.name)
            .accessibilityLabel("Actions for " + collection.name)
            #if DEBUG
                .background {
                    if RillPreview.checkingControls {
                        ControlProbe(name: "collectionActions." + collection.name)
                    }
                }
            #endif
        }
        .contentShape(Rectangle())
        .modifier(SidebarSelection(selected: selected, editing: editing, targeted: targeted))
        .dropDestination(for: String.self) { values, _ in
            guard store.handleCollectionDrop(values, on: collection.id) else { return false }
            if !expanded, values.first?.hasPrefix("rill.collection.") != true { expanded = true }
            return true
        } isTargeted: {
            targeted = $0
        }
        #if DEBUG
            .background {
                if RillPreview.checkingControls {
                    ControlProbe(name: "collection." + collection.name, selected: selected)
                }
            }
        #endif
    }
}
