import RillCore
import SwiftUI

struct CredentialSidebar<Rows: View>: View {
    let title: String
    let count: Int
    let selection: UUID?
    @ViewBuilder var rows: () -> Rows

    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.controls) {
            Text("\(title) · \(count)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            ScrollViewReader { reader in
                RillScrollView {
                    LazyVStack(spacing: 4, content: rows)
                }.onChange(of: selection) { _, next in
                    if let next { reader.scrollTo(next) }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.padding(12).frame(width: 244).frame(maxHeight: .infinity).rillToolPanel()
    }
}

struct AuthenticationManager: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState<String> private var section: String
    @ViewState<UUID?> private var selection: UUID?
    @FocusState private var nameFocus: UUID?
    @ViewState<String> private var secretName = ""
    @ViewState<String> private var secretValue = ""
    @ViewState<UUID?> private var replacing: UUID?
    @ViewState private var pendingProfileDeletion: AuthenticationProfile?
    @ViewState private var pendingSecretDeletion: NamedSecret?
    init(showSecrets: Bool = false) {
        _section = ViewState(wrappedValue: showSecrets ? "Secrets" : "Profiles")
    }

    private var empty: Bool {
        section == "Profiles" && (store.workspace.authProfiles ?? []).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            HStack(spacing: RillSpacing.controls) {
                RillToolHeading(
                    title: "Authentication and secrets",
                    subtitle: "Reuse auth profiles and manage Keychain-backed values.",
                    icon: "key.horizontal")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            RillTabs(titles: ["Profiles", "Secrets"], selection: $section)
                .disabled(store.oauthRunning)
            Group {
                if section == "Profiles" { profilesPage } else { secretsPage }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .disabled(store.oauthRunning)
            if store.oauthRunning {
                HStack(spacing: RillSpacing.controls) {
                    ProgressView().controlSize(.small)
                    Text(store.oauthStatus).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Cancel authorization") { store.cancelOAuth() }
                }
            } else if section == "Profiles", !store.oauthStatus.isEmpty {
                Text(store.oauthStatus).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !empty { footer.disabled(store.oauthRunning) }
        }.rillToolSheet(empty: empty, width: 850, height: 620)
            .disabled(store.importing)
            .onAppear { selection = store.workspace.authProfiles?.first?.id }
            .sheet(item: $pendingProfileDeletion) { profile in
                RillDeleteConfirmation(
                    title: "Delete authentication profile “\(profile.name)”?",
                    message:
                        "Requests that use this profile will keep that selection and fail until you choose another profile or request-specific authentication.",
                    actionTitle: "Delete profile"
                ) {
                    store.workspace.authProfiles?.removeAll { $0.id == profile.id }
                    if selection == profile.id {
                        selection = store.workspace.authProfiles?.first?.id
                    }
                }
            }
            .sheet(item: $pendingSecretDeletion) { secret in
                RillDeleteConfirmation(
                    title: "Delete native secret “\(secret.name)”?",
                    message:
                        "Profiles and templates will still reference this secret. A matching RILL_SECRET_ process value can take its place. If no value is available, requests that need the secret will fail.",
                    actionTitle: "Delete secret"
                ) {
                    guard store.workspace.namedSecrets?.contains(secret) == true else { return }
                    store.deleteNamedSecret(secret)
                }
            }
            .onChange(of: section) {
                if replacing != nil { resetSecret() } else { secretValue = "" }
            }
            .onChange(of: selection) {
                if !store.oauthRunning { store.oauthStatus = "" }
            }
            .onDisappear {
                if store.oauthRunning { store.cancelOAuth() }
                store.oauthStatus = ""
                resetSecret()
            }
    }

    private var selectedProfile: AuthenticationProfile? {
        store.workspace.authProfiles?.first { $0.id == selection }
    }

    private var newProfileButton: some View {
        Button("New profile", systemImage: "plus", action: createProfile)
            .buttonStyle(RillButtonStyle(emphasis: .primary))
            .rillControlProbe("auth.new")
    }

    private var footer: some View {
        RillToolFooter {
            if section == "Profiles" {
                newProfileButton
                Spacer()
                if let profile = selectedProfile {
                    Button("Delete profile", systemImage: "trash", role: .destructive) {
                        pendingProfileDeletion = profile
                    }.rillControlProbe("auth.delete")
                }
            } else {
                Button("New secret", systemImage: "plus", action: resetSecret)
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .rillControlProbe("secret.new")
                Spacer()
                if let secret = store.workspace.namedSecrets?.first(where: { $0.id == replacing }) {
                    Button("Delete secret", systemImage: "trash", role: .destructive) {
                        pendingSecretDeletion = secret
                    }.rillControlProbe("secret.delete")
                }
            }
        }
    }

    @ViewBuilder private var profilesPage: some View {
        if empty {
            RillToolStart(
                title: "Reuse a sign-in",
                detail:
                    "Create a profile to share authentication settings across requests. Credentials stay in Keychain.",
                icon: "key.horizontal"
            ) {
                newProfileButton
            }
        } else {
            profilesEditor
        }
    }

    private var profilesEditor: some View {
        HStack(alignment: .top, spacing: RillSpacing.section) {
            CredentialSidebar(
                title: "PROFILES", count: store.workspace.authProfiles?.count ?? 0,
                selection: selection
            ) {
                ForEach(store.workspace.authProfiles ?? []) { profile in
                    SelectionRow(
                        title: profile.name, detail: profile.kind.rawValue,
                        icon: "key.horizontal", selected: selection == profile.id
                    ) { selection = profile.id }
                    .renamable(profile.id, focus: $nameFocus)
                }
            }
            if let profile = selectedProfile {
                profileForm(profile).id(profile.id)
            } else {
                RillToolEmpty(
                    title: "No profile selected",
                    detail: "Choose or create a profile to configure request authentication.",
                    icon: "key.horizontal"
                ).rillToolPanel()
            }
        }
    }

    private var secretsPage: some View {
        HStack(alignment: .top, spacing: RillSpacing.section) {
            CredentialSidebar(
                title: "NATIVE SECRETS", count: store.workspace.namedSecrets?.count ?? 0,
                selection: replacing
            ) {
                ForEach(store.workspace.namedSecrets ?? []) { secret in
                    SelectionRow(
                        title: secret.name, icon: "lock", selected: replacing == secret.id
                    ) {
                        replacing = secret.id
                        secretName = secret.name
                        secretValue = ""
                    }.rillControlProbe("secret.row")
                }
            }
            RillScrollView {
                VStack(alignment: .leading, spacing: RillSpacing.section) {
                    RillSection(
                        title: replacing == nil ? "Create a secret" : "Replace secret value",
                        subtitle: "Values are stored in macOS Keychain.",
                        icon: "lock"
                    ) {
                        TextField("Secret name", text: $secretName).disabled(replacing != nil)
                        SecureField("New value", text: $secretValue)
                        Button(replacing == nil ? "Create secret" : "Replace value") {
                            store.setNamedSecret(
                                name: secretName, value: secretValue, replacing: replacing)
                            secretValue = ""
                        }.disabled(secretName.isEmpty || secretValue.isEmpty)
                    }
                    RillNotice(
                        text:
                            "Use {{secret:name}} directly or inside an environment value. Native entries take precedence over the read-only RILL_SECRET_NAME process fallback."
                    )
                }.padding(2)
            }.onChange(of: store.workspace.namedSecrets?.map(\.id)) { _, ids in
                if let replacing, ids?.contains(replacing) != true { resetSecret() }
            }
        }
    }

    private func createProfile() {
        var profile = AuthenticationProfile()
        let names = Set((store.workspace.authProfiles ?? []).map(\.name))
        let base = profile.name
        var suffix = 2
        while names.contains(profile.name) {
            profile.name = "\(base) \(suffix)"
            suffix += 1
        }
        store.workspace.authProfiles = (store.workspace.authProfiles ?? []) + [profile]
        selection = profile.id
    }

    private func resetSecret() {
        replacing = nil
        secretName = ""
        secretValue = ""
    }

    private func profileForm(_ original: AuthenticationProfile) -> some View {
        let profile = Binding(
            get: {
                (store.workspace.authProfiles ?? []).first { $0.id == original.id } ?? original
            },
            set: { updated in
                if let current = store.workspace.authProfiles?.firstIndex(where: {
                    $0.id == original.id
                }) {
                    store.workspace.authProfiles?[current] = updated
                }
            })
        return RillScrollView {
            VStack(alignment: .leading, spacing: RillSpacing.section) {
                RillSection(title: "Profile settings", subtitle: "", icon: "key.horizontal") {
                    TextField("Profile name", text: profile.name)
                        .focused($nameFocus, equals: original.id)
                        .accessibilityLabel("Profile name")
                    RillSelect(
                        title: "Authentication method", value: original.kind.rawValue,
                        selection: profile.kind,
                        options: AuthKind.allCases.map { ($0, $0.rawValue) }
                    )
                    if profile.wrappedValue.kind == .basic {
                        TextField("Username", text: profile.username)
                    }
                    if profile.wrappedValue.kind != .none {
                        if let variable = profile.wrappedValue.credentialVariable,
                            profile.wrappedValue.oauth == nil
                        {
                            TextField(
                                "Environment variable name",
                                text: Binding(
                                    get: { profile.wrappedValue.credentialVariable ?? "" },
                                    set: { profile.wrappedValue.credentialVariable = $0 }))
                            if !ResponseRules.validVariable(variable) {
                                Text("Enter a variable name without braces.").font(.caption)
                                    .foregroundStyle(.orange)
                            }
                            Button("Use a named secret instead") {
                                profile.wrappedValue.credentialVariable = nil
                            }
                        } else {
                            TextField("Secret name", text: profile.secretName)
                            if profile.wrappedValue.oauth == nil {
                                Button("Use environment variable") {
                                    profile.wrappedValue.credentialVariable = ""
                                }
                            }
                        }
                    }
                    if profile.wrappedValue.kind == .apiKey {
                        TextField("Key name", text: profile.apiKeyName)
                        RillSelect(
                            title: "Send in", value: original.apiKeyLocation.rawValue,
                            selection: profile.apiKeyLocation,
                            options: APIKeyLocation.allCases.map { ($0, $0.rawValue) }
                        )
                    }
                }
                RillSection(title: "OAuth 2.0", subtitle: "", icon: "person.badge.key") {
                    Toggle(
                        "Acquire tokens for this profile",
                        isOn: Binding(
                            get: { profile.wrappedValue.oauth != nil },
                            set: { enabled in
                                profile.wrappedValue.oauth = enabled ? OAuthConfiguration() : nil
                                profile.wrappedValue.tokenExpiresAt = nil
                            }))
                    if profile.wrappedValue.oauth != nil {
                        OAuthConfigurationEditor(
                            configuration: Binding(
                                get: { profile.wrappedValue.oauth ?? OAuthConfiguration() },
                                set: { profile.wrappedValue.oauth = $0 }))
                        Text(
                            "The profile secret name above receives the access token. Client secrets use a different named entry. Tokens are acquired only by these buttons; refresh tokens are not retained."
                        ).font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: RillSpacing.controls) {
                            Button("Client credentials", systemImage: "key.horizontal") {
                                store.acquireOAuth(profileID: original.id, browser: false)
                            }
                            Button("Browser + PKCE", systemImage: "safari") {
                                store.acquireOAuth(profileID: original.id, browser: true)
                            }
                        }
                        if let expiry = profile.wrappedValue.tokenExpiresAt {
                            Text("Token expires: " + expiry.formatted()).font(.caption)
                        }
                    }
                }
                Text(
                    "Profiles store references and metadata. Secret values stay in Keychain or the process provider."
                ).font(.caption).foregroundStyle(.secondary).fixedSize(
                    horizontal: false, vertical: true)
            }.padding(2)
        }
    }
}

private struct OAuthConfigurationEditor: View {
    @Binding var configuration: OAuthConfiguration
    var body: some View {
        Group {
            TextField("Authorization endpoint", text: $configuration.authorizationEndpoint)
            TextField("Token endpoint", text: $configuration.tokenEndpoint)
            TextField("Client ID", text: $configuration.clientID)
            TextField("Scope", text: $configuration.scope)
            RillSelect(
                title: "Client authentication", value: configuration.clientAuthentication.rawValue,
                selection: $configuration.clientAuthentication,
                options: OAuthClientAuthentication.allCases.map { ($0, $0.rawValue) }
            )
            if configuration.clientAuthentication != .none {
                TextField("Client secret name", text: $configuration.clientSecretName)
            }
            Text(
                "Register http://127.0.0.1:{dynamic-port}/oauth/callback for the public native client. HTTPS endpoints are required except literal loopback testing."
            ).font(.caption).foregroundStyle(.secondary)
        }
    }
}
