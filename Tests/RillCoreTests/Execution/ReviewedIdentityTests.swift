import Security
import Synchronization
import XCTest

@testable import RillCore

/// A second provider lookup fails intentionally. A frozen reviewed run must be
/// able to complete even when another run changes the local identity selection.
private final class OneShotIdentity: TLSIdentityProvider, @unchecked Sendable {
    static let reference = Data("synthetic.test.reference".utf8)
    private let value: SecIdentity?
    private let attempts = Mutex(0)

    init(_ value: SecIdentity? = nil) { self.value = value }
    var calls: Int { attempts.withLock { $0 } }

    func identity(for reference: Data) throws -> SecIdentity {
        let first = attempts.withLock { count in
            count += 1
            return count == 1
        }
        guard reference == Self.reference, first, let value else {
            throw TLSError.unavailableIdentity
        }
        return value
    }
}

@MainActor final class ReviewedIdentityTests: XCTestCase {
    private let group = RequestCollection(name: "Identity test")

    private func workspace(origin: String) -> Workspace {
        var profile = TLSProfile()
        profile.requiresClientIdentity = true
        profile.identityReference = OneShotIdentity.reference
        var workspace = Workspace()
        workspace.collections = [group]
        workspace.tlsProfiles = [profile]
        workspace.requests = ["/echo/secure-login", "/echo/account", "/client-rsa"].map { path in
            var item = RequestDraft(collectionID: group.id)
            item.url = origin + path
            item.expectedStatus = "200"
            item.tlsProfileID = profile.id
            return item
        }
        return workspace
    }

    private func run(
        _ plan: ReviewedNativeRun, workspace: Workspace, identities: OneShotIdentity
    ) async throws -> ReviewedNativeRun.Result {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let data = try WorkspaceFile.encode(workspace)
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let steps = plan.session.preview.steps.map { ($0.requestID, $0.method, $0.origin ?? "") }
        let review = try ReviewedTraffic(
            steps: steps, limit: plan.load?.count ?? steps.count, load: plan.load != nil)
        return try await ReviewedTraffic.$current.withValue(review) {
            try await plan.run(file: file, snapshot: data, identities: identities)
        }
    }

    func testReviewedMTLSUsesOneInMemoryIdentityForTheCollectionAndOnePerLoad() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let origin = env["RILL_TEST_MTLS_URL"], let directory = env["RILL_TEST_TLS_DIR"]
        else { throw XCTSkip("HTTPS test fixture required") }
        let root = URL(fileURLWithPath: directory)
        var space = workspace(origin: origin)
        space.tlsProfiles?[0].mode = .custom
        space.tlsProfiles?[0].includeSystemRoots = false
        space.tlsProfiles?[0].anchors = [
            try Data(contentsOf: root.appendingPathComponent("ca.der"))
        ]
        space.requests[1].bodyContains = "private=secret"
        var configuration = RunConfiguration()
        configuration.cookieSession = true
        let collection = try ReviewedNativeRun(
            workspace: space, requests: Array(space.requests.prefix(2)), environment: nil,
            collection: group, configuration: configuration, cookieName: "private")
        XCTAssertTrue(collection.trust.joined().contains("client identity"))
        XCTAssertFalse(collection.trust.joined().contains("synthetic.test.reference"))
        XCTAssertTrue(collection.session.preview.steps.allSatisfy(\.clientIdentityConfigured))

        var items: CFArray?
        let data = try Data(contentsOf: root.appendingPathComponent("client.p12"))
        XCTAssertEqual(
            SecPKCS12Import(
                data as CFData,
                [kSecImportExportPassphrase: "rill-fixture", kSecImportToMemoryOnly: true]
                    as CFDictionary, &items), errSecSuccess)
        let entries = try XCTUnwrap(items as? [[String: Any]])
        let identity =
            try XCTUnwrap(entries.first?[kSecImportItemIdentity as String]) as! SecIdentity
        let provider = OneShotIdentity(identity)
        guard
            case .run(let run) = try await run(
                collection, workspace: space, identities: provider)
        else { return XCTFail("Expected a collection") }
        XCTAssertTrue(run.passed)
        XCTAssertEqual(run.outcomes.map(\.status), [200, 200])
        XCTAssertEqual(provider.calls, 1)

        var limits = LoadConfiguration()
        limits.count = 4
        limits.concurrency = 2
        let load = try ReviewedNativeRun(
            workspace: space, requests: [space.requests[2]], environment: nil, collection: nil,
            configuration: RunConfiguration(), load: limits)
        let loadProvider = OneShotIdentity(identity)
        guard
            case .load(let report) = try await self.run(
                load, workspace: space, identities: loadProvider)
        else { return XCTFail("Expected a load report") }
        XCTAssertTrue(report.passed)
        XCTAssertEqual(report.samples.map(\.status), [200, 200, 200, 200])
        XCTAssertEqual(loadProvider.calls, 1)
    }

    func testMissingIdentityOnALaterStepPreventsAnEarlierWrite() async throws {
        let server = MockServer()
        var route = MockRoute()
        route.method = .POST
        let origin = try await server.start(routes: [route])
        addTeardownBlock { await server.stop() }
        var space = workspace(origin: "https://localhost:1")
        space.requests[0].url = origin.absoluteString
        space.requests[0].method = .POST
        space.requests[0].tlsProfileID = nil
        let provider = OneShotIdentity()
        let plan = try ReviewedNativeRun(
            workspace: space, requests: space.requests, environment: nil,
            collection: group, configuration: RunConfiguration())
        XCTAssertEqual(provider.calls, 0)
        do {
            _ = try await run(plan, workspace: space, identities: provider)
            XCTFail("The missing client identity should prevent the write")
        } catch let failure as ReviewedIdentityUnavailable {
            XCTAssertEqual(failure.step, 2)
            XCTAssertEqual(failure.requestID, space.requests[1].id)
            XCTAssertTrue(failure.message.contains("No requests sent"))
            XCTAssertFalse(failure.message.contains("synthetic.test.reference"))
        }
        XCTAssertEqual(provider.calls, 1)
        let count = await server.requestCount()
        XCTAssertEqual(count, 0)
    }

    func testAReviewedIdentityIsBoundToOneHTTPSOrigin() throws {
        var space = workspace(origin: "https://localhost:4443")
        func plan() throws -> ReviewedNativeRun {
            try ReviewedNativeRun(
                workspace: space, requests: space.requests, environment: nil,
                collection: group, configuration: RunConfiguration())
        }
        XCTAssertNoThrow(try plan())
        for changed in ["https://localhost:4444", "https://other.example", "http://localhost:4443"]
        {
            space.requests[1].url = changed + "/orders"
            XCTAssertThrowsError(try plan())
        }
        space = workspace(origin: "https://localhost:4443")
        XCTAssertThrowsError(
            try RunServer.$current.withValue(RunServer("https://localhost:4444")) {
                try plan()
            })
        XCTAssertThrowsError(
            try ReviewedNativeRun(
                workspace: space, requests: [space.requests[0]], environment: nil,
                collection: nil, configuration: RunConfiguration(), temporary: true))
    }
}
