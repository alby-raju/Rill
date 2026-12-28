import XCTest

@testable import RillCore
@testable import RillIntelligence

final class AgentWorkspaceActionTests: XCTestCase {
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
    func testTypedLoadLimitsRejectDefaultsCoercionAndUnknownFields() throws {
        let turn = try AgentConversation(message: "Try this in parallel", current: RequestDraft())
        func decode(_ n: String, _ c: String) throws -> AgentIntent? {
            guard
                case .workspace(let proposal) = try turn.interpret(
                    #"{"action":"workspace","source":"current","operation":"load","name":"","collection":"","count":\#(n),"concurrency":\#(c)}"#
                )
            else { return nil }
            return proposal.intent
        }
        XCTAssertEqual(
            try decode("500", "10"), AgentIntent(kind: .load, count: 500, concurrency: 10))
        for (n, c) in [
            ("0", "1"), ("1", "2"), ("501", "1"), ("20", "11"), ("1.0", "1"), ("1e1", "1"),
            ("true", "1"), ("1", "null"), ("10", "0"), ("10", "1,\"approve\":true"),
        ] {
            XCTAssertThrowsError(try decode(n, c))
        }
    }
}
