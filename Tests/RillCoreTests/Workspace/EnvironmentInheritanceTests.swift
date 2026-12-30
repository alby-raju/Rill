import Foundation
import XCTest

@testable import RillCore

final class EnvironmentInheritanceTests: XCTestCase {
    private func effective(_ id: UUID, _ workspace: Workspace) throws -> [String: String] {
        let scope = try EnvironmentResolver.resolve(id, in: workspace.environments)
        return WorkflowEngine.variables(in: scope)
    }

    private func find(_ name: String, _ workspace: Workspace) throws -> Environment {
        try XCTUnwrap(workspace.environments.first { $0.name == name })
    }

    func testExplicitStandaloneStaysIsolatedAcrossSharingPinningAndDefaultChanges() throws {
        var workspace = Workspace()
        let isolated = try SharedVariables.createEnvironment(
            named: " Sandbox ", inheritance: .standalone, in: &workspace)
        workspace.selectedEnvironmentID = isolated
        try SharedVariables.set("host", value: "local", environment: isolated, in: &workspace)
        try SharedVariables.add("region", masked: false, in: &workspace)
        let first = try XCTUnwrap(workspace.environments.first { $0.isDefault == true }).id
        try SharedVariables.set("region", value: "west", environment: first, in: &workspace)
        let follower = try SharedVariables.createEnvironment(
            named: "Follow", inheritance: .workspaceDefault, in: &workspace)
        let pinned = try SharedVariables.createEnvironment(
            named: "Pin", inheritance: .pinned(first), in: &workspace)
        let second = try SharedVariables.createEnvironment(
            named: "Alternate", inheritance: .standalone, in: &workspace)
        try SharedVariables.set("region", value: "east", environment: second, in: &workspace)
        XCTAssertEqual(try effective(isolated, workspace), ["host": "local"])
        XCTAssertEqual(try effective(follower, workspace), ["region": "west"])
        workspace = try WorkspaceFile.decode(WorkspaceFile.encode(workspace))
        try WorkspaceOperations.setDefaultEnvironment(second, in: &workspace)
        XCTAssertEqual(try effective(follower, workspace), ["region": "east"])
        XCTAssertEqual(try effective(pinned, workspace), ["region": "west"])
        XCTAssertEqual(try effective(isolated, workspace), ["host": "local"])
        XCTAssertEqual(workspace.selectedEnvironmentID, isolated)
        XCTAssertEqual(try find("Sandbox", workspace).isLocalOnly, true)
        try WorkspaceOperations.setInheritance(.standalone, for: follower, in: &workspace)
        try WorkspaceOperations.setDefaultEnvironment(first, in: &workspace)
        XCTAssertEqual(try effective(follower, workspace), [:])
        XCTAssertEqual(
            try find("Pin", workspace).inheritance(in: workspace.environments), .pinned(first))
    }

    func testLegacyDefaultLinksFollowAndLegacyExplicitParentsStayPinned() throws {
        var workspace = Workspace()
        var first = Environment(name: "Shared")
        first.isDefault = true
        var legacy = Environment(name: "Legacy")
        legacy.parentID = first.id
        let next = Environment(name: "Next")
        var child = Environment(name: "Child")
        child.parentID = next.id
        workspace.environments = [first, legacy, next, child]
        let original = try WorkspaceFile.encode(workspace)
        XCTAssertFalse(
            String(decoding: original, as: UTF8.self).contains("followsWorkspaceDefault"))
        workspace = try WorkspaceFile.decode(original)
        XCTAssertEqual(legacy.inheritance(in: workspace.environments), .workspaceDefault)
        try WorkspaceOperations.setDefaultEnvironment(next.id, in: &workspace)
        XCTAssertEqual(try find("Legacy", workspace).parentID, next.id)
        XCTAssertEqual(
            try find("Child", workspace).inheritance(in: workspace.environments), .pinned(next.id))
        try WorkspaceOperations.setDefaultEnvironment(first.id, in: &workspace)
        XCTAssertEqual(try find("Child", workspace).parentID, next.id)
        XCTAssertEqual(try find("Legacy", workspace).parentID, first.id)
    }

    func testInvalidChangesAreAtomicAndDeletionGuardsMatchDependencies() throws {
        var workspace = Workspace()
        let root = try SharedVariables.createEnvironment(
            named: "Root", inheritance: .standalone, in: &workspace)
        let child = try SharedVariables.createEnvironment(
            named: "Child", inheritance: .pinned(root), in: &workspace)
        let initial = try WorkspaceFile.encode(workspace)
        XCTAssertThrowsError(
            try SharedVariables.createEnvironment(
                named: "Missing", inheritance: .workspaceDefault, in: &workspace))
        XCTAssertThrowsError(
            try SharedVariables.createEnvironment(
                named: " root ", inheritance: .standalone, in: &workspace))
        for invalid in [root, child, UUID()] {
            XCTAssertThrowsError(
                try WorkspaceOperations.setInheritance(.pinned(invalid), for: root, in: &workspace))
        }
        XCTAssertEqual(try WorkspaceFile.encode(workspace), initial)
        XCTAssertFalse(WorkspaceOperations.canDeleteEnvironment(root, in: workspace))
        XCTAssertTrue(WorkspaceOperations.canDeleteEnvironment(child, in: workspace))
        workspace.selectedEnvironmentID = child
        XCTAssertFalse(WorkspaceOperations.canDeleteEnvironment(child, in: workspace))
        try WorkspaceOperations.setInheritance(.standalone, for: child, in: &workspace)
        try WorkspaceOperations.setDefaultEnvironment(root, in: &workspace)
        XCTAssertFalse(WorkspaceOperations.canDeleteEnvironment(root, in: workspace))
        XCTAssertThrowsError(
            try WorkspaceOperations.setInheritance(
                .pinned(child), for: root, in: &workspace))
        XCTAssertTrue(
            EnvironmentResolver.validParents(for: root, in: workspace.environments).isEmpty)
    }

    func testDuplicateAndLocalExclusionNeverPromoteLocalVariables() throws {
        var workspace = Workspace()
        let root = try SharedVariables.createEnvironment(
            named: "Private", inheritance: .standalone, in: &workspace)
        try WorkspaceOperations.setDefaultEnvironment(root, in: &workspace)
        try SharedVariables.add("privateKey", masked: true, in: &workspace)
        let a = try WorkspaceOperations.duplicateEnvironment(root, in: &workspace)
        let b = try WorkspaceOperations.duplicateEnvironment(root, in: &workspace)
        XCTAssertNotEqual(a.name, b.name)
        XCTAssertNotEqual(a.variables.first?.id, b.variables.first?.id)
        XCTAssertEqual(a.inheritance(in: workspace.environments), .standalone)
        XCTAssertEqual(a.isLocalOnly, true)
        XCTAssertEqual(a.variables.first?.isMasked, true)
        let publicID = try SharedVariables.createEnvironment(
            named: "Public", inheritance: .workspaceDefault, in: &workspace)
        workspace.environments[workspace.environments.count - 1].isLocalOnly = false
        WorkspaceOperations.excludeLocalEnvironments(from: &workspace)
        XCTAssertEqual(workspace.environments.map(\.id), [publicID])
        XCTAssertEqual(try effective(publicID, workspace), [:])
        try SharedVariables.add("later", masked: false, in: &workspace)
        XCTAssertEqual(try effective(publicID, workspace), [:])
    }

    func testNativeMergeKeepsIncomingFollowersPinnedToImportedRoot() throws {
        var local = Workspace()
        try SharedVariables.add("localValue", masked: false, in: &local)
        var incoming = Workspace()
        try SharedVariables.add("remoteValue", masked: false, in: &incoming)
        try SharedVariables.createEnvironment(
            named: "Imported", inheritance: .workspaceDefault, in: &incoming)
        var merged = try WorkspaceImport.merging(incoming, into: local)
        let imported = try find("Imported", merged)
        let remote = try XCTUnwrap(
            merged.environments.first { $0.variables.first?.name == "remoteValue" })
        XCTAssertEqual(imported.inheritance(in: merged.environments), .pinned(remote.id))
        let next = try SharedVariables.createEnvironment(
            named: "Next", inheritance: .standalone, in: &merged)
        try WorkspaceOperations.setDefaultEnvironment(next, in: &merged)
        XCTAssertEqual(try find("Imported", merged).parentID, remote.id)
    }

    func testHTTPieProjectsIndependentEnvironmentsAndRestoresEditingChoices() throws {
        var workspace = Workspace()
        try SharedVariables.add("region", masked: false, in: &workspace)
        let base = try XCTUnwrap(workspace.environments.first?.id)
        try SharedVariables.set("region", value: "west", environment: base, in: &workspace)
        try SharedVariables.add("token", masked: true, in: &workspace)
        try SharedVariables.set(
            "token", value: "private-placeholder", environment: base, in: &workspace)
        try SharedVariables.createEnvironment(
            named: "Sandbox", inheritance: .standalone, in: &workspace)
        try SharedVariables.createEnvironment(
            named: "Follow", inheritance: .workspaceDefault, in: &workspace)
        try SharedVariables.createEnvironment(
            named: "Pin", inheritance: .pinned(base), in: &workspace)
        let doc = HTTPieDesktopDocument(workspace: workspace)
        let data = try doc.encoded(
            Set(doc.rows.map(\.id)), shape: .workspace, includeEditingData: true)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("private-placeholder"))
        let plain = try HTTPieDesktopImporter.parse(data).workspace
        XCTAssertEqual(try effective(find("Sandbox", plain).id, plain), [:])
        XCTAssertEqual(try effective(find("Pin", plain).id, plain)["region"], "west")
        let restored = try HTTPieDesktopImporter.parse(data, restoreEditingData: true).workspace
        let restoredBase = try XCTUnwrap(restored.environments.first { $0.isDefault == true })
        XCTAssertEqual(
            try find("Pin", restored).inheritance(in: restored.environments),
            .pinned(restoredBase.id))
        XCTAssertEqual(
            try find("Follow", restored).inheritance(in: restored.environments), .workspaceDefault)
        XCTAssertTrue(try find("Follow", restored).variables.isEmpty)
        XCTAssertEqual(try effective(find("Sandbox", restored).id, restored), [:])
    }
}
