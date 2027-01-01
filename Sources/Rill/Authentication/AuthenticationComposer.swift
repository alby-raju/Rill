import RillCore
import SwiftUI

struct AuthenticationComposer: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var request: RequestDraft
    @ViewState private var setup: ExecutionContext?

    var body: some View {
        GeometryReader { viewport in
            let available = viewport.size.width - 2 * RillSpacing.section
            let size: RillControlSize = viewport.size.height < 270 ? .compact : .standard
            RillScrollView {
                VStack(alignment: .leading, spacing: RillSpacing.section) {
                    if let scope = request.importedAccess {
                        let environments = scope.environmentIDs?.map { id in
                            store.workspace.environments.first { $0.id == id }?.name
                                ?? "Missing environment"
                        }.joined(separator: ", ")
                        Text(
                            "Imported access · " + scope.origin + " · "
                                + (environments ?? "Any environment")
                        )
                        .font(.callout)
                        Button("Clear imported access for this request") {
                            request.clearImportedAccess()
                        }
                    }
                    authentication(width: available, size: size)
                    Divider()
                    security(width: available)
                    DraftImpact()
                }
                .padding(.horizontal, RillSpacing.section)
                .padding(.vertical, 12)
            }
            .rillControls(size: size)
        }
        .sheet(
            isPresented: Binding(
                get: { setup != nil }, set: { if !$0 { setup = nil } }
            )
        ) {
            if let context = setup {
                TrustProfileSetup(
                    origin: AgentMessageInput.currentOrigin(
                        context.request, environment: context.environment),
                    cancel: { setup = nil }
                ) { profile in
                    try store.applyTrustProfile(profile, for: context)
                    setup = nil
                }
            }
        }
    }

    // Align the leading fields without forcing two selectors onto a narrow row.
    private func profileWidth(for width: CGFloat) -> CGFloat {
        width >= 540 ? 220 : 205
    }

    private func authentication(width: CGFloat, size: RillControlSize) -> some View {
        let selectorWidth = profileWidth(for: width)
        let paired = width >= 2 * selectorWidth + 32
        let inlineHint = width >= 665
        return VStack(alignment: .leading, spacing: 10) {
            heading(
                "Authentication", icon: "key.horizontal", buttonTitle: "Manage auth",
                manage: "Manage profiles and secrets"
            ) {
                store.showAuthentication = true
            }
            if let group = store.workspace.collections.first(where: {
                $0.id == request.collectionID
            }) {
                line(horizontal: width >= 550) {
                    Toggle(
                        "Use collection authentication",
                        isOn: Binding(
                            get: { group.authProfileID != nil && request.usesCollectionAuth },
                            set: { enabled in
                                var edited = request
                                edited.inheritsCollectionAuth = enabled
                                edited.authProfileID = enabled ? group.authProfileID : nil
                                request = edited
                            })
                    ).toggleStyle(RillSwitchStyle()).controlSize(.small)
                        .disabled(group.authProfileID == nil)
                        .rillExplain("Use collection authentication")
                    if group.authProfileID != nil && request.usesCollectionAuth {
                        let name =
                            group.authProfileID.map { id in
                                store.workspace.authProfiles?.first(where: { $0.id == id })?.name
                                    ?? "Missing profile"
                            } ?? "No authentication configured for this collection"
                        Text(name).font(.callout).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle).help(name)
                    }
                }
            }
            if request.collectionID == nil || !request.usesCollectionAuth
                || request.authProfileID == nil
            {
                line(horizontal: paired) {
                    profileSelector(size: size).frame(width: paired ? selectorWidth : nil)
                    if request.authProfileID == nil {
                        RequestChoice(
                            title: "Authentication method", value: request.auth.rawValue,
                            selection: $request.auth, icon: "key.horizontal", size: size,
                            options: AuthKind.allCases.map { ($0, $0.rawValue) }
                        ).frame(width: paired ? selectorWidth : nil)
                        if inlineHint && request.auth == .none { noAuthentication }
                    } else if let profile = store.workspace.authProfiles?.first(where: {
                        $0.id == request.authProfileID
                    }) {
                        Text(profile.oauth == nil ? profile.kind.rawValue : "OAuth 2.0")
                            .font(.callout).foregroundStyle(.secondary)
                            .help(
                                "This profile supplies authentication. Request-specific settings are inactive."
                            )
                    }
                }
                if request.authProfileID == nil {
                    if request.auth == .none {
                        if !inlineHint { noAuthentication }
                    } else {
                        credentials(width: width, size: size)
                    }
                }
            }
        }
    }

    private var noAuthentication: some View {
        Text("No authentication is added.").font(.callout).foregroundStyle(.secondary)
            .help("You can still set headers manually.")
    }

    private func profileSelector(size: RillControlSize) -> some View {
        let profiles = store.workspace.authProfiles ?? []
        let profile = profiles.first { $0.id == request.authProfileID }
        var options: [(UUID?, String)] = [(nil, "Request-specific auth")]
        options.append(contentsOf: profiles.map { (Optional($0.id), $0.name) })
        if let id = request.authProfileID, profile == nil {
            options.append((id, "Missing profile"))
        }
        return RequestChoice(
            title: "Authentication profile",
            value: request.authProfileID == nil
                ? "Request-specific auth" : profile?.name ?? "Missing profile",
            selection: $request.authProfileID, icon: "person", size: size, options: options)
    }

    private func credentials(width: CGFloat, size: RillControlSize) -> some View {
        let apiKey = request.auth == .apiKey
        let credentialTitle = request.auth == .basic ? "Password" : apiKey ? "Value" : "Token"
        return line(horizontal: width >= (apiKey ? 650 : 460), alignment: .bottom) {
            if apiKey {
                field("Key name", icon: "key.horizontal") {
                    TextField(
                        "API key name",
                        text: Binding(
                            get: { request.apiKeyName ?? "" },
                            set: { request.apiKeyName = $0 }))
                }
                field("Location", icon: "mappin") {
                    RequestChoice(
                        title: "API key location",
                        value: (request.apiKeyLocation ?? .header).rawValue,
                        selection: Binding(
                            get: { request.apiKeyLocation ?? .header },
                            set: { request.apiKeyLocation = $0 }), size: size,
                        options: APIKeyLocation.allCases.map { ($0, $0.rawValue) })
                }
            }
            if request.auth == .basic {
                field("Username", icon: "person") {
                    TextField("Username", text: $request.username)
                }
            }
            field(credentialTitle, icon: "lock") {
                RequestInput(size: size, trailing: 3) {
                    SecureField("\(credentialTitle) or {{secret:name}}", text: $request.credential)
                        .privacySensitive()
                        .accessibilityLabel(credentialTitle)
                        .accessibilityHint(
                            "Credentials stay in macOS Keychain. Use {{secret:name}} for a named secret."
                        )
                } accessory: {
                    secretMenu
                }
            }
        }
    }

    /// Insert only a reference. Rendering this menu never looks up Keychain values.
    private var secretMenu: some View {
        RillMenu {
            if let secrets = store.workspace.namedSecrets, !secrets.isEmpty {
                ForEach(secrets) { secret in
                    let reference = "{{secret:\(secret.name)}}"
                    Button(
                        request.credential.isEmpty
                            ? "Use \(reference)" : "Replace with \(reference)"
                    ) {
                        request.credential = reference
                    }
                }
                Divider()
            }
            Button("Manage profiles and secrets") { store.showAuthentication = true }
        } label: {
            Image(systemName: "curlybraces").foregroundStyle(.secondary)
        }
        .rillMenu(size: .compactIcon)
        .accessibilityLabel("Use a named secret")
        .help(
            "Replace this credential with a named secret reference. Credentials stay in macOS Keychain."
        )
    }

    private func security(width: CGFloat) -> some View {
        let profiles = store.workspace.tlsProfiles ?? []
        let profile = profiles.first { $0.id == request.tlsProfileID }
        var options: [(UUID?, String)] = [(nil, "System trust")]
        options.append(
            contentsOf: profiles.map {
                (Optional($0.id), $0.name)
            })
        if let id = request.tlsProfileID, profile == nil {
            options.append((id, "Missing TLS profile"))
        }
        return VStack(alignment: .leading, spacing: 10) {
            heading(
                "TLS profile",
                icon: profile?.mode == .insecure ? "exclamationmark.shield" : "checkmark.shield",
                buttonTitle: "Manage TLS", manage: "Manage TLS profiles"
            ) {
                store.showTLS = true
            }
            line(horizontal: width >= 540) {
                RequestChoice(
                    title: "TLS profile",
                    value: request.tlsProfileID == nil
                        ? "System trust" : profile?.name ?? "Missing TLS profile",
                    selection: Binding(
                        get: { request.tlsProfileID },
                        set: { store.chooseTLSProfile($0, for: request) }), icon: "shield",
                    size: .standard,
                    options: options,
                    optionColor: { id in
                        profiles.first { $0.id == id }?.mode == .insecure
                            ? RillPalette.destructive : .primary
                    },
                    optionDetail: { id in
                        guard let id else { return "Use macOS certificates" }
                        guard let profile = profiles.first(where: { $0.id == id }) else {
                            return "This profile is unavailable"
                        }
                        switch profile.mode {
                        case .custom:
                            return "Custom trust · \(profile.anchors.count) certificate(s)"
                        case .insecure: return "Certificate and hostname checks disabled"
                        case .system: return "Use macOS certificates"
                        }
                    },
                    extra: (
                        "Create TLS Profile",
                        {
                            setup = ExecutionContext(
                                request: request, environment: store.environment)
                        }
                    )
                ).frame(width: width >= 540 ? profileWidth(for: width) : nil)
                trustDescription(profile)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func trustDescription(_ profile: TLSProfile?) -> some View {
        if profile?.mode == .insecure {
            let plainHTTP = request.url.trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased().hasPrefix("http://")
            Label(
                plainHTTP
                    ? "HTTP uses no TLS. This profile skips verification on HTTPS."
                    : "This profile skips certificate and hostname checks on HTTPS.",
                systemImage: "certificate"
            ).foregroundStyle(RillPalette.destructive)
        } else if request.tlsProfileID != nil && profile == nil {
            Label("Choose an available TLS profile.", systemImage: "exclamationmark.shield")
                .foregroundStyle(RillPalette.destructive)
        } else {
            let custom = profile?.mode == .custom
            Label {
                Text(
                    custom
                        ? "Checks the hostname against \(profile?.anchors.count ?? 0) trusted certificate(s)\(profile?.includeSystemRoots == true ? " and system roots" : ""). Manage certificates to replace an expired CA."
                        : "Uses the system certificate store."
                )
                .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "lock").foregroundStyle(RillPalette.accent)
            }
        }
    }

    private func heading(
        _ title: String, icon: String, buttonTitle: String, manage: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(RillPalette.info).frame(width: 22)
                .accessibilityHidden(true)
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button(buttonTitle, systemImage: "slider.horizontal.3", action: action)
                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                .fixedSize().accessibilityLabel(manage).help(manage)
        }
    }

    private func field<Control: View>(
        _ title: String, icon: String, @ViewBuilder control: () -> Control
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            RequestFieldTitle(title: title, icon: icon)
            control().font(.system(.callout, design: .monospaced))
        }
    }

    private func line<Content: View>(
        horizontal: Bool, alignment: VerticalAlignment = .center,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let layout =
            horizontal
            ? AnyLayout(HStackLayout(alignment: alignment, spacing: RillSpacing.section))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
        return layout(content)
    }
}
