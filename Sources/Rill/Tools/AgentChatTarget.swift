import Foundation
import RillCore

/// A local snapshot for a review or a conversational reference. The model cannot
/// supply a request ID or a destination. Keep file and URL runs separate from drafts.
@MainActor
struct AgentChatTarget {
    typealias Item = AgentWorkspaceContext.Target
    enum Identity: Equatable {
        case saved(Item), allCollections([UUID]), address(String?), attachment(String?)
    }

    var identity: Identity {
        if allCollections { return .allCollections(collections.map(\.id)) }
        if let item { return .saved(item) }
        return file ? .attachment(address?.origin) : .address(address?.address)
    }

    let item: Item?
    let allCollections: Bool
    private let collections: [RequestCollection]
    var group: RequestCollection? { allCollections ? nil : collections.first }
    var isCollection: Bool { allCollections || group != nil }
    var isSaved: Bool { allCollections || item != nil }
    let requests: [RequestDraft]
    let environment: RillCore.Environment?
    let file: Bool
    var address: AgentTarget?
    private let owner: ObjectIdentifier
    private let generation: UUID
    private let selection: UUID?
    private let drafts: [RequestDraft]

    var original: RequestDraft? { isCollection ? nil : requests.first }
    var standalone: Bool { !isSaved && !file }
    var title: String {
        if allCollections { return "All saved collections" }
        return RunConsole.label(
            group?.name ?? original?.name ?? (file ? "Attached collection" : "URL"))
    }

    var collectionScope: String? {
        guard allCollections else { return nil }
        let count = collections.count
        let empty = count - Set(requests.compactMap(\.collectionID)).count
        var scope = count == 1 ? "1 collection" : "\(count) collections"
        if empty > 0 { scope += " · \(empty) empty" }
        scope += " · Unfiled requests excluded"
        let edits = Set(drafts.map(\.id))
        if requests.contains(where: { edits.contains($0.id) }) {
            scope += " · Includes draft changes"
        }
        return scope
    }

    /// Workspace order distinguishes different collections with the same title.
    func collectionLabel(for request: RequestDraft) -> String? {
        guard allCollections,
            let index = collections.firstIndex(where: { $0.id == request.collectionID })
        else { return nil }
        let name = RunConsole.label(collections[index].name)
        return "Collection \(index + 1) · \(name.isEmpty ? "Untitled collection" : name)"
    }

    init(
        _ store: WorkbenchStore, item: Item? = nil, file: Bool = false,
        allCollections: Bool = false
    ) throws {
        guard !allCollections || (item == nil && !file) else {
            throw AgentMessageInput.Failure.conflict
        }
        self.allCollections = allCollections
        self.item = item
        self.file = file
        self.owner = ObjectIdentifier(store)
        self.generation = store.syncGeneration
        self.selection = store.selection
        self.drafts = store.editor.drafts
        self.environment = store.environment
        let workspace = store.workspace
        switch (item, allCollections) {
        case (.collection(let id), _):
            collections = workspace.collections.filter { $0.id == id }
            requests = try AgentSource.savedRequests(
                in: workspace, drafts: drafts, scope: .one(id))
        case (nil, true):
            collections = workspace.collections
            requests = try AgentSource.savedRequests(in: workspace, drafts: drafts, scope: .all)
        case (.request(let id), _):
            guard let draft = store.editor.request(id, in: workspace) else {
                throw AgentMessageInput.Failure.changed
            }
            requests = [draft]
            collections = []
        case (nil, false):
            requests = []
            collections = []
        }
    }

    func checkUnchanged(in store: WorkbenchStore) throws {
        guard isSaved else { return }
        guard owner == ObjectIdentifier(store), generation == store.syncGeneration,
            store.localSpaces == nil || store.localSpaces?.store === store,
            store.canEdit, store.selection == selection, drafts == store.editor.drafts
        else { throw AgentMessageInput.Failure.changed }
    }

    func explanation(insight: String?) -> String {
        let override =
            address.map {
                "Using the specified server \($0.origin) in place of the saved server.\n\n"
            } ?? ""
        if let draft = original {
            let summary = AgentRequestSummary(
                draft, environment: environment, origin: address?.origin)
            return override
                + [
                    title + "\n" + summary.endpoint, insight ?? summary.purpose,
                    summary.configuration,
                ]
                .joined(separator: "\n\n")
        }
        guard isCollection else { return "Choose a saved request or collection to explain." }
        var lines = ["\(title) · \(requests.count) \(requests.count == 1 ? "request" : "requests")"]
        if let collectionScope { lines.append(collectionScope) }
        if let insight { lines.append(insight) }
        for draft in requests.prefix(10) {
            let summary = AgentRequestSummary(
                draft, environment: environment, origin: address?.origin)
            if let label = collectionLabel(for: draft) { lines.append(label) }
            lines.append("\(RunConsole.label(draft.name))\n\(summary.endpoint)\n\(summary.purpose)")
        }
        if requests.count > 10 { lines.append("And \(requests.count - 10) more requests.") }
        return override + lines.joined(separator: "\n\n")
    }

    func prepare(_ intent: AgentIntent, store: WorkbenchStore, attachments: AgentAttachments)
        async throws -> AgentRun
    {
        try checkUnchanged(in: store)
        let source: AgentSource
        var origin = address?.origin
        if file {
            guard let collection = attachments.collection else {
                throw AgentMessageInput.Failure.attachment
            }
            source = .json(collection.data, environment: attachments.environment?.data)
        } else if standalone {
            guard let address else { throw AgentTarget.Failure.missing }
            var draft = RequestDraft()
            draft.name = "URL"
            draft.url = address.address
            source = .request(draft, environment: nil)
        } else {
            let workspace = store.workspace
            let profiles = workspace.authProfiles ?? []
            let tls = workspace.tlsProfiles ?? []
            let definitions = workspace.apiDefinitions ?? []
            if let draft = original {
                if origin == nil {
                    origin = AgentMessageInput.currentOrigin(draft, environment: environment)
                }
                source = .request(
                    draft, environment: environment, profiles: profiles,
                    tlsProfiles: tls, definitions: definitions)
            } else {
                source = .collection(
                    requests: requests, environment: environment,
                    profiles: profiles, tlsProfiles: tls, definitions: definitions)
            }
        }
        return try await AgentRun.prepare(source: source, origin: origin, intent: intent)
    }
}
