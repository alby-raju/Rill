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
                toolbar(input, compact: viewport.size.width < 770)
                preview(input, expanded: false)
            }
            .padding(.horizontal, RillSpacing.section)
            .padding(.vertical, short ? 4 : 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .rillControls(size: .compact)
        .sheet(isPresented: $expanded) {
            VStack(alignment: .leading, spacing: RillSpacing.section) {
                HStack {
                    Text("Live preview").font(.title2.weight(.semibold))
                    OfflinePreviewStatus()
                    Spacer()
                    Button("Close") { expanded = false }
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

    private func toolbar(_ input: Input, compact: Bool) -> some View {
        HStack(spacing: RillSpacing.controls) {
            RequestFormatPicker(selection: $representation)
            if showsOfflineStatus { OfflinePreviewStatus() }
            Spacer(minLength: 0)
            if let draft = input.request, !draft.url.isEmpty {
                Group {
                    if representation == nil {
                        Button(
                            "Code snippets…", systemImage: "chevron.left.forwardslash.chevron.right"
                        ) {
                            store.showCommandExport = true
                        }.help("Code snippets")
                        Button("Cookies…", systemImage: "tray.full") { store.showCookies = true }
                            .help("Cookies")
                    } else {
                        Button("Export with options…", systemImage: "slider.horizontal.3") {
                            store.showCommandExport = true
                        }.help("Export with options")
                    }
                    Button("Complete request…", systemImage: "lock.open") {
                        complete = CompleteRequestPreview.Input(
                            request: draft, environment: input.environment,
                            profiles: input.profiles,
                            secrets: store.workspace.namedSecrets ?? [],
                            cookies: store.cookieJar)
                    }
                    .help(
                        "Review before reading uploads, cookies, masked values and Keychain secrets"
                    )
                    Button("Expand…", systemImage: "arrow.up.left.and.arrow.down.right") {
                        expanded = true
                    }
                    .help("Open a larger preview without reading files or credentials")
                    .accessibilityLabel("Expand preview")
                    .rillControlProbe("preview.expand")
                }
                .buttonStyle(RillButtonStyle(size: compact ? .compactIcon : .compact))
                .fixedSize()
            }
        }
        .labelStyle(PreviewLabelStyle(compact: compact))
    }

    private var revealToggle: some View {
        Toggle("Reveal values", isOn: $reveal)
            .help("Show query, custom header and body data. They may contain secrets.")
    }

    @ViewBuilder private func preview(_ input: Input, expanded: Bool) -> some View {
        switch state {
        case .empty:
            RillToolHeading(
                title: "Start with a URL",
                subtitle:
                    "Press ⌘L to enter an endpoint. Review the request here before sending it with ⌘↵.",
                icon: "link")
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
                        Button("Manage variables…", systemImage: "curlybraces") {
                            store.showEnvironments = true
                        }
                    }
                    if representation != nil { revealToggle }
                    Text(message).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        case .rendered(let content, let captured) where captured == input:
            if let source = captured.request?.id {
                rendered(content, source: source, expanded: expanded)
            }
        case .ready(let snapshot, let captured) where captured == input:
            LivePreviewSummary(snapshot: snapshot, expanded: expanded)
        default: ProgressView().controlSize(.small)
        }
    }

    private func rendered(_ content: LiveRequestRepresentation, source: UUID, expanded: Bool)
        -> some View
    {
        let links: (URL) -> NSMenu = { url in
            store.requestLinkMenu(url, source: source)
        }
        return ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: RillSpacing.controls) {
                HStack(spacing: 4) {
                    if !expanded { revealToggle.font(.callout) }
                    Spacer(minLength: 0)
                    PayloadZoom()
                    MessageToolsButton(
                        readOnly: content.text, kind: .text,
                        baseURL: content.snapshot.summary.url, linkMenu: links)
                    ViewThatFits(in: .horizontal) {
                        previewActions(content, compact: false).fixedSize()
                        previewActions(content, compact: true)
                    }
                }.rillControls(size: .compact)
                Text(disclosure(content))
                    .font(.caption).foregroundStyle(reveal ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if content.text.isEmpty {
                    Text("No body").foregroundStyle(.secondary)
                } else {
                    ResponseTextView(
                        text: content.text, fontSize: payloadSize, findTrigger: 0, highlight: false,
                        baseURL: content.snapshot.summary.url, linkMenu: links,
                        previewLabel: "Prepared request preview"
                    )
                    .frame(minHeight: 42, idealHeight: 42, maxHeight: .infinity).rillToolPanel()
                }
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
            Button("Export…", systemImage: "square.and.arrow.up") {
                MessageClipboard.export("preview.txt") { Data(content.text.utf8) }
            }.help("Export preview")
            CopyButton("Copy", systemImage: "doc.on.doc") {
                MessageClipboard.copy(content.text)
            }.disabled(content.text.isEmpty).help("Copy preview")
        }
        .labelStyle(PreviewLabelStyle(compact: compact))
        .buttonStyle(RillButtonStyle(size: compact ? .compactIcon : .compact))
    }

    private func disclosure(_ content: LiveRequestRepresentation) -> String {
        var text =
            reveal
            ? "Revealed data can include sensitive fields. Credentials and masked variables stay hidden."
            : "Query, custom header and body values are masked. URL paths remain visible."
        if content.placeholderBody || content.snapshot.deferredSecrets || content.hasTLSProfile {
            text += " Masked bodies, files and secrets use placeholders. TLS profiles are omitted."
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
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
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
            }.rillDialogFrame(.form, scrolling: true)
        }
    }

    @ViewBuilder private var variables: some View {
        let names = WorkflowEngine.variables(in: store.environment).keys.filter {
            filter.isEmpty || $0.localizedCaseInsensitiveContains(filter)
        }.sorted()
        RillSearchField("Find a variable", text: $filter, focus: $searching)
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
                        }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .icon))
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
