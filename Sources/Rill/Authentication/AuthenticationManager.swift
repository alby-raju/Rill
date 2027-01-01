import RillCore
import SwiftUI

struct AuthenticationManager: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState<String> private var section: String
    @ViewState<UUID?> private var selection: UUID?
    @FocusState private var nameFocus: UUID?
    @ViewState<String> private var secretName = ""
    @ViewState<String> private var secretValue = ""
    @ViewState<UUID?> private var replacing: UUID?
    @ViewState private var pendingSecretRevision: UUID?
    @ViewState private var savedSecret = false
    @ViewState private var pendingProfileDeletion: AuthenticationProfile?
    @ViewState private var pendingSecretDeletion: NamedSecret?
    init(showSecrets: Bool = false) {
        _section = ViewState(wrappedValue: showSecrets ? "Secrets" : "Profiles")
    }

    private var empty: Bool {
        section == "Profiles" && (store.workspace.authProfiles ?? []).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: empty ? 9 : RillSpacing.section) {
            HStack(spacing: RillSpacing.controls) {
                RillToolHeading(
                    title: "Authentication and secrets",
                    subtitle: "Reuse auth profiles and manage Keychain-backed values.",
                    icon: "key.horizontal", artwork: empty ? nil : .security,
                    guide: section == "Secrets"
                        ? .secrets : selectedProfile?.oauth != nil ? .oauth : .profiles)
                Spacer()
                RillDialogCloseButton { dismiss() }.keyboardShortcut(.cancelAction)
            }
            RillTabs(
                titles: ["Profiles", "Secrets"], selection: $section,
                badges: [
                    "Profiles": store.workspace.authProfiles?.count ?? 0,
                    "Secrets": store.workspace.namedSecrets?.count ?? 0,
                ]
            )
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
        }.padding(.horizontal, RillSpacing.sheet)
            .padding(.vertical, empty ? 16 : RillSpacing.sheet)
            .rillSheetFrame(width: empty ? 580 : 850, height: empty ? 424 : 620)
            .rillToolControls()
            .disabled(store.importing)
            .onAppear {
                let profiles = store.workspace.authProfiles ?? []
                selection = profiles.first { $0.id == requestProfile }?.id ?? profiles.first?.id
            }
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
                resetSecret()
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

    private var requestProfile: UUID? {
        guard let request = store.selected else { return nil }
        if request.usesCollectionAuth, let collectionID = request.collectionID {
            return store.workspace.collections.first { $0.id == collectionID }?.authProfileID
        }
        return request.authProfileID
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
                if let selection, selection == requestProfile {
                    RillToolStatus(title: "Used by current request", active: true)
                }
                Spacer()
                if let profile = selectedProfile {
                    Button("Delete profile", systemImage: "trash", role: .destructive) {
                        pendingProfileDeletion = profile
                    }.rillControlProbe("auth.delete")
                }
            } else if let secret = store.workspace.namedSecrets?.first(where: { $0.id == replacing }
            ) {
                Button("New secret", systemImage: "plus", action: resetSecret)
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .rillControlProbe("secret.new")
                Spacer()
                Button("Delete secret", systemImage: "trash", role: .destructive) {
                    pendingSecretDeletion = secret
                }.rillControlProbe("secret.delete")
            } else {
                Label("Saved secret values are never displayed here.", systemImage: "lock")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Clear fields", action: resetSecret)
                    .disabled(secretName.isEmpty && secretValue.isEmpty)
            }
        }
    }

    @ViewBuilder private var profilesPage: some View {
        if empty {
            RillToolStart(
                title: "Reuse a sign-in",
                detail:
                    "Create a profile to share authentication settings across requests. Credentials stay in Keychain.",
                artwork: .security
            ) {
                newProfileButton
            }
        } else {
            profilesEditor
        }
    }

    private var profilesEditor: some View {
        HStack(alignment: .top, spacing: RillSpacing.section) {
            ToolSidebar(
                title: "Profiles", items: store.workspace.authProfiles ?? [],
                selection: selection, name: \.name
            ) { profile in
                SelectionRow(
                    title: profile.name,
                    detail: profile.oauth == nil ? profile.kind.rawValue : "OAuth 2.0",
                    icon: profile.oauth == nil ? "key.horizontal" : "person.badge.key",
                    selected: selection == profile.id,
                    tint: profile.oauth == nil ? RillPalette.accent : .purple
                ) { selection = profile.id }
                .renamable(profile.id, focus: $nameFocus)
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

    private var secretProblem: String? {
        guard store.persistenceAvailable else {
            return "Restore workspace storage before saving a secret."
        }
        guard !secretName.isEmpty else { return nil }
        do {
            let key = try NamedSecretResolver.environmentKey(for: secretName)
            if (store.workspace.namedSecrets ?? []).contains(where: {
                $0.id != replacing && (try? NamedSecretResolver.environmentKey(for: $0.name)) == key
            }) {
                return
                    "A secret already uses this name or its process key. Select it to replace the value."
            }
        } catch { return error.localizedDescription }
        return nil
    }

    private var secretsPage: some View {
        HStack(alignment: .top, spacing: RillSpacing.section) {
            ToolSidebar(
                title: "Named secrets", items: store.workspace.namedSecrets ?? [],
                selection: replacing, name: \.name
            ) { secret in
                SelectionRow(
                    title: secret.name, detail: "Keychain", icon: "lock",
                    selected: replacing == secret.id, tint: .blue
                ) {
                    savedSecret = false
                    replacing = secret.id
                    secretName = secret.name
                    secretValue = ""
                }.rillControlProbe("secret.row")
            }
            RillScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    RillSection(
                        title: replacing == nil ? "Create a secret" : "Replace secret value",
                        subtitle:
                            "The workspace stores the name. macOS Keychain stores the value.",
                        icon: "lock"
                    ) {
                        TextField("Secret name", text: $secretName).disabled(replacing != nil)
                        if let secretProblem {
                            Label(secretProblem, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(RillPalette.destructive).font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        SecureField("New value", text: $secretValue).privacySensitive()
                            .onChange(of: secretValue.isEmpty) { _, empty in
                                if !empty { savedSecret = false }
                            }
                        HStack(spacing: RillSpacing.controls) {
                            if savedSecret {
                                RillToolStatus(title: "Saved in Keychain", active: true)
                            }
                            Spacer()
                            Button(replacing == nil ? "Create secret" : "Replace value") {
                                pendingSecretRevision = store.secretRevision
                                store.setNamedSecret(
                                    name: secretName, value: secretValue, replacing: replacing)
                                secretValue = ""
                            }.buttonStyle(RillButtonStyle(emphasis: .primary))
                                .disabled(
                                    !store.canEdit || secretName.isEmpty || secretValue.isEmpty
                                        || secretProblem != nil)
                        }
                    }.rillControls(size: .compact)
                    RillSection(
                        title: "Reference in a request",
                        subtitle:
                            "Use this reference directly or inside an environment value. Keychain takes precedence over the read-only process variable.",
                        icon: "curlybraces"
                    ) {
                        let key = try? NamedSecretResolver.environmentKey(for: secretName)
                        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                            GridRow(alignment: .firstTextBaseline) {
                                Text("Template").foregroundStyle(.secondary).fixedSize()
                                Text(
                                    verbatim: "{{secret:" + (key == nil ? "name" : secretName)
                                        + "}}"
                                )
                                .font(.system(.callout, design: .monospaced))
                                .foregroundStyle(RillPalette.accent)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            GridRow(alignment: .firstTextBaseline) {
                                Text("Process variable").foregroundStyle(.secondary).fixedSize()
                                Text(verbatim: key ?? "RILL_SECRET_NAME")
                                    .font(.system(.callout, design: .monospaced))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .font(.callout)
                        .textSelection(.enabled)
                    }
                }
            }.onChange(of: store.secretRevision) { _, revision in
                guard let previous = pendingSecretRevision else { return }
                pendingSecretRevision = nil
                guard previous != revision,
                    let secret = store.workspace.namedSecrets?.first(where: {
                        $0.name == secretName
                    })
                else { return }
                replacing = secret.id
                savedSecret = true
            }.onChange(of: store.error) {
                if store.error != nil { pendingSecretRevision = nil }
            }.onChange(of: store.workspace.namedSecrets?.map(\.id)) { _, ids in
                if let replacing, ids?.contains(replacing) != true { resetSecret() }
            }
        }
    }

    private func createProfile() {
        var profile = AuthenticationProfile()
        let names = Set((store.workspace.authProfiles ?? []).map { $0.name.lowercased() })
        let base = profile.name
        var suffix = 2
        while names.contains(profile.name.lowercased()) {
            profile.name = "\(base) \(suffix)"
            suffix += 1
        }
        store.workspace.authProfiles = (store.workspace.authProfiles ?? []) + [profile]
        selection = profile.id
    }

    private func resetSecret() {
        pendingSecretRevision = nil
        savedSecret = false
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
            VStack(alignment: .leading, spacing: 12) {
                RillSection(
                    title: "Profile settings",
                    subtitle:
                        "Select this profile in a request’s Auth tab or in collection settings.",
                    icon: "key.horizontal"
                ) {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                        GridRow {
                            Text("Name")
                            TextField("Profile name", text: profile.name)
                                .focused($nameFocus, equals: original.id)
                                .accessibilityLabel("Profile name")
                        }
                        GridRow {
                            Text("Method")
                            RillSelect(
                                title: "Authentication method", value: original.kind.rawValue,
                                selection: profile.kind,
                                options: AuthKind.allCases.map { ($0, $0.rawValue) }
                            )
                        }
                        if original.kind == .basic {
                            GridRow {
                                Text("Username")
                                TextField("Username", text: profile.username)
                            }
                        } else if original.kind == .apiKey {
                            GridRow {
                                Text("API key")
                                HStack(spacing: RillSpacing.controls) {
                                    TextField("Key name", text: profile.apiKeyName)
                                    Text("Send in").rillExplain("API key location")
                                    RillSelect(
                                        title: "Send in", value: original.apiKeyLocation.rawValue,
                                        selection: profile.apiKeyLocation,
                                        options: APIKeyLocation.allCases.map { ($0, $0.rawValue) }
                                    ).frame(width: 132)
                                }
                            }
                        }
                        if original.kind != .none || original.oauth != nil {
                            credentialRows(original, profile)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("OAuth 2.0", systemImage: "person.badge.key")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        Toggle(
                            "Acquire tokens for this profile",
                            isOn: Binding(
                                get: { profile.wrappedValue.oauth != nil },
                                set: { enabled in
                                    profile.wrappedValue.oauth =
                                        enabled ? OAuthConfiguration() : nil
                                    profile.wrappedValue.tokenExpiresAt = nil
                                })
                        ).rillExplain("Acquire tokens for this profile")
                    }
                    if let oauth = original.oauth {
                        OAuthConfigurationEditor(
                            configuration: Binding(
                                get: { profile.wrappedValue.oauth ?? OAuthConfiguration() },
                                set: { profile.wrappedValue.oauth = $0 }))
                        Text(
                            "Acquiring a token switches this profile to Bearer and replaces the value at the secret name above. Use a separate secret for the client. Rill does not retain refresh tokens."
                        ).font(.caption).foregroundStyle(.secondary)
                        acquisitionControls(original, oauth)
                        if let expiry = profile.wrappedValue.tokenExpiresAt {
                            let expired = expiry <= Date()
                            Text(
                                (expired ? "Token expired " : "Token expires ") + expiry.formatted()
                            )
                            .font(.caption).foregroundStyle(
                                expired ? RillPalette.destructive : .secondary)
                        }
                    }
                }
                .padding(.horizontal, RillSpacing.section).padding(.vertical, 12)
                .rillToolPanel()
                Label(
                    original.oauth == nil && original.credentialVariable != nil
                        ? "Environment values can be plain text. Use a named secret for credentials."
                        : "Profiles store references. Secret values stay in Keychain or the process environment.",
                    systemImage: "lock"
                ).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }.rillControls(size: .compact)
        }
    }

    @ViewBuilder private func credentialRows(
        _ original: AuthenticationProfile, _ profile: Binding<AuthenticationProfile>
    ) -> some View {
        if original.oauth == nil {
            GridRow {
                Text("Credential")
                RillSegments(
                    title: "Credential source",
                    selection: Binding(
                        get: { profile.wrappedValue.credentialVariable != nil },
                        set: { useVariable in
                            guard useVariable != (profile.wrappedValue.credentialVariable != nil)
                            else { return }
                            profile.wrappedValue.credentialVariable = useVariable ? "" : nil
                        }),
                    options: [(false, "Named secret"), (true, "Environment variable")],
                    icons: [false: "lock", true: "curlybraces"])
            }
        }
        if let variable = original.credentialVariable, original.oauth == nil {
            GridRow(alignment: .top) {
                Text("Variable").frame(minHeight: RillControlSize.compact.height)
                VStack(alignment: .leading, spacing: 5) {
                    TextField(
                        "Environment variable name",
                        text: Binding(
                            get: { profile.wrappedValue.credentialVariable ?? "" },
                            set: { profile.wrappedValue.credentialVariable = $0 }))
                    if !ResponseRules.validVariable(variable) {
                        Label(
                            "Enter a variable name without braces.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.callout).foregroundStyle(RillPalette.destructive)
                    }
                }
            }
        } else {
            GridRow(alignment: .top) {
                Text("Secret").frame(minHeight: RillControlSize.compact.height)
                    .rillExplain("Named secret")
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: RillSpacing.controls) {
                        if let secrets = store.workspace.namedSecrets, !secrets.isEmpty {
                            RillMenu("Choose secret") {
                                ForEach(secrets) { secret in
                                    Button(secret.name) {
                                        profile.wrappedValue.secretName = secret.name
                                    }
                                }
                            }.fixedSize().rillControlProbe("auth.chooseSecret")
                        }
                        TextField("Secret name", text: profile.secretName)
                    }
                    if original.secretName.isEmpty {
                        Text(
                            original.oauth == nil
                                ? "Enter only the name. Save the value under Secrets."
                                : "Enter the name where Rill should store the access token."
                        )
                        .font(.callout).foregroundStyle(.secondary)
                    } else if (try? NamedSecretResolver.validateName(original.secretName)) == nil {
                        Text(AuthenticationError.invalidName.localizedDescription)
                            .font(.callout).foregroundStyle(RillPalette.destructive)
                    }
                }
            }
        }
    }

    private func acquisitionControls(
        _ profile: AuthenticationProfile, _ oauth: OAuthConfiguration
    ) -> some View {
        let publicClient = oauth.clientAuthentication == .none
        let needsAuthorizationURL = oauth.authorizationEndpoint.isEmpty
        let problem = acquisitionProblem(profile, oauth)
        return VStack(alignment: .leading, spacing: RillSpacing.controls) {
            if let problem {
                Label(problem, systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: RillSpacing.controls) {
                Button("Client credentials", systemImage: "key.horizontal") {
                    store.acquireOAuth(profileID: profile.id, browser: false)
                }.disabled(publicClient)
                    .help("Requires client secret authentication.")
                    .rillExplain("Client credentials")
                Button("Browser + PKCE", systemImage: "safari") {
                    store.acquireOAuth(profileID: profile.id, browser: true)
                }.disabled(needsAuthorizationURL)
                    .help("Requires an authorization endpoint.")
                    .rillExplain("Browser + PKCE")
            }.disabled(!store.canEdit || problem != nil)
        }
    }

    // Check only local metadata. The store still validates and authorizes each acquisition.
    private func acquisitionProblem(
        _ profile: AuthenticationProfile, _ oauth: OAuthConfiguration
    ) -> String? {
        guard store.persistenceAvailable else {
            return "Restore workspace storage before acquiring a token."
        }
        guard let tokenKey = try? NamedSecretResolver.environmentKey(for: profile.secretName) else {
            return "Enter a valid profile secret name for the token."
        }
        if oauth.tokenEndpoint.isEmpty || oauth.clientID.isEmpty {
            return "Enter a token endpoint and client ID."
        }
        if oauth.clientAuthentication == .none {
            if oauth.authorizationEndpoint.isEmpty {
                return "Public clients need a browser authorization endpoint."
            }
        } else {
            guard
                let clientKey = try? NamedSecretResolver.environmentKey(for: oauth.clientSecretName)
            else {
                return "Enter a valid client secret name."
            }
            if tokenKey == clientKey {
                return "Choose different names for the client secret and access token."
            }
        }
        return nil
    }
}

private struct OAuthConfigurationEditor: View {
    @Binding var configuration: OAuthConfiguration
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Authorization URL")
                    TextField("Browser + PKCE", text: $configuration.authorizationEndpoint)
                        .accessibilityLabel("Authorization endpoint")
                }
                GridRow {
                    Text("Token URL")
                    TextField("Token endpoint", text: $configuration.tokenEndpoint)
                }
                GridRow {
                    Text("Client ID")
                    TextField("Client ID", text: $configuration.clientID)
                }
                GridRow {
                    Text("Scope").rillExplain("Scope")
                    TextField("Optional", text: $configuration.scope).accessibilityLabel("Scope")
                }
                GridRow {
                    Text("Authentication")
                    RillSelect(
                        title: "Client authentication",
                        value: configuration.clientAuthentication.rawValue,
                        selection: $configuration.clientAuthentication,
                        options: OAuthClientAuthentication.allCases.map { ($0, $0.rawValue) }
                    )
                }
                if configuration.clientAuthentication != .none {
                    GridRow {
                        Text("Client secret")
                        TextField("Client secret name", text: $configuration.clientSecretName)
                    }
                }
            }
            Text(
                "Register http://127.0.0.1:{dynamic-port}/oauth/callback for the public native client. HTTPS endpoints are required except literal loopback testing."
            ).font(.caption).foregroundStyle(.secondary)
        }
    }
}
