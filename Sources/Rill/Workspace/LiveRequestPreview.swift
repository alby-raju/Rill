import RillCore
import SwiftUI

/// The draft, inherited variables and profile metadata all affect the prepared request.
struct LiveRequestPreview: View {
    @PayloadTextSize private var payloadSize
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
            problem(String, Input)
    }
    @ViewState private var state = State.empty
    @ViewState private var representation: RequestRepresentation? = nil
    @ViewState private var reveal = false
    @ViewState private var revision = 0
    @ViewState private var complete: CompleteRequestPreview.Input?
    @ViewState private var expanded = false

    var body: some View {
        let input = Input(
            request: store.selected, environment: store.environment,
            profiles: store.workspace.authProfiles ?? [],
            representation: representation, reveal: reveal, revision: revision)
        GeometryReader { viewport in
            let short = viewport.size.height < 210
            VStack(alignment: .leading, spacing: short ? 4 : 10) {
                toolbar(input, width: viewport.size.width)
                preview(input, expanded: false, narrow: viewport.size.width < 440)
            }
            .padding(.horizontal, RillSpacing.section)
            .padding(.vertical, short ? 4 : 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .rillControls(size: .compact)
        .sheet(isPresented: $expanded) {
            VStack(alignment: .leading, spacing: RillSpacing.section) {
                HStack {
                    RillToolHeading(
                        title: "Live preview",
                        subtitle: representation?.previewTitle ?? "Summary",
                        icon: representation?.previewIcon ?? "list.bullet.rectangle",
                        artwork: .preview, guide: .preview)
                    OfflinePreviewStatus()
                    Spacer()
                    RillDialogCloseButton { expanded = false }
                        .keyboardShortcut(.cancelAction)
                        .rillControlProbe("preview.close")
                }
                DraftImpact()
                preview(input, expanded: true)
            }
            .padding(RillSpacing.sheet)
            .rillSheetFrame(width: 960, height: 680)
            .rillToolControls()
            .rillControlProbe("preview.expanded")
        }
        .onChange(of: input) { expanded = false }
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
            expanded = false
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
                if !Task.isCancelled { state = .problem(error.localizedDescription, input) }
            }
        }
    }

    private func toolbar(_ input: Input, width: CGFloat) -> some View {
        let compact = width < (representation == nil ? 760 : 670)
        return HStack(spacing: 5) {
            RequestFormatPicker(selection: $representation)
            if showsOfflineStatus {
                OfflinePreviewStatus().labelStyle(PreviewLabelStyle(compact: width < 440))
            }
            Spacer(minLength: 0)
            if let draft = input.request, !draft.url.isEmpty {
                HStack(spacing: 3) {
                    Button(
                        representation == nil ? "Code snippets" : "Generate code",
                        systemImage: "chevron.left.forwardslash.chevron.right"
                    ) { store.showCommandExport = true }
                    .help("Generate a command or client with options")
                    if representation == nil {
                        Button("Cookies", systemImage: "tray.full") { store.showCookies = true }
                            .help("Cookies")
                    }
                    Button("Complete request", systemImage: "lock.open") {
                        complete = CompleteRequestPreview.Input(
                            request: draft, environment: input.environment,
                            profiles: input.profiles,
                            secrets: store.workspace.namedSecrets ?? [],
                            cookies: store.cookieJar)
                    }
                    .help(
                        "Review before reading uploads, cookies, masked values and Keychain secrets"
                    )
                }
                .labelStyle(PreviewLabelStyle(compact: compact))
                .buttonStyle(
                    RillButtonStyle(emphasis: .quiet, size: compact ? .compactIcon : .compact)
                )
                .fixedSize()
                Divider().frame(height: 16)
                Button("Expand", systemImage: "arrow.up.left.and.arrow.down.right") {
                    expanded = true
                }
                .labelStyle(.iconOnly)
                .buttonStyle(RillButtonStyle(size: .compactIcon))
                .help("Open a larger preview without reading files or credentials")
                .accessibilityLabel("Expand preview")
                .rillControlProbe("preview.expand")
            }
        }
    }

    private var revealToggle: some View {
        Toggle("Reveal values", isOn: $reveal)
            .help("Show query, custom header and body data. They may contain secrets.")
    }

    @ViewBuilder private func preview(_ input: Input, expanded: Bool, narrow: Bool = false)
        -> some View
    {
        switch state {
        case .empty:
            RillToolHeading(
                title: "Start with a URL",
                subtitle:
                    "Press ⌘L to enter an endpoint. Review the request here before sending it with ⌘↵.",
                icon: "link", guide: .request)
        case .problem(let message, let captured) where captured == input:
            if expanded {
                RillScrollView {
                    Text(message).textSelection(.enabled).frame(
                        maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: RillSpacing.controls) {
                    HStack {
                        Label("Check the request", systemImage: "exclamationmark.circle.fill")
                            .font(.headline).foregroundStyle(.orange)
                        Spacer(minLength: 0)
                        Button("Manage variables", systemImage: "curlybraces") {
                            store.showEnvironments = true
                        }
                    }
                    if representation != nil { revealToggle }
                    Text(message).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        case .rendered(let content, let captured) where captured == input:
            if let source = captured.request?.id {
                rendered(content, source: source, expanded: expanded, narrow: narrow)
            }
        case .ready(let snapshot, let captured) where captured == input:
            LivePreviewSummary(snapshot: snapshot, expanded: expanded)
        default: ProgressView().controlSize(.small)
        }
    }

    private func rendered(
        _ content: LiveRequestRepresentation, source: UUID, expanded: Bool, narrow: Bool
    )
        -> some View
    {
        let links: (URL) -> NSMenu = { url in
            store.requestLinkMenu(url, source: source)
        }
        return ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 6) {
                VStack(spacing: 0) {
                    HStack(spacing: 4) {
                        if expanded {
                            RequestMethodBadge(method: content.snapshot.summary.method)
                                .lineLimit(1)
                            Text(reveal ? "Values revealed" : "Values masked")
                                .foregroundStyle(
                                    reveal ? Color(nsColor: RillSyntax.amber) : RillPalette.info)
                        } else if narrow {
                            Toggle("Reveal", isOn: $reveal)
                                .help(
                                    "Show query, custom header and body data. They may contain secrets."
                                )
                                .accessibilityLabel("Reveal values")
                        } else {
                            revealToggle
                        }
                        Spacer(minLength: 0)
                        PayloadZoom()
                        MessageToolsButton(
                            readOnly: content.text, kind: .text,
                            baseURL: content.snapshot.summary.url, linkMenu: links)
                        if !narrow { Divider().frame(height: 16).padding(.horizontal, 2) }
                        ViewThatFits(in: .horizontal) {
                            previewActions(content, compact: false).fixedSize()
                            previewActions(content, compact: true)
                        }
                    }
                    .font(.callout.weight(.medium))
                    .padding(.leading, narrow ? 8 : 12).padding(.trailing, 6).padding(.vertical, 5)
                    .background(Color.primary.opacity(0.025))
                    .rillControls(size: .compact)
                    Divider()
                    if content.text.isEmpty {
                        Label("No request body", systemImage: "doc.text")
                            .font(.callout).foregroundStyle(.secondary)
                            .frame(
                                maxWidth: .infinity, minHeight: 42, idealHeight: 42,
                                maxHeight: .infinity)
                    } else {
                        ResponseTextView(
                            text: content.text, fontSize: payloadSize, findTrigger: 0,
                            highlight: false,
                            baseURL: content.snapshot.summary.url, linkMenu: links,
                            previewLabel: "Prepared request preview", requestFormat: representation
                        )
                        .frame(minHeight: 42, idealHeight: 42, maxHeight: .infinity)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .rillToolPanel()
                Label(disclosure(content), systemImage: reveal ? "eye" : "lock.shield")
                    .font(.caption)
                    .foregroundStyle(reveal ? Color(nsColor: RillSyntax.amber) : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                revealToggle
                Text(
                    reveal
                        ? "Expand to view sensitive fields." : "Expand to view the masked preview."
                )
                .font(.callout).foregroundStyle(reveal ? Color.orange : Color.secondary)
            }
        }
    }

    private func previewActions(_ content: LiveRequestRepresentation, compact: Bool) -> some View {
        HStack(spacing: 4) {
            CopyButton("Copy", systemImage: "doc.on.doc") {
                MessageClipboard.copy(content.text)
            }.disabled(content.text.isEmpty).help("Copy preview")
            Button("Export", systemImage: "square.and.arrow.up") {
                MessageClipboard.export("preview.txt") { Data(content.text.utf8) }
            }.help("Export preview")
        }
        .labelStyle(PreviewLabelStyle(compact: compact))
        .buttonStyle(RillButtonStyle(size: compact ? .compactIcon : .compact))
    }

    private func disclosure(_ content: LiveRequestRepresentation) -> String {
        var text =
            reveal
            ? "Shown values may be sensitive. Credentials and masked variables stay hidden."
            : "Query, custom header and body values are masked. URL paths remain visible."
        if content.placeholderBody || content.snapshot.deferredSecrets {
            text += " Masked bodies, files and secrets use placeholders."
        }
        if content.hasTLSProfile {
            text += " TLS profiles are omitted."
        }
        if representation == .http {
            text += " HTTP/1.1 illustration before transport headers and cookies."
        }
        return text
    }
}

private struct PreviewLabelStyle: LabelStyle {
    let compact: Bool

    func makeBody(configuration: Configuration) -> some View {
        if compact {
            Label(configuration).labelStyle(.iconOnly)
        } else {
            Label(configuration).labelStyle(.titleAndIcon)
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

    private func detail(_ format: RequestRepresentation?) -> String {
        switch format {
        case nil: "Masked URL, headers and body size"
        case .http: "HTTP/1.1 request line, headers and body"
        case .body: "Request payload only"
        case .command(let target): "Shell command for " + target.rawValue
        case .client(let target):
            switch target {
            case .requests: "Python client using the requests package"
            case .httpx: "Python client using HTTPX"
            case .fetch: "Node.js client using the Fetch API"
            case .axios: "Node.js client using Axios"
            case .java: "Java client using java.net.http"
            case .okhttp: "Java client using OkHttp"
            case .go: "Go client using the standard library"
            case .rust: "Rust client using reqwest"
            case .csharp: ".NET client using System.Net.Http"
            }
        }
    }

    var body: some View {
        let name = selection?.previewTitle ?? "Summary"
        RillChoiceButton(
            title: "Preview format", selection: $selection,
            options: (includesSummary ? [(nil, "Summary")] : [])
                + Self.formats.map { (Optional($0), $0.previewTitle) },
            optionDetail: detail
        ) {
            HStack(spacing: 6) {
                Image(systemName: selection?.previewIcon ?? "list.bullet.rectangle")
                    .foregroundStyle(RillPalette.accent).accessibilityHidden(true)
                Text(name).font(.callout.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                RillChevron().font(.caption.bold()).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(RillButtonStyle(size: .compact))
        .frame(maxWidth: RillControlWidth.selector)
        .accessibilityValue(name)
        .help(detail(selection))
    }
}

private extension RequestRepresentation {
    var previewTitle: String {
        switch self {
        case .http: "Raw HTTP"
        case .body: "Body"
        case .command(let target): target.rawValue
        case .client(let target): target.rawValue
        }
    }

    var previewIcon: String {
        switch self {
        case .http: "doc.plaintext"
        case .body: "curlybraces"
        case .command: "terminal"
        case .client: "chevron.left.forwardslash.chevron.right"
        }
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
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
        .keyboardShortcut("v", modifiers: [.command, .option])
        .help("Insert a variable or go to its definition (⌥⌘V)")
        .accessibilityLabel("Browse environment variables")
        .rillControlProbe("variables.browse")
        .sheet(isPresented: $expanded, onDismiss: openDestination) {
            let environment = store.environment
            let empty = editing == nil && environment?.variables.isEmpty != false
            VStack(alignment: .leading, spacing: 10) {
                RillDialogHeading(
                    title: "Environment variables",
                    detail: environment?.name ?? "No environment selected",
                    icon: "curlybraces", artwork: .variables, guide: .environments
                ).lineLimit(1)
                if let editing {
                    RillScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            VariableActions(
                                name: editing, back: { self.editing = nil },
                                done: { expanded = false })
                        }.padding(RillSpacing.section).rillToolPanel()
                    }.rillControls(size: .compact)
                } else if empty {
                    Text(
                        "No variables available. Choose an environment with variables or create one in Manage Environments."
                    )
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                } else {
                    variables(in: environment)
                }
                RillToolFooter {
                    Spacer()
                    if editing == nil {
                        Button("Review environment switch") {
                            destination = .environments
                            expanded = false
                        }.help(
                            "Select another environment, then choose Review Switch to compare destinations."
                        )

                    }
                    Button("Close") { expanded = false }.keyboardShortcut(.cancelAction)
                }
            }.rillDialogFrame(empty ? .decision : .form)
        }
    }

    @ViewBuilder private func variables(in environment: RillCore.Environment?) -> some View {
        // The resolver supplies one enabled field per key, in name order, with masking applied.
        let fields = (environment?.variables ?? []).filter {
            filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter)
        }
        RillSearchField(
            "Find a variable to append to the URL", text: $filter, focus: $searching,
            status: fields.count == 1 ? "1 variable" : "\(fields.count) variables"
        )
        .onAppear { searching = true }
        .onSubmit {
            if !filter.isEmpty, fields.count == 1, let field = fields.first { insert(field.name) }
        }
        if fields.isEmpty {
            RillToolEmpty(
                title: "No matching variables",
                detail: "Try another variable name.",
                icon: "curlybraces"
            ).rillToolPanel()
        } else {
            let current = store.workspace.environments.first { $0.id == environment?.id }
            let local = Set((current?.variables ?? []).filter(\.enabled).map(\.name))
            RillScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(fields, id: \.name) { field in
                        variableRow(
                            name: field.name, inherited: !local.contains(field.name),
                            protected: field.isMasked == true || field.value.contains("{{secret:"))
                    }
                }.padding(.horizontal, 10).padding(.vertical, 7)
            }.rillToolPanel()
        }
    }

    private func variableRow(name: String, inherited: Bool, protected: Bool) -> some View {
        HStack(spacing: 4) {
            Button {
                insert(name)
            } label: {
                HStack(spacing: 7) {
                    Text(verbatim: "{{" + name + "}}")
                        .font(.body.monospaced().weight(.medium)).lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(
                            RillPalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                    if protected { Image(systemName: "lock.fill").font(.caption) }
                    Spacer(minLength: 0)
                    Text(inherited ? "Inherited" : "Local")
                        .font(.callout).foregroundStyle(Color.secondary)
                        .frame(width: 65, alignment: .leading)
                    Label("Insert", systemImage: "plus").fixedSize()
                }.foregroundStyle(RillPalette.accent)
            }
            .help("Append \(name) to the URL")
            .accessibilityLabel("Append \(name) to the URL")
            .accessibilityValue(
                (inherited ? "Inherited" : "Local") + (protected ? ", protected" : ""))
            Button("Edit", systemImage: "pencil") { editing = name }
                .help("Rename, inline or escape \(name)")
                .accessibilityLabel("Edit references to \(name)")
                .fixedSize()
            Button("Definition", systemImage: "arrow.up.forward.square") {
                destination = .definition(name)
                expanded = false
            }
            .help(
                "Open the source environment for \(name) without changing the active environment."
            )
            .accessibilityLabel("Go to definition of \(name)")
            .fixedSize()
        }
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
        .frame(minHeight: 38)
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
