import RillCore
import SwiftUI

struct AuthenticationComposer: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var request: RequestDraft

    var body: some View {
        GeometryReader { viewport in
            let available = viewport.size.width - 2 * RillSpacing.section
            let columns = available >= 700
            let securityWidth = columns ? max(320, available * 0.4) : available
            let authWidth = columns ? available - securityWidth - 12 : available
            let size: RillControlSize = viewport.size.height < 360 ? .compact : .standard
            let layout =
                columns
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            RillScrollView {
                layout {
                    authentication(width: authWidth, size: size)
                    security(size: size)
                        .frame(width: columns ? securityWidth : nil)
                }
                .padding(.horizontal, RillSpacing.section)
                .padding(.vertical, 12)
            }

            .rillControls(size: size)
        }
    }

    private func authentication(width: CGFloat, size: RillControlSize) -> some View {
        let pair =
            width >= 530
            ? AnyLayout(HStackLayout(spacing: RillSpacing.section))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
        return VStack(alignment: .leading, spacing: 10) {
            heading("Authentication", icon: "key.horizontal", manage: "Manage profiles and secrets")
            {
                store.showAuthentication = true
            }
            if let group = store.workspace.collections.first(where: {
                $0.id == request.collectionID
            }) {
                Toggle(
                    "Use collection authentication",
                    isOn: Binding(
                        get: { request.usesCollectionAuth },
                        set: { enabled in
                            var edited = request
                            edited.inheritsCollectionAuth = enabled
                            edited.authProfileID = enabled ? group.authProfileID : nil
                            request = edited
                        })
                ).frame(minHeight: size.height)
                if request.usesCollectionAuth {
                    Text(
                        group.authProfileID.map { id in
                            store.workspace.authProfiles?.first(where: { $0.id == id })?.name
                                ?? "Missing profile"
                        } ?? "No authentication configured for this collection"
                    ).font(.callout).foregroundStyle(.secondary)
                }
            }
            if request.collectionID == nil || !request.usesCollectionAuth {
                pair {
                    row("Profile") {
                        profileSelector(size: size)
                    }
                    if request.authProfileID == nil {
                        row("Method") {
                            RillSelect(
                                title: "Authentication method", value: request.auth.rawValue,
                                selection: $request.auth, size: size,
                                options: AuthKind.allCases.map { ($0, $0.rawValue) })
                        }
                    }
                }
                if request.authProfileID == nil {
                    credentials(pair: pair, size: size)
                } else {
                    detail(
                        "This profile supplies authentication. Rill keeps your request-specific settings inactive.",
                        icon: "key.horizontal")
                }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).rillToolPanel()
    }

    private func profileSelector(size: RillControlSize) -> some View {
        let profiles = store.workspace.authProfiles ?? []
        let profile = profiles.first { $0.id == request.authProfileID }
        var options: [(UUID?, String)] = [(nil, "Request-specific auth")]
        options.append(contentsOf: profiles.map { (Optional($0.id), $0.name) })
        if let id = request.authProfileID, profile == nil {
            options.append((id, "Missing profile"))
        }
        return RillSelect(
            title: "Authentication profile",
            value: request.authProfileID == nil
                ? "Request-specific auth" : profile?.name ?? "Missing profile",
            selection: $request.authProfileID, size: size, options: options)
    }

    @ViewBuilder private func credentials(pair: AnyLayout, size: RillControlSize) -> some View {
        if request.auth == .apiKey {
            pair {
                row("Key") {
                    TextField(
                        "API key name",
                        text: Binding(
                            get: { request.apiKeyName ?? "" },
                            set: { request.apiKeyName = $0 }))
                }
                row("Send in") {
                    RillSelect(
                        title: "API key location",
                        value: (request.apiKeyLocation ?? .header).rawValue,
                        selection: Binding(
                            get: { request.apiKeyLocation ?? .header },
                            set: { request.apiKeyLocation = $0 }), size: size,
                        options: APIKeyLocation.allCases.map { ($0, $0.rawValue) })
                }
            }
        }
        if request.auth != .none {
            pair {
                if request.auth == .basic {
                    row("Username") {
                        TextField("Username", text: $request.username)
                    }
                }
                row(request.auth == .basic ? "Password" : "Token") {
                    SecureField(
                        request.auth == .basic
                            ? "Password or {{secret:name}}" : "Token or {{secret:name}}",
                        text: $request.credential)
                }
            }
            detail(
                "Credentials stay in macOS Keychain. Use {{secret:name}} for a named secret.",
                icon: "lock.shield")
        } else {
            detail(
                "No authentication is added. You can still set headers manually.", icon: "lock.open"
            )
        }
    }

    private func security(size: RillControlSize) -> some View {
        let profiles = store.workspace.tlsProfiles ?? []
        let profile = profiles.first { $0.id == request.tlsProfileID }
        var options: [(UUID?, String)] = [(nil, "System trust · recommended")]
        options.append(
            contentsOf: profiles.map {
                (Optional($0.id), ($0.mode == .insecure ? "⚠︎ " : "") + $0.name)
            })
        if let id = request.tlsProfileID, profile == nil {
            options.append((id, "Missing TLS profile"))
        }
        return VStack(alignment: .leading, spacing: 10) {
            heading("Connection security", icon: "lock.shield", manage: "Manage TLS profiles") {
                store.showTLS = true
            }
            row("TLS profile") {
                RillSelect(
                    title: "TLS profile",
                    value: request.tlsProfileID == nil
                        ? "System trust" : profile?.name ?? "Missing TLS profile",
                    selection: $request.tlsProfileID, size: size, options: options)
            }
            if profile?.mode == .insecure {
                Label(
                    "Certificate and hostname verification are disabled.",
                    systemImage: "exclamationmark.shield"
                ).font(.callout).foregroundStyle(.red)
            } else {
                detail("Certificate verification is enabled by default.", icon: "checkmark.shield")
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).rillToolPanel()
    }

    private func heading(
        _ title: String, icon: String, manage: String, action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: RillSpacing.controls) {
            Image(systemName: icon).foregroundStyle(RillPalette.accent).accessibilityHidden(true)
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button("Manage…", action: action)
                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                .accessibilityLabel(manage).help(manage)
        }
    }

    private func detail(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row<Control: View>(_ title: String, @ViewBuilder control: () -> Control)
        -> some View
    {
        HStack(spacing: RillSpacing.controls) {
            Text(title).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                .frame(width: 68, alignment: .leading)
            control().frame(maxWidth: .infinity)
        }
    }
}
