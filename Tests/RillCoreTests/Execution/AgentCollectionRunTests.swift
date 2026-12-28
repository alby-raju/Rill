import XCTest

@testable import RillCore

@MainActor final class AgentCollectionRunTests: XCTestCase {
    private func draft(_ name: String, _ url: String) -> RequestDraft {
        var request = RequestDraft()
        request.name = name
        request.url = url
        request.expectedStatus = "200"
        return request
    }

    func testSavedCollectionPinsEachServerAndRunsOnceInOrder() async throws {
        var first = MockRoute()
        first.path = "/first"
        var second = MockRoute()
        second.path = "/second"
        second.requestHeaders = [Field(name: "Authorization", value: "Bearer PRIVATE_TOKEN")]
        var third = MockRoute()
        third.path = "/third"
        let a = MockServer()
        let b = MockServer()
        addTeardownBlock {
            await a.stop()
            await b.stop()
        }
        let firstOrigin = try await a.start(routes: [first, third]).absoluteString
        let secondOrigin = try await b.start(routes: [second]).absoluteString
        var profile = AuthenticationProfile()
        profile.credentialVariable = "access"
        var environment = Environment(name: "Test")
        environment.variables = [
            Field(name: "baseUrl", value: secondOrigin),
            Field(name: "access", value: "PRIVATE_TOKEN"),
        ]
        var member = draft("Second", "{{baseUrl}}/second")
        member.collectionID = UUID()
        member.updateInheritedProfile(profile.id)
        let source = AgentSource.collection(
            requests: [
                draft("First", firstOrigin + "/first"), member,
                draft("Third", firstOrigin + "/third"),
            ],
            environment: environment, profiles: [profile])
        let run = try await AgentRun.prepare(source: source, intent: .init(kind: .run))
        XCTAssertEqual(run.stepOrigins, [firstOrigin, secondOrigin, firstOrigin])
        XCTAssertEqual(
            run.steps, ["GET  First  /first", "GET  Second  /second", "GET  Third  /third"])
        XCTAssertTrue(run.usesCredentials)
        let beforeA = await a.requestCount()
        let beforeB = await b.requestCount()
        XCTAssertEqual(beforeA + beforeB, 0)
        let copy = run
        let receipt = try await run.execute { _, _ in }
        XCTAssertEqual(receipt.passed, 3)
        XCTAssertEqual(receipt.checkCount, 3)
        do {
            _ = try await copy.execute { _, _ in }
            XCTFail("A copy reused the collection approval")
        } catch {}
        let visitsA = await a.journal()
        let visitsB = await b.journal()
        XCTAssertEqual(visitsA.map(\.path), ["/first", "/third"])
        XCTAssertEqual(visitsB.map(\.path), ["/second"])
        XCTAssertLessThanOrEqual(
            try XCTUnwrap(visitsA.first).date, try XCTUnwrap(visitsB.first).date)
        XCTAssertLessThanOrEqual(
            try XCTUnwrap(visitsB.first).date, try XCTUnwrap(visitsA.last).date)

        let load = try await AgentRun.prepare(
            source: source, intent: .init(kind: .load, count: 3, concurrency: 3))
        let result = try await load.execute { _, _ in }
        XCTAssertEqual(result.passed, 9)
        let finalA = await a.requestCount()
        let finalB = await b.requestCount()
        XCTAssertEqual(finalA, 8)
        XCTAssertEqual(finalB, 4)
    }

    func testOnlyAnExplicitOverrideCanReplaceCollectionDestinations() async throws {
        let requests = [
            draft("North", "https://north.example.test/health"),
            draft("South", "https://south.example.test/health"),
        ]
        let source = AgentSource.collection(requests: requests, environment: nil)
        let normal = try await AgentRun.prepare(source: source, intent: .init(kind: .run))
        XCTAssertEqual(
            normal.stepOrigins, ["https://north.example.test", "https://south.example.test"])
        let override = "https://staging.example.test"
        let plan = try await AgentRun.prepare(
            source: source, origin: override, intent: .init(kind: .run))
        XCTAssertEqual(plan.origin, override)
        XCTAssertEqual(plan.stepOrigins, [override, override])
        do {
            _ = try await AgentRun.prepare(
                source: source, origin: "http://insecure.example.test", intent: .init(kind: .run))
            XCTFail("Collection override downgraded HTTPS")
        } catch {}
    }

    func testMissingOrMaskedServerIsNeverReplacedByAPreviousMember() async throws {
        var environment = Environment(name: "Test")
        var hidden = Field(name: "host", value: "https://PRIVATE.example.test")
        hidden.isMasked = true
        environment.variables = [hidden]
        for url in ["", "{{baseUrl}}/status", "{{host}}/status"] {
            let requests = [
                draft("First", "https://first.example.test/health"), draft("Second", url),
            ]
            do {
                _ = try await AgentRun.prepare(
                    source: .collection(requests: requests, environment: environment),
                    intent: .init(kind: .run))
                XCTFail("Unresolved destination was accepted")
            } catch AgentTarget.Failure.missing {}
        }
    }

    func testExplicitServerSourcesSignalTheChatToAskForAMissingAddress() async throws {
        let sources: [AgentSource] = [
            .request(draft("Staging", "{{baseUrl}}/health"), environment: nil),
            .json(Data(), environment: nil),
        ]
        for source in sources {
            do {
                _ = try await AgentRun.prepare(source: source, intent: .init(kind: .run))
                XCTFail("Expected a missing destination")
            } catch AgentTarget.Failure.missing {}
        }
    }

    func testWholeCollectionFailsReviewIfOneMemberIsUnsafeOrExceedsLimits() async throws {
        let first = draft("First", "https://example.test/first")
        let other = draft("Second", "http://other.example.test/second")
        var script = other
        script.postHook = RequestHook()
        var insecure = other
        insecure.headers = [Field(name: "Authorization", value: "Bearer PRIVATE")]
        var host = other
        host.headers = [Field(name: "Host", value: "PRIVATE")]
        var write = other
        write.method = .POST
        let cases: [([RequestDraft], AgentIntent)] = [
            ([], .init(kind: .run)),
            ([first, script], .init(kind: .run)),
            ([first, insecure], .init(kind: .run)),
            ([first, host], .init(kind: .run)),
            ([first, write], .init(kind: .load, count: 2)),
            ([first, other], .init(kind: .load, count: 251)),
        ]
        for (members, intent) in cases {
            do {
                _ = try await AgentRun.prepare(
                    source: .collection(requests: members, environment: nil), intent: intent)
                XCTFail("Expected the entire review to be rejected")
            } catch {
                XCTAssertFalse(error.localizedDescription.contains("PRIVATE"))
            }
        }
    }
}
