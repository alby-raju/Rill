import RillCore
import SwiftUI

struct CookieManagerView: View {
    let jar: CookieJar
    let request: RequestDraft?
    let environment: RillCore.Environment?
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState<[HTTPCookie]> private var cookies = []
    @ViewState<String> private var filter = ""
    @ViewState<Bool> private var showValues = false
    @ViewState<Bool> private var confirmingClear = false
    @ViewState private var target: URL?

    private var visible: [HTTPCookie] {
        cookies.filter {
            filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter)
                || $0.domain.localizedCaseInsensitiveContains(filter)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                RillToolHeading(
                    title: "Cookie Manager",
                    subtitle: "Cookie scope for the selected request before redirects or scripts.",
                    icon: "tray.full")
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(RillButtonStyle(emphasis: .primary))
                    .keyboardShortcut(.cancelAction)
            }
            HStack {
                TextField("Filter by domain or name", text: $filter)
                    .accessibilityLabel("Filter by domain or name")
                Toggle("Show values", isOn: $showValues)
                    .disabled(cookies.isEmpty)
            }
            if visible.isEmpty {
                RillToolEmpty(
                    title: cookies.isEmpty ? "No cookies saved" : "No matching cookies",
                    detail: cookies.isEmpty
                        ? "Send an HTTP request to a server that returns a Set-Cookie header."
                        : "Try another domain or cookie name.",
                    icon: "tray"
                ).rillToolPanel()
            } else {
                RillScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(visible, id: \.self) { cookie in
                            row(cookie)
                        }
                    }.padding(.vertical, 2)
                }
            }
            Divider()
            HStack {
                Text("\(visible.count) of \(cookies.count) cookies · cleared when Rill quits")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Clear all…", systemImage: "trash", role: .destructive) {
                    confirmingClear = true
                }.disabled(cookies.isEmpty)
            }
        }.padding(RillSpacing.sheet).frame(width: 760, height: 540).rillToolControls()
            .onAppear(perform: refresh)
            .onReceive(
                NotificationCenter.default.publisher(for: .NSHTTPCookieManagerCookiesChanged)
                    .receive(on: RunLoop.main)
            ) { _ in refresh() }
            .alert("Clear all cookies?", isPresented: $confirmingClear) {
                Button("Clear all", role: .destructive) {
                    jar.removeAll()
                    refresh()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Later requests may need to sign in again.")
            }
    }

    private func row(_ cookie: HTTPCookie) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Text(cookie.name).font(.headline).lineLimit(1)
                Text(cookie.domain + cookie.path)
                    .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                Text(eligibility(cookie)).font(.callout)
                HStack {
                    if cookie.isSecure { Label("Secure", systemImage: "lock.fill") }
                    if cookie.isHTTPOnly { Label("HttpOnly", systemImage: "eye.slash") }
                    if let expires = cookie.expiresDate {
                        Text("Expires \(expires.formatted(date: .abbreviated, time: .shortened))")
                    } else {
                        Text("Session cookie")
                    }
                }.font(.caption).foregroundStyle(.secondary)
                if showValues {
                    Text(cookie.value).font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
            Spacer()
            Button(role: .destructive) {
                jar.remove(cookie)
                refresh()
            } label: {
                Image(systemName: "trash")
            }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon))
                .help("Delete cookie").accessibilityLabel("Delete cookie \(cookie.name)")
        }.padding(12).rillToolPanel()
    }

    private func eligibility(_ cookie: HTTPCookie) -> String {
        guard let request, let target else { return "Select a request with a resolvable HTTP URL." }
        if request.headers.contains(where: { $0.enabled && $0.name.lowercased() == "cookie" }) {
            return "The request’s Cookie header overrides automatic cookies."
        }
        switch jar.match(cookie, for: target) {
        case .eligible: return "Matches the selected request"
        case .differentHost: return "The request host is outside this cookie’s domain."
        case .differentPath: return "The request path is outside this cookie’s path."
        case .requiresHTTPS: return "This Secure cookie requires HTTPS."
        case .expired: return "This cookie has expired."
        case .excluded: return "The system cookie store excludes this cookie for the selected URL."
        }
    }

    private func refresh() {
        target = nil
        if let request,
            let address = try? RequestEngine.resolve(
                request.url, variables: WorkflowEngine.variables(in: environment)),
            let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
            ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil
        {
            target = url
        }
        cookies = jar.cookies.sorted {
            ($0.domain, $0.path, $0.name) < ($1.domain, $1.path, $1.name)
        }
    }
}
