import XCTest

@testable import RillCore

@MainActor final class ReviewedSessionPlanTests: XCTestCase {
    private func request(_ url: String, _ method: HTTPMethod = .GET) -> RequestDraft {
        var request = RequestDraft()
        request.method = method
        request.url = url
        request.expectedStatus = "200"
        return request
    }

    private func tokenWorkflow(_ origin: String) -> [RequestDraft] {
        var login = request(origin + "/login", .POST)
        var capture = ResponseExtraction()
        capture.selector = "$.access_token"
        login.extractions = [capture]
        var orders = request(origin + "/orders")
        orders.headers = [Field(name: "Authorization", value: "Bearer {{token}}")]
        return [login, orders]
    }

    private func service(
        body: String = #"{"access_token":"synthetic.private.example"}"#, status: Int = 200,
        cookie: String? = nil, requiring: Field? = nil, rotation: String? = nil,
        ordersStatus: Int = 200
    ) async throws -> (MockServer, String) {
        var login = MockRoute()
        login.method = .POST
        login.path = "/login"
        login.body = body
        login.status = status
        if let cookie { login.headers.append(Field(name: "Set-Cookie", value: cookie)) }
        var orders = MockRoute()
        orders.path = "/orders"
        orders.status = ordersStatus
        if let requiring { orders.requestHeaders = [requiring] }
        if let rotation { orders.headers.append(Field(name: "Set-Cookie", value: rotation)) }
        var next = MockRoute()
        next.path = "/orders/next"
        next.requestHeaders = [Field(name: "Cookie", value: "JSESSIONID=synthetic.next")]
        let server = MockServer()
        let origin = try await server.start(routes: [login, orders, next]).absoluteString
        addTeardownBlock { await server.stop() }
        return (server, origin)
    }

    private func execute(
        _ plan: ReviewedSessionPlan, _ requests: [RequestDraft],
        configuration: RunConfiguration = RunConfiguration(), secrets: NamedSecretResolver? = nil
    ) async throws -> RunReport {
        let steps = plan.preview.steps.map { ($0.requestID, $0.method, $0.origin ?? "") }
        let traffic = try ReviewedTraffic(steps: steps, limit: steps.count, load: false)
        return try await ReviewedTraffic.$current.withValue(traffic) {
            try await RunEvidence.recording {
                try await plan.run(
                    requests: requests, configuration: configuration, secrets: secrets)
            }
        }
    }

    func testReviewedLoginSuppliesBearerWithoutExportingTheValue() async throws {
        let (server, origin) = try await service(
            requiring: Field(name: "Authorization", value: "Bearer synthetic.private.example"))
        var steps = tokenWorkflow(origin)
        var workspace = Workspace()
        var profile = AuthenticationProfile()
        profile.credentialVariable = "token"
        workspace.authProfiles = [profile]
        var profileStep = request(origin + "/orders")
        profileStep.authProfileID = profile.id
        steps.append(profileStep)
        let plan = try ReviewedSessionPlan(requests: steps, workspace: workspace, environment: nil)
        XCTAssertTrue(plan.usesBearerCapture)
        XCTAssertFalse(plan.preview.dynamicWorkflow)
        XCTAssertTrue(plan.reviewRequests.allSatisfy { $0.extractions == nil })
        let before = await server.requestCount()
        XCTAssertEqual(before, 0)
        let result = try await execute(plan, steps)
        XCTAssertTrue(result.passed)
        XCTAssertEqual(result.outcomes.map(\.status), [200, 200, 200])
        XCTAssertEqual(result.outcomes[1].evidence?.reads.first?.origin, .capture)
        XCTAssertTrue(
            result.outcomes.allSatisfy { $0.retainedBody == nil && $0.responseHeaders == nil })
        for value in [
            try JSONEncoder().encode(result), try JSONEncoder().encode(result.evidence?.findings),
        ] {
            XCTAssertFalse(String(decoding: value, as: UTF8.self).contains("synthetic.private"))
        }
        let calls = await server.requestCount()
        XCTAssertEqual(calls, 3)
    }

    func testRejectedLoginsKeepTemplateReadsSeparateFromCredentialEvidence() async throws {
        let (server, origin) = try await service(status: 401)
        var environment = Environment(name: "Staging")
        environment.variables = [Field(name: "privateOrigin", value: origin)]
        var profile = AuthenticationProfile()
        profile.secretName = "privateKey"
        let secrets = NamedSecretResolver(
            catalog: [], processEnvironment: ["RILL_SECRET_PRIVATEKEY": "privateValue"])
        var workspace = Workspace()
        workspace.authProfiles = [profile]
        for useProfile in [false, true] {
            var steps = tokenWorkflow("{{privateOrigin}}")
            steps[0].bodyMode = .text
            steps[0].body = #"{"account":"privateAccount"}"#
            if useProfile { steps[0].authProfileID = profile.id }
            let plan = try ReviewedSessionPlan(
                requests: steps, workspace: workspace, environment: environment)
            let report = try await execute(plan, steps, secrets: secrets)
            XCTAssertEqual(report.outcomes.map(\.state), [.failed, .notRun])
            let login = try XCTUnwrap(report.outcomes[0].evidence)
            XCTAssertEqual(login.reads.map(\.origin), [.environment])
            XCTAssertEqual(login.usedSecretReference, useProfile)
            XCTAssertEqual(login.rules.map(\.kind), [.expectedStatus, .loginPrerequisite])
            let finding = login.finding
            XCTAssertEqual(finding.status, 401)
            XCTAssertEqual(finding.code, .statusMismatch)
            XCTAssertEqual(finding.failedChecks, 2)
            XCTAssertEqual(finding.loginPrerequisite, .http2xx)
            XCTAssertTrue(finding.summary.contains("one login step"))
            XCTAssertTrue(finding.summary.contains("credential source"))
            XCTAssertTrue(finding.summary.contains("reason is unknown"))
            XCTAssertTrue(finding.summary.contains("secret reference") == useProfile)
            let encoded = String(decoding: try JSONEncoder().encode(finding), as: UTF8.self)
            for sensitive in ["private", "access_token", origin, profile.id.uuidString] {
                XCTAssertFalse(encoded.contains(sensitive))
            }
        }
        let calls = await server.requestCount()
        XCTAssertEqual(calls, 2)
    }

    func testFailedOrInvalidLoginNeverDispatchesTheDependentRequest() async throws {
        for (body, status) in [
            (#"{"access_token":"appears.valid"}"#, 401), ("{}", 200),
            (#"{"access_token":"{{secret:unsafe}}"}"#, 200),
            (#"{"access_token":""}"#, 200), (#"{"access_token":true}"#, 200),
            (#"{"access_token":"token with whitespace"}"#, 200),
        ] {
            let (server, origin) = try await service(body: body, status: status)
            var steps = tokenWorkflow(origin)
            steps[0].expectedStatus = String(status)
            let plan = try ReviewedSessionPlan(
                requests: steps, workspace: Workspace(), environment: nil)
            let result = try await execute(plan, steps)
            XCTAssertFalse(result.passed)
            XCTAssertEqual(result.outcomes.map(\.state), [.failed, .notRun])
            let finding = result.outcomes[0].finding
            XCTAssertEqual(finding.loginPrerequisite, status == 200 ? .bearerToken : .http2xx)
            XCTAssertEqual(finding.summary.contains("Bearer token"), status == 200)
            XCTAssertFalse(finding.summary.contains("cookie"))
            let calls = await server.requestCount()
            XCTAssertEqual(calls, 1)
        }
    }

    func testCombinedLoginIdentifiesOnlyTheFirstUnmetPrerequisite() async throws {
        for cookie in [nil, "JSESSIONID=privateValue; Path=/"] {
            let (server, origin) = try await service(body: "{}", cookie: cookie)
            let steps = tokenWorkflow(origin)
            let plan = try ReviewedSessionPlan(
                requests: steps, workspace: Workspace(), environment: nil, cookies: true,
                cookieName: "JSESSIONID")
            let report = try await execute(plan, steps)
            XCTAssertEqual(report.outcomes.map(\.state), [.failed, .notRun])
            let finding = report.outcomes[0].finding
            XCTAssertEqual(finding.loginPrerequisite, cookie == nil ? .sessionCookie : .bearerToken)
            XCTAssertEqual(finding.summary.contains("session cookie"), cookie == nil)
            XCTAssertEqual(finding.summary.contains("Bearer token"), cookie != nil)
            XCTAssertFalse(finding.summary.contains("JSESSIONID"))
            XCTAssertFalse(finding.summary.contains("privateValue"))
            let calls = await server.requestCount()
            XCTAssertEqual(calls, 1)
        }
    }

    func testBearerCannotReachOtherLocationsOrOverrideAnExistingVariable() throws {
        let steps = tokenWorkflow("https://staging.example")
        var environment = Environment(name: "Test")
        environment.variables = [Field(name: "token", value: "stale-account")]
        XCTAssertThrowsError(
            try ReviewedSessionPlan(
                requests: steps, workspace: Workspace(), environment: environment))
        let changes: [(inout [RequestDraft]) -> Void] = [
            { $0[1].url = "https://staging.example:8443/orders" },
            { $0[1].headers.append(Field(name: "X-Other", value: "{{token}}")) },
            { $0[1].parameters.append(Field(name: "q", value: "{{token}}")) },
            { $0[1].body = "{{token}}" },
            { $0[1].headers[0].value = "Basic {{token}}" },
            { $0[0].extractions?[0].kind = .header },
            { $0[0].extractions?[0].enabled = false },
            { $0[0].extractions?.append(ResponseExtraction()) },
            { $0[1].preHook = RequestHook() },
        ]
        for change in changes {
            var changed = steps
            change(&changed)
            XCTAssertThrowsError(
                try ReviewedSessionPlan(requests: changed, workspace: Workspace(), environment: nil)
            )
        }
    }

    func testCookieLoginHandlesRotationAndChecksLinkedCookieSecurity() async throws {
        let (server, origin) = try await service(
            cookie: "JSESSIONID=synthetic.first; HttpOnly; Path=/orders",
            requiring: Field(name: "Cookie", value: "JSESSIONID=synthetic.first"),
            rotation: "JSESSIONID=synthetic.next; HttpOnly; Path=/orders")
        var steps = [
            request(origin + "/login", .POST), request(origin + "/orders"),
            request(origin + "/orders/next"),
        ]
        let definition = """
            {"components":{"securitySchemes":{"login":{"type":"apiKey","in":"cookie","name":"JSESSIONID"}}},
             "paths":{"/orders":{"get":{"security":[{"login":[]}],
                "parameters":[{"name":"JSESSIONID","in":"cookie","required":true}],
                "responses":{"200":{"description":"OK"}}}}}}
            """
        let workspace = linked(&steps[1], definition)
        let plan = try ReviewedSessionPlan(
            requests: steps, workspace: workspace, environment: nil, cookies: true,
            cookieName: "JSESSIONID")
        let result = try await execute(plan, steps)
        XCTAssertEqual(result.outcomes.map(\.status), [200, 200, 200])
        XCTAssertTrue(result.passed)
        let separate = [request(origin + "/orders")]
        let fresh = try ReviewedSessionPlan(
            requests: separate, workspace: Workspace(), environment: nil)
        let isolated = try await execute(fresh, separate)
        XCTAssertFalse(isolated.passed)
        let calls = await server.requestCount()
        XCTAssertEqual(calls, 4)
    }

    func testMatchingContentCannotHideUnauthorizedStatusFromLaterSteps() async throws {
        let (server, origin) = try await service(
            cookie: "JSESSIONID=synthetic; Path=/", ordersStatus: 401)
        var orders = request(origin + "/orders")
        orders.expectedStatus = ""
        orders.bodyContains = "{}"
        let steps = [request(origin + "/login", .POST), orders, request(origin + "/orders/next")]
        let plan = try ReviewedSessionPlan(
            requests: steps, workspace: Workspace(), environment: nil, cookies: true)
        XCTAssertTrue(plan.preview.steps[1].authenticationConfigured)
        XCTAssertTrue(plan.preview.steps[1].runtimeValidationDeferred)
        let report = try await execute(plan, steps)
        XCTAssertEqual(report.outcomes.map(\.state), [.passed, .failed, .notRun])
        let calls = await server.requestCount()
        XCTAssertEqual(calls, 2)
    }

    func testCookieFailureScopeAndExpiryPreventUnauthenticatedTraffic() async throws {
        for value in [
            "other=unrelated; Path=/", "JSESSIONID=bad; Path=/elsewhere",
            "JSESSIONID=bad; Secure; Path=/", "JSESSIONID=gone; Max-Age=0; Path=/",
        ] {
            let (server, origin) = try await service(cookie: value)
            let steps = [request(origin + "/login", .POST), request(origin + "/orders")]
            let plan = try ReviewedSessionPlan(
                requests: steps, workspace: Workspace(), environment: nil, cookies: true,
                cookieName: "JSESSIONID")
            let result = try await execute(plan, steps)
            XCTAssertFalse(result.passed)
            let calls = await server.requestCount()
            XCTAssertEqual(calls, 1)
        }
    }

    func testCookieReviewRejectsManualHeadersAndCrossOriginSteps() throws {
        let login = request("https://staging.example/login", .POST)
        var orders = request("https://other.example/orders")
        XCTAssertThrowsError(
            try ReviewedSessionPlan(
                requests: [login, orders], workspace: Workspace(), environment: nil, cookies: true))
        orders.url = "https://staging.example/orders"
        orders.headers = [Field(name: "cOoKiE", value: "session=manual")]
        XCTAssertThrowsError(
            try ReviewedSessionPlan(
                requests: [login, orders], workspace: Workspace(), environment: nil, cookies: true))
    }

    private func linked(_ step: inout RequestDraft, _ definition: String) -> Workspace {
        let source = APIDefinitionSource(
            location: "test.json", title: "Fixture", version: "1", snapshot: Data(definition.utf8))
        var workspace = Workspace()
        workspace.apiDefinitions = [source]
        step.apiLink = APIRequestLink(
            sourceID: source.id, operationKey: "GET /orders", baseline: Data())
        return workspace
    }

    func testOfflineDiagnosisIncludesStepAndSafeFieldBeforeLogin() async throws {
        let (server, origin) = try await service()
        var steps = tokenWorkflow(origin)
        let workspace = linked(
            &steps[1],
            """
            {"paths":{"/orders":{"get":{"parameters":[{"in":"query","name":"region","required":true}]}}}}
            """)
        XCTAssertThrowsError(
            try ReviewedSessionPlan(requests: steps, workspace: workspace, environment: nil)
        ) { error in
            let missing = error as? MissingReviewedInput
            XCTAssertEqual(missing?.requestID, steps[1].id)
            XCTAssertEqual(missing?.name, "region")
            XCTAssertEqual(missing?.location, "query")
        }
        steps[1].parameters = [Field(name: "region", value: "{{missingRegion}}")]
        XCTAssertThrowsError(
            try ReviewedSessionPlan(requests: steps, workspace: workspace, environment: nil)
        ) { error in
            XCTAssertEqual((error as? MissingReviewedInput)?.location, "variable")
        }
        steps[1].parameters = [Field(name: "region", value: "{{privateToken}}")]
        XCTAssertThrowsError(
            try ReviewedSessionPlan(requests: steps, workspace: workspace, environment: nil)
        ) { error in
            XCTAssertNil(error as? MissingReviewedInput)
        }
        let calls = await server.requestCount()
        XCTAssertEqual(calls, 0)
    }

    func testReadFramingIsCheckedBeforeAnEarlierWriteCanBeApproved() throws {
        let write = request("https://example.org/customers", .POST)
        for method in [HTTPMethod.GET, .HEAD] {
            var read = request("https://example.org/orders", method)
            func plan() throws -> ReviewedSessionPlan {
                try ReviewedSessionPlan(
                    requests: [write, read], workspace: Workspace(), environment: nil)
            }
            for (name, value) in [
                ("Accept-Encoding", "gzip"), ("Connection", "keep-alive"),
                ("Transfer-Encoding", "chunked"), ("Content-Length", "1"),
                ("Proxy-Authorization", "unsupported"),
            ] {
                read.headers = [Field(name: name, value: value)]
                XCTAssertThrowsError(try plan(), name) { error in
                    XCTAssertEqual(error as? ReviewedSessionError, .readTransport)
                }
            }
            read.headers = [
                Field(name: "Content-Length", value: "0"),
                Field(name: "Connection", value: "close"),
                Field(name: "Accept-Encoding", value: "identity"),
            ]
            XCTAssertNoThrow(try plan())
        }
    }

    func testEmptyAndMissingCredentialsPreventEarlierWrites() async throws {
        let (server, origin) = try await service()
        var steps = [request(origin + "/login", .POST), request(origin + "/orders")]
        var profile = AuthenticationProfile()
        profile.credentialVariable = "bearerKey"
        steps[1].authProfileID = profile.id
        var workspace = Workspace()
        workspace.authProfiles = [profile]
        var environment = Environment(name: "Staging")
        environment.variables = [Field(name: "bearerKey", value: " ")]
        XCTAssertThrowsError(
            try ReviewedSessionPlan(requests: steps, workspace: workspace, environment: environment)
        ) { error in
            XCTAssertEqual(error as? ReviewedSessionError, .credentials)
        }
        // A plain-looking name does not make a credential a chat input.
        XCTAssertThrowsError(
            try ReviewedSessionPlan(requests: steps, workspace: workspace, environment: nil)
        ) { error in
            XCTAssertEqual(error as? ReviewedSessionError, .credentials)
        }
        profile.credentialVariable = nil
        profile.secretName = "FixtureAbsent"
        workspace.authProfiles = [profile]
        let plan = try ReviewedSessionPlan(
            requests: steps, workspace: workspace, environment: nil)
        do {
            _ = try await execute(
                plan, steps, secrets: NamedSecretResolver(catalog: [], processEnvironment: [:]))
            XCTFail("Expected missing credential")
        } catch {
            XCTAssertEqual(error as? ReviewedSessionError, .credentials)
        }
        steps[1].authProfileID = nil
        steps[1].auth = .bearer
        let direct = try ReviewedSessionPlan(
            requests: steps, workspace: Workspace(), environment: nil)
        XCTAssertThrowsError(try direct.validateInputs(requests: steps, secrets: nil))
        steps[1].credential = "populated"
        XCTAssertNoThrow(try direct.validateInputs(requests: steps, secrets: nil))
        steps[1].url = origin + "/changed"
        XCTAssertThrowsError(try direct.validateInputs(requests: steps, secrets: nil))
        let calls = await server.requestCount()
        XCTAssertEqual(calls, 0)
    }
}
