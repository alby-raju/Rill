import XCTest

@testable import RillCore

@MainActor final class AccountIdentityTests: XCTestCase {
    private let account = URL(string: "rill-account://fixture")!

    private var fixture: Workspace {
        var remote = Workspace.starter
        remote.requests[0].name = "Request"
        remote.requests[0].url = "https://example.invalid/one"
        var other = RequestDraft(collectionID: remote.collections[0].id)
        other.name = "Second"
        other.url = "https://example.invalid/two"
        remote.requests.append(other)
        var draft = RequestDraft()
        draft.name = "Unfiled"
        draft.url = "https://example.invalid/three"
        remote.requests.append(draft)
        var parent = Environment(name: "Root")
        parent.isLocalOnly = false
        var child = Environment(name: "Child")
        child.isLocalOnly = false
        child.parentID = parent.id
        remote.environments = [parent, child]
        return remote
    }

    private func plan(_ current: Workspace, _ source: Workspace, _ link: FolderSyncLink? = nil)
        throws -> WorkspaceFolderSync
    {
        try WorkspaceFolderSync(
            workspace: current, location: account,
            selection: link?.selection ?? FolderSelection(), link: link,
            snapshot: WorkspaceFile.encode(source))
    }

    func testCleanReplacementRestoresLocalIdentitiesAfterServerReorderAndMoves() throws {
        var remote = fixture
        let empty = Workspace()
        let (local, receipt) = try plan(empty, remote).importing(current: empty)
        let link = try JSONDecoder().decode(
            FolderSyncLink.self, from: JSONEncoder().encode(receipt))
        XCTAssertNotEqual(local.requests[0].id, remote.requests[0].id)
        var current = local
        current.selectedEnvironmentID = local.environments[1].id
        var editor = EditorSessionState()
        try editor.openCollection(local.collections[0].id, in: local)
        try editor.open(local.requests[2].id)
        try editor.open(local.requests[0].id)
        let tabs = editor.openTabs
        let groupID = local.collections[0].id
        remote.collections[0].name = "Renamed"
        remote.requests[0].url = "https://example.invalid/new"
        remote.requests.reverse()
        remote.environments.reverse()
        let receive = try plan(current, remote, link)
        XCTAssertEqual(receive.status, .remote)
        XCTAssertTrue(receive.allowsAutomaticTransfer)
        let (updated, next) = try receive.importing(current: current)
        XCTAssertEqual(updated.collections[0].id, groupID)
        XCTAssertEqual(updated.requests.map(\.id), Array(local.requests.map(\.id).reversed()))
        XCTAssertEqual(
            updated.environments.map(\.id), Array(local.environments.map(\.id).reversed()))
        XCTAssertEqual(updated.environments[0].parentID, local.environments[0].id)
        XCTAssertEqual(updated.selectedEnvironmentID, current.selectedEnvironmentID)
        XCTAssertEqual(updated.requests[2].collectionID, groupID)
        try editor.reconcile(with: updated)
        XCTAssertEqual(editor.openTabs, tabs)
        XCTAssertEqual(editor.activeID, local.requests[0].id)
        XCTAssertEqual(
            editor.request(editor.activeID, in: updated)?.url, "https://example.invalid/new")
        XCTAssertEqual(try plan(updated, remote, next).status, .current)

        var changed = updated
        changed.requests[2].name = "Changed locally"
        let publication = try plan(changed, remote, next)
        XCTAssertEqual(publication.status, .local)
        XCTAssertTrue(publication.allowsAutomaticTransfer)
        let projected = try WorkspaceFile.decode(Data(publication.review().utf8))
        XCTAssertEqual(projected.requests.map(\.id), remote.requests.map(\.id))
        XCTAssertEqual(projected.requests[2].collectionID, remote.collections[0].id)
        XCTAssertEqual(projected.environments[0].parentID, remote.environments[1].id)
        XCTAssertEqual(projected.requests[2].name, "Changed locally")

        // A move between collections must update its destination as well.
        remote.collections.append(RequestCollection(name: "New"))
        remote.requests[2].collectionID = remote.collections[1].id
        remote.environments.removeFirst()
        let moved = try plan(updated, remote, next)
        XCTAssertFalse(moved.allowsAutomaticTransfer)
        let after = try moved.importing(current: updated).0
        XCTAssertEqual(after.requests[2].id, local.requests[0].id)
        XCTAssertNotEqual(after.collections[1].id, remote.collections[1].id)
        XCTAssertEqual(after.requests[2].collectionID, after.collections[1].id)
        XCTAssertNil(after.selectedEnvironmentID)
    }

    func testRemoteIDCollisionNeverAdoptsUnlinkedLocalDataOrAReplacedTab() throws {
        var remote = fixture
        var existing = Workspace.starter
        existing.requests[0].credential = "local-only"
        let (current, link) = try plan(existing, remote).importing(current: existing)
        let previousID = current.requests[1].id
        var replacement = RequestDraft(collectionID: remote.collections[0].id)
        replacement.id = existing.requests[0].id
        replacement.name = "Imported"
        remote.requests[0] = replacement
        // A server entity can have the same UUID as a remapped local entity.
        // Only the recorded server ID may match a previous receipt.
        var added = RequestDraft(collectionID: remote.collections[0].id)
        added.id = previousID
        remote.requests.append(added)
        let receive = try plan(current, remote, link)
        let (updated, receipt) = try receive.importing(current: current)
        XCTAssertEqual(updated.requests[0], existing.requests[0])
        XCTAssertNotEqual(updated.requests[1].id, replacement.id)
        XCTAssertEqual(updated.requests[1].credential, "")
        XCTAssertFalse(updated.requests.contains { $0.id == previousID })
        XCTAssertEqual(updated.requests[2].id, current.requests[2].id)
        XCTAssertEqual(try plan(updated, remote, receipt).status, .current)
    }

    func testPrivateLocalChangesRequireFreshIDsEvenForKnownServerRows() throws {
        var remote = fixture
        let (copy, link) = try plan(Workspace(), remote).importing(current: Workspace())
        var local = copy
        local.requests[0].auth = .bearer
        local.requests[0].credential = "private"
        remote.requests[0].url = "https://other.invalid/new"
        let update = try plan(local, remote, link)
        XCTAssertTrue(update.keepsBoth)
        XCTAssertFalse(update.allowsAutomaticTransfer)
        let merged = try update.importing(current: local).0
        XCTAssertEqual(merged.requests[0], local.requests[0])
        let incoming = merged.requests[local.requests.count]
        XCTAssertNotEqual(incoming.id, local.requests[0].id)
        XCTAssertEqual(incoming.credential, "")
        XCTAssertEqual(incoming.auth, .none)
    }

    func testLegacyReceiptWithoutRequestMapNeverGuessesIDs() throws {
        var remote = fixture
        let (current, receipt) = try plan(Workspace(), remote).importing(current: Workspace())
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(receipt)) as? [String: Any])
        var mappings = try XCTUnwrap(object["identities"] as? [String: Any])
        mappings["requests"] = nil
        object["identities"] = mappings
        let legacy = try JSONDecoder().decode(
            FolderSyncLink.self, from: JSONSerialization.data(withJSONObject: object))
        remote.requests[0].name = "Renamed"
        let (updated, modern) = try plan(current, remote, legacy).importing(current: current)
        XCTAssertEqual(updated.collections, current.collections)
        XCTAssertNotEqual(updated.requests[0].id, current.requests[0].id)
        XCTAssertEqual(try plan(updated, remote, modern).status, .current)
    }
}
