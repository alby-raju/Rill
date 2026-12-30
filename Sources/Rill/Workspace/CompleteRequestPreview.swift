import RillCore
import SwiftUI

/// Opening this sheet is harmless. Only the explicit action inside can hydrate data.
struct CompleteRequestPreview: View {
    struct Input: Identifiable, Sendable {
        let id = UUID()
        let request: RequestDraft
        let environment: RillCore.Environment?
        let profiles: [AuthenticationProfile]
        let secrets: [NamedSecret]
        let cookies: CookieJar
    }
    let input: Input
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var capture: Task<Void, Never>?
    @ViewState private var snapshot: CompleteRequestSnapshot?
    @ViewState private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RillDialogHeading(
                title: "Complete request",
                detail: "Prepare one local snapshot without sending the request.",
                icon: "lock.open", artwork: .snapshot, guide: .preview)
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color(nsColor: RillSyntax.amber)).accessibilityHidden(true)
                Text(
                    "The snapshot includes upload contents, masked variables, credentials, cookies and resolved Keychain secrets. Copying or saving it can expose this data."
                )
                .font(.callout.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            if let snapshot {
                FrozenMessageViewer(snapshot: snapshot, source: input.request.id)
            } else {
                draftOverview
            }
            RillToolFooter {
                if snapshot != nil {
                    Label("Snapshot revealed", systemImage: "eye")
                        .font(.callout.weight(.medium)).foregroundStyle(
                            Color(nsColor: RillSyntax.amber))
                } else {
                    Label(
                        "Review the request before revealing sensitive values.",
                        systemImage: "lock.fill"
                    )
                    .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if capture != nil {
                    ProgressView("Preparing…").controlSize(.small)
                } else if snapshot == nil {
                    Button("Read files and credentials, then reveal", systemImage: "eye") {
                        prepare()
                    }.fixedSize()
                }
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .rillDialogFrame(.review, scrolling: true)
        .onDisappear {
            capture?.cancel()
            capture = nil
            snapshot = nil
        }
    }

    // Inspect only the draft and its saved file references before explicit approval.
    private var draftOverview: some View {
        let request = input.request
        return RillScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(RillPalette.destructive).textSelection(.enabled)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        RequestMethodBadge(method: request.method.rawValue)
                        Text(request.name).font(.headline).textSelection(.enabled)
                    }
                    Text(request.url).font(.system(.body, design: .monospaced))
                        .textSelection(.enabled).foregroundStyle(RillPalette.accent)
                }
                Divider()
                HStack(alignment: .top, spacing: 16) {
                    detail(
                        "Environment", input.environment?.name ?? "None", icon: "square.stack.3d.up"
                    )
                    detail("Authentication", authentication, icon: "key")
                    detail("Request body", bodyDescription, icon: "doc.text")
                }
                HStack(alignment: .top, spacing: 16) {
                    detail("Header fields", enabled(request.headers), icon: "list.bullet")
                    detail("Query fields", enabled(request.parameters), icon: "questionmark.circle")
                    detail("Timeout", request.timeout.formatted() + " s", icon: "timer")
                }
                if request.graphql == nil {
                    if request.bodyMode == .binary, let file = request.binaryFile {
                        filePath(file)
                    }
                    if request.bodyMode == .multipart {
                        ForEach(request.multipartParts ?? []) { part in
                            if part.enabled && part.kind == .file, let file = part.file {
                                filePath(file)
                            }
                        }
                    }
                }
                Divider()
                Label(
                    "The snapshot closes when you close this window or edit the request.",
                    systemImage: "info.circle"
                )
                .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(RillSpacing.section)
        }.id(problem).rillToolPanel()
    }

    private func detail(_ label: String, _ value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(label, systemImage: icon).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.body.weight(.semibold)).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func filePath(_ file: UploadFileReference) -> some View {
        Label(file.path, systemImage: "paperclip").font(.system(.callout, design: .monospaced))
            .textSelection(.enabled)
    }

    private func enabled(_ fields: [Field]) -> String {
        fields.isEmpty ? "None" : "\(fields.count(where: \.enabled)) of \(fields.count) enabled"
    }

    private var authentication: String {
        let request = input.request
        if let id = request.authProfileID {
            return input.profiles.first(where: { $0.id == id })?.name ?? "Missing profile"
        }
        if request.inheritsCollectionAuth == true { return "Collection default" }
        return request.auth.rawValue
    }

    private var bodyDescription: String {
        let request = input.request
        if request.graphql != nil { return "GraphQL" }
        let mode = request.bodyMode ?? (request.body.isEmpty ? .none : .text)
        return mode == .text && request.contentType == "application/json" ? "JSON" : mode.rawValue
    }

    private func prepare() {
        guard capture == nil else { return }
        problem = nil
        capture = Task { [input] in
            defer { capture = nil }
            let worker = Task.detached(priority: .userInitiated) {
                try CompleteRequestSnapshot(
                    input.request, environment: input.environment, profiles: input.profiles,
                    secrets: NamedSecretResolver(catalog: input.secrets), cookies: input.cookies)
            }
            do {
                let result = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                snapshot = result
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }
}

private struct FrozenMessageViewer: View {
    @PayloadTextSize private var payloadSize
    let snapshot: CompleteRequestSnapshot
    let source: UUID
    @EnvironmentObject private var store: WorkbenchStore
    struct Selection: Equatable {
        var representation = RequestRepresentation.http
        var index = 0
    }
    @ViewState private var selection = Selection()
    @ViewState private var page: CompleteRequestSnapshot.Page?
    @ViewState private var rendered: Selection?
    @ViewState private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: RillSpacing.controls) {
                RequestFormatPicker(
                    selection: Binding(
                        get: { selection.representation },
                        set: { if let value = $0 { selection = Selection(representation: value) } }
                    ),
                    includesSummary: false)
                Spacer()
                PayloadZoom()
                if let page, rendered == selection {
                    MessageToolsButton(
                        readOnly: page.text, kind: .text, baseURL: snapshot.url,
                        incomplete: page.pages > 1
                    ) {
                        store.requestLinkMenu($0, source: source)
                    }
                }
                Divider().frame(height: 18)
                RillMenu {
                    Button("HTTP message") {
                        MessageClipboard.copyBytes { [snapshot] in snapshot.message }
                    }
                    Button("Request line") { MessageClipboard.copy(snapshot.startLine) }
                    Button("URL") { MessageClipboard.copy(snapshot.url) }
                    Button("Headers") { MessageClipboard.copy(snapshot.headers) }
                    Button("Body bytes") {
                        MessageClipboard.copyBytes { [snapshot] in snapshot.body ?? Data() }
                    }
                    if let page, rendered == selection {
                        Button("Displayed text") { MessageClipboard.copy(page.text) }
                    }
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                RillMenu {
                    Button("HTTP message…") {
                        MessageClipboard.export("request.http") { [snapshot] in snapshot.message }
                    }
                    Button("Headers…") {
                        MessageClipboard.export("headers.txt") { [snapshot] in
                            Data(snapshot.headers.utf8)
                        }
                    }
                    Button("Body bytes…") {
                        MessageClipboard.export("body.bin") { [snapshot] in snapshot.body ?? Data()
                        }
                    }
                    if let page, rendered == selection {
                        Button("Displayed text…") {
                            MessageClipboard.export("preview.txt") { Data(page.text.utf8) }
                        }
                    }
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
            }
            Text(
                "Frozen HTTP/1.1 representation · \(snapshot.body?.count ?? 0) body bytes. A new send can change cookies, dynamic values, multipart boundaries, negotiated protocol or transport headers."
            )
            .font(.caption).foregroundStyle(.secondary)
            if let page, rendered == selection {
                if page.encoded {
                    HStack(spacing: RillSpacing.controls) {
                        Text(
                            "Base64 body · \(selection.index + 1) of \(page.pages). Copy or export body bytes for all original data."
                        )
                        Spacer()
                        Button("Previous") { selection.index -= 1 }.disabled(selection.index == 0)
                        Button("Next") { selection.index += 1 }.disabled(
                            selection.index + 1 == page.pages)
                    }.font(.caption)
                }
                if page.text.isEmpty {
                    RillToolEmpty(
                        title: "No request body",
                        detail: "Choose Raw HTTP to inspect the request line and headers.",
                        icon: "doc.text"
                    ).rillToolPanel()
                } else {
                    ResponseTextView(
                        text: page.text, fontSize: payloadSize, findTrigger: 0, highlight: false,
                        baseURL: snapshot.url,
                        linkMenu: { store.requestLinkMenu($0, source: source) },
                        previewLabel: "Complete request",
                        requestFormat: page.encoded ? nil : selection.representation
                    ).rillToolPanel()
                }
            } else if let error {
                RillScrollView {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(RillPalette.destructive).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(RillSpacing.section)
                }.rillToolPanel()
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .rillControls(size: .compact)
        .task(id: selection) { [selection, snapshot] in
            error = nil
            let task = Task.detached(priority: .userInitiated) {
                try snapshot.page(selection.representation, index: selection.index)
            }
            do {
                let next = try await withTaskCancellationHandler {
                    try await task.value
                } onCancel: {
                    task.cancel()
                }
                try Task.checkCancellation()
                rendered = selection
                page = next
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
