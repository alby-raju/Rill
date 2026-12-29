import XCTest

@testable import RillCore

@MainActor final class AgentRunTests: XCTestCase {
    private actor Counter {
        var completed: [Int] = []
        func record(_ count: Int) { completed.append(count) }
    }

    private func collection(method: String = "GET") -> AgentSource {
        let data = Data(
            """
            {"info":{"name":"Fixture","schema":"https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},
             "item":[
              {"name":"Health","request":{"url":"{{baseUrl}}/health","method":"GET"}},
              {"name":"Profile","request":{"url":"http://127.0.0.1:1/profile?token=PRIVATE_QUERY","method":"\(method)",
                "auth":{"type":"bearer","bearer":[{"key":"token","value":"{{token}}"}]}}}
             ]}
            """.utf8)
        let environment = Data(
            """
            {"_postman_variable_scope":"environment",
             "values":[{"key":"token","type":"secret","value":"PRIVATE_TOKEN"}]}
            """.utf8)
        return .json(data, environment: environment)
    }

    private func blocked(
        _ source: AgentSource, origin: String, intent: AgentIntent = .init(kind: .run),
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            _ = try await AgentRun.prepare(source: source, origin: origin, intent: intent)
            XCTFail("Unexpectedly prepared a blocked plan", file: file, line: line)
        } catch {
            XCTAssertFalse(error.localizedDescription.contains("PRIVATE"), file: file, line: line)
        }
    }

    func testPostmanRunsAllSamplesOnReviewedOriginOnceAndRedactsMetadata() async throws {
        var health = MockRoute()
        health.path = "/health"
        var profile = MockRoute()
        profile.path = "/profile"
        profile.requestHeaders = [Field(name: "Authorization", value: "Bearer PRIVATE_TOKEN")]
        profile.status = 403
        profile.body = "PRIVATE_BODY"
        let server = MockServer()
        let origin = try await server.start(routes: [health, profile]).absoluteString
        addTeardownBlock { await server.stop() }
        let plan = try await AgentRun.prepare(
            source: collection(), origin: origin,
            intent: .init(kind: .load, count: 3, concurrency: 2))
        XCTAssertEqual(plan.origin, origin)
        XCTAssertEqual(plan.total, 6)
        XCTAssertTrue(plan.usesCredentials)
        XCTAssertEqual(plan.steps, ["GET  Health  /health", "GET  Profile  /profile"])
        let initial = await server.requestCount()
        XCTAssertEqual(initial, 0)
        let copy = plan
        let progress = Counter()
        let receipt = try await plan.execute { done, total in
            XCTAssertEqual(total, 6)
            await progress.record(done)
        }
        let values = await progress.completed
        XCTAssertEqual(values, Array(1...6))
        XCTAssertEqual(receipt.total, 6)
        XCTAssertEqual(receipt.passed, 3)
        XCTAssertEqual(receipt.dispatched, 6)
        XCTAssertEqual(receipt.uncertain, 0)
        XCTAssertEqual(receipt.samples.map(\.step), [1, 2, 1, 2, 1, 2])
        XCTAssertEqual(receipt.samples.map { $0.finding.status }, [200, 403, 200, 403, 200, 403])
        XCTAssertEqual(Set(receipt.samples.map { $0.finding.id }).count, 6)
        XCTAssertTrue(receipt.samples.allSatisfy { $0.dispatched })
        XCTAssertEqual(receipt.failed, 3)
        XCTAssertEqual(receipt.statuses, [200: 3, 403: 3])
        XCTAssertEqual(receipt.checkCount, 6)
        XCTAssertEqual(receipt.failedChecks, 3)
        XCTAssertNotNil(receipt.p95)
        XCTAssertFalse(receipt.cancelled)
        XCTAssertTrue(receipt.issues.joined().contains("403"))
        XCTAssertFalse(receipt.issues.joined().contains("PRIVATE"))
        do {
            _ = try await copy.execute { _, _ in }
            XCTFail("Copied plans must share the one-shot permit")
        } catch {}
        let final = await server.requestCount()
        XCTAssertEqual(final, 6)
    }

    func testNativePreservesChecksAndDoesNotFollowRedirects() async throws {
        var redirect = MockRoute()
        redirect.path = "/go"
        redirect.status = 302
        redirect.headers = [Field(name: "Location", value: "/extra")]
        var failure = MockRoute()
        failure.path = "/failure"
        failure.status = 503
        let server = MockServer()
        let origin = try await server.start(routes: [redirect, failure]).absoluteString
        addTeardownBlock { await server.stop() }

        var first = RequestDraft()
        first.url = "{{baseUrl}}/go"
        var second = RequestDraft()
        second.url = "http://127.0.0.1:1/failure"
        second.expectedStatus = "503"
        var workspace = Workspace()
        workspace.requests = [first, second]
        let plan = try await AgentRun.prepare(
            source: .json(try WorkspaceFile.encode(workspace), environment: nil),
            origin: origin, intent: .init(kind: .run))
        XCTAssertFalse(plan.usesCredentials)
        let result = try await plan.execute { _, _ in }
        XCTAssertEqual(result.statuses, [302: 1, 503: 1])
        XCTAssertEqual(result.passed, 1)
        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(result.failedChecks, 1)
        let final = await server.requestCount()
        XCTAssertEqual(final, 2)
    }

    func testWorkbenchSelectionAndCancellationStopNewSamples() async throws {
        let server = MockServer()
        let origin = try await server.start(routes: [MockRoute()]).absoluteString
        addTeardownBlock { await server.stop() }
        var request = RequestDraft()
        request.url = "{{baseUrl}}/{{path}}"
        var environment = Environment(name: "fixture")
        environment.variables = [Field(name: "path", value: "")]
        let plan = try await AgentRun.prepare(
            source: .request(request, environment: environment),
            origin: origin, intent: .init(kind: .load, count: 100))
        let result = try await Task {
            try await plan.execute { completed, _ in
                if completed == 1 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }.value
        XCTAssertTrue(result.cancelled)
        XCTAssertEqual(result.passed, 1)
        XCTAssertEqual(result.failed, 0)
        let count = await server.requestCount()
        XCTAssertEqual(count, 1)
    }

    func testConcurrentStopKeepsSevenCompletionsAndOneUncertainDispatch() async throws {
        // The eighth arrival is held regardless of the order of the two workers.
        let routes = (1...8).map { index -> MockRoute in
            var route = MockRoute()
            route.path = "/{step}"
            route.scenario = MockScenario(
                name: "arrival", requiredState: index == 1 ? "start" : String(index),
                nextState: String(index + 1))
            if index == 8 { route.delayMilliseconds = 5_000 }
            return route
        }
        let server = MockServer()
        let origin = try await server.start(routes: routes).absoluteString
        addTeardownBlock { await server.stop() }
        let requests = (1...3).map { index -> RequestDraft in
            var request = RequestDraft()
            request.url = origin + "/step-\(index)"
            return request
        }
        let plan = try await AgentRun.prepare(
            source: .collection(requests: requests, environment: nil), origin: origin,
            intent: .init(kind: .load, count: 20, concurrency: 2))
        let receipt = try await Task {
            try await plan.execute { completed, total in
                XCTAssertEqual(total, 60)
                guard completed == 7 else { return }
                for _ in 0..<200 {
                    if await server.requestCount() >= 8 { break }
                    try? await Task.sleep(for: .milliseconds(5))
                }
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }.value
        XCTAssertTrue(receipt.cancelled)
        XCTAssertEqual(receipt.passed, 7)
        XCTAssertEqual(receipt.failed, 0)
        XCTAssertEqual(receipt.dispatched, 8)
        XCTAssertEqual(receipt.uncertain, 1)
        XCTAssertEqual(receipt.statuses, [200: 7])
        XCTAssertEqual(receipt.samples.map(\.ordinal), Array(1...8))
        XCTAssertEqual(receipt.samples.filter { $0.finding.code == .outcomeUnknown }.count, 1)
        let count = await server.requestCount()
        XCTAssertEqual(count, 8)
    }

    func testTimedOutPostWarnsOfDuplicationAndNeverRetries() async throws {
        let server = MockServer()
        var route = MockRoute()
        route.method = .POST
        route.expectedBody = "PRIVATE_BODY"
        route.delayMilliseconds = 4_000
        let origin = try await server.start(routes: [route]).absoluteString
        addTeardownBlock { await server.stop() }
        var request = RequestDraft()
        request.url = origin + "/"
        request.method = .POST
        request.timeout = 1
        request.body = "PRIVATE_BODY"
        request.bodyMode = .text
        let plan = try await AgentRun.prepare(
            source: .request(request, environment: nil),
            origin: origin, intent: .init(kind: .run))
        let result = try await plan.execute { _, _ in }
        XCTAssertEqual(result.dispatched, 1)
        XCTAssertEqual(result.uncertain, 1)
        XCTAssertEqual(result.failed, 1)
        XCTAssertTrue(result.statuses.isEmpty)
        XCTAssertEqual(result.samples.first?.finding.code, .outcomeUnknown)
        XCTAssertTrue(result.issues.joined().contains("duplicate"))
        XCTAssertTrue(result.issues.joined().contains("timed out"))
        XCTAssertFalse(result.issues.joined().contains("PRIVATE_BODY"))
        let journal = await server.journal()
        XCTAssertEqual(journal.count, 1)
        XCTAssertEqual(journal.first?.routeIndex, 0)
    }

    func testDoubleApprovalRecordsOneFailedRuleEvenWithHTTP200() async throws {
        let server = MockServer()
        let origin = try await server.start(routes: [MockRoute()]).absoluteString
        addTeardownBlock { await server.stop() }
        var assertion = ResponseAssertion()
        assertion.kind = .bodyContains
        assertion.expected = "PRIVATE_BODY"
        var request = RequestDraft()
        request.url = origin + "/"
        request.assertions = [assertion]
        let plan = try await AgentRun.prepare(
            source: .request(request, environment: nil),
            origin: origin, intent: .init(kind: .run))
        let receipts = await withTaskGroup(of: AgentReceipt?.self) { group in
            for _ in 1...2 {
                group.addTask { try? await plan.execute { _, _ in } }
            }
            var successes = [AgentReceipt]()
            for await receipt in group {
                if let receipt { successes.append(receipt) }
            }
            return successes
        }
        XCTAssertEqual(receipts.count, 1)
        let receipt = try XCTUnwrap(receipts.first)
        XCTAssertEqual(receipt.failed, 1)
        XCTAssertEqual(receipt.failedChecks, 1)
        XCTAssertEqual(receipt.statuses, [200: 1])
        XCTAssertEqual(receipt.samples.first?.finding.ruleID, assertion.id)
        XCTAssertEqual(receipt.samples.first?.finding.code, .failedCheck)
        XCTAssertTrue(receipt.issues.joined().contains("1 of 1 checks failed"))
        XCTAssertFalse(receipt.issues.joined().contains("PRIVATE_BODY"))
        let count = await server.requestCount()
        XCTAssertEqual(count, 1)
    }

    func testCancellationBeforeDispatchConsumesApprovalWithoutTraffic() async throws {
        let server = MockServer()
        let origin = try await server.start(routes: [MockRoute()]).absoluteString
        addTeardownBlock { await server.stop() }
        var request = RequestDraft()
        request.url = origin + "/"
        let plan = try await AgentRun.prepare(
            source: .request(request, environment: nil),
            origin: origin, intent: .init(kind: .run))
        let result = try await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await plan.execute { _, _ in XCTFail("No sample completed") }
        }.value
        XCTAssertTrue(result.cancelled)
        XCTAssertEqual(result.dispatched, 0)
        XCTAssertEqual(result.uncertain, 0)
        do {
            _ = try await plan.execute { _, _ in }
            XCTFail("The cancelled approval must not be replayed")
        } catch {}
        let count = await server.requestCount()
        XCTAssertEqual(count, 0)
    }

    func testCurrentRequestKeepsProfilesWithoutLookingUpSecrets() async throws {
        var auth = AuthenticationProfile()
        auth.credentialVariable = "access"
        var tls = TLSProfile()
        var request = RequestDraft()
        request.url = "{{baseUrl}}/health"
        request.authProfileID = auth.id
        request.tlsProfileID = tls.id
        var environment = Environment(name: "test")
        environment.variables = [Field(name: "access", value: "PRIVATE")]
        let origin = "https://service.test"
        func input() -> AgentSource {
            .request(request, environment: environment, profiles: [auth], tlsProfiles: [tls])
        }
        let plan = try await AgentRun.prepare(
            source: input(), origin: origin, intent: .init(kind: .run))
        XCTAssertTrue(plan.usesCredentials)
        XCTAssertFalse(plan.steps.joined().contains("PRIVATE"))
        tls.requiresClientIdentity = true
        await blocked(input(), origin: origin)
        tls.requiresClientIdentity = false
        tls.mode = .insecure
        await blocked(input(), origin: origin)
        tls.mode = .system
        auth.credentialVariable = nil
        auth.secretName = "PRIVATE"
        await blocked(input(), origin: origin)
    }

    func testNativeAttachmentPreservesInheritedMasksForTransportAndReview() async throws {
        var workspace = Workspace()
        var shared = Environment(name: "Defaults")
        var hidden = Field(name: "value", value: "PRIVATE")
        hidden.isMasked = true
        shared.variables = [hidden]
        var selected = Environment(name: "Test")
        selected.parentID = shared.id
        selected.variables = [Field(name: "value", value: "PRIVATE_OVERRIDE")]
        workspace.environments = [shared, selected]
        workspace.selectedEnvironmentID = selected.id
        var request = RequestDraft()
        request.url = "{{baseUrl}}/resource"
        request.headers = [Field(name: "X-Note", value: "{{value}}")]
        workspace.requests = [request]
        let source = AgentSource.json(try WorkspaceFile.encode(workspace), environment: nil)
        let plan = try await AgentRun.prepare(
            source: source, origin: "https://service.test", intent: .init(kind: .run))
        XCTAssertTrue(plan.usesCredentials)
        XCTAssertFalse(plan.steps.joined().contains("PRIVATE"))
        await blocked(source, origin: "http://service.test")
    }

    func testReviewHidesCredentialsAndRejectsForeignScripts() async throws {
        let server = "https://service.test"
        var draft = RequestDraft()
        draft.url = "https://original.test/accounts/{{id}}?key=PRIVATE_QUERY"
        draft.name = "Account\n\u{202E}?PRIVATE_NAME"
        var context = Environment(name: "Local")
        context.variables = [Field(name: "id", value: "PRIVATE_ID")]
        let reviewed = try await AgentRun.prepare(
            source: .request(draft, environment: context), origin: server,
            intent: .init(kind: .run))
        XCTAssertTrue(reviewed.usesCredentials)
        XCTAssertEqual(reviewed.steps, ["GET  Account"])
        let script = Data(
            """
            {"info":{"name":"Fixture","schema":"https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},
             "event":[{"listen":"prerequest","script":{"exec":["PRIVATE_SCRIPT"]}}],
             "item":[{"name":"Health","request":{"url":"{{baseUrl}}/health","method":"GET"}}]}
            """.utf8)
        await blocked(.json(script, environment: nil), origin: server)
    }

    func testUnsafePlansAreRejectedOffline() async throws {
        let origin = "http://127.0.0.1:1"
        await blocked(collection(method: "POST"), origin: origin, intent: .init(kind: .load))
        await blocked(collection(), origin: origin, intent: .init(kind: .load, count: 251))
        await blocked(collection(), origin: origin, intent: .init(kind: .load, count: Int.max))
        await blocked(
            collection(), origin: origin, intent: .init(kind: .load, count: 15, concurrency: 11))
        await blocked(
            collection(), origin: origin, intent: .init(kind: .load, count: 1, concurrency: 2))
        await blocked(collection(), origin: origin, intent: .init(kind: .run, count: 2))
        await blocked(collection(), origin: origin + "/unexpected?key=PRIVATE")
        await blocked(collection(), origin: "http://example.test")
        var draft = RequestDraft()
        draft.url = "https://service.test/health"
        await blocked(.request(draft, environment: nil), origin: origin)
        draft.url = "{{baseUrl}}/health"
        draft.headers = [Field(name: "Host", value: "PRIVATE")]
        await blocked(.request(draft, environment: nil), origin: origin)
        draft.headers = [Field(name: "X-HTTP-Method-Override", value: "DELETE")]
        await blocked(.request(draft, environment: nil), origin: origin, intent: .init(kind: .load))
        draft.headers = [Field(name: "Authorization", value: "{{secret:PRIVATE}}")]
        await blocked(.request(draft, environment: nil), origin: origin)
        draft.headers = []
        draft.preHook = RequestHook()
        await blocked(.request(draft, environment: nil), origin: origin)
        draft.preHook = nil
        draft.bodyMode = .binary
        await blocked(.request(draft, environment: nil), origin: origin)
        draft.bodyMode = nil
        var tls = TLSProfile()
        tls.mode = .insecure
        draft.tlsProfileID = tls.id
        var workspace = Workspace()
        workspace.requests = [draft]
        workspace.tlsProfiles = [tls]
        await blocked(.json(try WorkspaceFile.encode(workspace), environment: nil), origin: origin)
    }
}
