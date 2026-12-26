import Foundation
import XCTest

@testable import RillCore

final class IsolatedHTMLTests: XCTestCase {
    func testOnlySanitizedMarkupAndStylesEnterWebView() throws {
        let input = #"""
            <!doctype html>
            <html><head>
            <base href="https://attacker.example/">
            <meta http-equiv="refresh" content="0;https://attacker.example/">
            <link rel="stylesheet" href="https://attacker.example/evil.css">
            <style>.notice { color: #125; padding: 10px; background: URL(https://attacker.example/x); }
            table td {font-weight:bold} @import url(https://attacker.example/style);</style>
            <script>window.location='https://attacker.example'</script></head>
            <body onload="run()"><h1 class="notice" style="font-size: 18px; color: rgb(2,3,4); background: u\72l(secret)">Alert</h1>
            <table><tr><td colspan="2">A &amp; B</td></tr></table>
            <img src="file:///etc/passwd" alt="image description">
            <a href="../entry?id=7" ping="https://attacker.example">Open</a>
            <a href="javascript:alert(1)">Bad</a>
            <iframe src="https://attacker.example/"></iframe>
            <form method="POST"><input type="password" value="private"></form></body></html>
            """#
        let page = try IsolatedHTML(input, baseURL: "https://example.test/api/path")
        let html = page.document
        for required in [
            "default-src 'none'", "script-src 'none'", "connect-src 'none'",
            ".notice{color:#125;padding:10px;}",
            "table td{font-weight:bold;}", "font-size:18px;color:rgb(2,3,4);", "<table>",
            #"colspan="2""#,
            "A &amp; B", "image description", #"href="rill-link://preview/0""#,
        ] {
            XCTAssertTrue(html.contains(required), required)
        }
        for rejected in [
            "attacker.example", "<script", "javascript:", "private", "<input", "<iframe", "secret",
            "file:", "onload", "<form", "@import", "http://", "https://",
        ] {
            XCTAssertFalse(html.contains(rejected), rejected)
        }
        XCTAssertEqual(page.links.map(\.absoluteString), ["https://example.test/entry?id=7"])
        XCTAssertEqual(
            page.destination(for: try XCTUnwrap(URL(string: "rill-link://preview/0"))),
            page.links.first)
        for url in [
            "https://example.test/0", "rill-link://preview/-1", "rill-link://preview/1",
            "rill-link://preview/0?x", "rill-link://user@preview/0",
        ] {
            XCTAssertNil(page.destination(for: try XCTUnwrap(URL(string: url))))
        }
    }

    func testNoActiveAttributeOrStyleBreakoutAndDocumentLimits() throws {
        let input = #"""
            <p class="quoted&quot; onmouseover=&quot;1" style="color:red; background: image-set('data' 1x)">
            &lt;script&gt; harmless &lt;/script&gt;<svg><script>never</script></svg><a href="data:text/html,bad">skip</a></p>
            """#
        let result = try IsolatedHTML(input, baseURL: "https://example.test")
        XCTAssertTrue(result.links.isEmpty)
        XCTAssertTrue(result.document.contains("&lt;script&gt; harmless &lt;/script&gt;"))
        XCTAssertFalse(result.document.contains("<script>"))
        XCTAssertFalse(result.document.contains("image-set"))
        XCTAssertFalse(result.document.contains("never"))
        XCTAssertFalse(result.document.contains(#"onmouseover="1"#))
        XCTAssertThrowsError(
            try IsolatedHTML("<!DOCTYPE html SYSTEM 'file:///x'><p>Hello</p>", baseURL: nil))
        XCTAssertThrowsError(
            try IsolatedHTML(String(repeating: "x", count: 2 * 1024 * 1024 + 1), baseURL: nil))
    }
}
