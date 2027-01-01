import XCTest

@testable import RillCore

@MainActor final class APIDefinitionTests: XCTestCase {
    func testSwaggerMultiQueryValidatesTheWholeArray() throws {
        let source = """
            swagger: '2.0'
            host: pets.example.test
            paths:
              /pets:
                get:
                  parameters:
                    - name: status
                      in: query
                      type: array
                      required: true
                      collectionFormat: multi
                      maxItems: 2
                      items: {type: string, enum: [available, pending]}
                  responses: {'200': {description: OK}}
            """
        let api = try APIDefinitionLoader.parse(Data(source.utf8), location: "pets.yaml")
        let context = try APIContractContext(
            root: JSONValueParser(api.source.snapshot).parse(), operationKey: "GET /pets")
        func accepted(_ query: String) throws -> Bool {
            let request = URLRequest(
                url: try XCTUnwrap(URL(string: "https://pets.example.test/pets?" + query)))
            return try context.requestChecks(request).allSatisfy(\.passed)
        }
        XCTAssertTrue(try accepted("status=available&status=pending"))
        XCTAssertFalse(try accepted("status=available&status=invalid"))
        XCTAssertFalse(try accepted("status=available&status=pending&status=available"))
        XCTAssertFalse(try accepted("status=available,pending"))
        XCTAssertFalse(try accepted("other=available"))
    }

    func testSwaggerTransportAndResponseHints() throws {
        func parse(_ schemes: [String]) throws -> APIDefinition {
            let spec: [String: Any] = [
                "swagger": "2.0", "info": ["title": "Pets", "version": "1"],
                "host": "pets.example.test", "basePath": "/v2", "schemes": schemes,
                "paths": [
                    "/pet": [
                        "post": ["responses": ["405": ["description": "Invalid input"]]],
                        "get": [
                            "responses": [
                                "404": ["description": "Missing"], "200": ["description": "OK"],
                            ]
                        ],
                    ]
                ],
            ]
            return try APIDefinitionLoader.parse(
                JSONSerialization.data(withJSONObject: spec),
                location: "https://pets.example.test/v2/swagger.json")
        }
        let api = try parse(["http", "https"])
        let post = try XCTUnwrap(api.operations.first { $0.key == "POST /pet" })
        XCTAssertEqual(
            post.servers, ["https://pets.example.test/v2", "http://pets.example.test/v2"])
        XCTAssertEqual(post.soleResponseCode, 405)
        XCTAssertTrue(post.request.expectedStatus.isEmpty)
        let get = try XCTUnwrap(api.operations.first { $0.key == "GET /pet" })
        XCTAssertNil(get.soleResponseCode)
        XCTAssertEqual(get.request.expectedStatus, "200")
        var setup = APIRequestSetup(post)
        XCTAssertEqual(try setup.destination(), "https://pets.example.test/v2/pet")
        setup.authProfileID = UUID()
        setup.tlsProfileID = UUID()
        setup.server = post.servers[1]
        XCTAssertNil(setup.authProfileID)
        XCTAssertNil(setup.tlsProfileID)
        XCTAssertEqual(try setup.destination(), "http://pets.example.test/v2/pet")
        XCTAssertTrue(
            try parse(["http"]).operations.allSatisfy {
                $0.servers == ["http://pets.example.test/v2"]
            })
    }

    func definition(
        server: String = "https://example.test", responseType: String = "string",
        summary: String = "Get pet"
    ) throws -> APIDefinition {
        let value: [String: Any] = [
            "openapi": "3.1.1", "info": ["title": "Pets"], "servers": [["url": server]],
            "paths": [
                "/pets/{id}": [
                    "get": [
                        "summary": summary, "tags": ["pets"],
                        "parameters": [
                            [
                                "name": "id", "in": "path", "required": true,
                                "schema": ["type": "integer", "default": 3],
                            ],
                            [
                                "name": "filter", "in": "query", "required": true,
                                "schema": ["type": "string", "default": "ok"],
                            ],
                        ],
                        "responses": [
                            "200": [
                                "description": "ok",
                                "content": [
                                    "application/json": [
                                        "schema": ["type": responseType], "example": "pet",
                                    ]
                                ],
                            ]
                        ],
                    ]
                ]
            ],
        ]
        return try APIDefinitionLoader.parse(
            JSONSerialization.data(withJSONObject: value), location: "pets.json")
    }
    func testGenerationAndRefreshPreviewPreserveLocalEditsAndIdentity() throws {
        let original = try definition()
        XCTAssertEqual(original.operations[0].request.url, "https://example.test/pets/3")
        XCTAssertEqual(original.operations[0].request.expectedStatus, "200")
        let imported = try APIImportPlan(original, current: Workspace()).applying(to: Workspace())
        XCTAssertEqual(imported.requests.count, 1)
        XCTAssertEqual(imported.apiDefinitions?.count, 1)
        let id = imported.requests[0].id
        let identical = try APIImportPlan(
            original, current: imported, refreshing: original.source.id)
        XCTAssertEqual(identical.changes[0].state, .unchanged)
        XCTAssertEqual(try identical.applying(to: imported).requests[0].id, id)
        let changed = try definition(summary: "Updated pet")
        let refresh = try APIImportPlan(changed, current: imported, refreshing: original.source.id)
        XCTAssertEqual(refresh.changes[0].state, .changed)
        XCTAssertEqual(try refresh.applying(to: imported).requests[0].id, id)
        var edited = imported
        edited.requests[0].bodyContains = "local"
        let preserved = try APIImportPlan(changed, current: edited, refreshing: original.source.id)
        XCTAssertEqual(preserved.changes[0].state, .locallyEdited)
        XCTAssertEqual(try preserved.applying(to: edited).requests[0].bodyContains, "local")
        XCTAssertThrowsError(try refresh.applying(to: edited))
        let config = try APIImportPlan(
            definition(server: "https://other.test"), current: imported,
            refreshing: original.source.id)
        XCTAssertEqual(config.changes[0].state, .configurationOnly)
    }
    func testReviewedChangesProduceLinkedExamplesAndReplayableContracts() async throws {
        let original = try definition()
        var workspace = try APIImportPlan(original, current: Workspace()).applying(to: Workspace())
        XCTAssertThrowsError(
            try APIImportPlan(original, current: workspace, refreshing: original.source.id)
                .impactedExamples())
        workspace.requests[0].bodyContains = "PRIVATE_LOCAL_EDIT"
        let review = try APIImportPlan(
            definition(summary: "Updated"), current: workspace, refreshing: original.source.id)
        let examples = try review.impactedExamples()
        XCTAssertEqual(examples.requests[0].id, workspace.requests[0].id)
        XCTAssertFalse(
            String(decoding: try WorkspaceFile.encode(examples), as: UTF8.self).contains(
                "PRIVATE_LOCAL_EDIT"))
        let mocks = try review.impactedMocks()
        XCTAssertEqual(mocks.routes.first?.origin?.sourceID, original.source.id)
        let server = MockServer()
        let base = try await server.start(routes: mocks.routes)
        var request = examples.requests[0]
        request.url = base.absoluteString + "/pets/3"
        let result = try await WorkflowEngine.execute(
            request, variables: [:], definitions: examples.apiDefinitions ?? [])
        await server.stop()
        XCTAssertTrue(result.passed)
    }
    func testYAMLBlocksAliasesSwaggerAndRejectedMergePrecision() throws {
        let yaml = """
            openapi: 3.0.4
            info: {title: YAML}
            servers: [{url: 'https://example.test'}]
            components:
              schemas:
                Text: &text
                  type: string
                  description: >
                    folded
                    text
            paths:
              /hello:
                post:
                  requestBody:
                    content:
                      application/json:
                        schema: *text
                        example: |
                          hello
                          world
                  responses:
                    '200': {description: ok}
            """
        let parsed = try APIDefinitionLoader.parse(Data(yaml.utf8), location: "api.yaml")
        XCTAssertTrue(parsed.operations[0].request.body.contains("hello\\nworld"))
        let swagger =
            ##"{"swagger":"2.0","info":{"title":"old"},"host":"example.test","basePath":"/v1","paths":{"/hello":{"get":{"responses":{"200":{"schema":{"type":"string"}}}}}}}"##
        XCTAssertEqual(
            try APIDefinitionLoader.parse(Data(swagger.utf8), location: "old.json").operations[0]
                .request.url, "https://example.test/v1/hello")
        XCTAssertThrowsError(
            try APIDefinitionLoader.parse(
                Data((yaml + "bad: {<<: *text}\n").utf8), location: "bad.yaml"))
        XCTAssertThrowsError(
            try APIDefinitionLoader.parse(
                Data((yaml + "number: 0.10000000000000001\n").utf8), location: "bad.yaml"))
    }
    func testRequestAndResponseContractsFailOnMissingOrUnsupportedValues() throws {
        let api = try definition()
        let link = APIRequestLink(
            sourceID: api.source.id, operationKey: api.operations[0].key, baseline: Data())
        let context = try XCTUnwrap(APIContractContext(link, definitions: [api.source]))
        let prepared = try RequestEngine.prepare(api.operations[0].request, environment: nil)
        XCTAssertTrue(try context.requestChecks(prepared).allSatisfy(\.passed))
        var missing = prepared
        missing.url = URL(string: "https://example.test/pets/3")
        XCTAssertFalse(try context.requestChecks(missing).allSatisfy(\.passed))
        var response = Exchange(
            requestID: UUID(), requestName: "sample", method: .GET, url: "https://example.test",
            status: 200, duration: 0,
            headers: [Field(name: "Content-Type", value: "application/json")],
            body: Data(#""pet""#.utf8), checks: [])
        XCTAssertTrue(context.responseChecks(response).allSatisfy(\.passed))
        response.body = Data("123".utf8)
        XCTAssertFalse(context.responseChecks(response).allSatisfy(\.passed))
        response.body = Data(#""pet""#.utf8)
        response.headers = []
        XCTAssertFalse(context.responseChecks(response).allSatisfy(\.passed))
        response.status = 500
        XCTAssertFalse(context.responseChecks(response).allSatisfy(\.passed))
    }
    func testNativeImportRemapsDefinitionLinksAndMarksBaselineForReview() throws {
        let api = try definition()
        let imported = try APIImportPlan(api, current: Workspace()).applying(to: Workspace())
        let remapped = try WorkspaceImport.merging(imported, into: Workspace())
        XCTAssertNotEqual(remapped.apiDefinitions?[0].id, imported.apiDefinitions?[0].id)
        XCTAssertEqual(remapped.requests[0].apiLink?.sourceID, remapped.apiDefinitions?[0].id)
        XCTAssertNoThrow(try WorkspaceFile.encode(remapped))
    }
    func testMockServerRoutesStopRestartAndContractWorkflow() async throws {
        let api = try definition()
        let routes = try DefinitionMocks.routes(api)
        XCTAssertEqual(routes[0].body, #""pet""#)
        let server = MockServer()
        let base = try await server.start(routes: routes)
        var request = api.operations[0].request
        request.url = base.absoluteString + "/pets/3"
        request.apiLink = APIRequestLink(
            sourceID: api.source.id, operationKey: api.operations[0].key, baseline: Data())
        let result = try await WorkflowEngine.execute(
            request, variables: [:], definitions: [api.source])
        XCTAssertTrue(result.passed)
        let other = MockServer()
        do {
            _ = try await other.start(routes: routes, port: UInt16(base.port!))
            XCTFail("Port conflict must fail")
        } catch {}
        await other.stop()
        await server.stop()
        let restarted = try await server.start(routes: routes)
        XCTAssertNotNil(restarted.port)
        await server.stop()
    }
    func testSeededMockSamplesPreserveExplicitValuesAndServePortableProject() async throws {
        let source = Data(
            """
            {
              "openapi":"3.1.1","info":{"title":"Seeded fixture"},
              "paths":{
                "/sample":{"get":{"responses":{"200":{"content":{"application/json":{"schema":{
                  "type":"object","properties":{
                    "uuid":{"type":"string","format":"uuid"},
                    "email":{"type":"string","format":"email"},
                    "number":{"type":"integer","minimum":-20,"maximum":-10},
                    "choice":{"type":"string","enum":["first","second","third"]},
                    "enabled":{"type":"boolean"},
                    "fixed":{"type":"integer","default":12}
                  }
                }}}}}}},
                "/explicit":{"get":{"responses":{"200":{"content":{"application/json":{
                  "example":{"message":"explicit"},"schema":{"type":"string"}
                }}}}}}
              }
            }
            """.utf8)
        let first = try MockProjectFile.encode(DefinitionMocks.project(from: source, seed: 42))
        XCTAssertEqual(
            first, try MockProjectFile.encode(DefinitionMocks.project(from: source, seed: 42)))
        let project = try MockProjectFile.decode(first)
        let different = try DefinitionMocks.project(from: source, seed: 43)
        XCTAssertEqual(project.routes.first?.body, #"{"message":"explicit"}"#)
        XCTAssertEqual(project.routes.first?.body, different.routes.first?.body)
        XCTAssertEqual(project.routes.first?.origin, different.routes.first?.origin)
        XCTAssertNotEqual(project.routes.last?.body, different.routes.last?.body)
        let server = MockServer()
        let base = try await server.start(routes: project.routes)
        var request = RequestDraft()
        request.url = base.absoluteString + "/sample"
        let exchange = try await RequestEngine.execute(request, environment: nil)
        await server.stop()
        XCTAssertEqual(exchange.status, 200)
        let body = try XCTUnwrap(
            JSONSerialization.jsonObject(with: exchange.body) as? [String: Any])
        let uuid = try XCTUnwrap(body["uuid"] as? String)
        XCTAssertNotNil(UUID(uuidString: uuid))
        XCTAssertTrue((body["email"] as? String)?.hasSuffix("@example.test") == true)
        XCTAssertTrue((-20 ... -10).contains(try XCTUnwrap(body["number"] as? Int)))
        XCTAssertTrue(
            ["first", "second", "third"].contains(try XCTUnwrap(body["choice"] as? String)))
        XCTAssertNotNil(body["enabled"] as? Bool)
        XCTAssertEqual(body["fixed"] as? Int, 12)
    }
    func testPassiveInspectionAndExplicitBoundedProbes() async throws {
        var response = Exchange(
            requestID: UUID(), requestName: "name", method: .GET, url: "https://example.test",
            status: 200, duration: 0,
            headers: [
                Field(name: "Content-Type", value: "text/html"),
                Field(name: "Access-Control-Allow-Origin", value: "*"),
                Field(name: "Access-Control-Allow-Credentials", value: "true"),
            ], body: Data(), checks: [])
        let findings = SecurityInspection.passive(response)
        XCTAssertTrue(
            Set(findings.map(\.rule)).isSuperset(of: ["hsts", "csp", "sniffing", "cors"]))
        response.headers += [
            Field(name: "Strict-Transport-Security", value: "max-age=31536000"),
            Field(name: "Content-Security-Policy", value: "default-src 'none'"),
            Field(name: "X-Content-Type-Options", value: "nosniff"),
        ]
        XCTAssertFalse(
            SecurityInspection.passive(response).contains {
                ["hsts", "csp", "sniffing"].contains($0.rule)
            })
        guard let base = ProcessInfo.processInfo.environment["RILL_TEST_BASE_URL"] else {
            throw XCTSkip("Loopback required")
        }
        let reflected = try await ActiveProbes.run(
            url: base + "/echo?value=original", method: .GET, kind: .reflection, queryName: "value")
        XCTAssertEqual(reflected.statuses, [200])
        XCTAssertTrue(reflected.findings.contains { $0.rule == "reflection" })
        let rate = try await ActiveProbes.run(
            url: base + "/json", method: .GET, kind: .rate, queryName: "", count: 2)
        XCTAssertEqual(rate.statuses.count, 2)
        do {
            _ = try await ActiveProbes.run(
                url: base, method: .POST, kind: .rate, queryName: "", count: 11)
            XCTFail("Unsafe method/count must reject")
        } catch {}
    }
    func testDefinitionApplyIsAtomicMetadataOnlyAndRejectsStaleRevision() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("workspace.json")
        let credentials = TestCredentials()
        let session = WorkspaceSession(url: url, credentials: credentials)
        let current = try await session.open()
        let api = try definition()
        let plan = try APIImportPlan(api, current: current)
        credentials.failures(write: true)
        let applied = try await session.applyAPIPlan(plan, current: current)
        XCTAssertEqual(credentials.count, 0)
        let reopened = try await WorkspaceSession(url: url, credentials: credentials).open()
        XCTAssertEqual(reopened.apiDefinitions, applied.apiDefinitions)
        XCTAssertEqual(reopened.requests.last?.apiLink, applied.requests.last?.apiLink)
        let stale = try APIImportPlan(api, current: applied, refreshing: api.source.id)
        let external = WorkspaceSession(url: url, credentials: credentials)
        var other = try await external.open()
        other.collections.append(RequestCollection(name: "external"))
        try await external.save(other)
        do {
            _ = try await session.applyAPIPlan(stale, current: applied)
            XCTFail("Stale revision must reject")
        } catch { XCTAssertEqual(error as? WorkspaceError, .conflict) }
    }
    func testRemovedEditedOperationsDetachAndAdversarialSamplesStayBounded() throws {
        let api = try definition()
        let current = try APIImportPlan(api, current: Workspace()).applying(to: Workspace())
        let empty = try APIDefinitionLoader.parse(
            Data(##"{"openapi":"3.1.1","info":{"title":"Pets"},"paths":{}}"##.utf8),
            location: "empty.json")
        let removed = try APIImportPlan(empty, current: current, refreshing: api.source.id)
            .applying(to: current)
        XCTAssertTrue(removed.requests.isEmpty)
        var edited = current
        edited.requests[0].name = "local"
        let preserved = try APIImportPlan(empty, current: edited, refreshing: api.source.id)
            .applying(to: edited)
        XCTAssertEqual(preserved.requests[0].name, "local")
        XCTAssertNil(preserved.requests[0].apiLink)
        var definitions: [String: Any] = [
            "Leaf": ["type": "string", "example": String(repeating: "x", count: 100_000)]
        ]
        for index in 0..<10 {
            definitions["N\(index)"] = [
                "type": "object",
                "properties": [
                    "a": ["$ref": "#/definitions/" + (index == 0 ? "Leaf" : "N\(index - 1)")],
                    "b": ["$ref": "#/definitions/" + (index == 0 ? "Leaf" : "N\(index - 1)")],
                ],
            ]
        }
        let root = try JSONValueParser(
            JSONSerialization.data(withJSONObject: ["definitions": definitions])
        ).parse()
        XCTAssertThrowsError(try APISamples.value(root.pointer("#/definitions/N9"), root: root))
    }
    func testMockRouteCodecValidationAndProbesNeverFollowRedirects() async throws {
        var redirect = MockRoute()
        redirect.path = "/redirect"
        redirect.status = 302
        redirect.headers = [Field(name: "Location", value: "/final")]
        redirect.body = ""
        var final = MockRoute()
        final.path = "/final"
        XCTAssertEqual(try MockRouteFile.decode(MockRouteFile.encode([redirect, final])).count, 2)
        for raw in [
            ##"[{"method":"GET","path":"/","status":200.5,"body":""}]"##,
            ##"[{"method":"GET","path":"/","status":200,"body":"","headers":{"Content-Length":"8"}}]"##,
        ] { XCTAssertThrowsError(try MockRouteFile.decode(Data(raw.utf8))) }
        let server = MockServer()
        let base = try await server.start(routes: [redirect, final])
        let report = try await ActiveProbes.run(
            url: base.absoluteString + "/redirect", method: .GET, kind: .rate, queryName: "",
            count: 2)
        XCTAssertEqual(report.statuses, [302, 302])
        await server.stop()
    }

}
