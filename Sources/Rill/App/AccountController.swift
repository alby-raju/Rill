import RillCore
import SwiftUI

@MainActor final class AccountController: ObservableObject {
    private struct Settings: Codable {
        var id: UUID
        var link: FolderSyncLink?
        var automatic = false
    }
    private var lastCurrent: (UUID, SyncAccount.Revision)?
    private var lastConflict: WorkspaceFolderSync.ReviewConflict?
    private let preferences: UserDefaults
    private let key: String
    private let vault = KeychainCredentialStore(service: "app.rill.account-sync")
    @Published private var settings: Settings?
    @Published private(set) var requiresUpdate = false
    @Published private(set) var status = ""
    @Published private(set) var busy = false
    @Published private(set) var review: SyncAccount.Review?
    private var reviewGeneration: UUID?
    @Published private(set) var preview = ""
    @Published private(set) var destination = ""
    @Published var newKey = ""
    var connectionID: UUID? { settings?.id }
    var connected: Bool { settings != nil }
    var link: FolderSyncLink? { settings?.link }
    var automatic: Bool { settings?.automatic == true }
    var reviewing = false

    init(preferences: UserDefaults, path: String) {
        self.preferences = preferences
        key = "AccountSync/" + path
        if let data = preferences.data(forKey: key) {
            settings = try? JSONDecoder().decode(Settings.self, from: data)
        }
    }

    private func persist(_ value: Settings?) {
        lastCurrent = nil
        lastConflict = nil
        settings = value
        if let value {
            preferences.set(try? JSONEncoder().encode(value), forKey: key)
        } else {
            preferences.removeObject(forKey: key)
        }
    }
    func setAutomatic(_ enabled: Bool) {
        guard var value = settings, !busy, value.link != nil else { return }
        value.automatic = enabled
        persist(value)
    }

    func invalidate() {
        review = nil
        reviewGeneration = nil
        preview = ""
        status = ""
    }

    private func operate(_ action: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await action()
            requiresUpdate = false
        } catch {
            lastCurrent = nil
            if case AccountSyncError.updateRequired = error { requiresUpdate = true }
            invalidate()
            if !Task.isCancelled { status = error.localizedDescription }
        }
    }
    private func restore() async throws -> SyncAccount {
        guard let id = settings?.id else { throw AccountSyncError.invalid }
        let vault = vault
        let account = try await Task.detached { try SyncAccount.restore(id, from: vault) }.value
        destination = account.server.absoluteString + " · " + account.space
        return account
    }

    func identify() async {
        if connected && destination.isEmpty { await operate { _ = try await restore() } }
    }

    func connect(
        server: String, space: String, token: String, create: Bool, in store: WorkbenchStore
    ) async {
        await operate {
            guard !connected else { return }
            let account: SyncAccount
            if create {
                (account, newKey) = try await SyncAccount.create(
                    server: server, space: space, invite: token)
            } else {
                account = try await SyncAccount.signIn(server: server, space: space, key: token)
            }
            let vault = vault
            try await Task.detached { try account.save(in: vault) }.value
            store.invalidateTransferReviews()
            persist(Settings(id: account.id))
            destination = server + " · " + space
            status = "Connected. Check for changes to review the first transfer."
        }
    }

    func disconnect(delete: Bool, in store: WorkbenchStore) async {
        await operate {
            guard let id = settings?.id else { return }
            store.invalidateTransferReviews()
            if delete { try await restore().delete() }
            let vault = vault
            try await Task.detached { try vault.write("", id: id) }.value
            persist(nil)
            invalidate()
            newKey = ""
            destination = ""
            status =
                delete
                ? "Account deleted. Local copies remain." : "Signed out. Local copies remain."
        }
    }

    func check(_ store: WorkbenchStore, selection: FolderSelection, background: Bool = false) async
    {
        await operate {
            invalidate()
            let account = try await restore()
            let generation = store.syncGeneration
            let validator = background && lastCurrent?.0 == generation ? lastCurrent?.1 : nil
            guard
                let inspected = try await account.poll(
                    store.workspace, selection: selection, link: link, ifUnchanged: validator)
            else {
                status = FolderSyncStatus.current.rawValue
                return
            }
            try Task.checkCancellation()
            guard generation == store.syncGeneration else { throw AccountSyncError.stale }
            let plan = inspected.plan
            if let conflict = plan.reviewConflict, lastConflict != conflict {
                store.invalidateTransferReviews()
            }
            lastConflict = plan.reviewConflict
            let reviewed = store.syncGeneration
            lastCurrent = inspected.revision.map { (reviewed, $0) }
            status = plan.status.rawValue.replacingOccurrences(of: "Folder", with: "Server")
            if background {
                guard !reviewing, automatic, store.canEdit, !store.running,
                    !store.hasUnsavedChanges,
                    store.dirtyCount == 0, selection == link?.selection, store.persistenceAvailable,
                    plan.allowsAutomaticTransfer
                else {
                    if plan.status != .current { status += " · Review changes to continue." }
                    return
                }
                try await transfer(
                    inspected, using: account, in: store, generation: reviewed,
                    background: true)
            } else {
                let text = try await Task.detached { try plan.review() }.value
                try Task.checkCancellation()
                guard reviewing, reviewed == store.syncGeneration else {
                    throw AccountSyncError.stale
                }
                preview = text
                reviewGeneration = reviewed
                review = inspected
            }
        }
    }

    func apply(_ store: WorkbenchStore) async {
        await operate {
            guard let review, let reviewGeneration else { return }
            try await transfer(
                review, using: restore(), in: store, generation: reviewGeneration,
                background: false)
        }
    }

    private func transfer(
        _ item: SyncAccount.Review, using account: SyncAccount, in store: WorkbenchStore,
        generation: UUID, background: Bool
    ) async throws {
        func stillReviewed() -> Bool {
            guard generation == store.syncGeneration, settings?.id == account.id else {
                return false
            }
            if background { return automatic && !reviewing && review == nil }
            return reviewing && review != nil && generation == reviewGeneration
        }
        guard stillReviewed() else {
            throw AccountSyncError.stale
        }
        guard var value = settings, store.allowsLocalSpaces, store.canEdit, !store.running,
            store.persistenceAvailable, store.dirtyCount == 0, !store.hasUnsavedChanges
        else { throw EditingError.unsavedChanges }
        let plan = item.plan
        do {
            if plan.status.canPublish {
                value.link = try await store.publish(item, using: account)
            } else {
                try await account.confirm(item)
                try Task.checkCancellation()
                guard stillReviewed() else {
                    throw AccountSyncError.stale
                }
                value.link = try await store.transfer(plan)
            }
        } catch {
            if case AccountSyncError.stale = error { store.invalidateTransferReviews() }
            if case FolderSyncError.conflict = error { store.invalidateTransferReviews() }
            if case WorkspaceError.conflict = error { store.invalidateTransferReviews() }
            throw error
        }
        persist(value)
        invalidate()
        status = "Transfer complete."
    }

    func monitor(_ store: WorkbenchStore) async {
        while !Task.isCancelled {
            if automatic, !reviewing, !requiresUpdate, let selection = link?.selection,
                store.canEdit,
                !store.running, store.persistenceAvailable, !store.hasUnsavedChanges,
                store.dirtyCount == 0
            {
                if selection.available(in: store.workspace) != selection {
                    setAutomatic(false)
                    status =
                        "Some linked items were deleted or became private. Review the selection to resume sync."
                } else {
                    await check(store, selection: selection, background: true)
                }
            }
            if automatic, !reviewing, !requiresUpdate, !busy,
                let (generation, revision) = lastCurrent,
                generation == store.syncGeneration, store.dirtyCount == 0, !store.hasUnsavedChanges,
                !store.running, store.canEdit, let id = settings?.id
            {
                let vault = vault
                let listener = Task.detached {
                    try await SyncAccount.restore(id, from: vault).waitForChange(after: revision)
                }
                let watcher = Task { @MainActor in
                    while !Task.isCancelled, automatic, !reviewing, !busy,
                        generation == store.syncGeneration, settings?.id == id
                    {
                        do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                    }
                    listener.cancel()
                }
                defer { watcher.cancel() }
                do {
                    try await withTaskCancellationHandler {
                        try await listener.value
                    } onCancel: {
                        listener.cancel()
                    }
                    continue
                } catch {
                    if Task.isCancelled { return }
                    if case AccountSyncError.updateRequired = error { requiresUpdate = true }
                }
            }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }
}
