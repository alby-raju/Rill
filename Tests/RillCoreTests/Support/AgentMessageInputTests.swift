import XCTest

@testable import RillCore

final class AgentMessageInputTests: XCTestCase, @unchecked Sendable {
    private func localIntent(_ input: AgentMessageInput) async throws -> AgentIntent {
        try AgentPlanner.traffic(input.target.instruction)
    }

    func testDirectGETKeepsPrivateAddressOutOfProviderAndTranscript() async throws {
        let url = "https://api.test:8443/collection/current/request"
        for command in [url, "GET " + url, "Run " + url] {
            let input = try AgentMessageInput(message: command, hasCollection: false)
            XCTAssertEqual(input.source, .address)
            XCTAssertEqual(input.target.address, url)
            XCTAssertEqual(input.target.origin, "https://api.test:8443")
            XCTAssertFalse(input.target.instruction.contains("api.test"))
            XCTAssertFalse(input.target.instruction.contains("/"))
            let intent = try await localIntent(input)
            XCTAssertEqual(intent, AgentIntent(kind: .run))
        }
        XCTAssertEqual(AgentMessageInput.displayText("GET " + url), "GET [server]")
        XCTAssertEqual(AgentMessageInput.displayText("Run this request"), "Run this request")
    }

    func testCollectionNeedsAnAttachmentAndAnOrigin() async throws {
        let message = "Run this collection against https://stage.test"
        for command in [
            "run my collection", message, "execute the JSON against https://stage.test",
        ] {
            XCTAssertThrowsError(try AgentMessageInput(message: command, hasCollection: false)) {
                guard case AgentMessageInput.Failure.attachment = $0 else {
                    return XCTFail("Expected attachment guidance")
                }
            }
        }
        let input = try AgentMessageInput(message: message, hasCollection: true)
        XCTAssertEqual(input.source, .file)
        XCTAssertEqual(input.target.instruction, "Run this collection against the selected server")
        let intent = try await localIntent(input)
        XCTAssertEqual(intent, AgentIntent(kind: .run))
        for command in [
            "Run this collection against https://stage.test/private",
            "GET https://stage.test", "Run my current request",
        ] {
            XCTAssertThrowsError(try AgentMessageInput(message: command, hasCollection: true))
        }
    }

    func testServerReplyRetainsIntentAndCountUnlessReplaced() async throws {
        let pending = "Load test this collection 20 times with concurrency 2"
        XCTAssertThrowsError(try AgentMessageInput(message: pending, hasCollection: true)) {
            guard case AgentTarget.Failure.missing = $0 else {
                return XCTFail("Expected a prompt for a server")
            }
        }
        let input = try AgentMessageInput(
            message: "https://stage.test", hasCollection: true, pending: pending)
        XCTAssertTrue(input.resumed)
        XCTAssertEqual(input.source, .file)
        XCTAssertEqual(input.target.instruction, pending)
        let intent = try await localIntent(input)
        XCTAssertEqual(intent, AgentIntent(kind: .load, count: 20, concurrency: 2))
        let replaced = try AgentMessageInput(
            message: "Run this collection against https://other.test",
            hasCollection: true, pending: pending)
        XCTAssertFalse(replaced.resumed)
        let replacement = try await localIntent(replaced)
        XCTAssertEqual(replacement, AgentIntent(kind: .run))
        let standalone = try AgentMessageInput(
            message: "https://api.test/path", hasCollection: false, pending: "GET")
        XCTAssertTrue(standalone.resumed)
        XCTAssertEqual(standalone.target.address, "https://api.test/path")
    }

    func testCurrentRequestResolvesOnlyItsAuthorityAndAllowsOverride() async throws {
        var current = RequestDraft()
        current.url = "{{baseUrl}}/private/{{secret:path}}?token=never-echo#fragment"
        var environment = Environment(name: "test")
        environment.variables = [
            Field(name: "baseUrl", value: "https://{{host}}:9443/prefix?private=yes"),
            Field(name: "host", value: "internal.test"),
        ]
        for command in ["run this request", "Run my current request", "Run the current request"] {
            let input = try AgentMessageInput(
                message: command, hasCollection: false, current: current, environment: environment)
            XCTAssertEqual(input.source, .current)
            XCTAssertEqual(input.target.address, "https://internal.test:9443")
            XCTAssertFalse(input.target.instruction.contains("internal"))
            let intent = try await localIntent(input)
            XCTAssertEqual(intent, AgentIntent(kind: .run))
        }
        let redirected = try AgentMessageInput(
            message: "Run my current request against https://stage.test", hasCollection: false,
            current: current, environment: environment)
        XCTAssertEqual(redirected.source, .current)
        XCTAssertEqual(redirected.target.origin, "https://stage.test")
        let intent = try await localIntent(redirected)
        XCTAssertEqual(intent, AgentIntent(kind: .run))
        XCTAssertThrowsError(
            try AgentMessageInput(
                message: "Run current request against https://stage.test/path",
                hasCollection: false, current: current))
    }

    func testMaskedDynamicAndCredentialOriginsDoNotResolve() {
        var current = RequestDraft()
        var environment = Environment(name: "test")
        var field = Field(name: "host", value: "masked.test")
        field.isMasked = true
        environment.variables = [field, Field(name: "baseUrl", value: "https://{{host}}")]
        for url in [
            "{{baseUrl}}/health", "https://{{secret:host}}/path", "https://{{$uuid}}.test",
            "https://person:password@service.test", "file:///private/file", "{{missing}}",
        ] {
            current.url = url
            XCTAssertNil(AgentMessageInput.currentOrigin(current, environment: environment))
        }
        current.url = "http://[::1]:8090/foo?token=secret"
        XCTAssertEqual(
            AgentMessageInput.currentOrigin(current, environment: nil), "http://[::1]:8090")
    }

    func testFollowUpsRespectTheOriginalSourceAndExplicitSourceChanges() async throws {
        var current = RequestDraft()
        current.url = "https://workbench.test/private"
        let standalone = try AgentMessageInput(
            message: "https://stage.test/health", hasCollection: false)
        let workbench = try AgentMessageInput(
            message: "Run this request", hasCollection: false, current: current, last: standalone)
        XCTAssertEqual(workbench.source, .current)
        XCTAssertEqual(workbench.target.address, "https://workbench.test")
        let collection = try AgentMessageInput(
            message: "https://service.test", hasCollection: true, last: workbench)
        for previous in [standalone, workbench, collection] {
            let followUp = try AgentMessageInput(
                message: "Load test 20 requests with concurrency 2",
                hasCollection: previous.source == .file, current: current, last: previous)
            XCTAssertEqual(followUp.source, previous.source)
            XCTAssertEqual(followUp.target.address, previous.target.address)
            let load = try await localIntent(followUp)
            XCTAssertEqual(load, AgentIntent(kind: .load, count: 20, concurrency: 2))
            let again = try AgentMessageInput(
                message: "run it again", hasCollection: previous.source == .file,
                current: current, last: previous)
            let single = try await localIntent(again)
            XCTAssertEqual(single, AgentIntent(kind: .run))
        }
        XCTAssertThrowsError(
            try AgentMessageInput(
                message: "run it again", hasCollection: false, current: RequestDraft(),
                last: workbench))
        XCTAssertThrowsError(
            try AgentMessageInput(
                message: "run this collection", hasCollection: true, last: standalone))
        let direct = try AgentMessageInput(
            message: "GET https://new.test/health", hasCollection: false, last: workbench)
        XCTAssertEqual(direct.source, .address)
        XCTAssertEqual(direct.target.address, "https://new.test/health")
    }

    func testConversationalSourcesAndOriginalWording() async throws {
        var current = RequestDraft()
        current.url = "https://workbench.test/private?secret=hidden"
        let direct = try AgentMessageInput(message: "https://other.test/foo", hasCollection: false)
        for message in [
            "Hey, let's run this particular request", "Run request", "Run my current request again",
        ] {
            let parsed = try AgentMessageInput(
                message: message, hasCollection: false, current: current, last: direct)
            XCTAssertEqual(parsed.source, .current)
            XCTAssertEqual(parsed.target.address, "https://workbench.test")
            XCTAssertEqual(parsed.target.instruction, message)
            let intent = try await localIntent(parsed)
            XCTAssertEqual(intent.kind, .run)
        }
        for message in [
            "Load test this", "Performance test this", "Do a performance test of this API",
        ] {
            let first = try AgentMessageInput(
                message: message, hasCollection: false, current: current)
            XCTAssertEqual(first.source, .current)
            let next = try AgentMessageInput(
                message: message, hasCollection: false, current: current, last: direct)
            XCTAssertEqual(next.source, .address)
            XCTAssertEqual(next.target.address, direct.target.address)
        }
        for prompt in ["Check if it works", "Run twenty requests, two at a time", "Ping the API"] {
            let implicit = try AgentMessageInput(
                message: prompt, hasCollection: false, current: current)
            XCTAssertEqual(implicit.source, .current)
            _ = try await localIntent(implicit)
        }
        let file = "Run this attached JSON file"
        let input = try AgentMessageInput(
            message: "https://stage.test", hasCollection: true, current: current, pending: file)
        XCTAssertEqual(input.source, .file)
        XCTAssertEqual(input.target.instruction, file)
        let phrase = "Could you please run my current request against https://stage.test again?"
        let parsedOverride = try AgentMessageInput(
            message: phrase, hasCollection: false, current: current)
        XCTAssertEqual(parsedOverride.source, .current)
        XCTAssertEqual(
            parsedOverride.target.instruction,
            "Could you please run my current request against the selected server again?")
    }

    func testUnsafeMessagesDoNotReachPlanning() {
        for message in [
            "POST https://service.test", "Run https://a.test https://b.test",
            "GET https://user:password@service.test", "GET https://service.test/?token=private",
            "Run https://service.test with token private",
            "Run private.json against https://a.test",
            "Run ~/private.json", "Send Authorization: private", "Run file:///private",
        ] {
            XCTAssertThrowsError(try AgentMessageInput(message: message, hasCollection: false))
            XCTAssertFalse(AgentMessageInput.displayText(message).contains("private.json"))
            XCTAssertFalse(AgentMessageInput.displayText(message).contains("service.test"))
        }
    }
}
