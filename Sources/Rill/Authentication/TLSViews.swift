import RillCore
import Security
import SwiftUI

struct CertificateRetryView: View {
    let origin: String
    let cancel: () -> Void
    let sendOnce: () -> Void
    let saveProfile: (TLSProfile) throws -> Void
    @ViewState private var settingUp = false

    var body: some View {
        if settingUp {
            TrustProfileSetup(origin: origin, cancel: cancel, save: saveProfile)
        } else {
            RillConfirmation(
                title: "Can’t verify this server",
                message:
                    "Set up a TLS profile to trust your team’s certificate. Sending unverified could expose credentials. A one-time retry skips redirects and workspace cookies.",
                icon: "certificate", detail: origin, onClose: cancel
            ) {
                RillConfirmationButton(
                    title: "Send Once Without Verification", kind: .confirm(.destructive),
                    action: sendOnce)
                Button("Set Up TLS Profile") { settingUp = true }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .rillControlProbe("certificate.setup")
                RillConfirmationButton(title: "Cancel", kind: .cancel, action: cancel)
            }
        }
    }
}

extension WorkbenchStore {
    /// Commit the profile and request selection together, only for the failed draft.
    func applyTrustProfile(_ profile: TLSProfile, to retry: CertificateRetry) throws {
        guard certificateRetry?.id == retry.id else { throw WorkspaceError.conflict }
        try applyTrustProfile(profile, for: retry.context)
    }

    func applyTrustProfile(_ profile: TLSProfile, for context: ExecutionContext) throws {
        guard canEdit, !running,
            context.matches(request: selected, environment: environment),
            let index = workspace.requests.firstIndex(where: { $0.id == context.request.id }),
            workspace.requests[index] == context.request
        else { throw WorkspaceError.conflict }
        guard profile.mode != .insecure else { throw TLSError.invalidProfile }
        try TLSProfiles.validate(profile, requireUsable: true)
        var snapshot = workspace
        var profiles = snapshot.tlsProfiles ?? []
        guard
            !profiles.contains(where: {
                $0.id == profile.id
                    || $0.name.localizedCaseInsensitiveCompare(profile.name) == .orderedSame
            })
        else { throw TrustProfileNameConflict() }
        profiles.append(profile)
        snapshot.tlsProfiles = profiles
        snapshot.requests[index].tlsProfileID = profile.id
        certificateRetry = nil
        workspace = snapshot
    }
}

private struct TrustProfileNameConflict: LocalizedError {
    var errorDescription: String? {
        "A TLS profile already uses this name. Choose a different name."
    }
}

struct TrustProfileSetup: View {
    let origin: String?
    let cancel: () -> Void
    let save: (TLSProfile) throws -> Void
    @ViewState private var name = ""
    @ViewState private var mode = TLSMode.custom
    @ViewState private var certificate: Data?
    @ViewState private var filename = ""
    @ViewState private var problem = ""
    @ViewState private var reading = false

    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillDialogHeading(
                title: "Set up a TLS profile", detail: origin, icon: "certificate", guide: .trust)
            RillScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Profile name").font(.headline)
                    TextField("Team CA", text: $name).accessibilityLabel("Profile name")
                    RillSelect(
                        title: "Server verification", value: mode.rawValue,
                        selection: $mode,
                        options: [(.custom, "Custom trust"), (.system, "System trust")])
                    if mode == .custom {
                        HStack {
                            Text(filename.isEmpty ? "DER or PEM certificate" : filename)
                                .lineLimit(nil).foregroundStyle(.secondary)
                            Spacer()
                            Button("Choose Certificate", action: chooseCertificate).disabled(
                                reading)
                        }
                    }
                    Text(
                        mode == .custom
                            ? "Use a CA you trust. This request will use it alongside macOS trust, including if you change the URL. Hostname checks stay on."
                            : "Use certificates trusted by macOS. An untrusted server will still fail verification."
                    )
                    .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
                    if !problem.isEmpty { Text(problem).foregroundStyle(RillPalette.destructive) }
                }.padding(3)
            }
            RillToolFooter {
                Button("Save TLS Profile", action: apply)
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .disabled(
                        reading || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || (mode == .custom && certificate == nil))
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
            }
        }
        .rillDialogFrame(.form, onClose: cancel)
    }

    private func chooseCertificate() {
        guard let window = NSApp.keyWindow, !reading else { return }
        reading = true
        Task {
            defer { reading = false }
            let panel = NSOpenPanel()
            panel.canChooseDirectories = false
            guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else {
                return
            }
            do {
                certificate = try await Task.detached {
                    try TLSProfiles.certificateData(TLSProfiles.readFile(url, maximum: 1024 * 1024))
                }.value
                filename = url.lastPathComponent
                problem = ""
            } catch {
                certificate = nil
                filename = ""
                problem = error.localizedDescription
            }
        }
    }

    private func apply() {
        var profile = TLSProfile()
        profile.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.mode = mode
        if mode == .custom, let certificate { profile.anchors = [certificate] }
        do { try save(profile) } catch { problem = error.localizedDescription }
    }
}

private struct IdentityPasswordPrompt: View {
    let finish: (String?) -> Void
    @ViewState private var password = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillDialogHeading(
                title: "Import client identity", detail: "macOS Keychain", icon: "key",
                guide: .identity)
            Text(
                "Your identity and private key will be added to your default Keychain. The password is used only for this import."
            )
            .font(.callout).fixedSize(horizontal: false, vertical: true)
            SecureField("Certificate bundle password", text: $password)
                .privacySensitive()
                .focused($focused).onAppear { focused = true }
            Spacer(minLength: 0)
            RillToolFooter {
                Button("Import Identity") { finish(password) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                Button("Cancel") { finish(nil) }.keyboardShortcut(.cancelAction)
            }
        }.rillDialogFrame(.prompt, onClose: { finish(nil) })
    }
}

struct TLSManagerView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState<UUID?> private var selection: UUID?
    @FocusState private var nameFocus: UUID?
    @ViewState private var pendingDeletion: TLSProfile?
    @ViewState private var warnInsecure = false
    @ViewState<[TLSIdentityChoice]> private var identities = []
    @ViewState private var identityFeedback = ""
    @ViewState private var certificateFeedback = ""
    @ViewState<Bool> private var busy = false
    private let manager = TLSIdentityManager()
    private var empty: Bool { store.workspace.tlsProfiles?.isEmpty != false }
    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            HStack(spacing: RillSpacing.controls) {
                RillToolHeading(
                    title: "TLS profiles",
                    subtitle: "Manage certificate trust and client identities.",
                    icon: "lock.shield", artwork: empty ? nil : .tls, guide: .tls)
                Spacer()
                if busy {
                    ProgressView().controlSize(.small).accessibilityLabel("Accessing Keychain")
                }
                RillDialogCloseButton { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
            }
            if empty {
                RillToolStart(
                    title: "Connect with a private certificate",
                    detail:
                        "Rill uses macOS trust by default. Add a profile for a private certificate authority or a client identity.",
                    artwork: .tls
                ) {
                    newProfileButton
                }
            } else {
                profilesEditor.disabled(busy)
                RillToolFooter {
                    newProfileButton
                    if let selection, selection == store.selected?.tlsProfileID {
                        RillToolStatus(title: "Selected on current request", active: true)
                    }
                    Spacer()
                    if let profile = selectedProfile {
                        Button("Delete TLS profile", systemImage: "trash", role: .destructive) {
                            pendingDeletion = profile
                        }.rillControlProbe("tls.delete")
                    }
                }.disabled(busy)
            }
        }.rillToolSheet(empty: empty, width: 850, height: 600)
            .onAppear {
                let profiles = store.workspace.tlsProfiles ?? []
                selection =
                    profiles.first { $0.id == store.selected?.tlsProfileID }?.id
                    ?? profiles.first?.id
            }
            .onChange(of: selection) {
                certificateFeedback = ""
                identityFeedback = ""
            }
            .sheet(item: $pendingDeletion) { profile in
                RillDeleteConfirmation(
                    title: "Delete TLS profile “\(profile.name)”?",
                    message:
                        "Requests that use this profile will keep that selection and fail until you reconfigure them.",
                    actionTitle: "Delete profile"
                ) {
                    store.workspace.tlsProfiles?.removeAll { $0.id == profile.id }
                    if selection == profile.id {
                        selection = store.workspace.tlsProfiles?.first?.id
                    }
                }
            }
    }

    private var selectedProfile: TLSProfile? {
        store.workspace.tlsProfiles?.first { $0.id == selection }
    }

    private var newProfileButton: some View {
        Button("New profile", systemImage: "plus", action: createProfile)
            .buttonStyle(RillButtonStyle(emphasis: .primary))
            .rillControlProbe("tls.new")
    }

    private var profilesEditor: some View {
        HStack(alignment: .top, spacing: RillSpacing.section) {
            ToolSidebar(
                title: "Profiles", items: store.workspace.tlsProfiles ?? [],
                selection: selection, name: \.name
            ) { profile in
                let insecure = profile.mode == .insecure
                SelectionRow(
                    title: profile.name, detail: profile.mode.rawValue,
                    icon: insecure
                        ? "lock.open" : profile.mode == .custom ? "certificate" : "lock.shield",
                    selected: selection == profile.id,
                    tint: insecure
                        ? RillPalette.destructive
                        : profile.mode == .custom ? .blue : RillPalette.accent
                ) { selection = profile.id }
                .renamable(profile.id, focus: $nameFocus)
            }
            Group {
                if let profile = selectedProfile {
                    profileForm(profile).id(profile.id)
                } else {
                    RillToolEmpty(
                        title: "No TLS profile selected",
                        detail:
                            "Create a profile to customize certificate trust or attach a Keychain identity.",
                        icon: "lock.shield"
                    ).rillToolPanel()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func createProfile() {
        var profile = TLSProfile()
        let names = Set((store.workspace.tlsProfiles ?? []).map { $0.name.lowercased() })
        let base = profile.name
        var suffix = 2
        while names.contains(profile.name.lowercased()) {
            profile.name = "\(base) \(suffix)"
            suffix += 1
        }
        if store.workspace.tlsProfiles == nil { store.workspace.tlsProfiles = [] }
        store.workspace.tlsProfiles?.append(profile)
        selection = profile.id
    }

    private func identityOptions(for profile: TLSProfile) -> [(Data?, String)] {
        var options: [(Data?, String)] = [(nil, "No client identity")]
        if let current = profile.identityReference,
            !identities.contains(where: { $0.reference == current })
        {
            options.append((current, profile.identityLabel ?? "Current identity"))
        }
        return options + identities.map { (Optional($0.reference), $0.label) }
    }

    private func profileForm(_ original: TLSProfile) -> some View {
        let profile = Binding(
            get: { (store.workspace.tlsProfiles ?? []).first { $0.id == original.id } ?? original },
            set: { updated in
                if let index = store.workspace.tlsProfiles?.firstIndex(where: {
                    $0.id == original.id
                }) {
                    store.workspace.tlsProfiles?[index] = updated
                }
            })
        let identity = Binding<Data?>(
            get: { profile.wrappedValue.identityReference },
            set: { reference in
                if let reference {
                    guard let choice = identities.first(where: { $0.reference == reference }) else {
                        return
                    }
                    setIdentity(choice, on: profile)
                } else {
                    setIdentity(nil, on: profile)
                }
            })
        return RillScrollView {
            VStack(alignment: .leading, spacing: 12) {
                RillSection(
                    title: "Certificate verification",
                    subtitle: "Select this profile in Auth. Use Custom trust to add a private CA.",
                    icon: "checkmark.shield"
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                            GridRow(alignment: .top) {
                                Text("Name").frame(minHeight: RillControlSize.compact.height)
                                VStack(alignment: .leading, spacing: 5) {
                                    TextField("Profile name", text: profile.name)
                                        .focused($nameFocus, equals: original.id)
                                        .accessibilityLabel("Profile name")
                                    if original.name.trimmingCharacters(in: .whitespacesAndNewlines)
                                        .isEmpty
                                    {
                                        Label(
                                            "Enter a name to save this profile.",
                                            systemImage: "exclamationmark.triangle"
                                        )
                                        .font(.callout).foregroundStyle(RillPalette.destructive)
                                    }
                                }
                            }
                            GridRow {
                                Text("Verification").rillExplain(original.mode.rawValue)
                                RillSelect(
                                    title: "Verification", value: original.mode.rawValue,
                                    selection: Binding(
                                        get: { profile.wrappedValue.mode },
                                        set: { mode in
                                            if mode == .insecure {
                                                warnInsecure = true
                                            } else {
                                                profile.wrappedValue.mode = mode
                                            }
                                        }),
                                    options: TLSMode.allCases.map { ($0, $0.rawValue) },
                                    optionColor: {
                                        $0 == .insecure ? RillPalette.destructive : .primary
                                    }
                                )
                                .rillConfirmationDialog(
                                    "Disable server verification?",
                                    message:
                                        "Every request using this profile will skip certificate and hostname checks. Data could be intercepted. Use custom trust for a private CA.",
                                    icon: "exclamationmark.shield", isPresented: $warnInsecure,
                                    actionTitle: "Disable verification", role: .destructive
                                ) {
                                    guard selectedProfile == original else { return }
                                    profile.wrappedValue.mode = .insecure
                                }
                            }
                        }
                        if original.mode == .system {
                            Label(
                                "macOS checks the server certificate and hostname.",
                                systemImage: "lock.shield"
                            )
                            .font(.callout).foregroundStyle(.secondary)
                        } else if original.mode == .insecure {
                            Label(
                                "This profile skips certificate and hostname checks.\nUse only for development. Choose Custom trust to verify a private CA.",
                                systemImage: "exclamationmark.triangle.fill"
                            )
                            .font(.callout.weight(.medium)).foregroundStyle(RillPalette.destructive)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if original.mode == .custom {
                        Toggle("Also trust system roots", isOn: profile.includeSystemRoots)
                            .rillExplain("Also trust system roots")
                        if original.anchors.isEmpty {
                            Label(
                                "Add a trusted certificate before sending a request with this profile.",
                                systemImage: "exclamationmark.triangle"
                            )
                            .foregroundStyle(RillPalette.destructive).font(.callout)
                        } else {
                            TLSAnchorList(anchors: profile.anchors)
                        }
                        HStack(spacing: RillSpacing.controls) {
                            Button("Add DER/PEM certificate", systemImage: "plus") {
                                guard let window = NSApp.keyWindow, !busy else { return }
                                certificateFeedback = ""
                                busy = true
                                store.importing = true
                                Task {
                                    defer {
                                        busy = false
                                        store.importing = false
                                    }
                                    let panel = NSOpenPanel()
                                    panel.canChooseDirectories = false
                                    guard await panel.beginSheetModal(for: window) == .OK,
                                        let url = panel.url
                                    else { return }
                                    do {
                                        let data = try await Task.detached {
                                            try TLSProfiles.certificateData(
                                                TLSProfiles.readFile(url, maximum: 1024 * 1024))
                                        }.value
                                        guard selectedProfile?.id == original.id,
                                            profile.wrappedValue.mode == .custom,
                                            profile.wrappedValue.anchors.count < 16
                                        else { throw TLSError.invalidProfile }
                                        if profile.wrappedValue.anchors.contains(data) {
                                            certificateFeedback =
                                                "This certificate is already in this profile."
                                        } else {
                                            profile.wrappedValue.anchors.append(data)
                                        }
                                    } catch { store.error = error.localizedDescription }
                                }
                            }.disabled(original.anchors.count >= 16)
                                .rillExplain("Custom trust")
                            Text("\(original.anchors.count) of 16 certificates")
                                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        if !certificateFeedback.isEmpty {
                            Text(certificateFeedback).font(.callout).foregroundStyle(.secondary)
                        }
                        Text(
                            "Hostname verification remains enabled. Custom evaluation does not fetch missing certificates from the network."
                        ).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .onChange(of: original.anchors) { certificateFeedback = "" }
                .onChange(of: original.mode) { certificateFeedback = "" }
                RillSection(
                    title: "Client identity",
                    subtitle: "Select a macOS Keychain identity for mutual TLS.",
                    icon: "person.badge.key"
                ) {
                    if original.requiresClientIdentity && original.identityReference == nil {
                        Label(
                            "This profile needs a client identity. Load or import it on this Mac.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.callout).foregroundStyle(RillPalette.destructive)
                    }
                    RillSelect(
                        title: "Keychain identity",
                        value: original.identityLabel
                            ?? (original.requiresClientIdentity
                                ? "Choose an identity" : "No client identity"),
                        selection: identity,
                        options: identityOptions(for: original)
                    )
                    HStack(spacing: RillSpacing.controls) {
                        Button("Load from Keychain", systemImage: "key.horizontal") {
                            identityFeedback = ""
                            busy = true
                            store.importing = true
                            Task {
                                defer {
                                    busy = false
                                    store.importing = false
                                }
                                do {
                                    identities = try await manager.choices()
                                    identityFeedback =
                                        identities.isEmpty
                                        ? "No client identities found. Import a PKCS#12 file or check Keychain access."
                                        : "Choose a client identity from the list above."
                                } catch {
                                    store.error = error.localizedDescription
                                }
                            }
                        }
                        Button("Import PKCS#12", systemImage: "square.and.arrow.down") {
                            guard let window = NSApp.keyWindow else { return }
                            identityFeedback = ""
                            busy = true
                            store.importing = true
                            Task {
                                defer {
                                    busy = false
                                    store.importing = false
                                }
                                let panel = NSOpenPanel()
                                panel.canChooseDirectories = false
                                guard await panel.beginSheetModal(for: window) == .OK,
                                    let url = panel.url
                                else { return }
                                var input: String?
                                let result = await presentRillDialog(in: window) { finish in
                                    IdentityPasswordPrompt { value in
                                        input = value
                                        finish(value == nil ? .cancel : .OK)
                                    }
                                }
                                guard result == .OK, let passphrase = input else { return }
                                input = nil
                                do {
                                    let data = try await Task.detached {
                                        try TLSProfiles.readFile(url, maximum: 4 * 1024 * 1024)
                                    }.value
                                    let imported = try await manager.importPKCS12(
                                        data, passphrase: passphrase)
                                    guard selectedProfile?.id == original.id else {
                                        throw WorkspaceError.conflict
                                    }
                                    identities = imported
                                    if let first = imported.first {
                                        setIdentity(first, on: profile)
                                        identityFeedback =
                                            "Imported and selected the identity in Keychain."
                                    } else {
                                        throw TLSError.importFailed
                                    }
                                } catch { store.error = error.localizedDescription }
                            }
                        }.rillExplain("Client identity")
                    }
                    if !identityFeedback.isEmpty {
                        Text(identityFeedback).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Label(
                    "The workspace stores public certificates and identity references. It excludes private keys and import passwords. Deleting a profile leaves Keychain identities intact.",
                    systemImage: "lock"
                ).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }.rillControls(size: .compact)
        }
    }

    private func setIdentity(_ identity: TLSIdentityChoice?, on profile: Binding<TLSProfile>) {
        identityFeedback = ""
        var updated = profile.wrappedValue
        updated.identityReference = identity?.reference
        updated.identityLabel = identity?.label
        updated.requiresClientIdentity = identity != nil
        profile.wrappedValue = updated
    }

}

private struct TLSAnchorList: View {
    @Binding var anchors: [Data]
    @ViewState private var names = [Data: String]()
    @ViewState private var pending: Removal?

    private struct Removal: Identifiable {
        let id: Int?
        let name: String
        let snapshot: [Data]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(anchors.enumerated()), id: \.offset) { index, bytes in
                let name = names[bytes] ?? "Certificate \(index + 1)"
                HStack {
                    Label(name, systemImage: "certificate")
                        .lineLimit(1).truncationMode(.middle).help(name)
                    Spacer()
                    Button(role: .destructive) {
                        guard anchors.indices.contains(index), anchors[index] == bytes else {
                            return
                        }
                        pending = Removal(id: index, name: name, snapshot: anchors)
                    } label: {
                        Image(systemName: "trash")
                    }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon))
                        .accessibilityLabel("Remove \(name)").help("Remove certificate")
                }
            }
            if anchors.count > 1 {
                HStack {
                    Spacer()
                    Button("Remove all certificates", role: .destructive) {
                        pending = Removal(id: nil, name: "", snapshot: anchors)
                    }
                }
            }
        }
        .task(id: anchors) {
            let data = anchors
            let labels = await Task.detached {
                var result = [Data: String]()
                for bytes in data {
                    guard let certificate = SecCertificateCreateWithData(nil, bytes as CFData),
                        let subject = SecCertificateCopySubjectSummary(certificate)
                    else { continue }
                    result[bytes] = String((subject as String).prefix(128))
                }
                return result
            }.value
            if !Task.isCancelled && anchors == data { names = labels }
        }
        .sheet(item: $pending) { operation in
            RillDeleteConfirmation(
                title: operation.id == nil
                    ? "Remove all trusted certificates?" : "Remove “\(operation.name)”?",
                message:
                    "Only this TLS profile changes. Requests that depend on these certificates may fail verification.",
                actionTitle: operation.id == nil ? "Remove all" : "Remove certificate"
            ) {
                guard anchors == operation.snapshot else { return }
                if let index = operation.id {
                    anchors.remove(at: index)
                } else {
                    anchors = []
                }
            }
        }
    }
}
