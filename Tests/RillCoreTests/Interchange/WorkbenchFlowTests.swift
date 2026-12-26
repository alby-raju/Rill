import XCTest

@testable import RillCore

final class WorkbenchFlowTests: XCTestCase {
    func testPreviewResolvesTemplatesMasksAndDefersSecretsAndUploads() throws {
        var request = RequestDraft()
        request.url = "{{base}}/lookup?account=private"
        request.headers = [
            Field(name: "X-Custom", value: "other-private"),
            Field(name: "Authorization", value: "Bearer {{secret:key}}"),
        ]
        request.parameters = [Field(name: "q", value: "{{secret:query}}")]
        request.method = .POST
        request.bodyMode = .binary
        let result = try RequestEngine.preview(
            request, environment: WorkflowEngine.environment(["base": "https://example.test"]))
        XCTAssertTrue(result.deferredUpload)
        XCTAssertTrue(result.deferredSecrets)
        XCTAssertTrue(result.summary.url.hasPrefix("https://example.test/lookup?account="))
        XCTAssertTrue(result.summary.url.contains("&q="))
        XCTAssertFalse(
            String(decoding: try JSONEncoder().encode(result.summary), as: UTF8.self).contains(
                "private"))
        XCTAssertThrowsError(try RequestEngine.preview(request, environment: nil))
    }
    func testTestCopyDoesNotReplaceDraftOrStoreCapturedData() throws {
        var request = RequestDraft()
        request.url = "https://example.test"
        request.expectedStatus = "200"
        var assertion = ResponseAssertion()
        assertion.kind = .headerExists
        assertion.selector = "Content-Type"
        request.assertions = [ResponseAssertion(), assertion]
        let exchange = Exchange(
            requestID: request.id, requestName: "Example", method: .GET, url: request.url,
            status: 201, duration: 0.01, headers: [Field(name: "Set-Cookie", value: "private")],
            body: Data("private".utf8), checks: [])
        let result = try request.testCopy(from: exchange)
        XCTAssertNotEqual(result.id, request.id)
        XCTAssertEqual(result.expectedStatus, "201")
        XCTAssertEqual(result.assertions, [assertion])
        XCTAssertEqual(request.expectedStatus, "200")
        XCTAssertFalse(
            String(decoding: try JSONEncoder().encode(result), as: UTF8.self).contains("private"))
        XCTAssertThrowsError(try result.testCopy(from: exchange))
    }
    func testDesktopWorkspaceSelectionAndSchemaShapes() throws {
        var workspace = Workspace()
        let group = RequestCollection(name: "Team")
        workspace.collections = [group]
        var one = RequestDraft(collectionID: group.id)
        one.name = "Same"
        one.url = "https://example.test/one"
        one.method = .POST
        one.auth = .bearer
        one.credential = "PRIVATE_BEARER"
        one.headers = [Field(name: "Cookie", value: "PRIVATE_COOKIE")]
        one.bodyMode = .form
        one.formFields = [Field(name: "page", value: "two")]
        var two = RequestDraft(collectionID: group.id)
        two.name = one.name
        two.url = "https://example.test/two"
        two.method = .POST
        two.graphql = GraphQLConfiguration()
        var env = Environment(name: "Test")
        // An environment with the same UUID as a request must remain independently selectable.
        env.id = one.id
        env.variables = [
            Field(name: "base", value: "https://example.test"),
            Field(name: "api_key", value: "PRIVATE_KEY"),
        ]
        workspace.requests = [one, two]
        workspace.environments = [env]
        two.url += "/edited"
        let document = HTTPieDesktopDocument(workspace: workspace, drafts: [two])
        let ids = document.rows.map(\.id)
        XCTAssertThrowsError(try document.encoded([]))
        XCTAssertThrowsError(try document.encoded(["unknown"]))
        for (name, selection) in [
            ("workspace", ids), ("environment", [ids[2]]), ("request", [ids[0]]),
            ("collection", Array(ids.prefix(2))),
        ] {
            let data = try document.encoded(Set(selection))
            let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual((root["meta"] as? [String: String])?["contentType"], name)
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("PRIVATE_"))
            let imported = try HTTPieDesktopImporter.parse(data)
            XCTAssertEqual(
                imported.workspace.requests.count, selection.filter { $0 != ids[2] }.count)
            XCTAssertEqual(
                imported.workspace.environments.count, selection.contains(ids[2]) ? 1 : 0)
        }
        let reader = try HTTPieDesktopDocument(data: document.encoded(Set(ids)))
        let imported = try reader.imported([reader.rows[1].id])
        XCTAssertEqual(imported.workspace.requests.map(\.url), [two.url])
        XCTAssertEqual(imported.workspace.requests.first?.graphql, two.graphql)
        XCTAssertTrue(imported.workspace.environments.isEmpty)
        XCTAssertTrue(imported.secretValues.isEmpty)
        XCTAssertTrue(imported.workspace.namedSecrets?.isEmpty ?? true)
        XCTAssertTrue(try reader.imported([reader.rows[2].id]).workspace.collections.isEmpty)
    }
    func testUnselectedUnsupportedRequestDoesNotBlockOrBringInCredentials() throws {
        let input = Data(
            #"{"meta":{"format":"httpie","version":"1.0.0","contentType":"collection"},"entry":{"name":"A","auth":{"type":"none"},"requests":[{"name":"bad","body":{"type":"unknown"}},{"name":"good","url":"https://example.test","method":"GET","auth":{"type":"none"},"queryParams":[],"pathParams":[],"headers":[],"body":{"type":"none"}}]}}"#
                .utf8)
        let source = try HTTPieDesktopDocument(data: input)
        XCTAssertThrowsError(try source.imported([source.rows[0].id]))
        XCTAssertEqual(
            try source.imported([source.rows[1].id]).workspace.requests.map(\.name), ["good"])
    }
}
