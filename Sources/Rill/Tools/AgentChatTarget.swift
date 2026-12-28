import Foundation
import RillCore

/// A local snapshot for a review or a conversational reference. The model cannot
/// supply a request ID or a destination. Keep file and URL runs separate from drafts.
@MainActor
struct AgentChatTarget {
    typealias Item = AgentWorkspaceContext.Target
    enum Identity: Equatable {
        case saved(Item), address(String?), attachment(String?)
    }

    var identity: Identity {
        if let item { return .saved(item) }
        return file ? .attachment(address?.origin) : .address(address?.address)
    }

    let item: Item?
    let group: RequestCollection?
    let requests: [RequestDraft]
    let environment: RillCore.Environment?
    let file: Bool
    var address: AgentTarget?
    private let owner: ObjectIdentifier
    private let generation: UUID
    private let selection: UUID?
    private let drafts: [RequestDraft]

    var original: RequestDraft? { group == nil ? requests.first : nil }
    var standalone: Bool { item == nil && !file }
    var title: String {
        RunConsole.label(group?.name ?? original?.name ?? (file ? "Attached collection" : "URL"))
    }

    init(_ store: WorkbenchStore, item: Item? = nil, file: Bool = false) throws {
        self.item = item
        self.file = file
        self.owner = ObjectIdentifier(store)
        self.generation = store.syncGeneration
        self.selection = store.selection
        self.drafts = store.editor.drafts
        self.environment = store.environment
        let workspace = store.workspace
        switch item {
        case .collection(let id):
            guard let collection = workspace.collections.first(where: { $0.id == id }) else {
                throw AgentMessageInput.Failure.changed
            }
            group = collection
            let edits = Dictionary(drafts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            requests = workspace.requests.compactMap { saved in
                guard saved.collectionID == id else { return nil }
                var draft = edits[saved.id] ?? saved
                draft.updateInheritedProfile(collection.authProfileID)
                return draft
            }
        case .request(let id):
            guard let draft = store.editor.request(id, in: workspace) else {
                throw AgentMessageInput.Failure.changed
            }
            requests = [draft]
            group = nil
        case nil:
            requests = []
            group = nil
        }
    }

    func checkUnchanged(in store: WorkbenchStore) throws {
        guard item != nil else { return }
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
        guard group != nil else { return "Choose a saved request or collection to explain." }
        var lines = ["\(title) · \(requests.count) \(requests.count == 1 ? "request" : "requests")"]
        if let insight { lines.append(insight) }
        for draft in requests.prefix(10) {
            let summary = AgentRequestSummary(
                draft, environment: environment, origin: address?.origin)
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
