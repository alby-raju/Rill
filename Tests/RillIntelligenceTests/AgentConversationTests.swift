import XCTest

@testable import RillCore
@testable import RillIntelligence

final class AgentConversationTests: XCTestCase {
    func testOutcomeClaimsAreNotReceiptsOrHistory() throws {
        let tool = AgentCapability("createRequest", "Draft", arguments: .targetAndValue)
        let turn = try AgentConversation(message: "Create a GET named Alby", capabilities: [tool])
        let pending = try AgentConversation(
            message: "yes", capabilities: [tool], task: .init(review: .application(tool, nil)))
        var history = AgentConversation.History()
        for wire in [
            #"{"action":"answer","message":"New GET request created with name 'alby'."}"#,
            #"{"action":"answer","purpose":"outcome","message":"Saved a file."}"#,
            #"{"action":"answer","purpose":"offer","message":"I can open the panel."}"#,
        ] {
            let reply = try turn.interpret(wire)
            XCTAssertEqual(reply, .unverifiedAnswer)
            XCTAssertEqual(try pending.interpret(wire), .reviewPending)
            history.record(turn, reply: reply)
        }
        let next = try AgentConversation(message: "yes", history: history)
        XCTAssertEqual(
            try pending.interpret(
                #"{"action":"application","tool":"createRequest","target":"","value":""}"#),
            .reviewPending)
        XCTAssertTrue(try next.input().contains(#""recent":[]"#))
        XCTAssertEqual(
            try turn.interpret(
                #"{"action":"answer","purpose":"advice","message":"201 Created indicates success."}"#
            ),
            .answer("201 Created indicates success."))
        XCTAssertThrowsError(
            try turn.interpret(
                #"{"action":"answer","purpose":"advice","message":"ok","approved":true}"#))
    }

    func testMethodChoicesAreScopedToTheEditableRequestAndCurrentTurn() throws {
        var request = RequestDraft()
        request.method = try XCTUnwrap(HTTPMethod(rawValue: "PRIVATE-CUSTOM"))
        var history = AgentConversation.History()
        history.record(try .init(message: "Use PUT"), reply: .answer("Which request?"))
        let turn = try AgentConversation(
            message: "Set this to HEAD", history: history, current: request)
        let data = try turn.input()
        XCTAssertFalse(data.contains("PRIVATE-CUSTOM"))
        let input = try JSONDecoder().decode(AgentConversation.Input.self, from: Data(data.utf8))
        XCTAssertNil(input.activeMethod)
        XCTAssertEqual(input.methodChanges, ["HEAD"])

        request.method = .PATCH
        let active = try AgentConversation(message: "Set this to HEAD", current: request)
        let file = try AgentConversation(
            message: "Use HEAD", current: request, hasCollection: true)
        let address = try AgentConversation(
            message: "Use HEAD at https://example.invalid", current: request)
        for data in try [
            active.input(includeEvidence: false), active.input(includeEdits: false),
            file.input(), address.input(),
        ] {
            let input = try JSONDecoder().decode(
                AgentConversation.Input.self, from: Data(data.utf8))
            XCTAssertNil(input.activeMethod)
            XCTAssertNil(input.methodChanges)
        }
    }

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
        let data = Data(try turn.input().utf8)
        let prompt = try JSONDecoder().decode(AgentConversation.Input.self, from: data).advicePrompt
        XCTAssertTrue(prompt.contains("Earlier assistant: The resource was not found."))
        XCTAssertTrue(prompt.hasSuffix("Latest user message: How do I troubleshoot it?"))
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
            XCTAssertTrue(try turn.input(limit: 12000).contains("user"))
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
                statuses: [415: 1], issues: ["hidden-issue"], checkCount: 2, failedChecks: 1),
            for: first.id)
        let next = try AgentConversation(
            message: "Why did it fail?", history: history, current: draft)
        let input = try next.input(limit: 12000)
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
        let payload = try followUp.input(limit: 12000)
        XCTAssertTrue(payload.contains("Content-Type"))
        XCTAssertFalse(payload.contains("@"))
        let collection = try AgentConversation(
            message: "What can I test?", current: draft, hasCollection: true)
        XCTAssertFalse(try collection.input(limit: 12000).contains("POST"))
    }

    func testApprovalAndRunStayBoundToTheirReviewAcrossQuestions() throws {
        var history = AgentConversation.History()
        let draft = try AgentConversation(message: "Remove the body", current: RequestDraft())
        history.record(
            draft, reply: try draft.interpret(#"{"action":"edit","edit":{"kind":"removeBody"}}"#))
        let first = try AgentConversation(message: "Why?")
        history.record(first, reply: .answer("This is a suggestion."))
        history.recordAppliedEdit(for: draft.id)
        let run = try AgentConversation(message: "Run it")
        history.record(run, reply: .review(.init(kind: .run)))
        let second = try AgentConversation(message: "Why?")
        history.record(second, reply: .answer("Awaiting approval."))
        history.record(
            AgentReceipt(
                passed: 1, failed: 0, cancelled: false, total: 1, duration: 0.2, p95: nil,
                statuses: [204: 1], issues: [], checkCount: 1, failedChecks: 0), for: run.id)

        let current = try AgentConversation(message: "What changed?", history: history)
        let data = Data(try current.input().utf8)
        let entries = try JSONDecoder().decode(AgentConversation.Input.self, from: data).recent
        guard entries.count == 4 else { return XCTFail("Expected two reviews and two follow-ups") }
        XCTAssertTrue(entries[0].assistant.contains("Applied to the request."))
        XCTAssertEqual(entries[1].assistant, "This is a suggestion.")
        XCTAssertTrue(entries[2].assistant.contains("HTTP 204"))
        XCTAssertFalse(entries[2].assistant.contains("Proposed"))
        XCTAssertEqual(entries[3].assistant, "Awaiting approval.")
        for turn in [draft, first, run, second] {
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(turn.id.uuidString))
        }
    }

    func testEvictedReviewCannotAttributeItsReceiptToAnotherTurn() throws {
        var history = AgentConversation.History()
        let old = try AgentConversation(message: "Run it")
        history.record(old, reply: .review(.init(kind: .run)))
        for _ in 0..<4 {
            let followUp = try AgentConversation(message: "Run it")
            history.record(followUp, reply: .answer("Which request?"))
        }
        history.recordAppliedEdit(for: old.id)
        history.record(
            AgentReceipt(
                passed: 1, failed: 0, cancelled: false, total: 1, duration: 0.2, p95: nil,
                statuses: [204: 1], issues: [], checkCount: 1, failedChecks: 0), for: old.id)
        let current = try AgentConversation(message: "Why?", history: history)
        let entries = try JSONDecoder().decode(
            AgentConversation.Input.self, from: Data(try current.input().utf8)
        ).recent
        XCTAssertEqual(entries.map(\.assistant), Array(repeating: "Which request?", count: 4))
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
        XCTAssertFalse(try turn.input(limit: 12000).contains("Question 3"))
        XCTAssertTrue(try turn.input().contains("Question 7"))
        XCTAssertLessThanOrEqual(try turn.input().utf8.count, 3200)
    }

    func testRepliesCannotSelectTrafficOrBypassReview() throws {
        let turn = try AgentConversation(message: "Give it a whirl", current: RequestDraft())
        let single = #"{"action":"run","count":1,"concurrency":1}"#
        // Legacy bare run output cannot imply a target.
        XCTAssertThrowsError(try turn.interpret(single))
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

    func testIntegerToolArgumentsRetainGroundingAndRejectUnitsOrMalformedDigits() throws {
        let tool = AgentCapability(
            "changeLimit", "Set limit", arguments: .targetAndValue, referenceKind: .request,
            valueFormat: .integer)
        let turn = try AgentConversation(
            message: "Change Route 7 to 15 seconds", capabilities: [tool])
        func proposal(_ value: String) throws -> AgentToolCall {
            let raw =
                #"{"action":"application","tool":"changeLimit","target":"Route 7","value":"\#(value)"}"#
            guard case .application(let action) = try turn.interpret(raw) else {
                throw ProposalFailure.response
            }
            return action
        }
        XCTAssertTrue(try proposal("15").valueIsGrounded)
        XCTAssertFalse(try proposal("7").valueIsGrounded)
        for invalid in ["", "+15", "15s", "15 seconds", "1.5", "0xF", "1e3"] {
            XCTAssertThrowsError(try proposal(invalid))
        }
    }

    func testMalformedWorkspaceEditIsAProposalFailure() throws {
        let turn = try AgentConversation(message: "Set the timeout on this request to 14 seconds.")
        let raw =
            #"{"action":"workspace","operation":"edit","source":"current","name":"","collection":"","edit":{"kind":"method","value":"14"}}"#
        XCTAssertThrowsError(try turn.interpret(raw)) { error in
            XCTAssertEqual(error as? ProposalFailure, .response)
        }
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
    }
    func testInspectionKeepsBothOutcomesWithoutReplayingThePrivateName() throws {
        let turn = try AgentConversation(message: "What is inside VeryPrivateGroup?")
        var history = AgentConversation.History()
        history.recordObservation(.init(tool: "catalog", count: 1, subject: .collection), for: turn)
        history.recordObservation(.init(tool: "items", count: 5, subject: .collection), for: turn)
        let next = try AgentConversation(message: "Can I open it?", history: history)
        let input = try next.input()
        XCTAssertFalse(input.contains("VeryPrivateGroup"))
        let entries = try JSONDecoder().decode(AgentConversation.Input.self, from: Data(input.utf8))
            .recent
        XCTAssertEqual(entries.count, 1)
        let summary = try XCTUnwrap(entries.first?.assistant)
        XCTAssertTrue(summary.contains("catalog"))
        XCTAssertTrue(summary.contains("items"))
        XCTAssertTrue(summary.contains("count 5"))
        XCTAssertFalse(try next.input(includeHistory: false).contains("count 5"))
    }
}
