import XCTest

@testable import RillCore

@MainActor final class SpaceAndEnvironmentTests: XCTestCase {
    func testIndependentTabsDraftSecretsAndSavedWorkspaceSurviveRoundTrip() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = LocalSpaceStorage(root: root, id: UUID())
        let b = LocalSpaceStorage(root: root, id: UUID())
        try a.create(name: "../Names Never Form Paths")
        try b.create(name: "B")
        try a.verify()
        try b.verify()
        XCTAssertThrowsError(try a.create(name: "Duplicate"))
        let keys = TestCredentials()
        let draftKeys = TestCredentials()
        var expected = [UUID]()
        for (index, target) in [a, b].enumerated() {
            let store = WorkspaceSession(
                url: target.workspace, credentials: keys, namedCredentials: keys)
            var workspace = try await store.open()
            var request = RequestDraft()
            request.name = "Saved \(index)"
            request.credential = "PRIVATE_\(index)"
            workspace.requests = [request]
            try await store.save(workspace)
            let recovery = EditorSessionPersistence(url: target.checkpoint, credentials: draftKeys)
            var editor = try await recovery.open(in: workspace)
            request.name = "Draft \(index)"
            request.credential = "PRIVATE_DRAFT_\(index)"
            try editor.update(request, savedIn: workspace)
            editor.pinnedTabs.insert(request.id)
            try await recovery.checkpoint(editor, workspace: workspace)
            expected.append(request.id)
        }
        for (index, target) in [a, b].enumerated() {
            let store = WorkspaceSession(
                url: target.workspace, credentials: keys, namedCredentials: keys)
            let saved = try await store.open()
            let recovery = EditorSessionPersistence(url: target.checkpoint, credentials: draftKeys)
            let editor = try await recovery.open(in: saved)
            XCTAssertEqual(saved.requests.first?.name, "Saved \(index)")
            XCTAssertEqual(saved.requests.first?.credential, "PRIVATE_\(index)")
            XCTAssertEqual(editor.openTabs, [expected[index]])
            XCTAssertEqual(editor.activeID, expected[index])
            XCTAssertEqual(editor.pinnedTabs, [expected[index]])
            XCTAssertEqual(editor.drafts.first?.name, "Draft \(index)")
            XCTAssertEqual(editor.drafts.first?.credential, "PRIVATE_DRAFT_\(index)")
            for url in [target.workspace, target.checkpoint] {
                XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("PRIVATE_"))
            }
        }
        try FileManager.default.removeItem(at: b.workspace)
        XCTAssertThrowsError(try b.verify())
        try FileManager.default.createSymbolicLink(at: b.workspace, withDestinationURL: a.workspace)
        XCTAssertThrowsError(try b.verify())
        try a.verify()
    }
    func testSharedDefinitionsPropagateMaskingWithoutLeakingValuesToChildren() throws {
        var workspace = Workspace()
        try SharedVariables.add("shared.color", masked: true, in: &workspace)
        let base = try XCTUnwrap(workspace.environments.first)
        XCTAssertEqual(base.isDefault, true)
        XCTAssertEqual(base.isLocalOnly, true)
        XCTAssertThrowsError(try SharedVariables.add("shared.color", masked: false, in: &workspace))
        try SharedVariables.set("shared.color", value: "one", environment: base.id, in: &workspace)
        var child = Environment(name: "Child")
        child.parentID = base.id
        workspace.environments.append(child)
        try SharedVariables.set("shared.color", value: "", environment: child.id, in: &workspace)
        let local = try EnvironmentResolver.resolve(child.id, in: workspace.environments)
        XCTAssertEqual(local.variables.first?.value, "")
        XCTAssertEqual(local.variables.first?.isMasked, true)
        try SharedVariables.set("shared.color", value: nil, environment: child.id, in: &workspace)
        let inherited = try EnvironmentResolver.resolve(child.id, in: workspace.environments)
        XCTAssertEqual(inherited.variables.first?.value, "one")
        XCTAssertEqual(
            VariableExpansion.previewValues(inherited)["shared.color"], "rill-redacted.invalid")
        SharedVariables.mask("shared.color", enabled: false, in: &workspace)
        XCTAssertNil(workspace.environments[0].variables.first?.isMasked)
        XCTAssertNil(workspace.selectedEnvironmentID)
    }
    func testInheritedAuthUsesLatestCollectionOnDraftRecoveryAndClearsWhenUnfiled() throws {
        var workspace = Workspace.starter
        let old = AuthenticationProfile()
        var current = AuthenticationProfile()
        current.credentialVariable = "shared.color"
        workspace.authProfiles = [old, current]
        let group = workspace.collections[0].id
        try WorkspaceOperations.setCollectionProfile(old.id, collection: group, in: &workspace)
        var draft = workspace.requests[0]
        draft.name = "Edited"
        draft.auth = .basic
        draft.credential = "dormant"
        var editor = EditorSessionState()
        try editor.update(draft, savedIn: workspace)
        try WorkspaceOperations.setCollectionProfile(current.id, collection: group, in: &workspace)
        try editor.reconcile(with: workspace)
        let restored = try XCTUnwrap(editor.drafts.first)
        XCTAssertEqual(restored.authProfileID, current.id)
        let applied = try AuthenticationProfiles.applying(to: restored, profiles: [current])
        XCTAssertEqual(applied.credential, "{{shared.color}}")
        let moved = try WorkspaceOperations.copy(restored, to: nil, in: &workspace)
        XCTAssertEqual(moved.auth, .none)
        XCTAssertNil(moved.authProfileID)
        XCTAssertNil(moved.inheritsCollectionAuth)
    }
}
