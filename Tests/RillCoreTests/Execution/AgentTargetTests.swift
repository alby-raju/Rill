import XCTest

@testable import RillCore

final class AgentTargetTests: XCTestCase {
    func testOnlyTheOperatorSetsTheTarget() throws {
        let target = try AgentTarget(
            message: "Load test https://host.test:8443/a%2Fb 20 times", address: "", allowPath: true
        )
        XCTAssertEqual(target.origin, "https://host.test:8443")
        XCTAssertEqual(target.address, "https://host.test:8443/a%2Fb")
        XCTAssertEqual(target.instruction, "Load test the selected server 20 times")
        XCTAssertEqual(
            try AgentTarget(
                message: "Run this collection", address: "http://127.0.0.1:8080/", allowPath: false
            ).origin, "http://127.0.0.1:8080")
    }

    func testInlinePunctuationCannotChangeTheRequestPath() throws {
        for mark in [".", ",", "!", ")", ";"] {
            let url = "https://host.test/health" + mark
            XCTAssertThrowsError(
                try AgentTarget(message: "Load test \(url) 20 times", address: "", allowPath: true))
            XCTAssertEqual(
                try AgentTarget(message: "Run this request", address: url, allowPath: true).address,
                url)
        }
    }

    func testWordSeparatorSurvivesWithoutPermittingPathsOrCredentials() throws {
        let text = "Inspect Retail / Catalogue please"
        XCTAssertEqual(try AgentTarget.split(text).instruction, text)
        for unsafe in [
            "Inspect /etc/hosts", "Open folder/file.json", "Open ~/Desktop",
            "Folder / /private/data", "Bearer / PRIVATE_VALUE", "Upload / tmp/file",
            "Read ../data", "Send user / token = PRIVATE",
        ] {
            XCTAssertThrowsError(try AgentTarget.split(unsafe))
        }
    }

    func testAssignmentGuardAdmitsOnlyASingleStandardMethodArgument() throws {
        for method in HTTPMethod.allCases {
            let message = "Change the setting = " + method.rawValue
            XCTAssertEqual(try AgentTarget.split(message).instruction, message)
            XCTAssertThrowsError(try AgentTarget.split("Bearer = " + method.rawValue))
            XCTAssertThrowsError(try AgentTarget.split("secret = " + method.rawValue))
        }
        for value in ["PRIVATE", "DELETE_private", "/GET", "GET=GET", "GET PRIVATE"] {
            XCTAssertThrowsError(try AgentTarget.split("Change field = " + value))
        }
    }

    func testAmbiguousOrPrivateInputsStayLocal() {
        for message in [
            "Run https://a.test https://b.test", "Run http://user:pass@host",
            "run https://api.test/?token=x", "Send Authorization: private", "Run @~/private",
            "Run /tmp/private.json", "Run https://service.test/custom", "Run {{secret:key}}",
        ] {
            XCTAssertThrowsError(
                try AgentTarget(message: message, address: "https://api.test", allowPath: false),
                message)
        }
        XCTAssertThrowsError(
            try AgentTarget(message: "run", address: "file:///private", allowPath: true))
    }
}
