import XCTest

@testable import RillCore

@MainActor final class APISpecLocationTests: XCTestCase {
    func testSwaggerUploadDoesNotBlockOtherOperationsOrReadLocalFiles() async throws {
        let document = Data(
            """
            swagger: '2.0'
            info: {title: Sample, version: '1'}
            host: api.test
            basePath: /v2
            paths:
              /photos:
                get:
                  parameters:
                    - {name: state, in: query, type: array, collectionFormat: multi, items: {type: string, default: ready}}
                  responses: {'200': {description: OK}}
                post:
                  consumes: [multipart/form-data]
                  parameters:
                    - {in: formData, name: caption, type: string, default: hello}
                    - {in: formData, name: photo, type: file, default: /private/test}
                    - {in: formData, name: attachment, type: file, required: true}
                  responses: {'200': {description: OK}}
            """.utf8)
        let file = try APIDefinitionLoader.parse(document, location: "sample.yaml")
        XCTAssertEqual(file.operations.count, 2)
        for input in ["https://api.test/v2/", "https://api.test/v2/swagger.json"] {
            let spec = try await APISpecLocation(input).resolve { request in
                request.url == "https://api.test/v2/swagger.json" ? (200, document) : (404, Data())
            }
            XCTAssertEqual(spec.operations.map(\.key), file.operations.map(\.key))
            let workspace = Workspace()
            let requests = try APIImportPlan(spec, current: workspace).applying(to: workspace)
                .requests
            let list = try XCTUnwrap(requests.first { $0.method == .GET })
            XCTAssertEqual(list.parameters.first?.value, "ready")
            let upload = try XCTUnwrap(requests.first { $0.method == .POST })
            XCTAssertEqual(upload.bodyMode, .multipart)
            let parts = try XCTUnwrap(upload.multipartParts)
            XCTAssertEqual(parts.map(\.name), ["caption", "photo", "attachment"])
            XCTAssertEqual(parts.map(\.kind), [.text, .file, .file])
            XCTAssertEqual(parts.map(\.value), ["hello", "", ""])
            XCTAssertEqual(parts.map(\.enabled), [true, false, true])
            XCTAssertTrue(parts.allSatisfy { $0.file == nil })
            XCTAssertThrowsError(try UploadBody.validate(upload, environment: nil, secrets: nil))
        }
    }

    func testAddressHintsAndScope() throws {
        XCTAssertEqual(
            try APISpecLocation("localhost:8080").urls.first, "http://localhost:8080/openapi.json")
        XCTAssertEqual(try APISpecLocation("[::1]:9090/").origin, "http://[::1]:9090")
        let docs = try APISpecLocation(" apps.example.test/orders/swagger-ui/index.html#/list ")
        XCTAssertTrue(docs.searches)
        XCTAssertTrue(docs.urls.allSatisfy { $0.hasPrefix("https://apps.example.test/orders/") })
        XCTAssertTrue(docs.urls.contains("https://apps.example.test/orders/q/openapi"))
        XCTAssertEqual(
            try APISpecLocation("https://host.test/team/spec").urls, ["https://host.test/team/spec"]
        )
        XCTAssertFalse(try APISpecLocation("https://host.test/", mode: .document).searches)
        XCTAssertTrue(try APISpecLocation("https://host.test/team", mode: .application).searches)
        for text in [
            "", "file:///tmp/spec", "ftp://example.test", "https://user:password@host.test",
            "https://host.test/doc?token=value", "https://{{host}}/spec", "localhost:65536",
            "not a URL",
        ] {
            XCTAssertThrowsError(try APISpecLocation(text), text)
        }
    }

    func testLookupIgnoresHTMLAndRedirectsWithoutLeavingTheApplication() async throws {
        let plan = try APISpecLocation("https://service.test/")
        let api = try await plan.resolve { request in
            XCTAssertNil(request.authProfileID)
            XCTAssertNil(request.tlsProfileID)
            XCTAssertEqual(request.method, .GET)
            switch request.url {
            case plan.urls[0]: return (302, Data())
            case plan.urls[1]: return (200, Data("<html>Sign in</html>".utf8))
            case plan.urls[2]: return (200, Data("openapi: 3.0.0\npaths: {}".utf8))
            default:
                XCTFail("Stop after the first spec")
                return (404, Data())
            }
        }
        XCTAssertEqual(api.source.location, plan.urls[2])
        for status in [401, 403, 429, 503] {
            do {
                _ = try await plan.resolve { request in
                    XCTAssertEqual(request.url, plan.urls.first)
                    return (status, Data())
                }
                XCTFail("Access failure must stop lookup")
            } catch let error as APISpecLocation.Problem {
                XCTAssertEqual(
                    error, status < 429 ? .protectedDocument(plan.urls[0]) : .status(status))
            }
        }
    }

    func testRejectsUnsafeProfileCombinationsBeforeAccess() async throws {
        var identity = TLSProfile()
        identity.requiresClientIdentity = true
        var unsafe = TLSProfile()
        unsafe.mode = .insecure
        let app = try APISpecLocation("https://app.test")
        let plain = try APISpecLocation("http://app.test/spec")
        let doc = try APISpecLocation("https://app.test/spec")
        let profile = AuthenticationProfile()
        let cases: [(APISpecLocation, AuthenticationProfile?, TLSProfile?)] = [
            (app, profile, nil), (app, nil, identity), (plain, profile, nil),
            (plain, nil, identity), (doc, nil, unsafe),
        ]
        for (plan, profile, tls) in cases {
            do {
                _ = try await plan.resolve(profile: profile, tls: tls) { _ in
                    XCTFail("Must not connect")
                    return (200, Data())
                }
                XCTFail("Must reject setup")
            } catch let error as APISpecLocation.Problem {
                XCTAssertEqual(error, .permission)
            }
        }
    }

    func testPrivateSpecAndSeparateAPITokenOnTrustedLoopback() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["RILL_TEST_TLS_URL"], let dir = env["RILL_TEST_TLS_DIR"] else {
            throw XCTSkip("TLS fixture required")
        }
        var tls = TLSProfile()
        tls.mode = .custom
        tls.includeSystemRoots = false
        tls.anchors = [
            try TLSProfiles.certificateData(Data(contentsOf: URL(fileURLWithPath: dir + "/ca.pem")))
        ]
        var read = AuthenticationProfile()
        read.secretName = "docs"
        var call = AuthenticationProfile()
        call.name = "API"
        call.secretName = "api"
        let secrets = NamedSecretResolver(
            catalog: [],
            processEnvironment: [
                "RILL_SECRET_DOCS": "fixture-download-only",
                "RILL_SECRET_API": "fixture-issued-token",
            ])
        let location = try APISpecLocation(url + "/private/spec")
        do {
            _ = try await location.fetch(tls: tls)
            XCTFail("The spec is protected")
        } catch let error as APISpecLocation.Problem {
            XCTAssertEqual(error, .protectedDocument(location.urls[0]))
        }
        do {
            _ = try await APISpecLocation(url + "/redirect-cross").fetch(
                profile: read, tls: tls, secrets: secrets)
            XCTFail("Do not redirect")
        } catch let error as APISpecLocation.Problem { XCTAssertEqual(error, .redirect) }
        let api = try await location.fetch(profile: read, tls: tls, secrets: secrets)
        let op = try XCTUnwrap(api.operations.first)
        XCTAssertNil(op.request.authProfileID)
        XCTAssertNil(op.request.tlsProfileID)
        var setup = APIRequestSetup(op)
        setup.authProfileID = call.id
        setup.tlsProfileID = tls.id
        var current = Workspace()
        current.authProfiles = [call]
        current.tlsProfiles = [tls]
        let sample = try api.preparedExample(setup, profiles: [call], tlsProfiles: [tls])
            .exampleImport(for: op.key)
        let workspace = try APIImportPlan(sample, current: current).applying(to: current)
        let request = try XCTUnwrap(workspace.requests.first)
        XCTAssertEqual(request.url, url + "/oauth/protected")
        XCTAssertTrue(request.credential.isEmpty)
        let exchange = try await RequestEngine.execute(
            request, environment: nil, profiles: [call], secrets: secrets, tlsProfiles: [tls],
            definitions: workspace.apiDefinitions ?? [])
        XCTAssertEqual(exchange.status, 200)
        XCTAssertTrue(
            exchange.checks.contains { $0.title == "Contract response schema" && $0.passed })
        XCTAssertTrue(exchange.checks.allSatisfy(\.passed))
    }

    func testLoopbackApplicationWithPrefix() async throws {
        guard let base = ProcessInfo.processInfo.environment["RILL_TEST_BASE_URL"] else {
            throw XCTSkip("HTTP fixture required")
        }
        let api = try await APISpecLocation(base + "/app/", mode: .application).fetch()
        XCTAssertEqual(api.source.location, base + "/app/v3/api-docs")
        XCTAssertEqual(api.operations.first?.request.url, base + "/json")
    }

    func testConfigureServerPathExampleAndPreserveOnRefresh() throws {
        let data = Data(
            """
            openapi: 3.0.1
            servers:
              - url: /v1
              - url: https://test.example.test/v1
            paths:
              /orders/{id}:
                post:
                  parameters:
                    - {name: id, in: path, required: true, schema: {type: string}, example: abc}
                  requestBody:
                    content:
                      application/json:
                        examples:
                          first: {value: {quantity: 1}}
                          second: {value: {quantity: 2}}
                          external: {externalValue: 'https://other.test/private'}
                  responses:
                    '200': {description: Success}
            """.utf8)
        let api = try APIDefinitionLoader.parse(data, location: "orders.yaml")
        let op = try XCTUnwrap(api.operations.first)
        XCTAssertEqual(op.servers, ["{{base_url}}/v1", "https://test.example.test/v1"])
        XCTAssertEqual(op.examples.keys.sorted(), ["first", "second"])
        var setup = APIRequestSetup(op)
        XCTAssertThrowsError(try setup.destination())
        setup.server = "localhost:8090"
        XCTAssertEqual(try setup.destination(), "http://localhost:8090/v1/orders/abc")
        setup.authProfileID = UUID()
        setup.tlsProfileID = UUID()
        setup.server = op.servers[1]
        XCTAssertNil(setup.authProfileID)
        XCTAssertNil(setup.tlsProfileID)
        setup.pathValues["id"] = "42/3"
        setup.body = try XCTUnwrap(op.examples["second"])
        let one = try api.preparedExample(setup).exampleImport(for: op.key)
        let workspace = try APIImportPlan(one, current: Workspace()).applying(to: Workspace())
        let imported = try XCTUnwrap(workspace.requests.first)
        XCTAssertEqual(imported.url, "https://test.example.test/v1/orders/42%2F3")
        XCTAssertEqual(imported.body, setup.body)
        let refresh = try APIImportPlan(api, current: workspace, refreshing: one.source.id)
        XCTAssertEqual(refresh.changes.first?.state, .locallyEdited)
        XCTAssertEqual(try refresh.applying(to: workspace).requests.first, imported)
    }
    func testResponseFailureExplainsDeclaredTypesWithoutDynamicKeysOrValues() throws {
        let json = """
            {"openapi":"3.1.0","paths":{"/orders":{"get":{"responses":{"200":{"content":{"application/json":{"schema":{
              "type":"object","properties":{"accessToken":{"type":"integer"},"rows":{"type":"array","items":{"type":"object","properties":{"count":{"type":"integer"}}}}},
              "additionalProperties":{"type":"number"}
            }}}}}}}}}
            """
        let api = try APIDefinitionLoader.parse(Data(json.utf8), location: "test.json")
        let context = try APIContractContext(
            root: JSONValueParser(api.source.snapshot).parse(), operationKey: "GET /orders")
        func check(_ body: String, hint: String? = nil) throws {
            var response = Exchange(
                requestID: UUID(), requestName: "request", method: .GET,
                url: "https://test.invalid", status: 200, duration: 0,
                headers: [Field(name: "Content-Type", value: "application/json")],
                body: Data(body.utf8), checks: [])
            let result = try api.checkOperation("GET /orders", response: response)
            XCTAssertFalse(result.passed)
            XCTAssertEqual(
                result.checks.last?.title,
                "Contract response schema" + (hint.map { " · " + $0 } ?? ""))
            let trace = AttemptTrace()
            response.checks = context.responseChecks(response, trace: trace)
            let evidence = try XCTUnwrap(
                trace.standalone(response, request: XCTUnwrap(api.operations.first?.request)))
            XCTAssertEqual(evidence.finding.summary.contains("Response type mismatch"), hint != nil)
            if let hint { XCTAssertTrue(evidence.finding.summary.contains(hint)) }
            let report = String(decoding: try JSONEncoder().encode(evidence), as: UTF8.self)
            XCTAssertFalse(report.contains("PRIVATE"))
            XCTAssertFalse(report.contains("accessToken"))
        }
        try check(#"{"rows":[{"count":"PRIVATE"}]}"#, hint: "rows[0].count expected integer")
        try check(#"{"DYNAMIC_PRIVATE":"PRIVATE"}"#)
        try check(#"{"accessToken":"PRIVATE"}"#)
    }
}
