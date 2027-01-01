import Foundation
import RillCore
import RillIntelligence

/// One revision and one serialized writer per local workspace. Window focus, live responses,
/// pending reviews and editor drafts belong to individual stores. The repository still checks
/// the file revision against writes by other processes.
@MainActor final class WorkspaceWindows {
    private final class Weak<T: AnyObject> {
        weak var value: T?
        init(_ value: T) { self.value = value }
    }
    private static var active: [String: Weak<WorkspaceWindows>] = [:]
    let id: UUID
    let facts: WorkspaceFacts
    let persistence: WorkspaceSession
    let editorPersistence: EditorSessionPersistence
    let credentials: WorkspaceCredentials
    let history: ExchangeHistory
    let chatHistory = ChatLibrary.Group()
    private var writing: Task<Bool, Never>?
    var isWriting: Bool { writing != nil }

    /// Joining a save must not cancel it when the initiating window disappears.
    /// Callers recheck their dirty state after the writer acknowledges its snapshot.
    func joinOrSave(_ write: @escaping @MainActor () async -> Bool) async -> Bool {
        if let writing { return await writing.value }
        let current = Task {
            defer { writing = nil }
            return await write()
        }
        writing = current
        return await current.value
    }

    // The recovery copy belongs to the shared editor session. Protect it even if the
    // window that chose Decide Later closes or switches to another workspace.
    var deferredRecovery = false
    private var members: [Weak<WorkbenchStore>] = []

    private init(directory: URL, credentials: (any CredentialStore)?) {
        let id = UUID()
        self.id = id
        facts = WorkspaceFacts(workspace: id)
        self.credentials = WorkspaceCredentials(storage: credentials)
        persistence = self.credentials.session(
            at: directory.appendingPathComponent("workspace.json"),
            requests: credentials ?? KeychainCredentialStore())
        editorPersistence = EditorSessionPersistence(
            url: directory.appendingPathComponent("editor-session.json"),
            credentials: credentials ?? KeychainCredentialStore(service: "app.rill.drafts"))
        history = ExchangeHistory(url: directory.appendingPathComponent("exchange-history.json"))
    }

    static func shared(directory: URL, credentials: (any CredentialStore)?) -> WorkspaceWindows {
        let key = directory.standardizedFileURL.path
        if let existing = active[key]?.value, existing.primary != nil { return existing }
        active = active.filter { $0.value.value != nil }
        let result = WorkspaceWindows(directory: directory, credentials: credentials)
        active[key] = Weak(result)
        return result
    }

    static var allStores: [WorkbenchStore] { active.values.flatMap { $0.value?.stores ?? [] } }
    var stores: [WorkbenchStore] { members.compactMap(\.value) }
    // Closed windows retained for recovery still participate in document saves and
    // draft protection. Give sync ownership to a visible peer as soon as one exists.
    var primary: WorkbenchStore? {
        let current = stores
        return current.first { !$0.retainedForRecovery } ?? current.first
    }

    func register(_ store: WorkbenchStore) {
        members.removeAll { $0.value == nil }
        members.append(Weak(store))
        refreshAvailability()
    }

    func unregister(_ store: WorkbenchStore) {
        members.removeAll { $0.value == nil || $0.value === store }
        refreshAvailability()
    }

    func refreshAvailability() {
        let open = stores
        let owner = primary
        for store in open {
            let first = store === owner
            if store.isPrimaryWindow != first { store.isPrimaryWindow = first }
            let blocked = open.contains { $0 !== store && $0.importing }
            if store.peerBusy != blocked { store.peerBusy = blocked }
        }
    }

    func peers(of sender: WorkbenchStore) -> [WorkbenchStore] {
        guard members.count > 1 else { return [] }
        return stores.filter { $0 !== sender && !$0.loading }
    }

    func changed(in sender: WorkbenchStore) {
        for store in peers(of: sender) { store.invalidateRemoteReview() }
    }
}
