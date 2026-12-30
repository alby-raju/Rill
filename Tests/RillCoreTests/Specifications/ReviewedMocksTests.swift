import XCTest

@testable import RillCore

@MainActor final class ReviewedMocksTests: XCTestCase {
    private func makeFile(_ bytes: Data) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = directory.appendingPathComponent("workspace.json")
        try WorkspaceFile.writeNew(bytes, to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return file
    }

    func testWorkspaceEditCommitIsSingleUseAndRevisionBound() throws {
        let original = Workspace.starter
        let snapshot = try WorkspaceFile.encode(original)
        let file = try makeFile(snapshot)
        var updated = original
        updated.mockProjects = [MockProject(name: "Staging")]
        let edit = try ReviewedWorkspaceEdit(snapshot: snapshot, workspace: updated)
        let copy = edit
        let result = try edit.commit(to: file)
        XCTAssertEqual(try Data(contentsOf: file), result)
        let stored = try WorkspaceFile.decode(result)
        XCTAssertNotNil(stored.storageRevision)
        XCTAssertEqual(stored.requests, original.requests)
        XCTAssertEqual(stored.mockProjects, updated.mockProjects)
        let stale = try ReviewedWorkspaceEdit(snapshot: snapshot, workspace: updated)
        XCTAssertThrowsError(try stale.commit(to: file))
        XCTAssertEqual(try Data(contentsOf: file), result)
        try snapshot.write(to: file)
        XCTAssertThrowsError(try copy.commit(to: file))
        XCTAssertThrowsError(try stale.commit(to: file))
        XCTAssertEqual(try Data(contentsOf: file), snapshot)
    }

    func testWorkspaceEditDistinguishesMissingRevisionFromCancellation() async throws {
        var updated = Workspace.starter
        let snapshot = try WorkspaceFile.encode(updated)
        let file = try makeFile(snapshot)
        updated.mockProjects = [MockProject(name: "Staging")]
        let edit = try ReviewedWorkspaceEdit(snapshot: snapshot, workspace: updated)
        let cancelled = try ReviewedWorkspaceEdit(snapshot: snapshot, workspace: updated)
        try FileManager.default.removeItem(at: file)
        XCTAssertThrowsError(try edit.commit(to: file)) {
            XCTAssertEqual($0 as? WorkspaceError, .conflict)
        }
        do {
            _ = try await Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try cancelled.commit(to: file)
            }.value
            XCTFail("Cancelled edit succeeded")
        } catch is CancellationError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testWorkspaceEditProtectsUnrelatedDataAndCredentialStorage() throws {
        let original = Workspace.starter
        let snapshot = try WorkspaceFile.encode(original)
        var next = original
        next.mockProjects = [MockProject(name: "Staging")]
        var future = try XCTUnwrap(JSONSerialization.jsonObject(with: snapshot) as? [String: Any])
        future["futureFeature"] = ["setting": "preserve"]
        let bytes = try JSONSerialization.data(withJSONObject: future)
        XCTAssertThrowsError(try ReviewedWorkspaceEdit(snapshot: bytes, workspace: next))
        next.requests.removeAll()
        XCTAssertThrowsError(try ReviewedWorkspaceEdit(snapshot: snapshot, workspace: next))

        next = original
        next.requests.append(RequestDraft())
        XCTAssertNoThrow(try ReviewedWorkspaceEdit(snapshot: snapshot, workspace: next))
        next.requests[1].credential = "synthetic"
        XCTAssertThrowsError(try ReviewedWorkspaceEdit(snapshot: snapshot, workspace: next))
        next.requests[1].credential = ""
        next.requests[1].inheritsCollectionAuth = true
        XCTAssertThrowsError(try ReviewedWorkspaceEdit(snapshot: snapshot, workspace: next))
    }

    func testReentryAndDisconnectWhileReviewIsPendingCannotPublishAnEdit() async throws {
        let service = ReviewedMocks()
        let snapshot = try WorkspaceFile.encode(.starter)
        let file = try makeFile(snapshot)
        do {
            _ = try await service.perform(
                .create(MockProject(), .saved), mockID: nil, file: file, snapshot: snapshot
            ) { _ in
                do {
                    _ = try await service.perform(
                        .create(MockProject(), .saved), mockID: nil, file: file, snapshot: snapshot
                    ) { _ in true }
                    XCTFail("Reentrant write during approval")
                } catch ReviewedMocks.Failure.input {}
                await service.shutdown()
                return true
            }
            XCTFail("A disconnected session committed an edit")
        } catch is CancellationError {}
        XCTAssertEqual(try Data(contentsOf: file), snapshot)
    }

    func testListenerIdentityInvalidatesPriorPlansAndPendingConfiguration() async throws {
        let service = ReviewedMocks()
        addTeardownBlock { await service.shutdown() }
        let mock = MockProject(name: "Customers", routes: [MockRoute()])
        var workspace = Workspace.starter
        workspace.mockProjects = [mock]
        let snapshot = try WorkspaceFile.encode(workspace)
        let file = try makeFile(snapshot)
        func apply(_ action: ReviewedMocks.Operation, _ data: Data) async throws
            -> ReviewedMocks.Result
        {
            try await service.perform(action, mockID: mock.id, file: file, snapshot: data) { _ in
                true
            }
        }
        _ = try await apply(.start, snapshot)
        let first = try await service.destination(mock.id)
        _ = try await apply(.reset, snapshot)
        let reset = try await service.destination(mock.id)
        XCTAssertEqual(first.baseURL, reset.baseURL)
        XCTAssertNotEqual(first, reset)
        var route = MockRoute()
        route.status = 404
        let changed = try await apply(.setRoute(mock.routes[0].id, route), snapshot)
        XCTAssertTrue(changed.receipt.mock?.restartRequired == true)
        do {
            _ = try await service.destination(mock.id)
            XCTFail("A stale listener was offered for a new plan")
        } catch WorkspaceError.conflict {}
        let updated = try XCTUnwrap(changed.updated)
        _ = try await apply(.restart, updated)
        let restarted = try await service.destination(mock.id)
        XCTAssertNotEqual(restarted, reset)

        // An unrelated edit must never leave a running server impossible to stop.
        try snapshot.write(to: file)
        _ = try await apply(.stop, updated)
        do {
            _ = try await service.destination(mock.id)
            XCTFail("Stopped listener was offered for a new plan")
        } catch WorkspaceError.conflict {}
        XCTAssertEqual(try Data(contentsOf: file), snapshot)
    }

    func testMockOverridesRefuseCredentialsAfterExpansion() throws {
        let server = try RunServer("http://127.0.0.1:31867")
        let requests: [String] = [
            "http://example.org/resource?access_token=synthetic",
            "http://example.org/resource?%70assword=synthetic",
            "http://example.org/resource?ordinary={{secret:API}}",
            "https://example.org/resource",
        ]
        try RunServer.$current.withValue(server) {
            var request = RequestDraft()
            for url in requests {
                request.url = url
                XCTAssertThrowsError(try ReviewedMocks.validateRequest(request, environment: nil)) {
                    XCTAssertEqual($0 as? ReviewedSessionError, .unsupported)
                }
            }
            request.url = "http://example.org/resource"
            try ReviewedMocks.validateRequest(request, environment: nil)
            var environment = Environment(name: "Public")
            environment.variables = [Field(name: "field", value: "Authorization")]
            request.headers = [Field(name: "{{field}}", value: "Bearer synthetic")]
            XCTAssertThrowsError(
                try ReviewedMocks.validateRequest(request, environment: environment))
            request.headers = [Field(name: "X-Custom", value: "synthetic")]
            request.headers[0].isMasked = true
            XCTAssertThrowsError(try ReviewedMocks.validateRequest(request, environment: nil))
            request.headers = []
            request.method = .POST
            request.bodyMode = .text
            request.body = #"{"customer":{"password":"synthetic"}}"#
            XCTAssertThrowsError(try ReviewedMocks.validateRequest(request, environment: nil))
            request.body = #"{"customer":{"id":42}}"#
            try ReviewedMocks.validateRequest(request, environment: nil)
            request.contentType = "application/x-www-form-urlencoded"
            request.body = "region=west&api%5Fkey=synthetic"
            XCTAssertThrowsError(try ReviewedMocks.validateRequest(request, environment: nil))
            request.body = "region=west"
            try ReviewedMocks.validateRequest(request, environment: nil)
            request.bodyMode = .form
            request.formFields = [Field(name: "{{field}}", value: "synthetic")]
            XCTAssertThrowsError(
                try ReviewedMocks.validateRequest(request, environment: environment))
            request.formFields = [Field(name: "region", value: "west")]
            try ReviewedMocks.validateRequest(request, environment: nil)
            request.auth = .bearer
            XCTAssertThrowsError(try ReviewedMocks.validateRequest(request, environment: nil))
        }
    }
}
