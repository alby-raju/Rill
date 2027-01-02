import Synchronization
import XCTest

@testable import RillCore

@MainActor final class SharedExecutionTests: XCTestCase {
    private final class Credentials: CredentialStore {
        let reads = Mutex(0)
        func read(_ id: UUID) throws -> String {
            reads.withLock { $0 += 1 }
            return "synthetic"
        }
        func write(_ value: String, id: UUID) throws { throw WorkspaceError.unavailable }
    }

    func testParallelSecretReadsShareOneResolution() async throws {
        let credentials = Credentials()
        let resolver = NamedSecretResolver(
            catalog: [NamedSecret(name: "token")],
            credentials: credentials, processEnvironment: [:])
        try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<128 { group.addTask { try resolver.resolve("token") } }
            for try await value in group { XCTAssertEqual(value, "synthetic") }
        }
        XCTAssertEqual(credentials.reads.withLock { $0 }, 1)
    }

    func testParallelSessionReuseAndRetirement() async throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:1/unused"))
        let retired = try await FileRunHTTPConnections.withSession {
            let pool = try XCTUnwrap(FileRunHTTPConnections.current)
            let original = try XCTUnwrap(pool.session(for: url))
            let reused = await withTaskGroup(of: Bool.self) { group in
                for _ in 0..<128 {
                    group.addTask {
                        FileRunHTTPConnections.current?.session(for: url) === original
                    }
                }
                for await match in group where !match { return false }
                return true
            }
            XCTAssertTrue(reused)
            return pool
        }
        XCTAssertNil(FileRunHTTPConnections.current)
        XCTAssertNil(retired.session(for: url))
    }
}
