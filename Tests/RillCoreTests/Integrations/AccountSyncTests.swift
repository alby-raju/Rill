import XCTest

@testable import RillCore

@MainActor final class AccountSyncTests: XCTestCase {
    func testRegistrationIsolationConcurrentWritersAndRecovery() async throws {
        var script = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { script.deleteLastPathComponent() }
        script.appendPathComponent("scripts/sync_service.py")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let ready = root.appendingPathComponent("ready")
        let database = root.appendingPathComponent("db")
        let service = Process()
        service.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        service.arguments = [
            script.path, "--port", "0", "--database", database.path, "--ready-file", ready.path,
        ]
        let invite = UUID().uuidString
        service.environment = ["RILL_SYNC_INVITE": invite, "PATH": "/usr/bin:/bin"]
        try service.run()
        defer {
            service.terminate()
            service.waitUntilExit()
        }
        var endpoint = ""
        for _ in 0..<200 where endpoint.isEmpty {
            try await Task.sleep(for: .milliseconds(25))
            endpoint = (try? String(contentsOf: ready, encoding: .utf8)) ?? ""
        }
        let target = "demo"
        for invalid in [
            "http://example.test:80", "http://127.0.0.1.example.test:80", endpoint + "/elsewhere",
            endpoint + "?query",
        ] {
            do {
                _ = try await SyncAccount.create(server: invalid, space: target, invite: invite)
                XCTFail("Invalid server accepted")
            } catch AccountSyncError.invalid {}
        }
        do {
            _ = try await SyncAccount.create(
                server: endpoint, space: target, invite: UUID().uuidString)
            XCTFail("Invalid invitation accepted")
        } catch AccountSyncError.denied {}
        let (first, key) = try await SyncAccount.create(
            server: endpoint, space: target, invite: invite)
        let second = try await SyncAccount.signIn(server: endpoint, space: target, key: key)
        let store = TestCredentials()
        try first.save(in: store)
        let restored = try SyncAccount.restore(first.id, from: store)
        var a = Workspace.starter
        var hidden = Environment(name: "Local")
        hidden.isLocalOnly = true
        hidden.variables = [Field(name: "hidden", value: "private-value")]
        a.environments = [hidden]
        let selection = FolderSelection(a)
        func backup() -> URL { root.appendingPathComponent(UUID().uuidString) }
        let baseline = a
        let before = try await second.review(a, selection: selection, link: nil)
        let outbound = try await restored.review(a, selection: selection, link: nil)
        XCTAssertEqual(outbound.plan.status, .publish)
        XCTAssertFalse(try outbound.plan.review().contains("private-value"))
        let link = try await restored.publish(outbound, current: a, recovery: backup())
        do {
            _ = try await second.publish(before, current: a, recovery: backup())
            XCTFail("First publish overwrote newer version")
        } catch AccountSyncError.stale {}
        let receipt = try JSONEncoder().encode(link)
        XCTAssertNil(receipt.range(of: Data(key.utf8)))
        let saved = try Data(contentsOf: database)
        for secret in [invite, key, "private-value"] {
            XCTAssertNil(saved.range(of: Data(secret.utf8)))
        }
        let (other, _) = try await SyncAccount.create(
            server: endpoint, space: target, invite: invite)
        let space = try await SyncAccount.signIn(server: endpoint, space: "elsewhere", key: key)
        for client in [other, space] {
            let review = try await client.review(a, selection: selection, link: nil)
            XCTAssertEqual(review.plan.status, .publish)
        }
        let receive = try await second.review(Workspace(), selection: FolderSelection(), link: nil)
        try await second.confirm(receive)
        var (b, linkB) = try receive.plan.importing(current: Workspace())
        b.requests[0].name = "Edited on B"
        let edit = try await second.review(b, selection: linkB.selection, link: linkB)
        XCTAssertTrue(edit.plan.allowsAutomaticTransfer)
        a.requests[0].name = "Edited on A"
        let local = try await first.review(a, selection: selection, link: link)
        let recovery = backup()
        linkB = try await second.publish(edit, current: b, recovery: recovery)
        XCTAssertNotNil(try WorkspaceBackup.load(from: recovery).workspace.requests.first)
        let checked = try await second.review(b, selection: linkB.selection, link: linkB)
        XCTAssertEqual(checked.plan.status, .current)
        let tag = try XCTUnwrap(checked.revision)
        let unchanged = try await second.poll(
            b, selection: linkB.selection, link: linkB, ifUnchanged: tag)
        XCTAssertNil(unchanged)
        do {
            try await second.confirm(receive)
            XCTFail("Stale receipt")
        } catch AccountSyncError.stale {}
        do {
            _ = try await first.publish(local, current: a, recovery: backup())
            XCTFail("Stale write")
        } catch AccountSyncError.stale {}
        let conflict = try await first.review(a, selection: selection, link: link)
        XCTAssertEqual(conflict.plan.status, .conflict)
        try await first.confirm(conflict)
        let both = try conflict.plan.importing(current: a)
        XCTAssertEqual(both.0.requests.map(\.name), ["Edited on A", "Edited on B"])
        XCTAssertEqual(both.0.environments, [hidden])
        XCTAssertFalse(conflict.plan.allowsAutomaticTransfer)
        let trusted = try await first.review(baseline, selection: selection, link: link)
        XCTAssertTrue(trusted.plan.allowsAutomaticTransfer)
        b.collections.append(RequestCollection(name: "New scope"))
        let expanded = try await second.review(b, selection: FolderSelection(b), link: linkB)
        XCTAssertFalse(expanded.plan.allowsAutomaticTransfer)
        let expandedLink = try await second.publish(expanded, current: b, recovery: backup())
        let update = try await second.poll(
            b, selection: linkB.selection, link: linkB, ifUnchanged: tag)
        XCTAssertNotNil(update)
        let changed = try await first.review(baseline, selection: selection, link: link)
        XCTAssertEqual(changed.plan.status, .remote)
        XCTAssertFalse(changed.plan.allowsAutomaticTransfer)
        b.collections.removeLast()
        let reduced = expandedLink.selection.available(in: b)
        XCTAssertEqual(reduced, linkB.selection)
        let reducedPlan = try await second.review(b, selection: reduced, link: expandedLink)
        XCTAssertFalse(reducedPlan.plan.allowsAutomaticTransfer)
        _ = try await second.publish(reducedPlan, current: b, recovery: backup())
        try await first.delete()
        do {
            _ = try await SyncAccount.signIn(server: endpoint, space: target, key: key)
            XCTFail("Deleted account still usable")
        } catch AccountSyncError.denied {}
        try await other.delete()
    }
}
