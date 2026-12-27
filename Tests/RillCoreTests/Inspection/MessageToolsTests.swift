import XCTest

@testable import RillCore

final class MessageToolsTests: XCTestCase {
    func testRegexRangesUseUTF16AndReplacementUsesMatchingGroups() throws {
        let text = "🥝 A12 · a34"
        let search = try MessageSearch(text, query: "a(\\d+)", regex: true, matchCase: false)
        XCTAssertEqual(
            search.ranges, [NSRange(location: 3, length: 3), NSRange(location: 9, length: 3)])
        XCTAssertEqual(try search.replacing(1, with: "[$1]"), "🥝 A12 · [34]")
        XCTAssertEqual(try search.replacing(with: "$0=$$$1"), "🥝 A12=$12 · a34=$34")
        XCTAssertThrowsError(try search.replacing(with: "$2"))
        XCTAssertThrowsError(try search.replacing(2, with: "outside"))
        XCTAssertEqual(search.text, text)
        let literal = try MessageSearch("item.1 itemA1", query: ".1", regex: false, matchCase: true)
        XCTAssertEqual(try literal.replacing(with: "$0"), "item$0 itemA1")
        let exact = try MessageSearch(text, query: "A", regex: true, matchCase: true)
        XCTAssertEqual(exact.ranges.count, 1)
    }

    func testSearchBudgetsAndInvalidPatterns() throws {
        XCTAssertThrowsError(try MessageSearch("data", query: "[", regex: true, matchCase: false))
        XCTAssertThrowsError(
            try MessageSearch(
                String(repeating: "x", count: 50_001), query: "x", regex: true, matchCase: false))
        let many = try MessageSearch(
            String(repeating: "x", count: 500), query: "x", regex: false, matchCase: false)
        XCTAssertThrowsError(try many.replacing(with: String(repeating: "x", count: 65_537)))
        let zero = try MessageSearch("abc", query: "(?=b)", regex: true, matchCase: true)
        XCTAssertEqual(try zero.replacing(with: "!"), "a!bc")
    }

    func testBacktrackingStopsInsteadOfPublishingPartialMatches() {
        let text = String(repeating: "a", count: 48) + "!"
        XCTAssertThrowsError(
            try MessageSearch(
                text, query: "^(a+)+$", regex: true, matchCase: true)
        ) { XCTAssertEqual($0 as? MessageToolError, .limit) }
    }

    func testFiltersComposeWithSearchAndPreserveNumericSpelling() throws {
        let text = #"""
            {"books":[{"name":"A","price":9.23,"id":9007199254740993},{"name":"B","price":10.00,"id":2},{"name":"C","price":1,"id":3}],"limit":10,"a.b":{"x'y":1.0e1}}
            """#
        func query(_ path: String) throws -> String {
            try MessageJSONPath.filter(text, path: path)
        }
        XCTAssertEqual(try query("$['a.b']['x\\'y']"), "1.0e1")
        XCTAssertEqual(try query("$.books[-1].name"), "\"C\"")
        XCTAssertEqual(try query("$.books[0,2].name"), "[\"A\",\n\"C\"]")
        XCTAssertEqual(try query("$.books[::-2].name"), "[\"C\",\n\"A\"]")
        XCTAssertEqual(try query("$..id"), "[9007199254740993,\n2,\n3]")
        XCTAssertEqual(try query("$.books[*].price"), "[9.23,\n10.00,\n1]")
        XCTAssertEqual(
            try query("$.books[?(@.price < $.limit && @.id > 9007199254740992)].name"), "[\"A\"]")
        XCTAssertEqual(try query("$.books[?@.price == 10].name"), "[\"B\"]")
        XCTAssertEqual(try query("$.books[?!@.id || @.price > 200]"), "[]")
        let filtered = try query("$.books[?length(@.name) == 1 && match(@.name, '[BC]')].name")
        XCTAssertEqual(filtered, "[\"B\",\n\"C\"]")
        let result = try MessageSearch(filtered, query: "[A-Z]", regex: true, matchCase: true)
        XCTAssertEqual(result.ranges.count, 2)
        XCTAssertThrowsError(try query("$.books[?(@.price < )]"))
        XCTAssertThrowsError(try query("$.books[?system('open')]"))
        XCTAssertThrowsError(try query("$[999999999999999999999]"))
        XCTAssertThrowsError(try MessageJSONPath.filter(#"{"x":1,"x":2}"#, path: "$.x"))
    }

    func testMarkupNodeSetsNamespacesAndScalarXPath() throws {
        let xml =
            #"<r xmlns:b="urn:books"><b:book id="1">a&amp;b</b:book><b:book id="2">c</b:book></r>"#
        func query(_ expression: String) throws -> String {
            try MessageMarkup.filter(xml, xpath: expression, html: false)
        }
        XCTAssertEqual(try query("//b:book/@id"), "1\n2")
        XCTAssertEqual(try query("//b:book[@id='1']/text()"), "a&b")
        XCTAssertEqual(try query("count(//b:book)"), "2")
        XCTAssertEqual(try query("count(//b:book[(@id = '1') or (@id = '2')]/child::text())"), "2")
        XCTAssertEqual(try query("concat('untouched(', 'text)')"), "untouched(text)")
        XCTAssertThrowsError(try query("untrustedFunction ('input')"))
        XCTAssertThrowsError(try query("b:extension(//b:book)"))
        XCTAssertEqual(try query("boolean(//b:book[@id='3'])"), "false")
        XCTAssertTrue(try query("//b:book[1]").contains("a&amp;b"))
        XCTAssertEqual(try query("//missing"), "")
        XCTAssertThrowsError(try query("//*["))
        XCTAssertThrowsError(try query("document('https://untrusted.invalid/')"))
        XCTAssertThrowsError(try MessageMarkup.filter("<broken>", xpath: "//p", html: false))
    }

    func testOfflineHTMLAllowsTextAndInertLinksOnly() throws {
        let html = #"""
            <!doctype html><html><head><base href="https://other.invalid/"><meta http-equiv="refresh" content="0; url=https://other.invalid"><style>hiddenCSS</style></head>
            <body onload="hiddenHandler()"><h1>Overview</h1><p>hi &amp; <b>world</b><br>
            <a href="../next?a=1&amp;b=2" onclick="other()">Next</a><a href="javascript:alert()">Invalid</a>
            <img alt="Diagram" src="https://other.invalid/beacon"><iframe src="file:///never">hiddenFrame</iframe>
            <script>hiddenScript()</script><pre> x  y </pre></body></html>
            """#
        let page = try RenderedHTML(html, baseURL: "https://api.example.test/v1/item")
        let text = page.runs.map(\.text).joined()
        XCTAssertTrue(text.contains("hi & world"))
        XCTAssertTrue(text.contains("Diagram"))
        XCTAssertTrue(text.contains(" x  y "))
        XCTAssertFalse(text.contains("hidden"))
        XCTAssertFalse(text.contains("other.invalid"))
        XCTAssertTrue(page.runs.contains { $0.heading == 1 && $0.text == "Overview" })
        XCTAssertTrue(page.runs.contains { $0.bold && $0.text.contains("world") })
        XCTAssertEqual(
            page.runs.compactMap { $0.link?.absoluteString },
            ["https://api.example.test/next?a=1&b=2"])
        XCTAssertEqual(try MessageMarkup.filter(html, xpath: "//h1/text()", html: true), "Overview")
        XCTAssertEqual(
            try MessageMarkup.filter("<p>First<p>Second", xpath: "count(//p)", html: true), "2")
    }

    func testDTDAndEntityRejectionBeforeEvaluation() throws {
        for value in [
            #"<!DOCTYPE html SYSTEM "file:///unused"><p>Hello</p>"#,
            #"<!DOCTYPE x [<!ENTITY e SYSTEM "https://example.invalid/secret">]><x>&e;</x>"#,
            "<html>\0hidden</html>",
        ] {
            XCTAssertThrowsError(try RenderedHTML(value, baseURL: nil))
            XCTAssertThrowsError(try MessageMarkup.filter(value, xpath: "//x", html: false))
        }
    }

    func testMarkupDoesNotResolveXIncludeOrReinterpretUTF8ThroughEncodingHints() throws {
        let source = #"""
            <?xml version="1.0" encoding="ISO-8859-1"?>
            <items xmlns="urn:items" xmlns:xi="http://www.w3.org/2001/XInclude">
              <xi:include href="file:///unused" parse="text"/>
              <name>café</name>
            </items>
            """#
        XCTAssertEqual(
            try MessageMarkup.filter(source, xpath: "string(//default:name)", html: false), "café")
        XCTAssertEqual(
            try MessageMarkup.filter(source, xpath: "count(//xi:include)", html: false), "1")
        XCTAssertThrowsError(
            try MessageMarkup.filter(
                source, xpath: "document('file:///unused')", html: false))
        XCTAssertThrowsError(
            try MessageMarkup.filter(
                source, xpath: "//default:name\0/other", html: false))
        XCTAssertThrowsError(
            try RenderedHTML(String(repeating: "a", count: 2 * 1024 * 1024 + 1), baseURL: nil))
    }

    func testMessageLinksRespectURLBoundariesAndBaseURL() {
        let source = "🥝 \"/api/items?sort=desc\" <https://second.test/v1>; next, (../a)."
        let links = MessageLink.find(in: source, baseURL: "https://example.test/v1/b")
        XCTAssertEqual(
            links.map(\.url.absoluteString),
            [
                "https://example.test/api/items?sort=desc", "https://second.test/v1",
                "https://example.test/a",
            ])
        XCTAssertEqual(
            links.map { (source as NSString).substring(with: $0.range) },
            ["/api/items?sort=desc", "https://second.test/v1", "../a"])
        let encoded = MessageLink.find(
            in: #"{"url":"https:\/\/api.test\/v1","path":"\/relative"}"#,
            baseURL: "https://example.test")
        XCTAssertEqual(
            encoded.map(\.url.absoluteString),
            ["https://api.test/v1", "https://example.test/relative"])
        XCTAssertTrue(MessageLink.find(in: "<h1>Welcome</h1>", baseURL: "https://api.test").isEmpty)
        for unsafe in [
            "javascript:alert()", "file:///tmp/anything", "data:text/html,hello",
            "https://user:password@host/", "https://host/{{secret:token}}", "https://x/\ny",
        ] {
            XCTAssertNil(
                MessageLink.resolve(unsafe, against: "https://example.test", relative: true))
        }
    }

    func testResponseLinksCreateIsolatedDraftsAndInsertCollectionCopyNextToOriginal() throws {
        var workspace = Workspace()
        let collection = RequestCollection(name: "Case")
        workspace.collections = [collection]
        var source = RequestDraft(collectionID: collection.id)
        source.url = "https://example.test/old"
        source.auth = .bearer
        source.credential = "synthetic"
        source.headers = [Field(name: "Accept", value: "text/plain")]
        source.body = "original"
        source.method = .POST
        workspace.requests = [source, RequestDraft(collectionID: collection.id)]
        var session = EditorSessionState()
        var edited = source
        edited.body = "unsaved"
        try session.update(edited, savedIn: workspace)
        let target = try XCTUnwrap(URL(string: "https://example.test/new"))
        let fresh = try ResponseLinkAction.newDraft.apply(
            target, source: source.id, session: &session, workspace: &workspace)
        let clean = try XCTUnwrap(session.request(fresh, in: workspace))
        XCTAssertEqual(clean.url, target.absoluteString)
        XCTAssertNil(clean.collectionID)
        XCTAssertEqual(clean.auth, .none)
        XCTAssertEqual(clean.inheritsCollectionAuth, false)
        XCTAssertTrue(clean.credential.isEmpty && clean.headers.isEmpty)
        let copy = try ResponseLinkAction.duplicateDraft.apply(
            target, source: source.id, session: &session, workspace: &workspace)
        let draft = try XCTUnwrap(session.request(copy, in: workspace))
        XCTAssertEqual(draft.body, "unsaved")
        XCTAssertEqual(draft.headers, source.headers)
        XCTAssertEqual(draft.credential, "synthetic")
        XCTAssertTrue(session.isDirty(copy, in: workspace))
        XCTAssertNil(draft.collectionID)
        XCTAssertEqual(workspace.requests.count, 2)
        let saved = try ResponseLinkAction.duplicateInCollection.apply(
            target, source: source.id, session: &session, workspace: &workspace)
        XCTAssertEqual(workspace.requests[0], source)
        XCTAssertEqual(workspace.requests[1].id, saved)
        XCTAssertEqual(workspace.requests[1].collectionID, collection.id)
        XCTAssertEqual(workspace.requests[1].body, "unsaved")
        XCTAssertEqual(workspace.requests[1].url, target.absoluteString)
        XCTAssertEqual(session.activeID, saved)
        let previous = workspace
        session.openTabs = Array(repeating: UUID(), count: 100)
        XCTAssertThrowsError(
            try ResponseLinkAction.duplicateInCollection.apply(
                target, source: source.id, session: &session, workspace: &workspace))
        XCTAssertEqual(workspace, previous)
    }

    func testMessageCopyRetainsResponseBytesAndMasksPreparedCredentials() throws {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "https://example.test?q=PRIVATE")))
        request.setValue("PRIVATE", forHTTPHeaderField: "Authorization")
        let summary = PreparedRequestSummary(request)
        XCTAssertFalse(summary.maskedMessage.contains("PRIVATE"))
        var exchange = Exchange(
            requestID: UUID(), requestName: "Synthetic", method: .GET,
            url: "https://example.test", status: 200, duration: 0,
            headers: [Field(name: "X-Tag", value: "a"), Field(name: "X-Tag", value: "b")],
            body: Data([0, 255, 42]), checks: [])
        XCTAssertEqual(exchange.responseHeaderFieldsText, "X-Tag: a\r\nX-Tag: b")
        XCTAssertEqual(
            exchange.responseMessage,
            Data("HTTP 200\r\nX-Tag: a\r\nX-Tag: b\r\n\r\n".utf8) + exchange.body)
        exchange.headers = []
        XCTAssertEqual(exchange.responseHeaderFieldsText, "")
        XCTAssertEqual(exchange.responseHeaderText, "HTTP 200")
    }
}
