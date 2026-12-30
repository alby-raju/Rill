import XCTest

@testable import RillCore

/// Ask Rill has the open draft. The reviewed CLI and MCP start with a disk
/// snapshot and receive direct credentials only after approval.
@MainActor final class ReviewedEntryPointTests: XCTestCase {
    private let collection = RequestCollection(name: "Customer regression")

    private func fixture() -> Workspace {
        var write = RequestDraft(collectionID: collection.id)
        write.method = .POST
        write.url = "https://example.test/customers"
        var read = RequestDraft(collectionID: collection.id)
        read.url = "https://example.test/orders"
        var workspace = Workspace()
        workspace.collections = [collection]
        workspace.requests = [write, read]
        return workspace
    }

    private func linkedFixture() -> Workspace {
        let definition = """
            {"paths":{"/orders":{"get":{"parameters":[
                {"in":"query","name":"region","required":true},
                {"in":"header","name":"Authorization","required":true,
                 "schema":{"type":"string","maxLength":22}}
            ]}}}}
            """
        let source = APIDefinitionSource(
            location: "fixture.json", title: "Orders", version: "1", snapshot: Data(definition.utf8)
        )
        var workspace = fixture()
        workspace.requests[1].auth = .bearer
        workspace.requests[1].apiLink = APIRequestLink(
            sourceID: source.id, operationKey: "GET /orders", baseline: Data())
        workspace.apiDefinitions = [source]
        return workspace
    }

    private func desktop(_ workspace: Workspace) async throws -> AgentRun {
        try await AgentRun.prepare(
            source: .collection(
                requests: workspace.requests, environment: nil,
                definitions: workspace.apiDefinitions ?? []),
            intent: .init(kind: .run))
    }

    private func headless(_ workspace: Workspace) throws -> ReviewedNativeRun {
        try ReviewedNativeRun(
            workspace: workspace, requests: workspace.requests, environment: nil,
            collection: collection, configuration: RunConfiguration())
    }

    func testBothReviewsCheckLaterReadFramingAndMethodOverridesBeforeApproval() async throws {
        var workspace = fixture()
        for method in [HTTPMethod.GET, .HEAD] {
            workspace.requests[1].method = method
            workspace.requests[1].body = "{}"
            let invalid: [(String, String, ReviewedSessionError)] = [
                ("Accept-Encoding", "gzip", .readTransport),
                ("Content-Length", "1", .readTransport),
                ("x-Http-Method-Override", "DELETE", .unsupported),
            ]
            for (name, value, reason) in invalid {
                workspace.requests[1].headers = [Field(name: name, value: value)]
                XCTAssertThrowsError(try headless(workspace), name) { error in
                    XCTAssertEqual(error as? ReviewedSessionError, reason)
                }
                do {
                    _ = try await desktop(workspace)
                    XCTFail("An unsupported later header allowed approval of the write: \(name)")
                } catch {
                    let hint = reason == .readTransport ? "Content-Length" : "method overrides"
                    XCTAssertTrue(error.localizedDescription.contains(hint))
                }
            }
            workspace.requests[1].headers = [Field(name: "Content-Length", value: "2")]
            let plan = try await desktop(workspace)
            XCTAssertEqual(plan.total, try headless(workspace).session.preview.steps.count)
        }
    }

    func testDesktopBodylessReadKeepsURLSessionEncodingSupport() async throws {
        var workspace = fixture()
        workspace.requests[1].headers = [Field(name: "Accept-Encoding", value: "gzip")]
        let plan = try await desktop(workspace)
        XCTAssertEqual(plan.total, 2)
        XCTAssertThrowsError(try headless(workspace)) { error in
            XCTAssertEqual(error as? ReviewedSessionError, .readTransport)
        }
    }

    func testDeferredAuthorizationStillRequiresLaterStaticInputsBeforeApproval() async throws {
        var workspace = linkedFixture()
        XCTAssertThrowsError(try headless(workspace)) { error in
            let missing = error as? MissingReviewedInput
            XCTAssertEqual(missing?.requestID, workspace.requests[1].id)
            XCTAssertEqual(missing?.location, "query")
            XCTAssertEqual(missing?.name, "region")
        }
        workspace.requests[1].credential = "SYNTHETIC"
        do {
            _ = try await desktop(workspace)
            XCTFail("The missing required query must block the entire desktop plan")
        } catch {
            XCTAssertEqual(error.localizedDescription, MissingReviewedInput.guidance)
        }
    }

    func testBothReviewsCheckTheFinalCredentialAgainstTheLaterContract() async throws {
        var workspace = linkedFixture()
        workspace.requests[1].parameters = [Field(name: "region", value: "west")]
        let plan = try headless(workspace).session
        XCTAssertEqual(plan.preview.steps.map(\.runtimeValidationDeferred), [false, true])
        XCTAssertEqual(plan.preview.steps.map(\.authenticationConfigured), [false, true])

        // The placeholder is longer than the contract allows. Only the final
        // Authorization header can establish whether the second step is valid.
        let invalid: [(String, ReviewedSessionError)] = [
            ("  ", .credentials), ("SYNTHETIC_TOO_LONG", .contract),
        ]
        for (value, failure) in invalid {
            workspace.requests[1].credential = value
            XCTAssertThrowsError(
                try plan.validateInputs(requests: workspace.requests, secrets: nil)
            ) { error in
                XCTAssertEqual(error as? ReviewedSessionError, failure)
            }
            do {
                _ = try await desktop(workspace)
                XCTFail("The later credential must be valid before approving the write")
            } catch {
                XCTAssertFalse(error.localizedDescription.contains("SYNTHETIC"))
                if failure == .contract {
                    XCTAssertEqual(error.localizedDescription, failure.guidance)
                } else {
                    XCTAssertTrue(error.localizedDescription.contains("credential"))
                }
            }
        }

        workspace.requests[1].credential = "SYNTHETIC"
        try plan.validateInputs(requests: workspace.requests, secrets: nil)
        let review = try await desktop(workspace)
        XCTAssertTrue(review.usesCredentials)
        // The two displays may omit or spell out the default HTTPS port.
        func authority(_ text: String?) throws -> CookieSessionOrigin {
            try XCTUnwrap(text.flatMap { URL(string: $0) }.flatMap(CookieSessionOrigin.init))
        }
        XCTAssertEqual(
            try review.stepOrigins.map { try authority($0) },
            try plan.preview.steps.map { try authority($0.origin) })
        XCTAssertFalse(review.steps.joined().contains("SYNTHETIC"))
    }
}
