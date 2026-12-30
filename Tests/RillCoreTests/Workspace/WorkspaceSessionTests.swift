import XCTest

@testable import RillCore

final class TestCredentials: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UUID: String] = [:]
    private var failRead = false
    private var failWrite = false
    private var writeCount = 0
    func failures(read: Bool = false, write: Bool = false) {
        lock.withLock {
            failRead = read
            failWrite = write
        }
    }
    func read(_ id: UUID) throws -> String {
        try lock.withLock {
            if failRead { throw NSError(domain: NSOSStatusErrorDomain, code: -1) }
            return values[id] ?? ""
        }
    }
    func write(_ value: String, id: UUID) throws {
        try lock.withLock {
            if failWrite { throw NSError(domain: NSOSStatusErrorDomain, code: -1) }
            writeCount += 1
            if value.isEmpty { values.removeValue(forKey: id) } else { values[id] = value }
        }
    }
    var count: Int { lock.withLock { writeCount } }
    var nonemptyCount: Int { lock.withLock { values.count } }
}

@MainActor final class WorkspaceSessionTests: XCTestCase {
    private struct SelectiveCredentials: CredentialStore {
        let backing = TestCredentials()
        func read(_ id: UUID) throws -> String { try backing.read(id) }
        func write(_ value: String, id: UUID) throws {
            guard value != "denied" else { throw WorkspaceError.unavailable }
            try backing.write(value, id: id)
        }
    }

    private func temporary() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("workspace.json")
    }
    func testRunCredentialsRequireTheReviewedRevision() async throws {
        let file = try temporary()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        var workspace = Workspace()
        var selected = RequestDraft()
        selected.auth = .bearer
        selected.url = "https://example.invalid/one"
        workspace.requests = [selected, RequestDraft()]
        try WorkspaceFile.save(workspace, to: file)
        let bytes = try Data(contentsOf: file)
        let credentials = TestCredentials()
        try credentials.write("sample", id: selected.id)
        let session = WorkspaceSession(url: file, credentials: credentials)
        let result = try await session.credentialsForRun([selected], matching: bytes)
        XCTAssertEqual(result.map(\.credential), ["sample"])
        credentials.failures(read: true)
        _ = try await session.credentialsForRun([workspace.requests[1]], matching: bytes)
        workspace.requests[0].url = "https://example.invalid/two"
        try WorkspaceFile.save(workspace, to: file)
        do {
            _ = try await session.credentialsForRun([selected], matching: bytes)
            XCTFail("Changed snapshot must fail before any credential read")
        } catch WorkspaceError.conflict {}
    }

    func testReadFailureCannotBecomeAnEmptySavedCredential() async throws {
        let file = try temporary()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let original = Workspace.starter
        try WorkspaceFile.save(original, to: file)
        let bytes = try Data(contentsOf: file)
        let credentials = TestCredentials()
        credentials.failures(read: true)
        let session = WorkspaceSession(url: file, credentials: credentials)
        do {
            _ = try await session.open()
            XCTFail("Denied credential read was accepted")
        } catch {}
        do {
            try await session.save(original)
            XCTFail("Unopened session saved")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(credentials.count, 0)
    }
    func testCredentialFailureCanRetryWithoutFalseWorkspaceConflict() async throws {
        let file = try temporary()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let credentials = TestCredentials()
        let session = WorkspaceSession(url: file, credentials: credentials)
        var workspace = try await session.open()
        workspace.requests[0].credential = "pending-secret"
        credentials.failures(write: true)
        do {
            try await session.save(workspace)
            XCTFail("Credential write failure was ignored")
        } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        credentials.failures()
        try await session.save(workspace)
        XCTAssertEqual(try WorkspaceFile.load(from: file).requests[0].credential, "")
        XCTAssertEqual(try credentials.read(workspace.requests[0].id), "pending-secret")
        XCTAssertFalse(
            String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("pending-secret"))
    }
    func testDeniedCredentialRestoresEarlierWritesAndPreservesSavedDestinations() async throws {
        let file = try temporary()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let credentials = SelectiveCredentials()
        let session = WorkspaceSession(url: file, credentials: credentials)
        var workspace = try await session.open()
        workspace.requests = [RequestDraft(), RequestDraft()]
        workspace.requests[0].url = "https://old.example/first"
        workspace.requests[0].credential = "previous-first"
        workspace.requests[1].url = "https://old.example/second"
        workspace.requests[1].credential = "previous-second"
        try await session.save(workspace)
        let original = workspace.requests
        let bytes = try Data(contentsOf: file)

        workspace.requests[0].credential = ""
        workspace.requests[1].credential = "denied"
        workspace.requests[1].url = "https://new.example/second"
        credentials.backing.failures(read: true)
        do {
            try await session.save(workspace)
            XCTFail("Saved new metadata despite a denied credential")
        } catch { XCTAssertEqual(error as? WorkspaceError, .unavailable) }
        credentials.backing.failures()
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let reader = WorkspaceSession(url: file, credentials: credentials)
        let beforeRetry = try await reader.open()
        XCTAssertEqual(beforeRetry.requests, original)

        workspace.requests[1].credential = "replacement"
        try await session.save(workspace)
        let reopened = try await reader.open()
        XCTAssertEqual(reopened.requests, workspace.requests)
    }

    func testFileWriteFailureRestoresDeletedAndUpdatedCredentialsAndAllowsRetry() async throws {
        let file = try temporary()
        let directory = file.deletingLastPathComponent()
        let manager = FileManager.default
        defer {
            try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? manager.removeItem(at: directory)
        }
        let credentials = TestCredentials()
        let session = WorkspaceSession(url: file, credentials: credentials)
        var workspace = try await session.open()
        workspace.requests = [RequestDraft(), RequestDraft()]
        workspace.requests[0].credential = "before"
        workspace.requests[1].credential = "retained"
        try await session.save(workspace)
        let saved = workspace.requests
        let bytes = try Data(contentsOf: file)
        workspace.requests[0].credential = "after"
        workspace.requests.removeLast()
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        do {
            try await session.save(workspace)
            XCTFail("Saved to a read-only directory")
        } catch {}
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        for request in saved {
            XCTAssertEqual(try credentials.read(request.id), request.credential)
        }
        try await session.save(workspace)
        XCTAssertEqual(try credentials.read(saved[0].id), "after")
        XCTAssertEqual(try credentials.read(saved[1].id), "")
    }

    func testUnchangedCredentialsAreNotRewrittenAndDeletionFollowsSuccessfulSave() async throws {
        let file = try temporary()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let credentials = TestCredentials()
        let session = WorkspaceSession(url: file, credentials: credentials)
        var workspace = try await session.open()
        let id = workspace.requests[0].id
        workspace.requests[0].credential = "secret"
        try await session.save(workspace)
        let saved = credentials.count
        workspace.requests[0].name = "Rename only"
        try await session.save(workspace)
        XCTAssertEqual(credentials.count, saved)
        workspace.requests.removeAll()
        try await session.save(workspace)
        XCTAssertEqual(try credentials.read(id), "")
        XCTAssertEqual(credentials.count, saved + 1)
    }
    func testStaleSessionCannotOverwriteCredentialOnlyChanges() async throws {
        let file = try temporary()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let credentials = TestCredentials()
        let seed = WorkspaceSession(url: file, credentials: credentials)
        let initial = try await seed.open()
        try await seed.save(initial)
        let first = WorkspaceSession(url: file, credentials: credentials)
        let second = WorkspaceSession(url: file, credentials: credentials)
        var a = try await first.open()
        let b = try await second.open()
        try await second.requireCurrentRevision()
        a.requests[0].credential = "new-secret"
        try await first.save(a)
        do {
            try await second.requireCurrentRevision()
            XCTFail("A stale session was allowed to publish")
        } catch { XCTAssertEqual(error as? WorkspaceError, .conflict) }
        do {
            try await second.save(b)
            XCTFail("Stale credential write was accepted")
        } catch { XCTAssertEqual(error as? WorkspaceError, .conflict) }
        XCTAssertEqual(try credentials.read(a.requests[0].id), "new-secret")
    }
}
