import Foundation
import RillCore

/// Rebuild on structural changes. For an editor write, both the saved array
/// and the grouped row can be addressed directly without scanning either one.
struct RequestLibraryIndex {
    private(set) var groups: [UUID?: [RequestDraft]] = [:]
    private(set) var ids: [UUID?: [UUID]] = [:]
    private var locations: [UUID: (index: Int, group: UUID?, offset: Int)] = [:]

    init(_ requests: [RequestDraft]) {
        locations.reserveCapacity(requests.count)
        for (index, request) in requests.enumerated() {
            let group = request.collectionID
            // Match first(where:) if a legacy document repeats an identifier.
            if locations[request.id] == nil {
                locations[request.id] = (index, group, groups[group]?.count ?? 0)
            }
            groups[group, default: []].append(request)
            ids[group, default: []].append(request.id)
        }
    }

    func index(of id: UUID) -> Int? { locations[id]?.index }

    mutating func replace(_ request: RequestDraft, at index: Int) -> Bool {
        guard let location = locations[request.id], location.index == index,
            location.group == request.collectionID
        else { return false }
        groups[location.group]?[location.offset] = request
        return true
    }

    func request(_ id: UUID) -> RequestDraft? {
        guard let location = locations[id] else { return nil }
        return groups[location.group]?[location.offset]
    }
}

/// A single snapshot shared by List, keyboard commands and range selection.
/// Retain the order across selection, focus, hover and nonstructural edits.
struct SidebarOrder {
    let collections: [UUID]
    let expanded: Set<UUID>
    let grouped: [WorkspaceRowItem]
    let unfiled: [WorkspaceRowItem]
    let ids: [UUID]
    let visible: Set<UUID>

    init(collections: [UUID], expanded: Set<UUID>, index: RequestLibraryIndex) {
        self.collections = collections
        self.expanded = expanded
        var items: [WorkspaceRowItem] = []
        var requests: [UUID] = []
        for id in collections {
            items.append(.collection(id))
            if expanded.contains(id), let children = index.ids[id] {
                items.append(contentsOf: children.map(WorkspaceRowItem.request))
                requests.append(contentsOf: children)
            }
        }
        grouped = items
        let loose = index.ids[nil] ?? []
        unfiled = loose.map(WorkspaceRowItem.request)
        requests.append(contentsOf: loose)
        ids = requests
        visible = Set(requests)
    }
}
