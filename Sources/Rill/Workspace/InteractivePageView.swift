import RillCore
import SwiftUI
import WebKit

/// No WKWebView is created until the user reviews the live request. This sheet
/// is independent of both the offline renderer and the API transport.
struct InteractivePageView: View {
    @SwiftUI.Environment(\.dismiss) private var dismiss
    let address: String
    @ViewState private var includeQuery = false
    @ViewState private var approved: InteractivePage?
    @ViewState private var status = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            RillToolHeading(
                title: "Live web session",
                subtitle: approved == nil
                    ? "Review the destination before opening." : "Private session",
                icon: "globe", guide: .livePage)
            if let approved {
                HStack {
                    Text(approved.origin).font(.system(.body, design: .monospaced)).lineLimit(1)
                    Spacer()
                    Button("End Session") {
                        self.approved = nil
                        includeQuery = false
                        status = ""
                    }
                }
                LiveWebPage(page: approved, status: $status)
                Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                RillToolFooter {
                    Spacer()
                    close
                }
            } else if let target = InteractivePage(address, includeQuery: includeQuery) {
                Text(
                    "Rill will make a fresh GET in a temporary browser. The site can run JavaScript, load third-party resources and accept form submissions. Open only a site you trust. The original response stays offline."
                )
                Text(
                    "The browser uses system TLS verification and has its own cookies. Rill does not supply request headers, files, credentials or body data. The URL itself can contain private values."
                )
                if target.hasQuery {
                    Toggle("Include the original query string", isOn: $includeQuery).rillExplain(
                        "Include the original query string")
                }
                RillScrollView {
                    Text(target.url.absoluteString).font(.system(.body, design: .monospaced))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.padding(12).rillToolPanel()
                RillToolFooter {
                    Text("Main page limited to \(target.origin)").font(.caption)
                        .lineLimit(2).help(target.origin).textSelection(.enabled)
                    Spacer()
                    Button("Open Live Page", systemImage: "globe") { approved = target }
                        .buttonStyle(RillButtonStyle(emphasis: .primary)).fixedSize()
                    close
                }
            } else {
                Text("A live session requires a valid HTTPS or numeric loopback URL.")
                Spacer()
                RillToolFooter {
                    Spacer()
                    close
                }
            }
        }
        .rillDialogFrame(
            approved == nil && InteractivePage(address, includeQuery: includeQuery) == nil
                ? .decision : .review)
    }

    private var close: some View {
        Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
    }
}

private struct LiveWebPage: NSViewRepresentable {
    let page: InteractivePage
    @Binding var status: String

    @MainActor final class Gate: NSObject, WKNavigationDelegate, WKUIDelegate {
        let page: InteractivePage
        @Binding var status: String

        init(_ parent: LiveWebPage) {
            page = parent.page
            _status = parent.$status
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async
            -> WKNavigationActionPolicy
        {
            guard let frame = action.targetFrame, !action.shouldPerformDownload,
                page.allows(action.request.url, mainFrame: frame.isMainFrame)
            else {
                status = "A navigation, pop-up or download was blocked."
                return .cancel
            }
            if frame.isMainFrame { status = "Loading…" }
            return .allow
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async
            -> WKNavigationResponsePolicy
        {
            guard response.canShowMIMEType,
                page.allows(response.response.url, mainFrame: response.isForMainFrame)
            else {
                status = "Destination or file type blocked."
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async
            -> (URLSession.AuthChallengeDisposition, URLCredential?)
        {
            if challenge.protectionSpace.authenticationMethod
                == NSURLAuthenticationMethodServerTrust
            {
                return (.performDefaultHandling, nil)
            }
            return (.cancelAuthenticationChallenge, nil)
        }

        func webView(
            _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
            initiatedByFrame frame: WKFrameInfo
        ) async -> [URL]? { nil }

        func webView(
            _ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
            initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType
        ) async -> WKPermissionDecision { .deny }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            status = "Closing this session discards its browser data."
        }
        func webView(
            _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: Error
        ) {
            status = "The live page could not be loaded."
        }
        func webView(
            _ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error
        ) {
            status = "The live page stopped loading."
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            status = "Browser process ended. End and reopen this session to retry."
        }
    }
    func makeCoordinator() -> Gate { Gate(self) }
    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsLinkPreview = false
        view.setAccessibilityLabel("Temporary live browser")
        view.load(page.request)
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {}
    static func dismantleNSView(_ view: WKWebView, coordinator: Gate) {
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
    }
}
