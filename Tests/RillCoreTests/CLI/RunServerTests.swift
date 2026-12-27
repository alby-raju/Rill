import XCTest

@testable import RillCore

final class RunServerTests: XCTestCase {
    private func draft(_ address: String) -> RequestDraft {
        var request = RequestDraft()
        request.url = address
        return request
    }

    func testOnlyAnHTTPOrHTTPSOriginCanBeATarget() throws {
        for invalid in [
            "", "example.test", "//example.test", "file:///tmp", "ftp://example.test",
            "https://", "https://:8443", "https://bad host", "https://user:pass@example.test",
            "https://example.test:", "http://example.test:0", "http://example.test:65536",
            "https://example.test/path", "https://example.test?q=one", "https://example.test/#f",
            "https://%65xample.test", "https://example.test\\other",
            "https://" + String(repeating: "a", count: 256),
        ] {
            XCTAssertThrowsError(try RunServer(invalid), invalid) { error in
                guard case RunServer.Failure.invalidOrigin = error else {
                    return XCTFail("Expected an invalid origin")
                }
            }
        }
        XCTAssertNoThrow(try RunServer("http://127.0.0.1:8080/"))
        XCTAssertNoThrow(try RunServer("https://[::1]:8443"))
    }

    func testOnlyTheOriginChangesAfterExpansionAndOnlyWithinTheOverrideScope() throws {
        var request = draft("{{base}}/a%2Fb/:item//end?q=%2f+%20&q=second#local")
        request.pathParameters = [Field(name: "item", value: "{{identifier}}")]
        request.parameters = [Field(name: "q", value: "+ /&é"), Field(name: "empty")]
        let environment = WorkflowEngine.environment([
            "base": "http://original.test:8123", "identifier": "x/y ?#",
        ])
        let suffix = "/a%2Fb/x%2Fy%20%3F%23//end?q=%2f+%20&q=second&q=%2B%20%2F%26%C3%A9&empty="
        func address() throws -> String {
            let prepared = try RequestEngine.prepare(request, environment: environment)
            return try XCTUnwrap(prepared.url).absoluteString
        }
        let original = try address()
        XCTAssertEqual(original, "http://original.test:8123" + suffix)
        try RunServer.$current.withValue(RunServer("https://staging.test:9443/")) {
            let staged = try address()
            XCTAssertEqual(staged, "https://staging.test:9443" + suffix)
            let nested = try RunServer.$current.withValue(RunServer("https://other.test")) {
                try address()
            }
            XCTAssertEqual(nested, "https://other.test" + suffix)
            XCTAssertEqual(try address(), staged)
        }
        XCTAssertEqual(try address(), original)
    }

    func testPlanningAndPreparationRejectExpandedHTTPSDowngrades() throws {
        let request = draft("{{origin}}/orders")
        let environment = WorkflowEngine.environment(["origin": "HTTPS://secure.test"])
        let target = try RunServer("http://127.0.0.1:8080")
        try RunServer.$current.withValue(target) {
            func check(_ error: Error) {
                guard case RunServer.Failure.downgrade = error else {
                    return XCTFail("Expected an HTTPS downgrade rejection")
                }
            }
            XCTAssertThrowsError(
                try RequestEngine.prepareForPlanning(request, environment: environment)
            ) { check($0) }
            XCTAssertThrowsError(try RequestEngine.prepare(request, environment: environment)) {
                check($0)
            }
        }
    }

    func testExplicitHostIsRejectedAfterExpansionAndAuthentication() throws {
        let environment = WorkflowEngine.environment(["field": "hOsT"])
        let target = try RunServer("https://staging.test")
        var header = draft("https://original.test")
        header.headers = [
            Field(name: "X-Token", value: "{{secret:example}}"),
            Field(name: "{{field}}", value: "original.test"),
        ]
        var key = draft(header.url)
        key.auth = .apiKey
        key.apiKeyLocation = .header
        key.apiKeyName = "Host"
        key.credential = "original.test"
        try RunServer.$current.withValue(target) {
            for request in [header, key] {
                XCTAssertThrowsError(
                    try RequestEngine.prepareForPlanning(request, environment: environment)
                ) { error in
                    guard case RunServer.Failure.conflictingHost = error else {
                        return XCTFail("Expected a conflicting Host header")
                    }
                }
            }
            header.headers[1].enabled = false
            let deferred = try RequestEngine.prepareForPlanning(header, environment: environment)
            XCTAssertTrue(deferred)
        }
    }

    func testOriginPreviewOmitsRequestDataAndDefersUncertainDestinations() throws {
        var environment = WorkflowEngine.environment([
            "service": "API.EXAMPLE.TEST", "secretHost": "{{secret:example}}",
            "alias": "{{private}}", "dynamicHost": "{{ $uuid }}.example.test",
        ])
        var masked = Field(name: "private", value: "private.example.test")
        masked.isMasked = true
        environment.variables.append(masked)
        func preview(_ address: String, dynamic: Bool = false) -> String {
            RunServer.preview(draft(address), environment: environment, dynamic: dynamic)
        }
        XCTAssertEqual(
            preview("https://{{service}}/private/path?token=hidden#hide"),
            "https://api.example.test:443")
        XCTAssertEqual(preview("http://127.0.0.1:8000/path"), "http://127.0.0.1:8000")
        XCTAssertEqual(preview("https://known.test", dynamic: true), "deferred")
        for address in [
            "https://{{secret:example}}", "https://{{secretHost}}", "https://{{alias}}",
            "https://{{private}}.example.test", "https://{{unknown}}",
            "https://{{$uuid}}.example.test", "https://{{ $uuid }}.example.test",
            "https://{{dynamicHost}}", "https://user:password@example.test/path",
        ] {
            XCTAssertEqual(preview(address), "deferred", address)
        }
        let target = try RunServer("https://override.test:8443")
        RunServer.$current.withValue(target) {
            XCTAssertEqual(
                preview("https://{{secret:example}}/private", dynamic: true),
                "https://override.test:8443")
        }
    }
}
