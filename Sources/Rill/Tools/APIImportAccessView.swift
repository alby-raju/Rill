import RillCore
import SwiftUI

/// One page for all matching operations. Values stay in this form until the user accepts review.
struct APIImportAccessView: View {
    @EnvironmentObject private var store: WorkbenchStore
    let definition: APIDefinition
    let download: APIDownloadAccess?
    let back: () -> Void
    let review: (APIImportAccess) -> Void
    @ViewState private var access: APIImportAccess

    init(
        definition: APIDefinition, download: APIDownloadAccess?, environmentID: UUID?,
        back: @escaping () -> Void,
        review: @escaping (APIImportAccess) -> Void
    ) {
        self.definition = definition
        self.download = download
        self.back = back
        self.review = review
        var choices = APIImportAccess(definition, environmentID: environmentID)
        if let download, let ca = download.trust.certificate,
            let location = try? APISpecLocation(definition.source.location, mode: .document),
            choices.origins.contains(location.origin)
        {
            choices.trust[location.origin] = download.trust
            choices.trust[location.origin]?.certificate = ca
        }
        _access = ViewState(initialValue: choices)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button("Requests", systemImage: "chevron.left", action: back)
                Text("Sign in and check access").font(.headline)
                Spacer()
                Text("\(definition.operations.count) requests to import").foregroundStyle(
                    .secondary)
            }
            RillScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(
                        "Enter each sign-in once. Rill saves passwords, tokens and API keys in Keychain when you confirm. Leave fields blank to set up later."
                    )
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                    scope
                    ForEach(access.origins, id: \.self) { origin in
                        server(origin)
                    }
                    if access.origins.isEmpty {
                        Text(
                            "No HTTPS server is available. You can still save the requests and check examples offline."
                        )
                    }
                    if definition.operations.contains(where: {
                        $0.needsAuthentication && $0.signIns.isEmpty
                    }) {
                        Label(
                            "Some requests need manual sign-in. Open Auth for those requests before sending.",
                            systemImage: "exclamationmark.triangle")
                    }
                    if definition.operations.contains(where: {
                        !$0.request.url.lowercased().hasPrefix("https://")
                    }) {
                        Text(
                            "Requests using HTTP or a missing server won’t receive credentials or certificates. Go back to enter a test server."
                        )
                        .font(.callout).foregroundStyle(.secondary)
                    }
                }.padding(6)
            }
            RillToolFooter {
                Text(
                    "Only these new requests can receive access. Existing collections stay unchanged."
                )
                .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Review and save") { review(access) }.buttonStyle(
                    RillButtonStyle(emphasis: .primary))
            }
        }
    }

    @ViewBuilder private var scope: some View {
        let environments = store.workspace.environments
        if access.collections.count > 1 || !environments.isEmpty {
            if access.collections.count > 1 {
                accessLimit(
                    "Collections", all: "All matching collections",
                    choices: access.collections.map { ($0, $0) },
                    selection: $access.selectedCollections)
            }
            if !environments.isEmpty {
                accessLimit(
                    "Environments", all: "Any environment",
                    choices: environments.map { ($0.id, $0.name) },
                    selection: $access.selectedEnvironments)
                if let ids = access.selectedEnvironments,
                    store.workspace.selectedEnvironmentID.map(ids.contains) != true
                {
                    Text("Select one of these environments in the workspace before sending.").font(
                        .callout)
                }
            }
        }
    }

    private func accessLimit<ID: Hashable>(
        _ title: String, all: String, choices: [(ID, String)], selection: Binding<Set<ID>?>
    ) -> some View {
        let names = choices.filter { selection.wrappedValue?.contains($0.0) == true }.map { $0.1 }
        let summary = names.isEmpty ? all : names.joined(separator: ", ")
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                Text("Limit sign-in and certificates here. All requests will still be saved.").font(
                    .caption)
                Button(all) { selection.wrappedValue = nil }.disabled(selection.wrappedValue == nil)
                ForEach(choices, id: \.0) { id, name in
                    Toggle(
                        name,
                        isOn: Binding(
                            get: { selection.wrappedValue?.contains(id) == true },
                            set: { enabled in
                                var selected = selection.wrappedValue ?? []
                                if enabled { selected.insert(id) } else { selected.remove(id) }
                                if !selected.isEmpty { selection.wrappedValue = selected }
                            })
                    )
                    .toggleStyle(.checkbox)
                    .disabled(selection.wrappedValue == [id])
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
        } label: {
            HStack {
                Text(title).fontWeight(.medium)
                Text(summary).foregroundStyle(.secondary).lineLimit(2).help(summary)
            }
        }
    }

    @ViewBuilder private func server(_ origin: String) -> some View {
        let keys = access.keys(in: definition, origin: origin)
        if !keys.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Label(origin, systemImage: "lock.shield").font(.headline).textSelection(.enabled)
                ForEach($access.groups) { $group in
                    if group.origin == origin {
                        let matches = group.requests.filter(Set(keys).contains)
                        if !matches.isEmpty { signIn($group, matches) }
                    }
                }
                let key = Binding<APIImportAccess.Trust>(
                    get: { access.trust[origin] ?? .init() }, set: { access.trust[origin] = $0 })
                DisclosureGroup(
                    (key.wrappedValue.certificate == nil
                        ? "Certificates" : "Team certificate selected")
                        + (keys.count == 1 ? " for this request" : " for \(keys.count) requests")
                ) {
                    APITrustPicker(choice: key)
                }
            }.padding(14).rillToolPanel()
        }
    }

    private func signIn(_ binding: Binding<APIImportAccess.Group>, _ matches: [String]) -> some View
    {
        let group = binding.wrappedValue
        let options: [(Int?, String)] =
            group.options.enumerated().map { index, methods in
                (
                    Optional(index),
                    methods.map { method -> String in
                        if method.kind == .bearer { return "Access token" }
                        if let key = method.key, let location = method.location {
                            return "API key in " + location.rawValue + " (" + key + ")"
                        }
                        return method.title
                    }.joined(separator: " + ")
                )
            } + [(nil, group.required ? "Set up later" : "No sign-in")]
        let methodTitle = options.first { $0.0 == group.option }?.1 ?? "Set up later"
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                if group.options.count > 1 || !group.required {
                    RillSelect(
                        title: "Sign-in method", value: methodTitle, selection: binding.option,
                        options: options
                    )
                    .frame(maxWidth: 320)
                } else {
                    Text(methodTitle).font(.callout.bold())
                }
                RillGuideButton(.requestSignIn)
                Spacer()
                Text(group.methods.map(\.name).joined(separator: " + ")).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            DisclosureGroup(matches.count == 1 ? matches[0] : "\(matches.count) matching requests")
            {
                ForEach(matches, id: \.self) { key in
                    Text(verbatim: key).font(.caption.monospaced()).frame(
                        maxWidth: .infinity, alignment: .leading)
                }
            }
            if group.options.joined().contains(where: { $0.kind == .apiKey && $0.key == nil }) {
                Text(
                    "The spec doesn’t say how to sign in. Leave No sign-in selected unless your team gave you credentials."
                ).font(.caption)
            }
            let scopes = group.methods.flatMap(\.scopes)
            if !scopes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Required permissions").font(.callout.bold())
                    Text(scopes.joined(separator: ", ")).font(.callout.monospaced()).textSelection(
                        .enabled)
                }
            }
            if group.methods.count > 1 {
                Text("This API requires all the fields below together.").font(.caption)
            }
            ForEach(group.methods.indices, id: \.self) { index in
                let input = Binding<APIAccessInput>(
                    get: { binding.wrappedValue.inputs[index] ?? .init() },
                    set: { binding.wrappedValue.inputs[index] = $0 })
                if index == 0, let download, download.savedID == nil,
                    download.signIn.kind == group.methods[index].kind,
                    download.signIn.method.key == group.methods[index].key,
                    download.signIn.method.location == group.methods[index].location,
                    !download.signIn.input.empty,
                    (try? APISpecLocation(definition.source.location, mode: .document).origin)
                        == group.origin
                {
                    Button("Use the sign-in from this download") {
                        input.wrappedValue = download.signIn.input
                    }
                }
                APISignInFields(method: group.methods[index], input: input, allowSaved: index == 0)
            }
        }
    }
}

struct APISignInFields: View {
    @EnvironmentObject private var store: WorkbenchStore
    let method: APISignIn
    @Binding var input: APIAccessInput
    var allowSaved = true

    var body: some View {
        let saved = (store.workspace.authProfiles ?? []).filter { method.matches($0) }
        let label =
            method.kind == .basic
            ? "Password" : method.kind == .bearer ? "Access token" : method.key ?? "API key"
        VStack(alignment: .leading, spacing: 8) {
            if allowSaved && !saved.isEmpty {
                RillSelect(
                    title: "Sign in",
                    value: saved.first { $0.id == input.savedID }?.name ?? "Enter details",
                    selection: Binding(
                        get: { input.savedID },
                        set: { id in
                            input = .init()
                            input.savedID = id
                        }),
                    options: [(nil, "Enter details")] + saved.map { (Optional($0.id), $0.name) })
            }
            if input.savedID == nil {
                if method.kind == .basic {
                    TextField("Username", text: $input.username).accessibilityLabel("Username")
                }
                if method.kind == .apiKey && method.key == nil {
                    HStack {
                        TextField("Key name", text: $input.customKey)
                        RillSelect(
                            title: "Location", value: input.customLocation.rawValue,
                            selection: $input.customLocation,
                            options: APIKeyLocation.allCases.map { ($0, $0.rawValue) })
                    }
                }
                SecureField(label, text: $input.value).privacySensitive().accessibilityLabel(label)
                if method.kind == .bearer {
                    Text("Paste the access token from your API provider without the Bearer prefix.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if method.location == .query || input.customLocation == .query {
                    Text("This API requires its key in the URL. The server may log it.").font(
                        .caption)
                }
            }
        }
    }
}

struct APITrustPicker: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var choice: APIImportAccess.Trust
    var allowIdentity = true
    @ViewState private var problem = ""
    @ViewState private var reading = false

    var body: some View {
        let saved = (store.workspace.tlsProfiles ?? []).filter {
            $0.mode != .insecure
                && (allowIdentity || (!$0.requiresClientIdentity && $0.identityReference == nil))
        }
        VStack(alignment: .leading, spacing: 8) {
            Text(
                "macOS verifies the server. Add your team’s CA file if your server requires it."
            ).font(.callout).foregroundStyle(.secondary).fixedSize(
                horizontal: false, vertical: true)
            HStack {
                if choice.certificate != nil {
                    Label("Team certificate added", systemImage: "checkmark.circle")
                    Button("Remove") { choice = .init() }
                } else if !saved.isEmpty {
                    RillSelect(
                        title: "Certificate",
                        value: saved.first { $0.id == choice.savedID }?.name
                            ?? "Use Mac certificates",
                        selection: $choice.savedID,
                        options: [(nil, "Use Mac certificates")]
                            + saved.map { (Optional($0.id), $0.name) })
                }
                Button("Choose CA file…", systemImage: "folder") { choose() }.disabled(reading)
                    .help("Choose a trusted certificate authority file supplied by your team.")
            }
            if !problem.isEmpty { Text(problem).foregroundStyle(RillPalette.destructive) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func choose() {
        guard let window = NSApp.keyWindow else { return }
        reading = true
        Task {
            defer { reading = false }
            let panel = NSOpenPanel()
            guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else {
                return
            }
            do {
                let certificate = try await Task.detached {
                    try TLSProfiles.certificateData(TLSProfiles.readFile(url, maximum: 1024 * 1024))
                }.value
                choice.savedID = nil
                choice.certificate = certificate
                problem = ""
            } catch { problem = error.localizedDescription }
        }
    }
}
