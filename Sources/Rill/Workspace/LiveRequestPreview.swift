import RillCore
import SwiftUI

/// The draft, inherited variables and profile metadata all affect the prepared request.
struct LiveRequestPreview: View {
    @EnvironmentObject private var store: WorkbenchStore
    var showsOfflineStatus = false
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
        RillScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: RillSpacing.controls) {
                    RequestFormatPicker(selection: $representation)
                    Spacer(minLength: 0)
                    if let draft = input.request, !draft.url.isEmpty {
                        Button("Complete request…", systemImage: "lock.open") {
                            complete = CompleteRequestPreview.Input(
                                request: draft, environment: input.environment,
                                profiles: input.profiles,
                                secrets: store.workspace.namedSecrets ?? [],
                                cookies: store.cookieJar)
                        }
                        .fixedSize()
                        .help(
                            "Review before reading uploads, cookies, masked values and Keychain secrets"
                        )
                    }
                }
                if representation != nil || showsOfflineStatus {
                    HStack {
                        if representation != nil {
                            Toggle("Reveal values", isOn: $reveal)
                                .help(
                                    "Show query, custom header and body data. They may contain secrets."
                                )
                        }
                        Spacer()
                        if showsOfflineStatus { OfflinePreviewStatus() }
                    }
                }
                switch state {
                case .empty:
                    RillToolHeading(
                        title: "Start with a URL",
                        subtitle:
                            "Press ⌘L to enter an endpoint. Review the request here before sending it with ⌘↵.",
                        icon: "link")
                case .waiting: ProgressView().controlSize(.small)
                case .problem(let message):
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Check the request", systemImage: "exclamationmark.circle.fill")
                            .font(.headline).foregroundStyle(.orange)
                        Text(message).foregroundStyle(.secondary).textSelection(.enabled)
                        Button("Manage variables…", systemImage: "curlybraces") {
                            store.showEnvironments = true
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(RillSpacing.section).rillToolPanel()
                case .rendered(let content, let captured):
                    if captured == input, let source = captured.request?.id {
                        let links: (URL) -> NSMenu = { url in
                            store.requestLinkMenu(url, source: source)
                        }
                        HStack {
                            MessageToolsButton(
                                readOnly: content.text, kind: .text,
                                baseURL: content.snapshot.summary.url, linkMenu: links)
                            Spacer()
                            Button("Export…", systemImage: "square.and.arrow.up") {
                                MessageClipboard.export("preview.txt") { Data(content.text.utf8) }
                            }
                            Button("Copy", systemImage: "doc.on.doc") {
                                MessageClipboard.copy(content.text)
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
                            .frame(height: 280).rillToolPanel()
                        }
                        Button("Export with options…") { store.showCommandExport = true }
                    }
                case .ready(_, let captured) where captured != input:
                    ProgressView().controlSize(.small)
                case .ready(let snapshot, _):
                    summary(snapshot)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(RillSpacing.section)
        }

        .rillControls(size: .compact)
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

    private func summary(_ snapshot: RequestPreview) -> some View {
        let summary = snapshot.summary
        let bodyDetail =
            snapshot.deferredUpload
            ? "Upload at send"
            : snapshot.deferredSecrets
                ? "Credentials at send" : summary.bodyBytes.map { "\($0) body bytes" } ?? "No body"
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    RequestMethodBadge(method: summary.method)
                    Text(
                        String(summary.url.prefix(4096))
                            + (summary.url.utf8.count > 4096 ? "…" : "")
                    )
                    .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                HStack {
                    Label(
                        "\(summary.headers.count) \(summary.headers.count == 1 ? "header" : "headers")",
                        systemImage: "list.bullet")
                    Spacer()
                    Label(bodyDetail, systemImage: "doc.text")
                }.font(.callout.weight(.medium)).foregroundStyle(.secondary)
                if !summary.headers.isEmpty {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(summary.headers) { header in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(String(header.name.prefix(120)))
                                    .fontWeight(.medium).lineLimit(2)
                                Text(String(header.value.prefix(512)))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(4).multilineTextAlignment(.trailing)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }.textSelection(.enabled)
                        }
                    }.font(.system(.callout, design: .monospaced))
                }
            }
            .padding(14).rillToolPanel()
            Label(
                "Query and custom header values are masked. Cookies, files and secrets are applied at send. Dynamic values can change.",
                systemImage: "lock.shield"
            ).font(.caption).foregroundStyle(.secondary).fixedSize(
                horizontal: false, vertical: true)
            HStack(spacing: RillSpacing.controls) {
                Button("Code snippets…", systemImage: "chevron.left.forwardslash.chevron.right") {
                    store.showCommandExport = true
                }
                Button("Cookies…", systemImage: "tray.full") { store.showCookies = true }
            }.fixedSize(horizontal: true, vertical: false)
        }
    }
}

struct OfflinePreviewStatus: View {
    var body: some View {
        Label("Offline", systemImage: "eye")
            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            .help("Prepares the request locally without sending it.")
    }
}

struct RequestMethodBadge: View {
    let method: String

    var body: some View {
        let color = HTTPMethod(rawValue: method).map(methodColor) ?? RillPalette.accent
        Text(method).font(.system(.callout, design: .monospaced).bold())
            .foregroundStyle(color)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
            .textSelection(.enabled)
    }
}

/// Both viewers offer the same renderers. Only the live view supports a masked summary.
struct RequestFormatPicker: View {
    @Binding var selection: RequestRepresentation?
    var includesSummary = true

    private static let formats: [RequestRepresentation] =
        [.http, .body] + CommandTarget.allCases.map(RequestRepresentation.command)
        + ClientTarget.allCases.map(RequestRepresentation.client)

    private func name(_ format: RequestRepresentation) -> String {
        switch format {
        case .http: "Raw HTTP"
        case .body: "Body"
        case .command(let target): target.rawValue
        case .client(let target): target.rawValue
        }
    }

    var body: some View {
        RillSelect(
            title: "Preview format", value: selection.map(name) ?? "Summary",
            selection: $selection, size: .compact,
            options: (includesSummary ? [(nil, "Summary")] : [])
                + Self.formats.map { (Optional($0), name($0)) }
        ).frame(maxWidth: RillControlWidth.selector)
    }
}

struct VariableNavigator: View {
    private enum Destination {
        case environments, definition(String)
    }

    @EnvironmentObject private var store: WorkbenchStore
    @Binding var address: String
    @ViewState private var filter = ""
    @ViewState private var expanded = false
    @ViewState private var editing: String? = nil
    @ViewState private var destination: Destination?
    @FocusState private var searching: Bool

    var body: some View {
        Button {
            filter = ""
            editing = nil
            expanded = true
        } label: {
            Image(systemName: "curlybraces")
        }
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon))
        .keyboardShortcut("v", modifiers: [.command, .option])
        .help("Insert a variable or go to its definition (⌥⌘V)")
        .accessibilityLabel("Browse environment variables")
        .sheet(isPresented: $expanded, onDismiss: openDestination) {
            VStack(alignment: .leading, spacing: RillSpacing.section) {
                HStack {
                    RillToolHeading(
                        title: "Environment variables",
                        subtitle: store.environment?.name ?? "No environment selected",
                        icon: "curlybraces"
                    ).lineLimit(1)
                    Spacer()
                    Button("Done") { expanded = false }.keyboardShortcut(.cancelAction)
                }
                if let editing {
                    RillScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            VariableActions(
                                name: editing, back: { self.editing = nil },
                                done: { expanded = false })
                        }.padding(RillSpacing.section).rillToolPanel()
                    }.rillControls(size: .compact)
                } else {
                    variables
                    Button("Manage environments…") {
                        destination = .environments
                        expanded = false
                    }
                }
            }.padding(RillSpacing.sheet).frame(width: 500, height: 488).rillToolControls()
        }
    }

    @ViewBuilder private var variables: some View {
        let names = WorkflowEngine.variables(in: store.environment).keys.filter {
            filter.isEmpty || $0.localizedCaseInsensitiveContains(filter)
        }.sorted()
        TextField("Find a variable", text: $filter).focused($searching)
            .onAppear { searching = true }
            .onSubmit {
                if !filter.isEmpty, names.count == 1, let name = names.first { insert(name) }
            }
        if names.isEmpty {
            RillToolEmpty(
                title: filter.isEmpty ? "No variables available" : "No matching variables",
                detail: filter.isEmpty
                    ? "Choose an environment with variables or create one in Manage environments."
                    : "Try another variable name.",
                icon: "curlybraces"
            ).rillToolPanel()
        } else {
            RillScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(names, id: \.self) { name in
                        HStack(spacing: RillSpacing.controls) {
                            Button {
                                insert(name)
                            } label: {
                                Text("{{" + name + "}}").lineLimit(1).truncationMode(.middle)
                                    .font(.system(.body, design: .monospaced))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(RillButtonStyle(emphasis: .quiet))
                            .help("Append \(name) to the URL")
                            Button {
                                editing = name
                            } label: {
                                Image(systemName: "pencil")
                            }.help("Rename, inline or escape \(name)")
                                .accessibilityLabel("Edit references to \(name)")
                            Button {
                                destination = .definition(name)
                                expanded = false
                            } label: {
                                Image(systemName: "arrow.up.forward.square")
                            }.help("Go to definition").accessibilityLabel(
                                "Go to definition of \(name)")
                        }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                    }
                }.padding(12)
            }.rillToolPanel()
        }
    }

    private func insert(_ name: String) {
        address += "{{" + name + "}}"
        expanded = false
    }

    private func openDestination() {
        defer { destination = nil }
        switch destination {
        case .environments: store.showEnvironments = true
        case .definition(let name): store.revealVariable(name)
        case nil: break
        }
    }
}
