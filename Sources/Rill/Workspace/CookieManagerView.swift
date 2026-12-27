import RillCore
import SwiftUI

struct WorkspaceFilterField: View {
    let title: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(
                true)
            TextField(title, text: $text)
                .textFieldStyle(.plain).focused($focused).accessibilityLabel(title)
            if !text.isEmpty {
                Button {
                    text = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                .accessibilityLabel("Clear filter").help("Clear filter")
            }
        }
        .padding(.leading, 12).padding(.trailing, 4).frame(
            minHeight: RillControlSize.standard.height
        )
        .modifier(RillFieldSurface(focused: focused, radius: 12))
    }
}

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
        let matches = visible
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                RillToolHeading(
                    title: "Cookie Manager",
                    subtitle: "Cookie scope for the selected request before redirects or scripts.",
                    icon: "tray.full")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: RillSpacing.section) {
                WorkspaceFilterField(title: "Filter by domain or name", text: $filter)
                Toggle(isOn: $showValues) {
                    Label("Show values", systemImage: showValues ? "eye" : "eye.slash")
                }.toggleStyle(.switch).controlSize(.small).disabled(cookies.isEmpty)
            }
            if matches.isEmpty {
                RillToolEmpty(
                    title: cookies.isEmpty ? "No cookies saved" : "No matching cookies",
                    detail: cookies.isEmpty
                        ? "Send an HTTP request to a server that returns a Set-Cookie header."
                        : "Try another domain or cookie name.",
                    icon: cookies.isEmpty ? "tray" : "magnifyingglass"
                ).rillToolPanel()
            } else {
                RillScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(matches, id: \.self) { cookie in
                            if cookie != matches.first { Divider() }
                            row(cookie)
                        }
                    }.padding(.horizontal, RillSpacing.section)
                }.padding(.vertical, 4).rillToolPanel()
            }
            RillToolFooter {
                Label(
                    "\(matches.count) of \(cookies.count) cookies · cleared when Rill quits",
                    systemImage: "clock"
                )
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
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
            .sheet(isPresented: $confirmingClear) {
                RillDeleteConfirmation(
                    title: "Clear all cookies?",
                    message: "Later requests may need to sign in again.",
                    actionTitle: "Clear all"
                ) {
                    jar.removeAll()
                    refresh()
                }
            }
    }

    private func row(_ cookie: HTTPCookie) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 10) {
                    Text(cookie.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(cookie.domain + cookie.path)
                        .font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).help(cookie.domain + cookie.path)
                }
                eligibility(cookie).font(.callout)
                HStack(spacing: 14) {
                    if cookie.isSecure { Label("Secure", systemImage: "lock.fill") }
                    if cookie.isHTTPOnly { Label("HttpOnly", systemImage: "eye.slash") }
                    if let expires = cookie.expiresDate {
                        Label(
                            "Expires \(expires.formatted(date: .abbreviated, time: .shortened))",
                            systemImage: "calendar")
                    } else {
                        Label("Session cookie", systemImage: "clock")
                    }
                }.font(.caption).foregroundStyle(.secondary)
                if showValues {
                    Text(cookie.value).font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled).privacySensitive()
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
        }.padding(.vertical, 14)
    }

    private func eligibility(_ cookie: HTTPCookie) -> some View {
        let status = scope(cookie)
        return Label(
            status.message, systemImage: status.matches ? "checkmark.circle" : "info.circle"
        )
        .foregroundStyle(status.matches ? RillPalette.accent : Color.secondary)
    }

    private func scope(_ cookie: HTTPCookie) -> (message: String, matches: Bool) {
        guard let request, let target else {
            return ("Select a request with a resolvable HTTP URL.", false)
        }
        if request.headers.contains(where: { $0.enabled && $0.name.lowercased() == "cookie" }) {
            return ("The request’s Cookie header overrides automatic cookies.", false)
        }
        switch jar.match(cookie, for: target) {
        case .eligible: return ("Matches the selected request", true)
        case .differentHost: return ("The request host is outside this cookie’s domain.", false)
        case .differentPath: return ("The request path is outside this cookie’s path.", false)
        case .requiresHTTPS: return ("This Secure cookie requires HTTPS.", false)
        case .expired: return ("This cookie has expired.", false)
        case .excluded:
            return ("The system cookie store excludes this cookie for the selected URL.", false)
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
