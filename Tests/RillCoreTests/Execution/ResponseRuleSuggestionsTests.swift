import Foundation
import XCTest

@testable import RillCore

final class ResponseRuleSuggestionsTests: XCTestCase {
    func testBooleanSuggestionsRunAgainstTheSourceResponse() throws {
        for value in [true, false] {
            let response = RunnerTests.exchange(
                RequestDraft(), body: #"{"ok":\#(value),"token":"private"}"#)
            let suggestions = ResponseRuleSuggestions(response: response)
            let assertion = try XCTUnwrap(suggestions.assertion)
            let extraction = try XCTUnwrap(suggestions.extraction)

            XCTAssertEqual(assertion.kind, .jsonEquals)
            XCTAssertEqual(assertion.selector, "$.ok")
            XCTAssertEqual(assertion.expected, String(value))
            XCTAssertEqual(extraction.kind, .json)
            XCTAssertEqual(extraction.selector, "$.ok")
            XCTAssertEqual(extraction.variable, "isHealthy")
            XCTAssertTrue(ResponseRules.evaluate([assertion], response: response)[0].passed)
            XCTAssertEqual(
                try ResponseRules.extract([extraction], response: response),
                ["isHealthy": String(value)])
        }
    }

    func testStatusAndHeaderFallbackDoesNotPersistResponseValues() throws {
        var response = RunnerTests.exchange(
            RequestDraft(), body: #"{"ok":"private","token":"private"}"#, status: 201)
        response.headers.append(Field(name: "content-TYPE", value: "text/plain; note=private"))
        let suggestions = ResponseRuleSuggestions(response: response)
        let assertion = try XCTUnwrap(suggestions.assertion)
        let extraction = try XCTUnwrap(suggestions.extraction)

        XCTAssertEqual(assertion.kind, .status)
        XCTAssertEqual(assertion.expected, "201")
        XCTAssertEqual(assertion.selector, "")
        XCTAssertEqual(extraction.kind, .header)
        XCTAssertEqual(extraction.selector, "Content-Type")
        XCTAssertEqual(extraction.variable, "contentType")
        XCTAssertEqual(
            try ResponseRules.extract([extraction], response: response),
            ["contentType": "text/plain; note=private"])
        response.headers.append(Field(name: "Content-Type", value: "application/json"))
        XCTAssertNil(ResponseRuleSuggestions(response: response).extraction)
    }

    func testIncompleteAmbiguousAndLargeBodiesDoNotSuggestJSONRules() {
        let body = #"{"ok":true}"#
        var truncated = RunnerTests.exchange(RequestDraft(), body: body)
        truncated.bodyWasTruncated = true
        let ambiguous = RunnerTests.exchange(RequestDraft(), body: #"{"ok":true,"ok":false}"#)
        let large = RunnerTests.exchange(
            RequestDraft(), body: body + String(repeating: " ", count: 16 * 1024))

        for response in [truncated, ambiguous, large] {
            let suggestions = ResponseRuleSuggestions(response: response)
            XCTAssertEqual(suggestions.assertion?.kind, .status)
            XCTAssertNil(suggestions.extraction)
        }
    }

    func testNoSuggestedRulesWithoutAnHTTPResponse() {
        let failed = RunnerTests.exchange(RequestDraft(), body: #"{"ok":true}"#, status: 0)
        for response in [nil, failed] {
            let suggestions = ResponseRuleSuggestions(response: response)
            XCTAssertNil(suggestions.assertion)
            XCTAssertNil(suggestions.extraction)
        }
    }
}
