import XCTest

@testable import RillCore

@MainActor final class WelcomeDemoTests: XCTestCase {
    func testFirstOpenShowsHomeWithoutLookingUpCredentialsAndRestoresSavedRequests() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let credentials = TestCredentials()
        credentials.failures(read: true)
        let file = directory.appendingPathComponent("workspace.json")
        let session = WorkspaceSession(url: file, credentials: credentials)
        let workspace = try await session.open(emptyIfMissing: true)
        let editor = EditorSessionPersistence(
            url: directory.appendingPathComponent("editor.json"), credentials: credentials)
        let tabs = try await editor.open(in: workspace)
        XCTAssertTrue(workspace.requests.isEmpty)
        XCTAssertNil(tabs.activeID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        credentials.failures()
        let existing = Workspace.starter
        try await session.save(existing)
        let restored = try await session.open(emptyIfMissing: true)
        XCTAssertEqual(restored.requests, existing.requests)
        let reopened = try await editor.open(in: restored)
        XCTAssertEqual(reopened.activeID, existing.requests.first?.id)
    }

    func testLocalHealthCheckPassesAndExplainsFailureOnTheWire() async throws {
        let sessions = MockSessions()
        var demo = WelcomeDemo()
        let owner = UUID()
        let base = try await sessions.startIfNeeded(demo.project, token: owner)
        do {
            var sample = try demo.bind(to: base, expectedStatus: "200")
            XCTAssertNil(sample.collectionID)
            XCTAssertEqual(sample.url, base.absoluteString + "/health")
            let success = try await demo.execute(sample, using: sessions, budget: .standard)
            XCTAssertEqual(success.status, 200)
            XCTAssertEqual(success.checks.map(\.passed), [true])
            XCTAssertEqual(success.text, demo.project.routes[0].body)
            XCTAssertFalse(
                success.preparedRequest?.headers.contains {
                    ["cookie", "authorization"].contains($0.name.lowercased())
                } ?? true)
            sample.expectedStatus = "201"
            let failure = try await demo.execute(sample, using: sessions, budget: .standard)
            XCTAssertEqual(failure.checks.map(\.passed), [false])
            XCTAssertEqual(failure.checks.first?.title, "Expected 201, received 200")
            let override = try RunServer("http://127.0.0.1:1")
            do {
                _ = try await RunServer.$current.withValue(override) {
                    try await demo.execute(sample, using: sessions, budget: .standard)
                }
                XCTFail("The sample must reject an inherited runner target.")
            } catch WorkflowError.invalidConfiguration {}
            let snapshot = await sessions.snapshot(demo.project.id)
            XCTAssertEqual(snapshot?.records.map(\.path), ["/health", "/health"])
            XCTAssertEqual(snapshot?.records.map(\.method), [.GET, .GET])

            let reuse = UUID()
            let same = try await sessions.startIfNeeded(demo.project, token: reuse)
            XCTAssertEqual(same, base)
            await sessions.stop(demo.project.id, ifStartedBy: reuse)
            let remaining = await sessions.runningIDs()
            XCTAssertEqual(remaining, [demo.project.id])
            await sessions.stop(demo.project.id, ifStartedBy: owner)
            do {
                _ = try await demo.execute(sample, using: sessions, budget: .standard)
                XCTFail("The stopped listener's old address must never be sent to.")
            } catch WelcomeDemo.Failure.stopped {}
        } catch {
            await sessions.stopAll()
            throw error
        }
    }

    func testEditedSampleCannotSendToAnAbandonedPortEvenAfterStartingAnotherSample() async throws {
        let sessions = MockSessions()
        var demo = WelcomeDemo()
        let base = try await sessions.startIfNeeded(demo.project, token: UUID())
        var edited = try demo.bind(to: base, expectedStatus: "200")
        edited.name = "My copy"
        edited.bodyContains = "ok"
        XCTAssertFalse(demo.matches(edited))
        try await demo.checkEditedDestination(edited, using: sessions)
        await sessions.stopAll()

        var workspace = Workspace()
        workspace.requests = [edited]
        workspace.mockProjects = [demo.project]
        let next = try WelcomeDemo.prepare(
            previous: demo, in: workspace, editor: EditorSessionState())
        let restored = try JSONDecoder().decode(
            WelcomeDemo.self, from: JSONEncoder().encode(next.demo))
        for saved in [demo, restored] {
            do {
                try await saved.checkEditedDestination(edited, using: sessions)
                XCTFail("An edited sample retained a stopped API’s port.")
            } catch WelcomeDemo.Failure.editedSampleStopped {}
        }
        edited.url = "https://example.invalid/health"
        try await restored.checkEditedDestination(edited, using: sessions)
    }

    func testRebindBeforeAutosaveCannotTurnPreviousHealthCheckIntoAnOrdinarySend() async throws {
        let sessions = MockSessions()
        var demo = WelcomeDemo()
        let current = try await sessions.startIfNeeded(demo.project, token: UUID())
        let oldPort = current.port == 12345 ? 12346 : 12345
        var saved = try demo.bind(
            to: XCTUnwrap(URL(string: "http://127.0.0.1:\(oldPort)")), expectedStatus: "201")
        var document = Workspace()
        document.requests = [saved]
        document.mockProjects = [demo.project]
        _ = try demo.bind(to: current, expectedStatus: saved.expectedStatus)
        let restored = try JSONDecoder().decode(
            WelcomeDemo.self, from: JSONEncoder().encode(demo))
        XCTAssertFalse(restored.matches(saved))
        let next = try WelcomeDemo.prepare(
            previous: restored, in: document, editor: EditorSessionState())
        for state in [restored, next.demo] {
            do {
                try await state.checkEditedDestination(saved, using: sessions)
                XCTFail("The current listener must not authorize the previous sample address.")
            } catch WelcomeDemo.Failure.editedSampleStopped {}
        }
        let snapshot = await sessions.snapshot(demo.project.id)
        await sessions.stopAll()
        XCTAssertEqual(snapshot?.requestCount, 0)
        saved.url = "http://127.0.0.1:\(oldPort)/my-own-service"
        try await restored.checkEditedDestination(saved, using: sessions)
    }

    func testRepeatPreservesStatusWithoutAdoptingEditedRequestsOrProjects() throws {
        let base = try XCTUnwrap(URL(string: "http://127.0.0.1:12345"))
        var demo = WelcomeDemo()
        let sample = try demo.bind(to: base, expectedStatus: "201")
        var workspace = Workspace.starter
        let existingSelection = FolderSelection(workspace)
        workspace.requests.append(sample)
        workspace.mockProjects = [demo.project]
        XCTAssertEqual(existingSelection.available(in: workspace), existingSelection)
        XCTAssertEqual(FolderSelection(workspace), existingSelection)
        let restored = try JSONDecoder().decode(
            WelcomeDemo.self, from: JSONEncoder().encode(demo))
        let editor = EditorSessionState()
        var repeated = try WelcomeDemo.prepare(previous: restored, in: workspace, editor: editor)
        XCTAssertEqual(repeated.projects, workspace.mockProjects)
        XCTAssertEqual(
            try repeated.demo.bind(to: base, expectedStatus: repeated.expectedStatus), sample)
        workspace.mockProjects = nil
        var rebuilt = try WelcomeDemo.prepare(previous: restored, in: workspace, editor: editor)
        XCTAssertEqual(rebuilt.projects.count, 1)
        XCTAssertEqual(
            try rebuilt.demo.bind(to: base, expectedStatus: rebuilt.expectedStatus), sample)
        workspace.mockProjects = [demo.project]

        var edited = sample
        edited.url = "https://example.invalid/health"
        edited.headers = [Field(name: "Authorization", value: "private")]
        workspace.requests[1] = edited
        var fresh = try WelcomeDemo.prepare(previous: restored, in: workspace, editor: editor)
        let clean = try fresh.demo.bind(to: base, expectedStatus: fresh.expectedStatus)
        XCTAssertNotEqual(clean.id, edited.id)
        XCTAssertEqual(clean.url, sample.url)
        XCTAssertTrue(clean.headers.isEmpty)
        XCTAssertEqual(clean.expectedStatus, "200")
        XCTAssertEqual(fresh.projects, workspace.mockProjects)
        workspace.mockProjects?[0].routes[0].status = 302
        let modified = try WelcomeDemo.prepare(previous: restored, in: workspace, editor: editor)
        XCTAssertNotEqual(modified.demo.project.id, demo.project.id)
        XCTAssertEqual(modified.projects.first?.routes.first?.status, 302)
        XCTAssertEqual(modified.projects.last?.routes.first?.status, 200)
        workspace.mockProjects = (0..<16).map { _ in MockProject() }
        XCTAssertThrowsError(
            try WelcomeDemo.prepare(previous: restored, in: workspace, editor: editor))
    }
}
