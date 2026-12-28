import XCTest

@testable import RillCore

final class AgentWorkspaceActionTests: XCTestCase {
    func testModelSelectsIntentAndReturnsOnlyAReference() throws {
        let turn = try AgentConversation(message: "Would you give checkout a whirl?")
        guard
            case .workspace(let action) = try turn.interpret(
                #"{"action":"workspace","operation":"run","source":"named","name":"checkout","collection":""}"#
            )
        else { return XCTFail("Expected a workspace reference") }
        XCTAssertEqual(action.source, .named)
        XCTAssertEqual(action.name, "checkout")
        XCTAssertEqual(action.intent, AgentIntent(kind: .run))
        let followUp = try AgentConversation(message: "What came back from checkout?")
        guard
            case .workspace(let query) = try followUp.interpret(
                #"{"action":"workspace","operation":"results","source":"named","name":"checkout","collection":""}"#
            )
        else { return XCTFail("Expected a read-only result query") }
        XCTAssertNil(query.intent)
    }

    func testModelCannotInventTrafficOrSupplyAnAddress() throws {
        let turn = try AgentConversation(message: "Send")
        for response in [
            #"{"action":"workspace","operation":"run","source":"named","name":"x","collection":"","url":"https://evil.test"}"#,
            #"{"action":"workspace","operation":"run","source":"named","name":"x","collection":"","approve":true}"#,
            #"{"action":"workspace","operation":"load","source":"unspecified","name":"","collection":""}"#,
            #"{"action":"workspace","operation":"delete","source":"current","name":"","collection":""}"#,
        ] { XCTAssertThrowsError(try turn.interpret(response)) }
        let repeated =
            #"{"action":"workspace","operation":"load","source":"collection","name":"Orders v2","collection":""}"#
        guard
            case .workspace(let load) = try AgentConversation(
                message: "Try Orders v2 twenty times with concurrency two"
            ).interpret(repeated)
        else { return XCTFail() }
        XCTAssertEqual(load.intent, AgentIntent(kind: .load, count: 20, concurrency: 2))
        XCTAssertThrowsError(
            try AgentConversation(message: "Run Orders v2 501 times").interpret(repeated))
    }

    func testDirectSelectionRequiresSeparateWholeTitleAndParentSpans() throws {
        let suggestion =
            #"{"action":"workspace","operation":"run","source":"request","name":"Login","collection":"Login Services"}"#
        let turn = try AgentConversation(message: "Run Login in Login Services")
        guard case .workspace(let action) = try turn.interpret(suggestion) else { return XCTFail() }

        for text in [
            "Run Login in Login Services", "In LOGIN SERVICES, try Login",
            "Run “Login” in 'Login Services'", "Try Login Services (Login)",
        ] {
            XCTAssertTrue(action.hasGroundedName(in: text), text)
        }
        for text in [
            "Run Login", "Run Login Services", "Run Login2 in Login Services",
            "Run PreLogin in Login Services", "Run Login_Copy in Login Services",
            "Run Login in Login ServicesBackup", "Run Login in Test-Login Services",
        ] {
            XCTAssertFalse(action.hasGroundedName(in: text), text)
        }
        let noTarget =
            #"{"action":"workspace","operation":"run","source":"request","name":"","collection":"Login Services"}"#
        XCTAssertThrowsError(try turn.interpret(noTarget))
    }

    func testQuotedTitlesKeepTrafficOutsideTheName() throws {
        let single =
            #"{"action":"workspace","operation":"run","source":"named","name":"Checkout","collection":""}"#
        for text in ["Run “Checkout”", "Try 'Checkout'!", "Give \"Checkout\" a whirl."] {
            guard
                case .workspace(let action) = try AgentConversation(message: text)
                    .interpret(single)
            else { return XCTFail(text) }
            XCTAssertTrue(action.hasGroundedName(in: text), text)
            XCTAssertEqual(action.intent, AgentIntent(kind: .run), text)
        }
        let repeated =
            #"{"action":"workspace","operation":"load","source":"request","name":"Orders v2","collection":"Site 12"}"#
        let text = "In «Site 12», try “Orders v2” four times with concurrency two"
        guard
            case .workspace(let action) = try AgentConversation(message: text)
                .interpret(repeated)
        else { return XCTFail() }
        XCTAssertTrue(action.hasGroundedName(in: text))
        XCTAssertEqual(action.intent, AgentIntent(kind: .load, count: 4, concurrency: 2))
    }

    func testTrafficChecksCannotChangeTheProposedOperation() throws {
        let single =
            #"{"action":"workspace","operation":"run","source":"named","name":"Checkout","collection":""}"#
        let repeated =
            #"{"action":"workspace","operation":"load","source":"named","name":"Checkout","collection":""}"#
        for text in ["Benchmark Checkout", "Give Checkout a try twice", "Run Checkout 5 times"] {
            XCTAssertThrowsError(try AgentConversation(message: text).interpret(single), text)
        }
        XCTAssertThrowsError(try AgentConversation(message: "Run Checkout").interpret(repeated))
        for text in [
            "Never run “Checkout”", "Run “Checkout” 501 times", "Try Checkout every 5 seconds",
            "Run Checkout 6 times with 7 workers",
        ] {
            XCTAssertThrowsError(try AgentConversation(message: text).interpret(repeated), text)
            XCTAssertThrowsError(try AgentConversation(message: text).interpret(single), text)
        }
    }

    func testModelCanProposeActionsInFreeFormLanguage() throws {
        let single =
            #"{"action":"workspace","operation":"run","source":"named","name":"Checkout","collection":""}"#
        for text in [
            "Checkout — shall we give it a whirl?", "¿Probamos Checkout?",
            "I’m ready for Checkout!",
        ] {
            guard
                case .workspace(let action) = try AgentConversation(message: text).interpret(single)
            else { return XCTFail(text) }
            XCTAssertEqual(action.intent, AgentIntent(kind: .run))
        }
        let load =
            #"{"action":"workspace","operation":"load","source":"named","name":"Checkout","collection":""}"#
        for text in [
            "Checkout -5 times", "Checkout 2.5 times", "Don’t benchmark Checkout", "Checkout 5000x",
        ] {
            XCTAssertThrowsError(try AgentConversation(message: text).interpret(load), text)
        }
    }

    func testWorkspaceHintsOnlyRepeatUserSuppliedTitlesOnDevice() throws {
        var workspace = Workspace()
        var request = RequestDraft()
        request.name = "Customers"
        request.url = "https://private.test/customer"
        request.credential = "private-credential"
        workspace.requests = [request]
        workspace.collections = [
            RequestCollection(name: "Reports"), RequestCollection(name: "private-name"),
        ]
        let turn = try AgentConversation(
            message: "Could we try reports?", workspace: workspace, previousRequest: request)
        let device = try turn.input(for: .device)
        let bob = try turn.input(for: .bob)
        XCTAssertTrue(device.contains("collection “reports”"))
        XCTAssertFalse(bob.contains("collection “reports”"))
        for input in [device, bob] {
            XCTAssertTrue(input.contains("Earlier chat target"))
            XCTAssertFalse(input.contains("Customers"))
            XCTAssertFalse(input.contains("private"))
            XCTAssertFalse(input.contains(request.id.uuidString))
        }
    }

    func testOnDeviceFollowUpGetsAPurposeWithoutRevealingTheEndpoint() throws {
        var draft = RequestDraft()
        draft.name = "Internal service"
        draft.url = "https://internal.test/api/v1/admin/summary?token=hidden"
        let turn = try AgentConversation(message: "What should I test?", current: draft)
        let local = try turn.input(for: .device)
        XCTAssertTrue(local.contains("administrative"))
        XCTAssertFalse(local.contains("internal"))
        XCTAssertFalse(local.contains("hidden"))
        XCTAssertFalse(try turn.input(for: .bob).contains("administrative"))
        XCTAssertFalse(
            try AgentConversation(
                message: "How do I test this?", current: draft,
                hasCollection: true
            ).input(for: .device).contains("administrative"))
    }
}
