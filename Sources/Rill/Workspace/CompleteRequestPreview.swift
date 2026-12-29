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
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var capture: Task<Void, Never>?
    @ViewState private var snapshot: CompleteRequestSnapshot?
    @ViewState private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                RillToolHeading(
                    title: "Complete request",
                    subtitle: "Prepare a local snapshot without sending a request.",
                    icon: "lock.open")
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Label(
                "Includes upload contents, masked variables, credentials, cookies and resolved Keychain secrets. Copying or saving can expose this data.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.callout.weight(.medium)).foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            if let snapshot {
                FrozenMessageViewer(snapshot: snapshot, source: input.request.id)
            } else {
                Text(
                    "Prepare one snapshot of “\(input.request.name)” using the current request and environment. It stays open until you close this window or the request changes."
                )
                RillScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        RequestMethodBadge(method: input.request.method.rawValue)
                        Text(input.request.url).textSelection(.enabled)
                        if input.request.graphql == nil {
                            if input.request.bodyMode == .binary,
                                let file = input.request.binaryFile
                            {
                                Text(file.path)
                            }
                            if input.request.bodyMode == .multipart {
                                ForEach(input.request.multipartParts ?? []) { part in
                                    if part.enabled && part.kind == .file, let file = part.file {
                                        Text(file.path)
                                    }
                                }
                            }
                        }
                    }.font(.system(.body, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(RillSpacing.section)
                }.rillToolPanel()
                if let problem { Text(problem).foregroundStyle(.orange) }
                if capture != nil {
                    ProgressView("Preparing…")
                } else {
                    Button("Read files and credentials, then reveal", systemImage: "eye") {
                        prepare()
                    }
                }
            }
        }
        .padding(RillSpacing.sheet).frame(width: 760, height: 510).rillToolControls()
        .onDisappear {
            capture?.cancel()
            capture = nil
            snapshot = nil
        }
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
                RillMenu("Copy") {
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
                }.rillMenu(size: .compact)
                RillMenu("Export") {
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
                }.rillMenu(size: .compact)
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
                ResponseTextView(
                    text: page.text, fontSize: payloadSize, findTrigger: 0, highlight: false,
                    baseURL: snapshot.url, linkMenu: { store.requestLinkMenu($0, source: source) },
                    previewLabel: "Complete request"
                ).rillToolPanel()
            } else if let error {
                Text(error).foregroundStyle(.orange)
                Spacer()
            } else {
                ProgressView()
                Spacer()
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
