import RillCore
import SwiftUI

/// The draft, inherited variables and profile metadata all affect the prepared request.
struct LiveRequestPreview: View {
    @EnvironmentObject private var store: WorkbenchStore
    private struct Input: Equatable, Sendable {
        var request: RequestDraft?
        var environment: RillCore.Environment?
        var profiles: [AuthenticationProfile]
        var representation: RequestRepresentation?
        var reveal: Bool
        var revision: Int
    }
    private enum State {
        case empty, waiting, ready(RequestPreview, Input), rendered(
            LiveRequestRepresentation, Input),
            problem(String)
    }
    @ViewState private var state = State.empty
    @ViewState private var representation: RequestRepresentation? = nil
    @ViewState private var reveal = false
    @ViewState private var revision = 0
    @ViewState private var complete: CompleteRequestPreview.Input?

    var body: some View {
        let input = Input(
            request: store.selected, environment: store.environment,
            profiles: store.workspace.authProfiles ?? [],
            representation: representation, reveal: reveal, revision: revision)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Picker("Preview", selection: $representation) {
                        Text("Summary").tag(nil as RequestRepresentation?)
                        Text("Raw HTTP").tag(RequestRepresentation.http as RequestRepresentation?)
                        Text("Body").tag(RequestRepresentation.body as RequestRepresentation?)
                        ForEach(CommandTarget.allCases, id: \.self) { target in
                            Text(target.rawValue).tag(
                                RequestRepresentation.command(target) as RequestRepresentation?)
                        }
                        ForEach(ClientTarget.allCases, id: \.self) { target in
                            Text(target.rawValue).tag(
                                RequestRepresentation.client(target) as RequestRepresentation?)
                        }
                    }.labelsHidden().frame(maxWidth: 215)
                    if representation != nil {
                        Toggle("Reveal values", isOn: $reveal).toggleStyle(.checkbox)
                            .help(
                                "Show query, custom header and body data. They may contain secrets."
                            )
                    }
                }
                if let draft = input.request, !draft.url.isEmpty {
                    Button("Complete request…") {
                        complete = CompleteRequestPreview.Input(
                            request: draft, environment: input.environment,
                            profiles: input.profiles, secrets: store.workspace.namedSecrets ?? [],
                            cookies: store.cookieJar)
                    }.help(
                        "Review before reading uploads, cookies, masked values and Keychain secrets"
                    )
                }
                switch state {
                case .empty:
                    Label("Start with a URL", systemImage: "link").font(.headline)
                    Text(
                        "Press ⌘L to enter an endpoint. Review the request here before sending it with ⌘↵."
                    )
                    .foregroundStyle(.secondary)
                case .waiting: ProgressView().controlSize(.small)
                case .problem(let message):
                    Label("Check the request", systemImage: "exclamationmark.circle").font(
                        .headline)
                    Text(message).foregroundStyle(.secondary).textSelection(.enabled)
                    Button("Manage variables…") { store.showEnvironments = true }
                case .rendered(let content, let captured):
                    if captured == input, let source = captured.request?.id {
                        let links: (URL) -> NSMenu = { url in
                            store.requestLinkMenu(url, source: source)
                        }
                        HStack {
                            Label("Offline", systemImage: "eye").font(.caption)
                            Spacer()
                            MessageToolsButton(
                                readOnly: content.text, kind: .text,
                                baseURL: content.snapshot.summary.url, linkMenu: links)
                            Button("Export…") {
                                MessageClipboard.export("preview.txt") { Data(content.text.utf8) }
                            }
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(content.text, forType: .string)
                            }.disabled(content.text.isEmpty)
                        }
                        Text(
                            reveal
                                ? "Revealed data can include sensitive fields. Credentials and masked variables stay hidden."
                                : "Query, custom header and body values are masked. URL paths remain visible."
                        )
                        .font(.caption).foregroundStyle(reveal ? Color.orange : Color.secondary)
                        if content.placeholderBody || content.snapshot.deferredSecrets
                            || content.hasTLSProfile
                        {
                            Text(
                                "Illustration only. Masked bodies, files and secrets use placeholders. TLS profiles are omitted."
                            )
                            .font(.caption).foregroundStyle(.secondary)
                        }
                        if representation == .http {
                            Text("HTTP/1.1 illustration before transport headers and cookies.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if content.text.isEmpty {
                            Text("No body").foregroundStyle(.secondary)
                        } else {
                            ResponseTextView(
                                text: content.text, fontSize: 12, findTrigger: 0, highlight: false,
                                baseURL: content.snapshot.summary.url, linkMenu: links,
                                previewLabel: "Prepared request preview"
                            )
                            .frame(height: 280)
                        }
                        Button("Export with options…") { store.showCommandExport = true }
                    }
                case .ready(_, let captured) where captured != input:
                    ProgressView().controlSize(.small)
                case .ready(let snapshot, _):
                    let summary = snapshot.summary
                    HStack {
                        Text(summary.method).font(.system(.callout, design: .monospaced).bold())
                            .foregroundStyle(RillPalette.accent)
                        Spacer()
                        Label("Offline", systemImage: "eye").font(.caption).foregroundStyle(
                            .secondary)
                    }
                    Text(
                        String(summary.url.prefix(4096))
                            + (summary.url.utf8.count > 4096 ? "…" : "")
                    )
                    .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    Divider()
                    HStack {
                        Text("Headers").font(.headline)
                        Spacer()
                        Text(
                            snapshot.deferredUpload
                                ? "Upload at send"
                                : snapshot.deferredSecrets
                                    ? "Credentials at send"
                                    : summary.bodyBytes.map { "\($0) body bytes" } ?? "No body"
                        )
                        .foregroundStyle(.secondary)
                    }
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(summary.headers) { header in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(String(header.name.prefix(120))).fontWeight(.medium).lineLimit(
                                    2)
                                Spacer(minLength: 4)
                                Text(String(header.value.prefix(512))).foregroundStyle(.secondary)
                                    .lineLimit(4)
                            }.textSelection(.enabled)
                        }
                    }.font(.system(.callout, design: .monospaced))
                    Divider()
                    Text(
                        "Query and custom header values are masked. Cookies, files and secrets are applied at send. Dynamic values can change."
                    )
                    .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Code snippets…") { store.showCommandExport = true }
                        Button("Cookies…") { store.showCookies = true }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
        }
        .sheet(item: $complete) { CompleteRequestPreview(input: $0) }
        // Swift String equality normalizes canonical Unicode. A byte-changing edit
        // must still invalidate the exact preview and dismiss a sensitive snapshot.
        .onReceive(store.$editor.dropFirst()) { _ in
            revision &+= 1
            complete = nil
        }
        .onReceive(store.$workspace.dropFirst()) { _ in
            revision &+= 1
            complete = nil
        }
        .onChange(of: store.selection) { reveal = false }
        .onChange(of: store.workspace.selectedEnvironmentID) { reveal = false }
        .onDisappear {
            reveal = false
            state = .empty
            complete = nil
        }
        .task(id: input) {
            guard let draft = input.request,
                !draft.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                state = .empty
                return
            }
            state = .waiting
            do {
                try await Task.sleep(for: .milliseconds(180))
                if let target = input.representation {
                    let worker = Task.detached(priority: .userInitiated) {
                        try LiveRequestRepresentation(
                            draft, environment: input.environment,
                            profiles: input.profiles, representation: target,
                            revealValues: input.reveal)
                    }
                    let value = try await withTaskCancellationHandler {
                        try await worker.value
                    } onCancel: {
                        worker.cancel()
                    }
                    try Task.checkCancellation()
                    state = .rendered(value, input)
                    return
                }
                let task = Task.detached(priority: .userInitiated) {
                    try RequestEngine.preview(
                        draft, environment: input.environment, profiles: input.profiles)
                }
                let result = try await withTaskCancellationHandler {
                    try await task.value
                } onCancel: {
                    task.cancel()
                }
                try Task.checkCancellation()
                state = .ready(result, input)
            } catch {
                if !Task.isCancelled { state = .problem(error.localizedDescription) }
            }
        }
    }
}

struct VariableNavigator: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var address: String
    @ViewState private var filter = ""
    @ViewState private var expanded = false
    @ViewState private var editing: String? = nil
    @FocusState private var searching: Bool

    var body: some View {
        Button {
            expanded.toggle()
        } label: {
            Image(systemName: "curlybraces")
        }
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon))
        .keyboardShortcut("v", modifiers: [.command, .option])
        .help("Insert a variable or go to its definition (⌥⌘V)")
        .accessibilityLabel("Browse environment variables")
        .popover(isPresented: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                if let editing {
                    VariableActions(
                        name: editing, back: { self.editing = nil },
                        done: { expanded = false })
                } else {
                    Text(store.environment?.name ?? "Variables").font(.headline)
                    TextField("Find a variable", text: $filter).focused($searching)
                    let names = WorkflowEngine.variables(in: store.environment).keys.sorted().filter
                    {
                        filter.isEmpty || $0.localizedCaseInsensitiveContains(filter)
                    }
                    if names.isEmpty {
                        Text("No matching variables").foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 4) {
                                ForEach(names, id: \.self) { name in
                                    HStack {
                                        Button {
                                            address += "{{" + name + "}}"
                                            expanded = false
                                        } label: {
                                            Text("{{" + name + "}}").lineLimit(1)
                                                .font(.system(.body, design: .monospaced))
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }.buttonStyle(.plain).help("Append to the URL")
                                        Button {
                                            editing = name
                                        } label: {
                                            Image(systemName: "pencil")
                                        }.help("Rename, inline or escape \(name)")
                                            .accessibilityLabel("Edit references to \(name)")
                                        Button {
                                            expanded = false
                                            store.revealVariable(name)
                                        } label: {
                                            Image(systemName: "arrow.up.forward.square")
                                        }
                                        .help("Go to definition").accessibilityLabel(
                                            "Go to definition of \(name)")
                                    }
                                }
                            }
                        }.frame(maxHeight: 240)
                    }
                    Divider()
                    Button("Manage environments…") {
                        expanded = false
                        store.showEnvironments = true
                    }
                }
            }.padding(14).frame(width: 350).onAppear {
                editing = nil
                filter = ""
                searching = true
            }
        }
    }
}
