import XCTest

@testable import RillCore

final class AgentMessageInputTests: XCTestCase, @unchecked Sendable {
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

    func testUnsafeMessagesDoNotReachPlanning() {
        for message in [
            "Run https://a.test https://b.test",
            "GET https://user:password@service.test", "GET https://service.test/?token=private",
            "Run https://service.test with token private",
            "Run ~/private.json", "Send Authorization: private", "Run file:///private",
        ] {
            XCTAssertThrowsError(try AgentTarget(message: message, address: "", allowPath: true))
            XCTAssertFalse(AgentMessageInput.displayText(message).contains("private.json"))
            XCTAssertFalse(AgentMessageInput.displayText(message).contains("service.test"))
        }
    }
}
