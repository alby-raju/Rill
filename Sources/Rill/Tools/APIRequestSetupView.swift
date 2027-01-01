import RillCore
import SwiftUI

struct APIRequestSetupView: View {
    @EnvironmentObject private var store: WorkbenchStore
    let item: APIOperation
    @Binding var setup: APIRequestSetup
    let source: String

    @ViewState private var editingServer = false
    @ViewState private var editingBody = false

    var body: some View {
        let target = try? setup.destination()
        let secure = target?.lowercased().hasPrefix("https://") == true
        VStack(alignment: .leading, spacing: 12) {
            endpoint(target, secure: secure)
            if let target {
                if !secure {
                    Label(
                        "HTTP is unencrypted. Use test data only. Choose HTTPS for sign-in.",
                        systemImage: "lock.open"
                    ).font(.callout)
                }
                if let url = URL(string: source), let host = url.host, let scheme = url.scheme,
                    ["http", "https"].contains(scheme), let destination = URL(string: target),
                    destination.host != host || destination.port != url.port
                        || destination.scheme != scheme
                {
                    Label(
                        "The address differs from the spec’s origin. Confirm the server before choosing credentials.",
                        systemImage: "exclamationmark.triangle"
                    ).font(.callout)
                }
            } else if let problem = setupProblem {
                Text(problem).font(.callout).foregroundStyle(.secondary)
            }
            ForEach(setup.pathValues.keys.sorted(), id: \.self) { key in
                HStack {
                    Text(verbatim: key)
                    TextField(
                        "Path value",
                        text: Binding(
                            get: { setup.pathValues[key] ?? "" },
                            set: { setup.pathValues[key] = $0 })
                    ).accessibilityLabel(key)
                }
            }
            if !setup.parameters.isEmpty || !setup.headers.isEmpty {
                DisclosureGroup("Parameters and headers") {
                    Text("These values are saved in plain text. Use Auth for credentials.").font(
                        .caption)
                    fields($setup.parameters, kind: "Query")
                    fields($setup.headers, kind: "Header")
                }
            }
            if let bodySource = item.bodySource {
                bodySection(bodySource)
            }
            if item.needsAuthentication {
                APISetupLine(
                    "Sign-in", icon: "key.horizontal", detail: signInHint(secure: secure),
                    guide: .requestSignIn)
                Divider()
            }
        }
    }

    private func signInHint(secure: Bool) -> String {
        guard !item.signIns.isEmpty else {
            return "Configure sign-in manually in Auth before sending."
        }
        guard secure else { return "Choose an HTTPS server to use credentials." }
        if item.signIns.count == 1, item.signIns.first?.count == 1,
            item.signIns.first?.first?.kind == .bearer
        {
            return "In the next step, choose a saved profile or enter an access token."
        }
        return "Choose a saved profile or enter credentials in the next step."
    }

    @ViewBuilder private func endpoint(_ target: String?, secure: Bool) -> some View {
        let missing = setup.server.hasPrefix("{{base_url}}")
        let editing = editingServer || missing || setup.server.isEmpty
        HStack(spacing: 10) {
            RequestMethodBadge(method: item.request.method.rawValue)
            if editing {
                TextField(
                    "Test server, e.g. localhost:8080",
                    text: Binding(
                        get: { setup.server.hasPrefix("{{base_url}}") ? "" : setup.server },
                        set: {
                            editingServer = true
                            setup.server = $0
                        })
                )
                .textFieldStyle(.plain).accessibilityLabel("API server and path prefix")
                .onSubmit { if target != nil { editingServer = false } }
                Button {
                    editingServer = false
                } label: {
                    Image(systemName: "checkmark.circle").foregroundStyle(RillPalette.accent)
                }.buttonStyle(.plain).disabled(target == nil)
                    .accessibilityLabel("Done editing server").help("Show the full request URL")
            } else {
                Text(verbatim: target ?? setup.server).font(.callout.monospaced())
                    .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    .help(target ?? setup.server)
            }
            Spacer(minLength: 0)
            if secure {
                Image(systemName: "lock.fill").foregroundStyle(.secondary).accessibilityLabel(
                    "HTTPS")
            }
            Divider().frame(height: 18)
            Menu {
                ForEach(item.servers, id: \.self) { server in
                    Button {
                        setup.server = server
                        editingServer = false
                    } label: {
                        if server == setup.server {
                            Label(server, systemImage: "checkmark")
                        } else {
                            Text(verbatim: server)
                        }
                    }
                }
                Divider()
                Button("Edit server…") { editingServer = true }
            } label: {
                Text("Server").rillExplain("Server")
            }
            .menuStyle(.borderlessButton).fixedSize().help(
                "Choose a server or edit its base address.")
        }.padding(.horizontal, 12).frame(minHeight: 46)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.09)) }
        if editing {
            if let target {
                Text(verbatim: target).font(.callout.monospaced()).textSelection(.enabled)
            } else if !setup.missingServerPrefix.isEmpty {
                Text(
                    verbatim: "A host alone uses the spec’s path prefix "
                        + setup.missingServerPrefix
                )
                .font(.callout)
            }
        }
    }

    @ViewBuilder private func bodySection(_ source: APIOperation.BodySource) -> some View {
        if source == .form {
            APISetupLine(
                "Request body", icon: "list.bullet",
                detail: "Review form fields in Body after opening the request.")
        } else {
            HStack {
                APISetupLine(
                    "Request body", icon: "curlybraces",
                    detail: source == .example
                        ? "Review the sample body. It’s saved as plain text."
                        : "Review the generated body. It’s saved as plain text.")
                Button(
                    editingBody ? "Hide body" : "Edit body",
                    systemImage: editingBody ? "chevron.down" : "chevron.right"
                ) {
                    editingBody.toggle()
                }.buttonStyle(RillInlineButtonStyle()).foregroundStyle(RillPalette.accent)
                    .help("Inspect the body, change sample values or restore the original.")
                    .rillControlProbe("api.body")
            }
            if editingBody {
                if item.examples.count > 1 {
                    RillSelect(
                        title: "Choose a body example",
                        value: setup.example ?? "Edited example",
                        selection: Binding(
                            get: { setup.example },
                            set: { name in
                                guard let name, let body = item.examples[name] else { return }
                                setup.example = name
                                setup.body = body
                            }), options: item.examples.keys.sorted().map { (Optional($0), $0) })
                }
                Text(
                    "Review test values before sending. The body and original spec are saved in plain text."
                ).font(.caption).foregroundStyle(.secondary)
                TextEditor(
                    text: Binding(
                        get: { setup.body },
                        set: {
                            setup.body = $0
                            setup.example = nil
                        })
                ).font(.callout.monospaced()).frame(height: 114)
                    .accessibilityLabel("Request body")
                Button("Restore sample") {
                    setup.body = item.request.body
                    setup.example = item.examples.keys.sorted().first
                }.disabled(setup.body == item.request.body)
            }
        }
        Divider()
    }

    private var setupProblem: String? {
        do {
            _ = try setup.destination()
            return nil
        } catch { return error.localizedDescription }
    }

    private func fields(_ fields: Binding<[RillCore.Field]>, kind: String) -> some View {
        ForEach(fields) { $field in
            HStack {
                Text(verbatim: kind + "  " + field.name).lineLimit(1)
                if HTTPEncoding.isSensitiveField(field.name) {
                    Text("Review in the editor").foregroundStyle(.secondary)
                } else {
                    TextField("Value", text: $field.value).accessibilityLabel(field.name)
                }
            }
        }
    }
}

struct APISetupLine: View {
    let title: String
    let icon: String
    let detail: String
    let guide: RillGuide?

    init(_ title: String, icon: String, detail: String, guide: RillGuide? = nil) {
        self.title = title
        self.icon = icon
        self.detail = detail
        self.guide = guide
    }

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: icon).font(.system(size: 16)).foregroundStyle(.secondary)
                .frame(width: 21).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(title).font(.headline).rillExplain(title)
                    if let guide { RillGuideButton(guide) }
                }
                Text(verbatim: detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }.help(detail)
    }
}
