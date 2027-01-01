import RillCore
import SwiftUI

struct CookieManagerView: View {
    let jar: CookieJar
    let request: RequestDraft?
    let environment: RillCore.Environment?
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var cookies: [HTTPCookie]
    @ViewState<String> private var filter = ""
    @ViewState<Bool> private var showValues = false
    @ViewState private var matchesOnly = false
    @ViewState<Bool> private var confirmingClear = false
    @ViewState private var target: URL?

    init(jar: CookieJar, request: RequestDraft?, environment: RillCore.Environment?) {
        self.jar = jar
        self.request = request
        self.environment = environment
        // The sheet measures its content before onAppear refreshes request scope.
        _cookies = ViewState(initialValue: jar.cookies)
    }

    private var manualHeader: Bool {
        request?.headers.contains { $0.enabled && $0.name.lowercased() == "cookie" } == true
    }

    private var visible: [HTTPCookie] {
        let term = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return cookies.filter {
            (term.isEmpty || $0.name.localizedCaseInsensitiveContains(term)
                || $0.domain.localizedCaseInsensitiveContains(term))
                && (!matchesOnly || scope($0).matches)
        }
    }

    var body: some View {
        let matches = visible
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                RillToolHeading(
                    title: "Cookie Manager",
                    subtitle: "Cookie scope for the selected request before redirects or scripts.",
                    icon: "tray.full", artwork: .cookies, guide: .cookies)
                Spacer()
                RillDialogCloseButton { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if cookies.isEmpty {
                Text(
                    "No cookies saved. Send a request to a server that returns a Set-Cookie header."
                )
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            } else {
                RillSearchField(
                    "Filter by domain or name", text: $filter, size: .compact,
                    probe: "cookies.search")
                if target == nil || manualHeader {
                    RillNotice(
                        text: manualHeader
                            ? "A manual Cookie header overrides cookies for this request."
                            : "Select a request with a resolvable HTTP URL to check which cookies match."
                    )
                }
                VStack(spacing: 0) {
                    displayOptions(hasMatches: !matches.isEmpty)
                    Divider()
                    if matches.isEmpty {
                        RillToolEmpty(
                            title: "No matching cookies",
                            detail: matchesOnly
                                ? "Clear the filter or switch to All cookies to see other cookies."
                                : "Try another domain or cookie name.",
                            icon: "magnifyingglass"
                        )
                    } else {
                        RillScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(matches, id: \.self) { cookie in
                                    if cookie != matches.first { Divider() }
                                    row(cookie)
                                }
                            }.padding(.horizontal, RillSpacing.section)
                        }.padding(.vertical, 4)
                    }
                }.rillToolPanel()
            }
            RillToolFooter {
                Label(
                    "\(matches.count) of \(cookies.count) cookies · cleared when Rill quits",
                    systemImage: "clock"
                )
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button("Clear all cookies", systemImage: "trash", role: .destructive) {
                    confirmingClear = true
                }.fixedSize().disabled(cookies.isEmpty)
            }
        }.padding(RillSpacing.sheet)
            .rillSheetFrame(width: 760, height: 540, empty: cookies.isEmpty)
            .rillToolControls()
            .onAppear(perform: refresh)
            .onChange(of: request) {
                showValues = false
                refresh()
            }
            .onChange(of: environment) {
                showValues = false
                refresh()
            }
            .onChange(of: matches.isEmpty) { _, empty in
                if empty { showValues = false }
            }
            .onDisappear { showValues = false }
            .onReceive(
                NotificationCenter.default.publisher(for: .NSHTTPCookieManagerCookiesChanged)
                    .receive(on: RunLoop.main)
            ) { _ in refresh() }
            .sheet(isPresented: $confirmingClear) {
                RillDeleteConfirmation(
                    title: "Clear all cookies?",
                    message:
                        "This also clears cookies hidden by the filters. Later requests may need to sign in again.",
                    actionTitle: "Clear all"
                ) {
                    jar.removeAll()
                    refresh()
                }
            }
    }

    private func displayOptions(hasMatches: Bool) -> some View {
        let canMatch = target != nil && !manualHeader && !cookies.isEmpty
        return HStack {
            RillSegments(
                title: "Cookie scope", selection: $matchesOnly,
                options: [(false, "All cookies"), (true, "Current request")]
            )
            .frame(width: 244)
            .disabled(!canMatch).opacity(canMatch ? 1 : 0.65)
            .help("Current request shows only cookies eligible before redirects or scripts.")
            .rillControlProbe("cookies.scope")
            Spacer()
            Toggle(isOn: $showValues) {
                Label("Show values", systemImage: showValues ? "eye" : "eye.slash").rillExplain(
                    "Show values"
                )
                .font(.callout.weight(.medium))
            }
            .toggleStyle(RillSwitchStyle()).disabled(!hasMatches)
            .help("Reveal cookie values in this window. They may contain session credentials.")
            .rillControlProbe("cookies.visibility")
        }
        .padding(.leading, 10).padding(.trailing, RillSpacing.section)
        .padding(.vertical, RillSpacing.controls)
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
                if target != nil && !manualHeader { eligibility(cookie).font(.callout) }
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
        }.padding(.vertical, 11)
    }

    private func eligibility(_ cookie: HTTPCookie) -> some View {
        let status = scope(cookie)
        return Label(
            status.message, systemImage: status.matches ? "checkmark.circle" : "info.circle"
        )
        .foregroundStyle(status.matches ? RillPalette.accent : Color.secondary)
    }

    private func scope(_ cookie: HTTPCookie) -> (message: String, matches: Bool) {
        guard let target else {
            return ("Select a request with a resolvable HTTP URL.", false)
        }
        if manualHeader {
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
        if target == nil || manualHeader || cookies.isEmpty { matchesOnly = false }
    }
}
