import XCTest

@testable import RillCore

@MainActor final class FolderSyncTests: XCTestCase {
    private func root() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("shared", isDirectory: true),
            withIntermediateDirectories: true)
        return directory
    }
    private func backup(_ directory: URL) -> URL {
        directory.appendingPathComponent("local/\(UUID().uuidString).rillbackup")
    }

    func testTwoWayTransferUsesPreviewReceiptFreshIdentitiesAndBackups() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let shared = directory.appendingPathComponent("shared", isDirectory: true)
        var original = Workspace.starter
        original.requests[0].name = "From A"
        original.requests[0].url = "https://example.test/one"
        let first = try WorkspaceFolderSync(
            workspace: original, folder: shared, selection: FolderSelection(original), link: nil)
        XCTAssertEqual(first.status, .publish)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: shared.path).isEmpty)
        let linkA = try first.publish(current: original, recovery: backup(directory))
        let resumed = try JSONDecoder().decode(
            FolderSyncLink.self, from: JSONEncoder().encode(linkA))
        XCTAssertEqual(
            try WorkspaceFolderSync(
                workspace: original, folder: resumed.folder, selection: resumed.selection,
                link: resumed
            ).status, .current)
        let url = directory.appendingPathComponent("device-b.json")
        try WorkspaceFile.create(Workspace(), at: url)
        let vault = TestCredentials()
        let session = WorkspaceSession(url: url, credentials: vault, namedCredentials: vault)
        let empty = try await session.open()
        let review = try WorkspaceFolderSync(
            workspace: empty, folder: shared, selection: FolderSelection(), link: nil)
        XCTAssertEqual(review.status, .receive)
        XCTAssertEqual(review.incoming?.requestNames, ["From A"])
        let before = backup(directory)
        var (copy, linkB) = try await session.applyFolderSync(
            review, current: empty, recovery: before)
        XCTAssertTrue(try WorkspaceBackup.load(from: before).workspace.requests.isEmpty)
        XCTAssertNotEqual(copy.requests.first?.id, original.requests[0].id)
        XCTAssertEqual(try WorkspaceFile.load(from: url).requests, copy.requests)
        XCTAssertEqual(vault.count, 0)
        XCTAssertEqual(
            try WorkspaceFolderSync(
                workspace: copy, folder: shared, selection: linkB.selection, link: linkB
            ).status, .current)
        copy.requests[0].name = "From B"
        try await session.save(copy)
        let changes = try WorkspaceFolderSync(
            workspace: copy, folder: shared, selection: linkB.selection, link: linkB)
        XCTAssertEqual(changes.status, .local)
        let remoteBackup = backup(directory)
        linkB = try changes.publish(current: copy, recovery: remoteBackup)
        XCTAssertEqual(
            try WorkspaceBackup.load(from: remoteBackup).workspace.requests.first?.name, "From A")
        XCTAssertEqual(
            try WorkspaceFolderSync(
                workspace: copy, folder: shared, selection: linkB.selection, link: linkB
            ).status, .current)
        let receive = try WorkspaceFolderSync(
            workspace: original, folder: shared, selection: linkA.selection, link: linkA)
        XCTAssertEqual(receive.status, .remote)
        XCTAssertFalse(receive.keepsBoth)
        XCTAssertTrue(receive.linkImpact.contains("Back up and replace"))
        let merged = try receive.importing(current: original)
        XCTAssertEqual(merged.0.requests.map(\.name), ["From B"])
        original.requests[0].name = "Concurrent A"
        XCTAssertThrowsError(try receive.importing(current: original))
        let conflict = try WorkspaceFolderSync(
            workspace: original, folder: shared, selection: linkA.selection, link: linkA)
        XCTAssertEqual(conflict.status, .conflict)
        XCTAssertTrue(conflict.keepsBoth)
        XCTAssertTrue(conflict.status.invalidatesReview)
        XCTAssertTrue(FolderSyncStatus.missing.invalidatesReview)
        XCTAssertFalse(FolderSyncStatus.current.invalidatesReview)
        XCTAssertFalse(conflict.allowsAutomaticTransfer)
        XCTAssertTrue(conflict.linkImpact.contains("Keep local items"))
        XCTAssertTrue(conflict.linkImpact.contains("new IDs"))
        XCTAssertFalse(conflict.linkImpact.contains("Concurrent A"))
        XCTAssertFalse(conflict.linkImpact.contains("From B"))
        let repeated = try WorkspaceFolderSync(
            workspace: original, folder: shared, selection: linkA.selection, link: linkA)
        XCTAssertNotNil(conflict.reviewConflict)
        XCTAssertEqual(conflict.reviewConflict, repeated.reviewConflict)
        var later = original
        later.requests[0].name = "Another edit"
        let changedConflict = try WorkspaceFolderSync(
            workspace: later, folder: shared, selection: linkA.selection, link: linkA)
        XCTAssertNotEqual(conflict.reviewConflict, changedConflict.reviewConflict)
        XCTAssertThrowsError(try conflict.publish(current: original, recovery: backup(directory)))
        let both = try conflict.importing(current: original)
        XCTAssertEqual(both.0.requests.map(\.name), ["Concurrent A", "From B"])
        XCTAssertEqual(both.1.selection.collections, [both.0.collections[1].id])
    }

    func testExcludesPrivateDataAndDoesNotReplaceAuthentication() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let shared = directory.appendingPathComponent("shared")
        var workspace = Workspace.starter
        var profile = AuthenticationProfile()
        profile.kind = .apiKey
        profile.apiKeyName = "X-Access"
        workspace.authProfiles = [profile]
        try WorkspaceOperations.setCollectionProfile(
            profile.id, collection: workspace.collections[0].id, in: &workspace)
        workspace.requests[0].url = "https://example.test"
        workspace.requests[0].credential = "sensitive-one"
        workspace.requests[0].headers = [
            Field(name: "Authorization", value: "sensitive-two"),
            Field(name: "X-Access", value: "sensitive-three"),
        ]
        workspace.requests[0].body = "Visible body"
        var hidden = Environment(name: "sensitive-four")
        hidden.isLocalOnly = true
        var visible = Environment(name: "Public")
        visible.parentID = hidden.id
        visible.isLocalOnly = false
        var masked = Field(name: "color", value: "sensitive-five")
        masked.isMasked = true
        visible.variables = [masked, Field(name: "city", value: "Lima")]
        workspace.environments = [hidden, visible, Environment(name: "sensitive-six")]
        var draft = RequestDraft()
        draft.name = "sensitive-seven"
        workspace.requests.append(draft)
        let chosen = FolderSelection(workspace)
        XCTAssertEqual(chosen.environments, [visible.id])
        let plan = try WorkspaceFolderSync(
            workspace: workspace, folder: shared, selection: chosen, link: nil)
        XCTAssertFalse(try plan.review().contains("sensitive-"))
        let receipt = try plan.publish(current: workspace, recovery: backup(directory))
        let file = shared.appendingPathComponent("Rill Sync.json")
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("sensitive-"))
        var portable = try WorkspaceFile.load(from: file)
        XCTAssertEqual(portable.requests.count, 1)
        XCTAssertEqual(portable.requests[0].body, "Visible body")
        XCTAssertNil(portable.environments.first?.parentID)
        XCTAssertEqual(portable.environments.first?.variables.last?.value, "Lima")
        portable.requests[0].url = "https://other.test/"
        try WorkspaceFile.save(portable, to: file)
        let changed = try WorkspaceFolderSync(
            workspace: workspace, folder: shared, selection: chosen, link: receipt)
        XCTAssertEqual(changed.status, .remote)
        XCTAssertTrue(changed.keepsBoth)
        let merged = try changed.importing(current: workspace).0
        XCTAssertEqual(merged.requests.first?.credential, "sensitive-one")
        XCTAssertEqual(merged.requests.last?.credential, "")
        XCTAssertNil(merged.requests.last?.authProfileID)
    }

    func testChangedFileMissingFileCredentialInjectionAndUnsafeRecoveryAreRejected() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let shared = directory.appendingPathComponent("shared")
        let file = shared.appendingPathComponent("Rill Sync.json")
        var document = Workspace.starter
        let selected = FolderSelection(document)
        let original = try WorkspaceFolderSync(
            workspace: document, folder: shared, selection: selected, link: nil)
        XCTAssertThrowsError(
            try original.publish(
                current: document, recovery: shared.appendingPathComponent("unsafe.rillbackup")))
        let link = try original.publish(current: document, recovery: backup(directory))
        document.requests[0].name = "Changed"
        let reviewed = try WorkspaceFolderSync(
            workspace: document, folder: shared, selection: selected, link: link)
        var external = Workspace.starter
        try WorkspaceFile.save(external, to: file)
        XCTAssertThrowsError(try reviewed.publish(current: document, recovery: backup(directory)))
        XCTAssertEqual(try WorkspaceFile.load(from: file), external)
        let receive = try WorkspaceFolderSync(
            workspace: Workspace(), folder: shared, selection: FolderSelection(), link: nil)
        external.requests[0].credential = "unsafe"
        try WorkspaceFile.save(external, to: file)
        XCTAssertThrowsError(try receive.importing(current: Workspace()))
        XCTAssertThrowsError(
            try WorkspaceFolderSync(
                workspace: document, folder: shared, selection: selected, link: link))
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(
            try WorkspaceFolderSync(
                workspace: document, folder: shared, selection: selected, link: link
            ).status, .missing)
        document.requests[0].url = "https://user:pass@example.test"
        XCTAssertThrowsError(
            try WorkspaceFolderSync(
                workspace: document, folder: shared, selection: selected, link: nil))
    }
}
