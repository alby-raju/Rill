import XCTest

@testable import RillCore

final class RequestURLTokenTests: XCTestCase {
    private func matches(_ part: RequestURLToken.Part, in text: String) -> [String] {
        RequestURLToken.highlights(in: text).filter { $0.part == part }.map {
            (text as NSString).substring(with: $0.range)
        }
    }

    func testPreservesUnicodeSpellingDelimitersAndRepeatedParameters() {
        let text = "  HTTPS://佐藤.example:8080/🥝/:user-id?tag=a%26b&tag=é=x&flag&empty=#x=y"
        XCTAssertEqual(matches(.scheme, in: text), ["HTTPS"])
        XCTAssertEqual(matches(.host, in: text), ["佐藤.example"])
        XCTAssertEqual(matches(.port, in: text), ["8080"])
        XCTAssertEqual(matches(.path, in: text), ["/🥝/:user-id"])
        XCTAssertEqual(matches(.parameter, in: text), [":user-id"])
        XCTAssertEqual(matches(.queryName, in: text), ["tag", "tag", "flag", "empty"])
        XCTAssertEqual(matches(.queryValue, in: text), ["a%26b", "é=x"])
    }

    func testHandlesPartialInputBareHostsAndShortcuts() {
        XCTAssertEqual(matches(.host, in: "127.0.0.1:65220/health"), ["127.0.0.1"])
        XCTAssertEqual(matches(.port, in: ":65220/health"), ["65220"])
        XCTAssertEqual(matches(.host, in: "://example.test:443"), ["example.test"])
        XCTAssertEqual(matches(.scheme, in: "http://"), ["http"])
        XCTAssertEqual(matches(.port, in: "http://[2001:db8:"), [])
        XCTAssertEqual(matches(.host, in: "http://user@host:123/"), ["host"])
        XCTAssertEqual(matches(.host, in: "http://[::1]:123/"), ["[::1]"])
        XCTAssertEqual(matches(.port, in: "http://[::1]:123/"), ["123"])
        XCTAssertEqual(matches(.queryValue, in: "host?url=http://a.b:123/x"), ["http://a.b:123/x"])
    }

    func testTemplatesAreOpaqueAndEscapedReferencesAreLiteral() {
        let text = #"{{host🪐}}:{{port}}/\:escaped/:id?q={{secret:token}}&n={{a?b&c}}&x=\{{lit}}"#
        XCTAssertEqual(matches(.host, in: text), ["{{host🪐}}"])
        XCTAssertEqual(matches(.port, in: text), ["{{port}}"])
        XCTAssertEqual(matches(.parameter, in: text), [":id"])
        XCTAssertEqual(matches(.queryName, in: text), ["q", "n", "x"])
        XCTAssertEqual(
            matches(.variable, in: text),
            ["{{host🪐}}", "{{port}}", "{{secret:token}}", "{{a?b&c}}"])
    }

    func testOversizedAddressesAndDenseQueriesFallBackToPlainText() {
        XCTAssertTrue(RequestURLToken.highlights(in: String(repeating: "x", count: 8193)).isEmpty)
        XCTAssertTrue(
            RequestURLToken.highlights(in: "h" + String(repeating: "/:id", count: 256)).isEmpty)
        XCTAssertTrue(
            RequestURLToken.highlights(in: "h?" + String(repeating: "q=v&", count: 256)).isEmpty)
    }
}
