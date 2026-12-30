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

    func testAllSavedCollectionsUseSidebarOrderAndDraftContents() async throws {
        var profile = AuthenticationProfile()
        profile.credentialVariable = "access"
        var environment = Environment(name: "Test")
        environment.variables = [Field(name: "access", value: "PRIVATE")]
        var north = RequestCollection(name: "Store")
        north.authProfileID = profile.id
        let south = RequestCollection(name: "Store")
        var workspace = Workspace()
        workspace.collections = [north, RequestCollection(name: "Empty"), south]
        var first = draft("Orders", "https://old.example.test/orders")
        first.collectionID = north.id
        var second = draft("Customers", "https://north.example.test/customers")
        second.collectionID = north.id
        second.inheritsCollectionAuth = false
        var third = draft("Orders", "https://south.example.test/orders")
        third.collectionID = south.id
        let unfiled = draft("Unfiled", "")
        workspace.requests = [third, first, unfiled, second]

        var edit = first
        edit.url = "https://draft.example.test/orders"
        edit.updateInheritedProfile(UUID())
        let unsaved = RequestDraft(collectionID: north.id)
        let members = try AgentSource.savedRequests(
            in: workspace, drafts: [unsaved, edit], scope: .all)
        XCTAssertEqual(members.map(\.id), [first.id, second.id, third.id])
        XCTAssertEqual(members.map(\.authProfileID), [profile.id, nil, nil])
        XCTAssertEqual(
            try AgentSource.savedRequests(in: workspace, drafts: [edit], scope: .one(south.id)),
            [third])
        let plan = try await AgentRun.prepare(
            source: .collection(requests: members, environment: environment, profiles: [profile]),
            intent: .init(kind: .run))
        XCTAssertEqual(plan.total, 3)
        XCTAssertTrue(plan.usesCredentials)
        XCTAssertEqual(
            plan.stepOrigins,
            [
                "https://draft.example.test", "https://north.example.test",
                "https://south.example.test",
            ])
    }

    func testAllSavedCollectionsRejectStaleMembership() throws {
        var workspace = Workspace.starter
        let other = RequestCollection(name: "Other")
        workspace.collections.append(other)
        var moved = workspace.requests[0]
        moved.collectionID = other.id
        XCTAssertThrowsError(
            try AgentSource.savedRequests(in: workspace, drafts: [moved], scope: .all))
        workspace.collections.removeFirst()
        XCTAssertThrowsError(
            try AgentSource.savedRequests(in: workspace, drafts: [], scope: .all))
    }

    func testAllSavedCollectionsSharePreflightAndRepetitionLimits() async throws {
        let north = RequestCollection(name: "North")
        let south = RequestCollection(name: "South")
        var first = draft("Health", "https://north.example.test/health")
        first.collectionID = north.id
        var second = draft("Status", "https://south.example.test/status")
        second.collectionID = south.id
        var workspace = Workspace()
        workspace.collections = [north, south]
        workspace.requests = [first, second]
        let members = try AgentSource.savedRequests(in: workspace, drafts: [], scope: .all)
        let source = AgentSource.collection(requests: members, environment: nil)
        let plan = try await AgentRun.prepare(
            source: source, intent: .init(kind: .load, count: 250))
        XCTAssertEqual(plan.total, 500)
        do {
            _ = try await AgentRun.prepare(source: source, intent: .init(kind: .load, count: 251))
            XCTFail("Each collection received a separate budget")
        } catch {}

        second.postHook = RequestHook()
        let invalid = try AgentSource.savedRequests(
            in: workspace, drafts: [second], scope: .all)
        do {
            _ = try await AgentRun.prepare(
                source: .collection(requests: invalid, environment: nil), intent: .init(kind: .run))
            XCTFail("An unsafe later group allowed a partial plan")
        } catch {}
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

    func testDesktopAndHeadlessReviewAgreeOnLaterCustomerPaths() async throws {
        var login = draft("Log in", "https://example.test/login")
        login.method = .POST
        var environment = Environment(name: "Staging")
        environment.variables = [
            Field(name: "customerId", value: " "), Field(name: "alias", value: "{{customerId}}"),
        ]
        for path in [":customerId", "{{ customerId }}", "{{alias}}"] {
            let lookup = draft("Lookup", "https://example.test/customers/" + path)
            let requests = [login, lookup]
            XCTAssertThrowsError(
                try ReviewedSessionPlan(
                    requests: requests, workspace: Workspace(), environment: environment)
            ) { error in
                XCTAssertEqual((error as? MissingReviewedInput)?.requestID, lookup.id)
            }
            do {
                _ = try await AgentRun.prepare(
                    source: .collection(requests: requests, environment: environment),
                    intent: .init(kind: .run))
                XCTFail("A later unresolved path must block the whole desktop review")
            } catch {
                XCTAssertFalse(error.localizedDescription.contains("customerId"))
            }
        }

        // The user may intend a literal colon and an empty query value.
        var literal = draft("Literal", #"https://example.test/customers/\:customerId"#)
        literal.parameters = [Field(name: "q", value: "")]
        let requests = [login, literal]
        let desktop = try await AgentRun.prepare(
            source: .collection(requests: requests, environment: environment),
            intent: .init(kind: .run))
        let headless = try ReviewedSessionPlan(
            requests: requests, workspace: Workspace(), environment: environment)
        XCTAssertEqual(desktop.total, headless.preview.steps.count)
        XCTAssertEqual(desktop.total, 2)
    }

    func testExplicitEmptyRootIsAllowedOnlyForReadsAndNeverForChildIDs() async throws {
        var environment = Environment(name: "Staging")
        environment.variables = [Field(name: "path", value: "")]
        var root = draft("Root", "https://example.test/{{path}}")
        for method in [HTTPMethod.GET, .HEAD] {
            root.method = method
            _ = try ReviewedSessionPlan(
                requests: [root], workspace: Workspace(), environment: environment)
            XCTAssertEqual(
                ReviewedInputDescriptor.describe([root], environment: environment).first?
                    .configured, true)
        }
        root.method = .POST
        let child = draft("Item", "https://example.test/customers/{{path}}")
        for request in [root, child] {
            XCTAssertThrowsError(
                try ReviewedSessionPlan(
                    requests: [request], workspace: Workspace(), environment: environment
                )
            ) { error in
                XCTAssertEqual((error as? MissingReviewedInput)?.name, "path")
            }
            XCTAssertEqual(
                ReviewedInputDescriptor.describe([request], environment: environment).first?
                    .configured, false)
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
