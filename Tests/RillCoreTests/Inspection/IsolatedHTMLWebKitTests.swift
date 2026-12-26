import WebKit
import XCTest

@testable import RillCore

/// An offscreen WebKit run checks that the sanitized document really lays out and
/// honors local CSS. The fixture has no network location or file base.
final class IsolatedHTMLWebKitTests: XCTestCase {
    @MainActor private final class Gate: NSObject, WKNavigationDelegate {
        var navigation = IsolatedHTML.Navigation()
        var count = 0
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async
            -> WKNavigationActionPolicy
        {
            count += 1
            return navigation.allow(
                action.request.url, mainFrame: action.targetFrame?.isMainFrame == true,
                automatic: action.navigationType == .other) ? .allow : .cancel
        }
    }
    @MainActor
    func testOfflineStyledDocumentLoadsWithoutScriptOrPersistentStore() async throws {
        let input = """
            <style>.hidden{ display: none; }</style><p class="hidden">CSSHIDDEN</p>
            <table><tr><td>VISIBLE</td></tr></table>
            <script>document.body.textContent='SCRIPTED';</script>
            """
        let result = try IsolatedHTML(input, baseURL: nil)
        XCTAssertTrue(result.document.contains("CSSHIDDEN"))
        XCTAssertFalse(result.document.contains("SCRIPTED"))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 480, height: 240), configuration: configuration)
        let gate = Gate()
        view.navigationDelegate = gate
        defer { view.stopLoading() }
        XCTAssertFalse(view.configuration.websiteDataStore.isPersistent)
        XCTAssertFalse(view.configuration.defaultWebpagePreferences.allowsContentJavaScript)
        view.loadHTMLString(result.document, baseURL: nil)
        for _ in 0..<250 {
            if view.url?.absoluteString == "about:blank", !view.isLoading { break }
            try await Task.sleep(for: .milliseconds(40))
        }
        XCTAssertEqual(gate.count, 1)
        XCTAssertFalse(
            gate.navigation.allow(URL(string: "about:blank"), mainFrame: true, automatic: true))
        XCTAssertFalse(
            gate.navigation.allow(
                URL(string: "https://example.test"), mainFrame: true, automatic: true))
        XCTAssertFalse(view.isLoading)
        XCTAssertEqual(view.url?.absoluteString, "about:blank")
        let visible = try await view.find("VISIBLE")
        let hidden = try await view.find("CSSHIDDEN")
        XCTAssertTrue(visible.matchFound)
        XCTAssertFalse(hidden.matchFound)
    }
}
