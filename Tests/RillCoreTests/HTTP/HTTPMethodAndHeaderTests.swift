import XCTest

@testable import RillCore

final class HTTPMethodAndHeaderTests: XCTestCase {
    func testPersistCustomMethodsAndRejectInvalidTokens() throws {
        for name in ["PROPFIND", "MKCOL", "M-SEARCH", "REPORT", "MyMethod"] {
            let method = try XCTUnwrap(HTTPMethod(rawValue: name))
            let encoded = try JSONEncoder().encode(method)
            XCTAssertEqual(String(decoding: encoded, as: UTF8.self), "\"\(name)\"")
            XCTAssertEqual(try JSONDecoder().decode(HTTPMethod.self, from: encoded), method)
        }
        for name in ["", "foo bar", "GET\nX", "Δ", "GET:", String(repeating: "A", count: 65)] {
            XCTAssertNil(HTTPMethod(rawValue: name))
            XCTAssertThrowsError(
                try JSONDecoder().decode(HTTPMethod.self, from: JSONEncoder().encode(name)))
        }
    }

    func testRepeatOrderingAndProtectedHeaders() throws {
        var draft = RequestDraft()
        draft.url = "https://example.invalid"
        draft.method = try XCTUnwrap(HTTPMethod(rawValue: "PROPFIND"))
        draft.headers = [
            Field(name: "X-Tag", value: "first"), Field(name: "x-tag", value: "second"),
        ]
        let request = try RequestEngine.prepare(draft, environment: nil)
        XCTAssertEqual(request.httpMethod, "PROPFIND")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Tag"), "first, second")
        for name in [
            "Host", "Authorization", "Cookie", "Content-Length", "Transfer-Encoding", "X-API-Key",
        ] {
            draft.headers = [
                Field(name: name, value: "a"), Field(name: name.lowercased(), value: "b"),
            ]
            XCTAssertThrowsError(try RequestEngine.prepare(draft, environment: nil))
        }
    }

    func testVariablePathsAreMaskedInPreview() throws {
        var draft = RequestDraft()
        draft.url = "https://example.invalid/users/:id"
        draft.pathParameters = [Field(name: "id", value: "private fixture")]
        let preview = try RequestEngine.preview(draft, environment: nil)
        XCTAssertFalse(preview.summary.url.contains("private"))
        XCTAssertEqual(
            try RequestEngine.prepare(draft, environment: nil).url?.path, "/users/private fixture")
    }
}
