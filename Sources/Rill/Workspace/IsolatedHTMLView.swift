import RillCore
import SwiftUI
import WebKit

/// Only the sanitized snapshot can enter this view. There is no script bridge, file
/// base URL, shared website data, inspector, navigation or persistent history.
struct IsolatedHTMLView: View {
    let html: IsolatedHTML
    let fontSize: Double
    let findTrigger: Int
    let menu: (URL) -> NSMenu
    @ViewState private var query = ""
    @ViewState private var search = 0
    @ViewState private var finding = false
    @ViewState private var matchCase = false
    @ViewState private var backwards = false
    var body: some View {
        VStack {
            if finding {
                RillFindBar(
                    label: "Find in rendered HTML", query: $query, matchCase: $matchCase,
                    canNavigate: !query.isEmpty, focusRequest: findTrigger,
                    advance: { step in
                        backwards = step < 0
                        search &+= 1
                    },
                    close: {
                        finding = false
                        query = ""
                    }
                ).padding(.horizontal, RillSpacing.section)
            }
            WebDocument(
                html: html, fontSize: fontSize, menu: menu, query: query, search: search,
                backwards: backwards, matchCase: matchCase)
        }
        .onChange(of: findTrigger) { finding = true }
    }
}

private struct WebDocument: NSViewRepresentable {
    let html: IsolatedHTML
    let fontSize: Double
    let menu: (URL) -> NSMenu
    let query: String
    let search: Int
    let backwards: Bool
    let matchCase: Bool

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        let html: IsolatedHTML
        var menu: (URL) -> NSMenu
        var search = 0
        var query = ""
        var matchCase = false
        var navigation = IsolatedHTML.Navigation()
        init(_ document: WebDocument) {
            html = document.html
            menu = document.menu
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async
            -> WKNavigationActionPolicy
        {
            if navigation.allow(
                action.request.url, mainFrame: action.targetFrame?.isMainFrame == true,
                automatic: action.navigationType == .other)
            {
                return .allow
            }
            if action.navigationType == .linkActivated, let url = action.request.url,
                let target = html.destination(for: url)
            {
                Task { @MainActor [weak self] in
                    self?.menu(target).popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                }
            }
            return .cancel
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isFraudulentWebsiteWarningEnabled = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.allowsLinkPreview = false
        view.allowsBackForwardNavigationGestures = false
        view.setAccessibilityLabel("Offline HTML response")
        view.loadHTMLString(html.document, baseURL: nil)
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.menu = menu
        view.pageZoom = min(3, max(0.5, fontSize / 12))
        let coordinator = context.coordinator
        let moving = coordinator.search != search
        guard moving || coordinator.query != query || coordinator.matchCase != matchCase else {
            return
        }
        coordinator.search = search
        coordinator.query = query
        coordinator.matchCase = matchCase
        let options = WKFindConfiguration()
        options.backwards = moving && backwards
        options.caseSensitive = matchCase
        options.wraps = true
        view.find(query, configuration: options) { _ in }
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.navigationDelegate = nil
    }
}
