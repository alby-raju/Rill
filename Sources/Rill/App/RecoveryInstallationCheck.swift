import Foundation
import RillCore
import Synchronization

/// Three independent, process-local credential namespaces survive session restarts.
private final class InstallationCredentials: CredentialStore {
    private let values = Mutex<[UUID: String]>([:])
    func read(_ id: UUID) -> String { values.withLock { $0[id] ?? "" } }
    func write(_ value: String, id: UUID) {
        values.withLock { $0[id] = value.isEmpty ? nil : value }
    }
}

extension InstallationCheck {
    /// Synthetic collection-import from the packaged 0.4.5 CLI at 978b3ba.
    /// Keep the old wire shape independent of the current workspace encoder.
    private nonisolated static let previousWorkspace = Data(
        #"""
        {
          "collections": [{"id":"60BB07FA-CCB9-4D59-B516-5F9F517C63B8","name":"Upgrade sample"}],
          "environments": [{
            "id":"528327D6-D284-4820-B5D2-A5924D303A50","name":"Upgrade sample variables",
            "variables":[{"enabled":true,"id":"B45F78CB-04F9-46F4-889E-DAE14E9E902C","name":"run","value":"old"}]
          }],
          "history": [],
          "requests": [{
            "auth":"None","body":"saved text","bodyContains":"","bodyMode":"Raw text",
            "collectionID":"60BB07FA-CCB9-4D59-B516-5F9F517C63B8","contentType":"text/plain",
            "credential":"","expectedStatus":"","headers":[],
            "id":"5E7D3861-A254-45D8-B3A7-870689EF497F","method":"POST","name":"Order",
            "parameters":[],"timeout":30,"url":"https://orders.example.invalid/orders","username":""
          }],
          "storageRevision":"F66A55DA-AABB-4D57-84B9-32FA4223503C","version":1
        }
        """#.utf8)

    @concurrent nonisolated static func checkRecovery(in directory: URL) async throws {
        let root = directory.appendingPathComponent("Upgrade and recovery", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let file = root.appendingPathComponent("workspace.json")
        let checkpoint = root.appendingPathComponent("session.json")
        let retained = root.appendingPathComponent("previous.rillbackup")
        let saved = InstallationCredentials()
        let named = InstallationCredentials()
        let drafts = InstallationCredentials()
        func session() -> WorkspaceSession {
            WorkspaceSession(url: file, credentials: saved, namedCredentials: named)
        }
        func editor() -> EditorSessionPersistence {
            EditorSessionPersistence(url: checkpoint, credentials: drafts)
        }

        let failure = CocoaError(.coderInvalidValue)
        try WorkspaceFile.writeNew(previousWorkspace, to: file)
        let first = session()
        let stale = session()
        let old = try await stale.open()
        var current = try await first.open()
        guard current == old, let original = current.requests.first,
            original.collectionID == current.collections.first?.id, original.body == "saved text",
            let environment = current.environments.first,
            environment.variables.first?.value == "old",
            try Data(contentsOf: file) == previousWorkspace
        else { throw failure }
        current.selectedEnvironmentID = environment.id
        current.requests[0].credential = "saved-memory-only"
        try await first.save(current)
        do {
            try await stale.save(old)
            throw failure
        } catch WorkspaceError.conflict {}

        let active = editor()
        let competing = editor()
        let unedited = try await competing.open(in: current)
        var tabs = try await active.open(in: current)
        var draft = original
        draft.body = "Unsaved order"
        draft.credential = "draft-memory-only"
        try tabs.update(draft, savedIn: current)
        tabs.pinnedTabs.insert(draft.id)
        tabs.baseRevision = await first.currentRevision()
        try await active.checkpoint(tabs, workspace: current)
        do {
            try await competing.checkpoint(unedited, workspace: current)
            throw failure
        } catch WorkspaceError.conflict {}

        let restarted = session()
        let reopened = editor()
        var workspace = try await restarted.open()
        let recovered = try await reopened.open(in: workspace)
        let revision = await restarted.currentRevision()
        guard !workspace.needsSave(comparedTo: current),
            workspace.storageRevision != old.storageRevision,
            recovered.baseRevision == revision, recovered.openTabs == [draft.id],
            recovered.activeID == draft.id, recovered.pinnedTabs == [draft.id],
            recovered.drafts == [draft], recovered.isDirty(draft.id, in: workspace)
        else { throw failure }
        for url in [file, checkpoint] {
            guard try Data(contentsOf: url).range(of: Data("memory-only".utf8)) == nil else {
                throw failure
            }
        }

        let backup = try WorkspaceBackup.encode(workspace: workspace, editor: recovered)
        let contents = try WorkspaceBackup.decode(backup)
        guard contents.workspace.requests.first?.credential == "",
            let restoredTabs = contents.editor, restoredTabs.drafts.first?.credential == "",
            var damaged = try JSONSerialization.jsonObject(with: backup) as? [String: Any]
        else { throw failure }
        damaged["checksum"] = "invalid"
        do {
            _ = try WorkspaceBackup.decode(JSONSerialization.data(withJSONObject: damaged))
            throw failure
        } catch BackupError.invalid {}

        workspace.requests[0].body = "Before restore"
        try await restarted.save(workspace)
        var beforeRestore = recovered
        var newerDraft = draft
        newerDraft.body = "Later unsaved change"
        try beforeRestore.update(newerDraft, savedIn: workspace)
        beforeRestore.pinnedTabs.removeAll()
        beforeRestore.baseRevision = await restarted.currentRevision()
        try await reopened.checkpoint(beforeRestore, workspace: workspace)
        let restored = try await restarted.restore(
            contents, retainingPreviousAt: retained, editor: beforeRestore)
        _ = try await reopened.restore(restoredTabs, workspace: restored)
        do {
            _ = try await restarted.restore(
                contents, retainingPreviousAt: retained, editor: restoredTabs)
            throw failure
        } catch WorkspaceError.unavailable {}
        let previous = try WorkspaceBackup.load(from: retained)
        let final = try await session().open()
        let finalTabs = try await editor().open(in: final)
        guard previous.workspace.requests.first?.body == "Before restore",
            previous.editor?.drafts.first?.body == newerDraft.body,
            previous.editor?.pinnedTabs.isEmpty == true,
            !final.needsSave(comparedTo: current), finalTabs.drafts == [draft],
            finalTabs.activeID == draft.id, finalTabs.pinnedTabs == [draft.id]
        else { throw failure }
    }
}
