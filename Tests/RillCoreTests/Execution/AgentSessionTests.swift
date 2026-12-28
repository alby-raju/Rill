import XCTest

@testable import RillCore

@MainActor final class AgentSessionTests: XCTestCase {
    private func request(_ url: String, _ method: HTTPMethod = .GET) -> RequestDraft {
        var draft = RequestDraft()
        draft.method = method
        draft.url = url
        return draft
    }

    private func route(
        _ path: String, _ status: Int = 200, method: HTTPMethod = .GET,
        requiring: String? = nil, setting: String? = nil
    ) -> MockRoute {
        var route = MockRoute()
        route.method = method
        route.path = path
        route.status = status
        if let requiring {
            route.requestHeaders = [Field(name: "Cookie", value: requiring)]
        }
        if let setting {
            route.headers = [Field(name: "Set-Cookie", value: setting)]
        }
        return route
    }

    private func service() async throws -> (MockServer, String) {
        let server = MockServer()
        var protected = route("/admin/protected", requiring: "JSESSIONID=PRIVATE_TOKEN")
        protected.requestHeaders?.append(Field(name: "Authorization", value: "Bearer PRIVATE_AUTH"))
        let origin = try await server.start(routes: [
            route(
                "/login", method: .POST, setting: "JSESSIONID=PRIVATE_TOKEN; Path=/admin; HttpOnly"),
            route(
                "/admin", requiring: "JSESSIONID=PRIVATE_TOKEN",
                setting: "JSESSIONID=PRIVATE_NEXT; Path=/admin; HttpOnly"),
            route("/admin", 401),
            route("/admin/next", requiring: "JSESSIONID=PRIVATE_NEXT"),
            route("/admin/next", 401),
            route("/admin/logout", setting: "JSESSIONID=gone; Path=/admin; Max-Age=0"),
            route("/admin/manual", requiring: "manual=explicit"),
            route("/admin/rejected", 401),
            route("/unavailable", 500, method: .POST),
            protected, route("/admin/protected", 401),
        ]).absoluteString
        addTeardownBlock { await server.stop() }
        return (server, origin)
    }

    private func plan(_ draft: RequestDraft, _ jar: CookieJar) async throws -> AgentRun {
        try await AgentRun.prepare(
            source: .request(draft, environment: nil),
            origin: AgentMessageInput.currentOrigin(draft, environment: nil),
            intent: .init(kind: .run), cookieJar: jar)
    }

    private func seed(_ jar: CookieJar, _ value: String, domain: String = "127.0.0.1") throws {
        jar.store(
            try XCTUnwrap(
                HTTPCookie(properties: [
                    .name: "JSESSIONID", .value: value, .path: "/admin", .domain: domain,
                ])))
    }

    func testManualLoginReviewedAdminRotationAndLogoutShareTheSameSession() async throws {
        let (server, origin) = try await service()
        let jar = CookieJar()
        let login = request(origin + "/login", .POST)
        _ = try await WorkflowEngine.execute(login, variables: [:], cookieJar: jar)
        XCTAssertTrue(try XCTUnwrap(jar.cookies.first).isHTTPOnly)
        let admin = try await plan(request(origin + "/admin"), jar)
        XCTAssertTrue(admin.usesCookieJar)
        XCTAssertTrue(admin.sendsStoredCookies)
        XCTAssertTrue(admin.usesCredentials)
        let before = await server.requestCount()
        XCTAssertEqual(before, 1)
        let result = try await admin.execute { _, _ in }
        XCTAssertEqual(result.statuses, [200: 1])
        XCTAssertEqual(jar.cookies.first?.value, "PRIVATE_NEXT")
        XCTAssertFalse(admin.steps.joined().contains("PRIVATE"))
        XCTAssertFalse(String(describing: result).contains("PRIVATE"))
        let next = request(origin + "/admin/next")
        let manual = try await WorkflowEngine.execute(next, variables: [:], cookieJar: jar)
        XCTAssertEqual(manual.exchange.status, 200)
        let logout = try await plan(request(origin + "/admin/logout"), jar)
        _ = try await logout.execute { _, _ in }
        XCTAssertTrue(jar.cookies.isEmpty)
        let ended = try await WorkflowEngine.execute(next, variables: [:], cookieJar: jar)
        XCTAssertEqual(ended.exchange.status, 401)
        let count = await server.requestCount()
        XCTAssertEqual(count, 5)
    }

    func testChatLoginThenAdminWorksAcrossSeparateReviewsAndInsideOneCollection() async throws {
        let (server, origin) = try await service()
        let login = request(origin + "/login", .POST)
        let admin = request(origin + "/admin")
        let jar = CookieJar()
        let first = try await plan(login, jar)
        XCTAssertTrue(first.usesCookieJar)
        XCTAssertFalse(first.sendsStoredCookies)
        _ = try await first.execute { _, _ in }
        let second = try await plan(admin, jar)
        XCTAssertTrue(second.sendsStoredCookies)
        let result = try await second.execute { _, _ in }
        XCTAssertEqual(result.statuses, [200: 1])
        let other = try await plan(admin, CookieJar())
        let denied = try await other.execute { _, _ in }
        XCTAssertEqual(denied.statuses, [401: 1])
        XCTAssertTrue(denied.issues.joined().contains("No cookie was sent"))
        jar.removeAll()
        let all = try await AgentRun.prepare(
            source: .collection(
                requests: [login, admin, request(origin + "/admin/next")], environment: nil),
            intent: .init(kind: .run), cookieJar: jar)
        XCTAssertTrue(all.usesCookieJar)
        XCTAssertFalse(all.sendsStoredCookies)
        let receipt = try await all.execute { _, _ in }
        XCTAssertEqual(receipt.statuses, [200: 3])
        XCTAssertEqual(receipt.passed, 3)
        XCTAssertEqual(jar.cookies.first?.value, "PRIVATE_NEXT")
        let paths = await server.journal().map(\.path)
        XCTAssertEqual(paths, ["/login", "/admin", "/admin", "/login", "/admin", "/admin/next"])
    }

    func testExplicitCookiesWinAndUnexpectedUnauthorizedResponseStopsSharedSteps() async throws {
        let (server, origin) = try await service()
        let jar = CookieJar()
        try seed(jar, "PRIVATE_TOKEN")
        var manual = request(origin + "/admin/manual")
        manual.headers = [Field(name: "cOoKiE", value: "manual=explicit")]
        let explicit = try await plan(manual, jar)
        XCTAssertFalse(explicit.sendsStoredCookies)
        XCTAssertTrue(explicit.usesCredentials)
        let result = try await explicit.execute { _, _ in }
        XCTAssertEqual(result.statuses, [200: 1])
        let collection = try await AgentRun.prepare(
            source: .collection(
                requests: [
                    request(origin + "/admin/rejected"), request(origin + "/admin"),
                ], environment: nil),
            intent: .init(kind: .run), cookieJar: jar)
        let denied = try await collection.execute { _, _ in }
        XCTAssertEqual(denied.statuses, [401: 1])
        XCTAssertEqual(denied.dispatched, 1)
        XCTAssertEqual(denied.total, 2)
        XCTAssertTrue(denied.issues.joined().contains("A cookie was sent"))
        XCTAssertFalse(denied.issues.joined().contains("PRIVATE"))
        let count = await server.requestCount()
        XCTAssertEqual(count, 2)
    }

    func testFailedPrerequisiteDoesNotUseAnEarlierAccountForTheNextStep() async throws {
        let (server, origin) = try await service()
        let jar = CookieJar()
        try seed(jar, "PRIVATE_TOKEN")
        func chain(_ first: RequestDraft) async throws -> AgentReceipt {
            let run = try await AgentRun.prepare(
                source: .collection(
                    requests: [first, request(origin + "/admin")], environment: nil),
                intent: .init(kind: .run), cookieJar: jar)
            return try await run.execute { _, _ in }
        }
        let failed = try await chain(request(origin + "/unavailable", .POST))
        XCTAssertEqual(failed.statuses, [500: 1])
        var rejected = request(origin + "/admin/rejected")
        var header = ResponseAssertion()
        header.kind = .headerExists
        header.selector = "Content-Type"
        rejected.assertions = [header]
        let denied = try await chain(rejected)
        XCTAssertEqual(denied.statuses, [401: 1])
        XCTAssertEqual(denied.checkCount, 2)
        XCTAssertEqual(denied.failedChecks, 1)
        var mismatch = request(origin + "/login", .POST)
        mismatch.expectedStatus = "201"
        let invalid = try await chain(mismatch)
        XCTAssertEqual(invalid.statuses, [200: 1])
        let paths = await server.journal().map(\.path)
        XCTAssertFalse(paths.contains("/admin"))

        var status = ResponseAssertion()
        status.expected = "401"
        rejected.assertions = [status]
        let expected = try await chain(rejected)
        XCTAssertEqual(expected.passed, 2)
        XCTAssertEqual(expected.statuses, [401: 1, 200: 1])
    }

    func testEnvironmentAuthProfileAndJarBothReachTheSavedServer() async throws {
        let (_, origin) = try await service()
        let jar = CookieJar()
        try seed(jar, "PRIVATE_TOKEN")
        var profile = AuthenticationProfile()
        profile.credentialVariable = "access"
        var environment = Environment(name: "Staging")
        environment.variables = [
            Field(name: "baseUrl", value: origin), Field(name: "access", value: "PRIVATE_AUTH"),
        ]
        var protected = request("{{baseUrl}}/admin/protected")
        protected.authProfileID = profile.id
        let run = try await AgentRun.prepare(
            source: .request(protected, environment: environment, profiles: [profile]),
            origin: origin, intent: .init(kind: .run), cookieJar: jar)
        XCTAssertTrue(run.sendsStoredCookies)
        let receipt = try await run.execute { _, _ in }
        XCTAssertEqual(receipt.statuses, [200: 1])
        XCTAssertFalse(String(describing: receipt).contains("PRIVATE"))
    }

    func testChangedAccountInvalidatesPendingReviewAndPreventsStalePublication() async throws {
        let (server, origin) = try await service()
        let jar = CookieJar()
        try seed(jar, "PRIVATE_TOKEN")
        let admin = request(origin + "/admin")
        let stale = try await plan(admin, jar)
        try seed(jar, "PRIVATE_REPLACEMENT")
        do {
            _ = try await stale.execute { _, _ in }
            XCTFail("The session changed during review")
        } catch AgentSessionError.changed {}
        let before = await server.requestCount()
        XCTAssertEqual(before, 0)
        let run = try await AgentRun.prepare(
            source: .collection(
                requests: [request(origin + "/login", .POST), admin],
                environment: nil), intent: .init(kind: .run), cookieJar: jar)
        let receipt = try await run.execute { done, _ in
            if done == 1 { jar.removeAll() }
        }
        XCTAssertEqual(receipt.dispatched, 1)
        XCTAssertTrue(receipt.cancelled)
        XCTAssertTrue(receipt.issues.joined().contains("cookies changed"))
        XCTAssertTrue(jar.cookies.isEmpty)
        let after = await server.requestCount()
        XCTAssertEqual(after, 1)
    }

    func testClearingEvenAnEmptyJarDiscardsAnInFlightLogin() async throws {
        let (_, origin) = try await service()
        let jar = CookieJar()
        let run = try await plan(request(origin + "/login", .POST), jar)
        let result = try await run.execute { _, _ in jar.removeAll() }
        XCTAssertEqual(result.statuses, [200: 1])
        XCTAssertTrue(result.issues.joined().contains("cookies changed"))
        XCTAssertTrue(jar.cookies.isEmpty)
    }

    func testCancellationAfterLoginDoesNotPublishCookiesOrStartTheNextStep() async throws {
        let (server, origin) = try await service()
        let jar = CookieJar()
        let before = jar.checkpoint
        let run = try await AgentRun.prepare(
            source: .collection(
                requests: [request(origin + "/login", .POST), request(origin + "/admin")],
                environment: nil),
            intent: .init(kind: .run), cookieJar: jar)
        let task = Task {
            try await run.execute { _, _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        let receipt = try await task.value
        XCTAssertTrue(receipt.cancelled)
        XCTAssertEqual(receipt.dispatched, 1)
        XCTAssertEqual(jar.checkpoint, before)
        let count = await server.requestCount()
        XCTAssertEqual(count, 1)
    }

    func testCookieExpiryOrManualLoginInvalidatesReview() async throws {
        let (_, origin) = try await service()
        let jar = CookieJar()
        let expires = Date().addingTimeInterval(3600)
        jar.store(
            try XCTUnwrap(
                HTTPCookie(properties: [
                    .name: "JSESSIONID", .value: "PRIVATE_OLD", .path: "/admin",
                    .domain: "127.0.0.1", .expires: expires,
                ])))
        let before = jar.checkpoint
        let review = CookieJar.Review(jar)
        XCTAssertTrue(review.isCurrent())
        XCTAssertFalse(review.isCurrent(at: expires.addingTimeInterval(1)))
        // URLSession writes directly to the storage, outside Cookie Manager.
        _ = try await WorkflowEngine.execute(
            request(origin + "/login", .POST), variables: [:], cookieJar: jar)
        XCTAssertFalse(review.isCurrent())
        XCTAssertNotEqual(before, jar.checkpoint)
        XCTAssertFalse(review.publish())
        XCTAssertEqual(jar.cookies.first?.value, "PRIVATE_TOKEN")
    }

    func testLoadsFilesAndOverriddenDestinationsDoNotUseOrMutateTheWorkspaceJar() async throws {
        let (_, origin) = try await service()
        let jar = CookieJar()
        try seed(jar, "PRIVATE_TOKEN")
        let admin = request(origin + "/admin")
        var workspace = Workspace()
        workspace.requests = [admin]
        let load = try await AgentRun.prepare(
            source: .request(admin, environment: nil), origin: origin,
            intent: .init(kind: .load, count: 2, concurrency: 2), cookieJar: jar)
        let sources: [AgentSource] = [
            .request(request("http://127.0.0.1:1/admin"), environment: nil),
            .request(request("{{baseUrl}}/admin"), environment: nil),
            .collection(requests: [admin], environment: nil),
            .json(try WorkspaceFile.encode(workspace), environment: nil),
        ]
        var plans = [load]
        for source in sources {
            plans.append(
                try await AgentRun.prepare(
                    source: source, origin: origin, intent: .init(kind: .run), cookieJar: jar))
        }
        for plan in plans {
            XCTAssertFalse(plan.usesCookieJar)
            XCTAssertFalse(plan.sendsStoredCookies)
            let receipt = try await plan.execute { _, _ in }
            XCTAssertEqual(receipt.statuses, [401: plan.total])
            XCTAssertEqual(jar.cookies.first?.value, "PRIVATE_TOKEN")
        }
    }

    func testCookieScopeRejectsPlaintextAndRespectsPathAndSecureAttributes() async throws {
        let jar = CookieJar()
        try seed(jar, "PRIVATE_TOKEN", domain: "fixture.invalid")
        let origin = "http://fixture.invalid"
        do {
            _ = try await plan(request(origin + "/admin"), jar)
            XCTFail("The public HTTP destination cannot receive a stored cookie")
        } catch AgentSessionError.insecure {}
        let publicPlan = try await plan(request(origin + "/admin-other"), jar)
        XCTAssertFalse(publicPlan.usesCookieJar)
        let different = try await plan(request("https://other.invalid/admin"), jar)
        XCTAssertFalse(different.sendsStoredCookies)
        let path = try await plan(request("https://fixture.invalid/admin-other"), jar)
        XCTAssertFalse(path.sendsStoredCookies)
        let eligible = try await plan(request("https://fixture.invalid/admin/next"), jar)
        XCTAssertTrue(eligible.sendsStoredCookies)
        let secure = CookieJar()
        secure.store(
            try XCTUnwrap(
                HTTPCookie(properties: [
                    .name: "SESSION", .value: "PRIVATE", .path: "/", .domain: "127.0.0.1",
                    .secure: "TRUE",
                ])))
        let local = try await plan(request("http://127.0.0.1:1/admin"), secure)
        XCTAssertFalse(local.sendsStoredCookies)
    }

    func testCredentialsInsideJSONAreClassifiedWithoutRevealingTheBody() async throws {
        var login = request("https://fixture.invalid/signin", .POST)
        login.bodyMode = .text
        login.body = #"{"items":[{"password":"PRIVATE_TOKEN"}]}"#
        let secure = try await plan(login, CookieJar())
        XCTAssertTrue(secure.usesCredentials)
        login.url = "http://fixture.invalid/signin"
        do {
            _ = try await plan(login, CookieJar())
            XCTFail("A JSON password must not cross a cleartext connection")
        } catch {
            XCTAssertFalse(error.localizedDescription.contains("PRIVATE"))
        }
    }

    func testManualAuthHeadersCannotHideAMissingSessionOrBearerToken() async throws {
        let (server, origin) = try await service()
        let jar = CookieJar()
        try seed(jar, "PRIVATE_VALUE")
        for (name, value) in [("cOoKiE", ""), ("Authorization", "Bearer  "), ("X-API-Key", " ")] {
            var draft = request(origin + "/admin")
            draft.headers = [Field(name: name, value: value)]
            do {
                _ = try await plan(draft, jar)
                XCTFail("Unexpected review of empty credential")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("credential"))
                XCTAssertFalse(error.localizedDescription.contains("PRIVATE"))
            }
        }
        let count = await server.requestCount()
        XCTAssertEqual(count, 0)
    }

    func testEmptyExpandedCredentialAndMissingVariableAreBlockedBeforeApproval() async throws {
        let (server, origin) = try await service()
        var draft = request(origin + "/admin")
        draft.auth = .bearer
        draft.credential = "{{PRIVATE_BINDING}}"
        for value in ["", "   ", nil] {
            var environment = Environment(name: "Private")
            environment.variables = value.map { [Field(name: "PRIVATE_BINDING", value: $0)] } ?? []
            do {
                _ = try await AgentRun.prepare(
                    source: .request(draft, environment: environment), origin: origin,
                    intent: .init(kind: .run), cookieJar: CookieJar())
                XCTFail("Unexpected approval for an absent credential")
            } catch {
                XCTAssertFalse(error.localizedDescription.contains("PRIVATE"))
                XCTAssertTrue(
                    error.localizedDescription.contains(value == nil ? "variable" : "credential"))
            }
        }
        let count = await server.requestCount()
        XCTAssertEqual(count, 0)
    }
}
