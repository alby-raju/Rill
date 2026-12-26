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
        XCTAssertNotNil(saved.range(of: SyncAccount.prefix))
        let encrypted = try first.seal(Data("test".utf8))
        XCTAssertEqual(try second.open(encrypted), Data("test".utf8))
        var tampered = encrypted
        tampered[tampered.count - 1] ^= 1
        XCTAssertThrowsError(try first.open(tampered))
        for secret in [invite, key, "private-value", a.requests[0].url, a.requests[0].name] {
            XCTAssertNil(saved.range(of: Data(secret.utf8)))
        }
        let (other, _) = try await SyncAccount.create(
            server: endpoint, space: target, invite: invite)
        let space = try await SyncAccount.signIn(server: endpoint, space: "elsewhere", key: key)
        for client in [other, space] {
            XCTAssertThrowsError(try client.open(encrypted))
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
        if let node = ProcessInfo.processInfo.environment["RILL_TEST_NODE_PATH"] {
            let browser = try await SyncAccount.signIn(server: endpoint, space: "browser", key: key)
            var web = baseline
            web.requests[0].name = "Mac to browser"
            web.collections[0].icon = WorkspaceIcon(name: "rocket", color: "green")
            let initial = try await browser.review(web, selection: selection, link: nil)
            let receipt = try await browser.publish(initial, current: web, recovery: backup())
            let state = try await browser.review(web, selection: selection, link: receipt)
            let revision = try XCTUnwrap(state.revision)
            let listener = Task { try await browser.waitForChange(after: revision) }
            func bridge(_ mode: String) throws {
                let run = Process()
                run.executableURL = URL(fileURLWithPath: node)
                run.arguments = [
                    script.deletingLastPathComponent().appendingPathComponent("web-interop.mjs")
                        .path, endpoint, mode,
                ]
                run.environment = ["RILL_FIXTURE_KEY": key, "PATH": "/usr/bin:/bin"]
                try run.run()
                run.waitUntilExit()
                guard run.terminationStatus == 0 else { throw AccountSyncError.failed }
            }
            defer { listener.cancel() }
            try bridge("edit")
            try await listener.value
            let incoming = try await browser.review(web, selection: selection, link: receipt)
            XCTAssertEqual(incoming.plan.status, .remote)
            var (merged, updatedLink) = try incoming.plan.importing(current: web)
            try checkBrowserBodies(merged, link: updatedLink)
            let aligned = try await browser.review(
                merged, selection: updatedLink.selection, link: updatedLink)
            XCTAssertEqual(aligned.plan.status, .current)
            merged.requests[0].name = "Updated on Mac"
            // Both form editors share the same masked field. Neither wire
            // representation may disclose a value typed into the Mac editor.
            var fields = try XCTUnwrap(merged.requests[1].formFields)
            fields[1].value = "private-value inserted on Mac"
            merged.requests[1].editForm(fields)
            merged.requests[1].multipartParts?[2].file = UploadFileReference.portablePlaceholder
            let exchange = HTTPieDesktopDocument(workspace: merged)
            for editing in [true, false] {
                let exported = try exchange.encoded(
                    [merged.requests[1].id.uuidString], includeEditingData: editing)
                XCTAssertNil(exported.range(of: Data("private-value inserted on Mac".utf8)))
            }
            var localFile = UploadFileReference.portablePlaceholder
            localFile.path = "/private-value/local.pdf"
            merged.requests[1].multipartParts?[2].file = localFile
            merged.requests[4].binaryFile = localFile
            let final = try await browser.review(
                merged, selection: updatedLink.selection, link: updatedLink)
            XCTAssertFalse(try final.plan.review().contains("private-value"))
            _ = try await browser.publish(final, current: merged, recovery: backup())
            try bridge("verify")
        }
        try await first.delete()
        do {
            _ = try await SyncAccount.signIn(server: endpoint, space: target, key: key)
            XCTFail("Deleted account still usable")
        } catch AccountSyncError.denied {}
        try await other.delete()
    }

    private func checkBrowserBodies(_ merged: Workspace, link: FolderSyncLink) throws {
        XCTAssertEqual(
            merged.requests.map(\.name),
            ["Edited in browser", "Browser unfiled", "Raw", "Pairs", "Binary", "Query"])
        guard merged.requests.count == 6 else { throw AccountSyncError.failed }
        XCTAssertEqual(
            merged.collections.first?.icon, WorkspaceIcon(name: "rocket", color: "green"))
        XCTAssertEqual(merged.requests[0].parameters.last?.value, "snow ☃")
        XCTAssertEqual(link.selection.unfiledIDs, [merged.requests[1].id])
        XCTAssertEqual(merged.environments.map(\.name), ["Local", "Defaults", "Staging"])
        let defaults = try XCTUnwrap(merged.environments.first { $0.name == "Defaults" })
        let staging = try XCTUnwrap(merged.environments.first { $0.name == "Staging" })
        XCTAssertEqual(staging.parentID, defaults.id)
        XCTAssertEqual(defaults.color, "orange")
        let masked = try XCTUnwrap(staging.variables.last)
        XCTAssertEqual(masked.isMasked, true)
        XCTAssertTrue(masked.value.isEmpty)
        XCTAssertFalse(masked.enabled)
        let scope = try EnvironmentResolver.resolve(staging.id, in: merged.environments)
        let upload = merged.requests[1]
        let parts = try XCTUnwrap(upload.multipartParts)
        guard parts.count == 3, upload.formFields?.count == 2 else { throw AccountSyncError.failed }
        XCTAssertEqual(parts[0].value, "hello")
        XCTAssertTrue(parts[1].value.isEmpty)
        XCTAssertFalse(parts[1].enabled)
        XCTAssertEqual(parts[1].id, upload.formFields?.last?.id)
        XCTAssertEqual(upload.formFields?.last?.isMasked, true)
        XCTAssertEqual(parts[2].kind, .file)
        XCTAssertNil(parts[2].file)
        XCTAssertThrowsError(try RequestEngine.freeze(upload, environment: scope))
        let raw = try RequestEngine.prepare(merged.requests[2], environment: scope)
        XCTAssertEqual(raw.url?.absoluteString, "https://example.invalid/items/a%2Fb")
        XCTAssertEqual(raw.httpBody, Data("Hi, Lima".utf8))
        XCTAssertNil(merged.requests[2].inactiveGraphQL?.schemaEndpoint)
        XCTAssertEqual(merged.requests[2].inactiveGraphQL?.operationName, "Hidden")
        let form = try RequestEngine.prepare(merged.requests[3], environment: scope)
        XCTAssertEqual(form.httpBody, Data("tag=one&tag=two+words".utf8))
        XCTAssertEqual(merged.requests[3].formFields?.last?.fileTextName, "Reselect file")
        let binary = merged.requests[4]
        XCTAssertEqual(binary.binaryContentType, "application/pdf")
        XCTAssertNil(binary.binaryFile)
        XCTAssertThrowsError(try RequestEngine.freeze(binary, environment: scope))
        let graph = merged.requests[5]
        XCTAssertEqual(graph.graphql?.operationName, "Search")
        XCTAssertEqual(graph.graphql?.introspectOnEndpointChange, false)
        XCTAssertNil(graph.graphql?.schemaSnapshot)
        XCTAssertEqual(graph.headers.first?.enabled, false)
        XCTAssertEqual(graph.headers.first?.value, "")
        let query = try RequestEngine.prepare(graph, environment: scope)
        let object =
            try JSONSerialization.jsonObject(with: XCTUnwrap(query.httpBody)) as? [String: Any]
        XCTAssertEqual(object?["variables"] as? [String: String], ["place": "Lima"])
        XCTAssertEqual(graph.body, "Inactive original")
    }
}
