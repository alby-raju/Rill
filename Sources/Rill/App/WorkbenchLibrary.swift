import RillCore
import SwiftUI
import UniformTypeIdentifiers

extension WorkbenchStore {
    private var defaultCollectionID: UUID? {
        if let focusedCollectionID,
            workspace.collections.contains(where: { $0.id == focusedCollectionID })
        {
            return focusedCollectionID
        }
        return selected?.collectionID ?? workspace.collections.first?.id
    }
    func chooseNewRequest(in collection: UUID? = nil) {
        guard canEdit else { return }
        newRequestDestination = .init(collectionID: collection ?? defaultCollectionID)
    }
    func newRequest() { newRequest(in: defaultCollectionID) }
    func newRequest(in id: UUID?, template: RequestTemplate? = nil) {
        guard canEdit else { return }
        let group = workspace.collections.first { $0.id == id }
        guard id == nil || group != nil else {
            error = EditingError.missingItem.localizedDescription
            return
        }
        var request = template?.make(in: id) ?? RequestDraft(collectionID: id)
        if template == nil { request.bodyMode = RequestBodyMode.none }
        request.updateInheritedProfile(group?.authProfileID)
        attempt { try addRequest(request) }
    }

    func addRequest(_ request: RequestDraft) throws {
        guard canEdit, !workspace.requests.contains(where: { $0.id == request.id }) else {
            throw EditingError.invalidSession
        }
        // A full tab bar must not leave a saved request the user couldn't open.
        try editor.open(request.id)
        workspace.requests.append(request)
        selection = request.id
    }

    func makeResponseTest() {
        guard canEdit, let selected, let response, !running else { return }
        attempt {
            let test = try selected.testCopy(from: response)
            try addRequest(test)
            reviewTestID = test.id
        }
    }
    func newCollection() {
        guard canEdit else { return }
        collectionEdit = CollectionEdit(creating: true, collection: RequestCollection(name: ""))
    }
    func renameCollection(_ collection: RequestCollection) {
        guard canEdit else { return }
        collectionEdit = CollectionEdit(creating: false, collection: collection)
    }
    struct Deletion: Identifiable {
        let id = UUID()
        let collectionIDs: Set<UUID>
        let collectionSummary: String
        var collectionID: UUID? { collectionIDs.count == 1 ? collectionIDs.first : nil }
        let requestIDs: [UUID]
        let generation: UUID
        let title: String
        let chatSession: UUID?
        var actionTitle: String {
            if collectionIDs.count > 1 { return "Delete collections" }
            if collectionID != nil { return "Delete collection" }
            return requestIDs.count == 1 ? "Delete request" : "Delete requests"
        }
        var message: String {
            var detail: String
            if collectionIDs.count > 1 {
                let members = requestIDs.count == 1 ? "1 request" : "\(requestIDs.count) requests"
                detail =
                    "\(collectionSummary)\nThis removes the selected collections and \(members), including hidden requests. Their tabs will close."
            } else if collectionID != nil {
                let count = requestIDs.count
                switch count {
                case 0: detail = "This will remove the empty collection from this workspace."
                case 1: detail = "This will delete the collection and its only request."
                default:
                    detail = "This will delete the collection and all \(count) requests in it."
                }
            } else {
                detail =
                    requestIDs.count == 1
                    ? "This removes the request and closes its tab."
                    : "This removes the requests and closes their tabs."
            }
            return detail + "\nYou can’t undo this."
        }
    }
    func deleteCollection(_ collection: RequestCollection, fromChat: Bool = false) {
        guard canEdit, let current = workspace.collections.first(where: { $0.id == collection.id })
        else { return }
        let ids = workspace.requests.filter { $0.collectionID == current.id }.map(\.id)
        deletion = Deletion(
            collectionIDs: [current.id], collectionSummary: "", requestIDs: ids,
            generation: syncGeneration,
            title: "Delete “\(current.name)”?",
            chatSession: fromChat ? AgentSettings.shared.session : nil)
    }

    func deleteCollections(_ ids: Set<UUID>) {
        guard canEdit, !ids.isEmpty else { return }
        let groups = workspace.collections.filter { ids.contains($0.id) }
        guard groups.count == ids.count else {
            error = EditingError.missingItem.localizedDescription
            return
        }
        if groups.count == 1 {
            deleteCollection(groups[0])
            return
        }
        let names = groups.prefix(3).map { "“\(String($0.name.prefix(50)))”" }.joined(
            separator: ", ")
        let summary = names + (groups.count > 3 ? " and \(groups.count - 3) more" : "")
        deletion = Deletion(
            collectionIDs: ids, collectionSummary: summary,
            requestIDs: workspace.requests.filter { $0.collectionID.map(ids.contains) == true }.map(
                \.id),
            generation: syncGeneration, title: "Delete \(ids.count) collections?", chatSession: nil)
    }

    func confirmDeletion(_ item: Deletion) {
        guard canEdit else { return }
        // A different window may have changed the selection during confirmation.
        guard item.generation == syncGeneration else {
            error = "The selection changed. Review it before deleting."
            return
        }
        if let session = item.chatSession {
            guard session == AgentSettings.shared.session, persistenceAvailable, failedSave == nil,
                isCurrentWorkspace,
                !running, let id = item.collectionID,
                workspace.collections.contains(where: { $0.id == id }), !hasEditedMembers(in: id),
                workspace.requests.filter({ $0.collectionID == id }).map(\.id) == item.requestIDs
            else {
                error =
                    "The review is out of date. Check the collection and any unsaved edits first."
                return
            }
        }
        attempt {
            if !item.collectionIDs.isEmpty {
                let ids = item.collectionIDs
                guard
                    workspace.requests.filter({ $0.collectionID.map(ids.contains) == true }).map(
                        \.id) == item.requestIDs
                else {
                    throw EditingError.missingItem
                }
                let removed = try WorkspaceOperations.deleteCollections(ids, in: &workspace)
                editor.remove(removed)
                for id in ids { editor.removeCollectionTab(id, in: workspace) }
                if focusedCollectionID.map(ids.contains) == true { focusedCollectionID = nil }
                selection = editor.activeID
            } else {
                try applyRequestBatch(item.requestIDs, action: .delete)
            }
        }
    }

    func transferRequest(_ id: UUID, to collectionID: UUID?, copy: Bool) throws {
        try transferRequests([id], to: collectionID, copy: copy)
    }

    func transferRequests(_ ids: [UUID], to collectionID: UUID?, copy: Bool) throws {
        try applyRequestBatch(ids, action: copy ? .copy(to: collectionID) : .move(to: collectionID))
        focusedCollectionID = collectionID
    }

    func transferRequests(_ ids: [UUID], toNewCollection name: String, copy: Bool) throws {
        let collection = RequestCollection(name: name)
        try applyRequestBatch(
            ids, action: copy ? .copy(to: collection.id) : .move(to: collection.id),
            creating: collection)
        focusedCollectionID = collection.id
    }

    func openSpaceTab() {
        guard canEdit else { return }
        attempt {
            selection = try editor.openSpace()
            focusedCollectionID = nil
        }
    }

    func openCollectionTab(_ id: UUID) {
        guard canEdit else { return }
        attempt {
            selection = try editor.openCollection(id, in: workspace)
            focusedCollectionID = id
        }
    }

    func duplicateRequests(_ ids: [UUID]) {
        attempt { try applyRequestBatch(ids, action: .duplicate) }
    }

    func deleteRequests(_ ids: [UUID]) {
        guard canEdit, !ids.isEmpty else { return }
        guard let requests = try? editor.requests(ids, in: workspace) else {
            error = EditingError.missingItem.localizedDescription
            return
        }
        deletion = Deletion(
            collectionIDs: [], collectionSummary: "", requestIDs: ids, generation: syncGeneration,
            title: requests.count == 1
                ? "Delete “\(requests[0].name)”?" : "Delete \(requests.count) requests?",
            chatSession: nil)
    }

    private func applyRequestBatch(
        _ ids: [UUID], action: RequestBatchAction, creating collection: RequestCollection? = nil
    ) throws {
        guard canEdit else { throw EditingError.missingItem }
        var document = workspace
        var session = editor
        // Validate the new collection and the entire transfer before publishing either change.
        if let collection {
            document.collections.append(collection)
            try WorkspaceOperations.renameCollection(
                collection.id, to: collection.name, in: &document)
        }
        let copies = try session.applyRequestBatch(ids, action: action, in: &document)
        if ids.count == 1, let copy = copies.first {
            try session.open(copy)
        }
        if editor != session { editor = session }
        if workspace != document { workspace = document }
        if selection != session.activeID { selection = session.activeID }
        persist()
    }

    func reorder(_ id: UUID, target: UUID, after: Bool) {
        guard canEdit, id != target else { return }
        attempt { try placeRequests([id], relativeTo: target, after: after) }
    }

    func placeRequests(_ ids: [UUID], relativeTo target: UUID, after: Bool) throws {
        guard let anchor = workspace.requests.first(where: { $0.id == target }) else {
            throw EditingError.missingItem
        }
        try applyRequestBatch(
            ids, action: .move(to: anchor.collectionID, relativeTo: target, after: after))
        focusedCollectionID = anchor.collectionID
    }

    func shiftRequests(_ ids: Set<UUID>, later: Bool) {
        guard canEdit else { return }
        attempt { try WorkspaceOperations.shift(ids, later: later, in: &workspace) }
    }

    func reorderSelected(_ offset: Int) {
        // Filtering or collapsing a collection can hide the active tab's row.
        if !selectedRequestRows.isEmpty {
            shiftRequests(selectedRequestRows, later: offset > 0)
        } else if let selection {
            shiftRequests([selection], later: offset > 0)
        }
    }
    func togglePin(_ id: UUID) {
        if editor.pinnedTabs.contains(id) {
            editor.pinnedTabs.remove(id)
        } else {
            editor.pinnedTabs.insert(id)
        }
    }
    func searchResults(_ query: String) -> [WorkspaceSearchResult] {
        var effective = workspace
        for draft in editor.drafts {
            if let index = library.index(of: draft.id) {
                effective.requests[index] = draft
            } else {
                effective.requests.append(draft)
            }
        }
        return WorkspaceSearch.results(query, in: effective)
    }
    func activateSearch(_ result: WorkspaceSearchResult) {
        switch result.kind {
        case .request: selection = result.targetID
        case .collection:
            search = ""
            openCollectionTab(result.targetID)
        case .environment:
            workspace.selectedEnvironmentID = result.targetID
            showEnvironments = true
        case .history:
            inspectedHistoryID = result.targetID
            showHistory = true
        }
    }
}
