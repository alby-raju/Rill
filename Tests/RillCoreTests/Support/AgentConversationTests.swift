import XCTest

@testable import RillCore

final class AgentConversationTests: XCTestCase {
    func testDeviceAdviceEndsWithCurrentQuestionAndKeepsPrivateDataLocal() throws {
        var history = AgentConversation.History()
        let first = try AgentConversation(message: "What does a 404 mean?")
        history.record(first, reply: .answer("The resource was not found."))
        var request = RequestDraft()
        request.credential = "private-credential"
        request.url = "https://example.invalid/private-route"
        request.body = "private-payload"
        let turn = try AgentConversation(
            message: "How do I troubleshoot it?", history: history, current: request)
        let data = Data(try turn.input(for: .device).utf8)
        let prompt = try JSONDecoder().decode(AgentConversation.Input.self, from: data).advicePrompt
        XCTAssertTrue(prompt.contains("Earlier assistant: The resource was not found."))
        XCTAssertTrue(prompt.hasSuffix("Latest user question: How do I troubleshoot it?"))
        XCTAssertFalse(prompt.contains("private-"))
    }

    func testQuestionsAndClarificationNeedNoDestinationOrRecognizedVerb() throws {
        for question in [
            "Hey, what can you do?", "Why would this return HTTP 415?",
            "How does bearer authentication work?", "What is the Authorization header for?",
            "Why is my token expired today?", "What should I test with application/json?",
            "Don't run anything. Walk me through the response.",
            "Could you suggest edge cases for a batch of 500 orders?",
        ] {
            let turn = try AgentConversation(message: question)
            XCTAssertTrue(try turn.input(for: .bob).contains("user"))
            let answer = try turn.interpret(#"{"action":"answer","message":"Which method?"}"#)
            XCTAssertEqual(answer, .answer("Which method?"))
        }
        let other = try AgentConversation(message: "Write a poem")
        XCTAssertEqual(try other.interpret(#"{"action":"outside"}"#), .outsideScope)
    }

    func testRecentConversationAndResultsUseMetadataOnly() throws {
        var draft = RequestDraft()
        draft.name = "hidden-name"
        draft.url = "https://hidden.example/private-path"
        draft.method = .POST
        draft.body = #"{"a":"hidden-body"}"#
        draft.headers = [Field(name: "hidden-field", value: "hidden-value")]
        draft.auth = .bearer
        draft.credential = "hidden-credential"
        draft.expectedStatus = "201"
        draft.parameters = [Field(name: "query", value: "hidden-query")]
        var history = AgentConversation.History()
        let first = try AgentConversation(message: "Try https://hidden.example/private-path")
        history.record(first, reply: .review(.init(kind: .run)))
        history.record(
            AgentReceipt(
                passed: 0, failed: 1, cancelled: false, total: 1, duration: 0.9, p95: 0.78,
                statuses: [415: 1], issues: ["hidden-issue"], checkCount: 2, failedChecks: 1))
        let next = try AgentConversation(
            message: "Why did it fail?", history: history, current: draft)
        let input = try next.input(for: .bob)
        for visible in [
            "POST", "HTTP 415", "780.0 ms", "201", "Why did it fail?", "Try the selected server",
        ] {
            XCTAssertTrue(input.contains(visible), visible)
        }
        XCTAssertFalse(input.contains("hidden"))
        XCTAssertFalse(input.contains("private-path"))
        XCTAssertFalse(first.display.contains("hidden"))
        history.record(next, reply: .answer("Check the Content-Type. @private.txt"))
        let followUp = try AgentConversation(message: "Can you do that?", history: history)
        let payload = try followUp.input(for: .bob)
        XCTAssertTrue(payload.contains("Content-Type"))
        XCTAssertFalse(payload.contains("@"))
        let collection = try AgentConversation(
            message: "What can I test?", current: draft, hasCollection: true)
        XCTAssertFalse(try collection.input(for: .bob).contains("POST"))
    }

    func testBoundsAndInjectionProtectionBeforeAnyInference() throws {
        for input in [
            "@private.txt", "Run @/etc/private", "/command", "Run $(whoami)",
            "Run | cat", "run\n/command", "Run this; exit", "run --trust",
            "run {{secret:test}}", "Bearer hidden", "Bearer token hidden", "token: abc",
            "Authorization: Basic secret", "My password is hunter2", "API key private",
            "https://user:pw@api.test", "https://example.test/?token=private",
            "GET https://first.test https://second.test", String(repeating: "a", count: 4097),
        ] {
            XCTAssertThrowsError(try AgentConversation(message: input), input)
        }
        var history = AgentConversation.History()
        for i in 0..<8 {
            let turn = try AgentConversation(message: "Question \(i)")
            history.record(turn, reply: .answer(String(repeating: "x", count: 2000)))
        }
        let turn = try AgentConversation(message: "Explain the last one", history: history)
        XCTAssertFalse(try turn.input(for: .bob).contains("Question 3"))
        XCTAssertTrue(try turn.input(for: .device).contains("Question 7"))
        XCTAssertLessThanOrEqual(try turn.input(for: .device).utf8.count, 3200)
    }

    func testRepliesCannotSelectTrafficOrBypassReview() throws {
        let turn = try AgentConversation(message: "Give it a whirl", current: RequestDraft())
        let single = #"{"action":"run","count":1,"concurrency":1}"#
        XCTAssertEqual(try turn.interpret(single), .review(.init(kind: .run)))
        let reporting = try AgentConversation(
            message: "Fire it off and tell me what happens.", current: RequestDraft())
        let fenced = "```json\n" + single + "\n```"
        XCTAssertEqual(try reporting.interpret(fenced), .review(.init(kind: .run)))
        for invalid in [
            #"{"action":"run","url":"https://evil.test","count":1,"concurrency":1}"#,
            #"{"action":"load","count":10,"concurrency":1}"#,
            #"{"action":"answer","message":"ok","action":"run"}"#,
            #"{"action":"outside","message":"other"}"#,
            #"{"action":"answer","message":"ok","approve":true}"#,
            #"{"action":"edit","edit":{"kind":"url","value":"https://evil.test"}}"#,
            #"{"action":"exec","command":"foo"}"#, #"{"action":"answer","message":" "}"#,
            #"{"action":"answer","message":"\u0000"}"#, "ok", single + single,
        ] {
            XCTAssertThrowsError(try turn.interpret(invalid), invalid)
        }
        let refusal = try AgentConversation(message: "Don't run it", current: RequestDraft())
        XCTAssertThrowsError(try refusal.interpret(single))
    }

    func testEditingRequiresTheOpenRequestAndSeparateAction() throws {
        var draft = RequestDraft()
        draft.method = .POST
        draft.url = "https://api.test"
        let edit = #"{"action":"edit","edit":{"kind":"json","value":"{\"name\":\"Sam\"}"}}"#
        for turn in [
            try AgentConversation(message: "Draft a sample payload"),
            try AgentConversation(message: "Add a body", current: draft, hasCollection: true),
            try AgentConversation(message: "Change https://other.test", current: draft),
        ] {
            XCTAssertThrowsError(try turn.interpret(edit))
        }
        let turn = try AgentConversation(message: "Add a JSON payload", current: draft)
        guard case .edit(let suggestion) = try turn.interpret(edit) else {
            return XCTFail("Expected an edit for review")
        }
        XCTAssertTrue(draft.body.isEmpty)
        XCTAssertEqual(try suggestion.applying(to: draft).body, #"{"name":"Sam"}"#)
        for message in ["Send this JSON request", "Try the POST endpoint"] {
            let parsed = try AgentMessageInput(
                message: message, hasCollection: false, current: draft)
            XCTAssertEqual(parsed.source, .current)
            let run = try AgentConversation(message: message, current: draft)
            XCTAssertEqual(
                try run.interpret(#"{"action":"run","count":1,"concurrency":1}"#),
                .review(.init(kind: .run)))
        }
        XCTAssertThrowsError(
            try AgentMessageInput(
                message: "Try the DELETE endpoint", hasCollection: false, current: draft))
    }
}
