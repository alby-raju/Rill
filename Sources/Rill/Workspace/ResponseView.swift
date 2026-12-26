import RillCore
import SwiftUI

struct ResponseView: View {
    @EnvironmentObject private var store: WorkbenchStore
    var exchange: Exchange?
    var running: Bool
    var workbench = false
    @ViewState private var findTrigger = 0
    @ViewState<String> private var section = "Body"
    @ViewState<Bool> private var pretty = true
    @AppStorage("editorFontSize") private var fontSize = 12.0
    var body: some View {
        GeometryReader { viewport in
            pane(
                compact: viewport.size.height < 300 && viewport.size.width >= 540,
                narrow: viewport.size.width < 420)
        }
    }
    private func pane(compact: Bool, narrow: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: narrow ? 10 : 18) {
                if !narrow || exchange == nil {
                    Text(workbench && !running && exchange == nil ? "LIVE PREVIEW" : "RESPONSE")
                        .font(
                            .system(size: 10, weight: .semibold, design: .monospaced)
                        )
                        .foregroundStyle(.secondary)
                }
                if compact, let exchange { validationBanner(exchange, compact: true) }
                if !narrow || exchange == nil { Spacer(minLength: 0) }
                if let exchange {
                    Label("HTTP \(exchange.status)", systemImage: "circle.fill").foregroundStyle(
                        exchange.status < 400 ? Color.green : Color.orange)
                    Text(String(format: "%.0f ms", exchange.duration * 1000))
                    Text(
                        ByteCountFormatter.string(
                            fromByteCount: Int64(exchange.body.count), countStyle: .file))
                    if narrow { Spacer(minLength: 0) }
                    copyMenu(exchange)
                    if workbench {
                        Button {
                            store.makeResponseTest()
                        } label: {
                            Label("Create test", systemImage: "plus.square.on.square").labelStyle(
                                .iconOnly)
                        }.buttonStyle(.plain).help(
                            "Create a separate test draft expecting HTTP \(exchange.status)"
                        )
                        .accessibilityLabel("Create test from this response")
                    }
                }
            }.font(.system(size: 11, weight: .medium, design: .monospaced)).lineLimit(1).padding(
                .horizontal, narrow ? 15 : 24
            )
            .padding(.vertical, compact ? 4 : 10)
            Divider()
            if running {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text("Following the request…").font(.callout).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let exchange {
                if !compact { validationBanner(exchange) }
                HStack(spacing: 0) {
                    RillTabs(
                        titles: ["Body", "Headers", "Checks", "Request", "Timeline"]
                            + (workbench ? ["Preview"] : []),
                        selection: $section,
                        badges: [
                            "Headers": exchange.headers.count, "Checks": exchange.checks.count,
                        ]
                    )
                    .padding(.horizontal, 15).accessibilityLabel("Response section")
                    if compact && section == "Body" {
                        bodyControls(exchange, compact: true).fixedSize()
                    }
                }
                GeometryReader { _ in
                    VStack(spacing: 0) {
                        if !compact && section == "Body" { bodyControls(exchange, compact: false) }
                        if section == "Body" {
                            if exchange.previewIsTruncated {
                                Text(
                                    "Preview limited to \(ByteCountFormatter.string(fromByteCount: Int64(exchange.previewByteLimit), countStyle: .file)). Export or copy retained bytes to inspect more."
                                )
                                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 20)
                            }
                            ResponseBodyPreview(
                                exchange: exchange, pretty: pretty, fontSize: fontSize,
                                findTrigger: findTrigger
                            ).id(
                                exchange.id)
                        } else if section == "Preview" && workbench {
                            LiveRequestPreview()
                        } else if section == "Headers" {
                            messageTools(exchange.responseHeaderText, exchange)
                            List(exchange.headers) { field in
                                HStack(alignment: .top) {
                                    Text(field.name).fontWeight(.medium).frame(
                                        width: 190, alignment: .leading)
                                    Text(field.value).textSelection(.enabled).frame(
                                        maxWidth: .infinity, alignment: .leading)
                                    if let link = MessageLink.find(
                                        in: field.value, baseURL: exchange.url
                                    ).first {
                                        linkButton(link.url, exchange)
                                    }
                                    Button {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(
                                            field.value, forType: .string)
                                    } label: {
                                        Image(systemName: "doc.on.doc")
                                    }.buttonStyle(.plain).help("Copy header value")
                                }.font(.system(size: 11, design: .monospaced))
                            }
                        } else if section == "Timeline" {
                            messageTools(
                                (exchange.events ?? []).map { $0.title }.joined(separator: "\n"),
                                exchange)
                            ScrollView {
                                VStack(alignment: .leading, spacing: 12) {
                                    ForEach(exchange.events ?? []) { event in
                                        HStack {
                                            Text(String(format: "%.1f ms", event.elapsed * 1000))
                                                .frame(
                                                    width: 100, alignment: .leading)
                                            Text(event.title)
                                        }
                                    }
                                    Text(
                                        "Monotonic elapsed transport milestones. Local preparation precedes this timeline; DNS, connection and TLS phases are not separately measured."
                                    ).font(.caption).foregroundStyle(.secondary)
                                }.font(.system(size: fontSize, design: .monospaced)).frame(
                                    maxWidth: .infinity, maxHeight: .infinity,
                                    alignment: .topLeading
                                ).padding(20)
                            }
                        } else if section == "Request" {
                            messageTools(
                                exchange.url + "\n"
                                    + (exchange.preparedRequest?.maskedMessage ?? ""), exchange)
                            ScrollView {
                                VStack(alignment: .leading, spacing: 12) {
                                    HStack {
                                        Text("Effective response URL: " + exchange.url)
                                            .textSelection(.enabled)
                                        if let url = MessageLink.resolve(exchange.url, against: nil)
                                        {
                                            linkButton(url, exchange)
                                        }
                                    }
                                    if let summary = exchange.preparedRequest {
                                        Text(summary.method + " " + summary.url).textSelection(
                                            .enabled)
                                        Text("TLS: " + (summary.tlsPolicy ?? "System trust"))
                                        if let limit = exchange.downloadLimit {
                                            Text(
                                                "Download budget: "
                                                    + ByteCountFormatter.string(
                                                        fromByteCount: Int64(limit),
                                                        countStyle: .file))
                                        }
                                        Button("Export redacted prepared request…") {
                                            exportPrepared(summary)
                                        }
                                        Text(
                                            "Prepared body: \(summary.bodyBytes.map { String($0) + " bytes" } ?? "none")"
                                        )
                                        ForEach(summary.headers) { field in
                                            Text(field.name + ": " + field.value).textSelection(
                                                .enabled)
                                        }
                                    }
                                    Text(
                                        "Initial prepared request before redirects and transport-added headers. Query values and custom header values are masked; URL paths and response URLs may still contain sensitive data. Timing is total elapsed time; DNS/connect/TLS phases are not measured."
                                    ).foregroundStyle(.secondary)
                                }.font(.system(size: fontSize, design: .monospaced)).frame(
                                    maxWidth: .infinity, alignment: .leading
                                ).padding(20)
                            }
                        } else if exchange.checks.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("Add response checks", systemImage: "checkmark.seal").font(
                                    .callout.weight(.medium))
                                Text(
                                    "Set an expected status or body match in the request’s Checks tab."
                                )
                                .font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
                        } else {
                            messageTools(
                                exchange.checks.map { $0.title }.joined(separator: "\n"), exchange)
                            List(exchange.checks) { check in
                                Label(
                                    check.title,
                                    systemImage: check.passed
                                        ? "checkmark.circle.fill" : "xmark.circle.fill"
                                ).foregroundStyle(check.passed ? Color.green : Color.red)
                            }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }.clipped()

            } else {
                if workbench {
                    LiveRequestPreview()
                } else {
                    ContentUnavailableView("Select a response", systemImage: "clock")
                }
            }
        }
        #if DEBUG
            .onReceive(RillPreview.responseSections) { section = $0 }
            .onReceive(RillPreview.responseFormatting) { pretty = $0 }
        #endif
    }
    private func messageTools(_ text: String, _ exchange: Exchange) -> some View {
        HStack {
            Text("Search and filter").foregroundStyle(.secondary)
            MessageToolsButton(readOnly: text, kind: .text, baseURL: exchange.url) {
                store.responseLinkMenu($0, for: exchange)
            }
        }.font(.caption).padding(.horizontal, 20)
    }

    private func linkButton(_ url: URL, _ exchange: Exchange) -> some View {
        Button {
            store.responseLinkMenu(url, for: exchange).popUp(
                positioning: nil, at: NSEvent.mouseLocation, in: nil)
        } label: {
            Image(systemName: "link")
        }
        .buttonStyle(.plain).help("Link actions").accessibilityLabel("Link actions")
    }

    private func copyMenu(_ exchange: Exchange) -> some View {
        Menu {
            if let summary = exchange.preparedRequest {
                Button("Copy prepared request headers (masked)") {
                    MessageClipboard.copy(summary.maskedMessage)
                }
            }
            Button("Copy status code") { MessageClipboard.copy(String(exchange.status)) }
            Button("Copy response URL") { MessageClipboard.copy(exchange.url) }
            Button("Copy response status and headers") {
                MessageClipboard.copy(exchange.responseHeaderText)
            }
            Button("Copy retained body bytes") {
                MessageClipboard.copyBytes { exchange.body }
            }
            Button("Copy retained response with headers") {
                MessageClipboard.copyBytes { exchange.responseMessage }
            }
            Divider()
            Button("Export status and headers…") {
                MessageClipboard.export("response-headers.txt") {
                    Data(exchange.responseHeaderText.utf8)
                }
            }
            Button("Export retained response with headers…") {
                MessageClipboard.export("response.http") { exchange.responseMessage }
            }
            Button("Export retained body…") { export(exchange) }
            if exchange.bodyWasTruncated == true { Text("Only retained bytes are available.") }
        } label: {
            Image(systemName: "ellipsis.circle")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 16)
            .help("Copy or export message details including response values").accessibilityLabel(
                "Copy request or response")
    }

    private func bodyControls(_ exchange: Exchange, compact: Bool) -> some View {
        HStack {
            Toggle("Pretty JSON", isOn: $pretty).toggleStyle(.checkbox)
            if !compact { Spacer() }
            Button {
                findTrigger += 1
            } label: {
                Image(systemName: "magnifyingglass")
            }.keyboardShortcut("f", modifiers: [.command, .option]).help("Find in response (⌥⌘F)")
                .accessibilityLabel("Find in response")
            Button {
                copyBody(exchange, formatted: pretty)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }.help("Copy response body")
            Button {
                export(exchange)
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }.help("Export response")
        }.font(.caption).buttonStyle(RillButtonStyle(size: .compact)).labelStyle(.iconOnly)
            .padding(.horizontal, compact ? 10 : 20).padding(.vertical, compact ? 0 : 8)
    }
    private func validationBanner(_ exchange: Exchange, compact: Bool = false) -> some View {
        let failed = exchange.checks.filter { !$0.passed }.count
        let color: Color = failed > 0 ? .red : exchange.checks.isEmpty ? .secondary : .green
        let title =
            failed > 0
            ? "\(failed) of \(exchange.checks.count) checks failed"
            : exchange.checks.isEmpty
                ? "No checks configured" : "\(exchange.checks.count) checks passed"
        return HStack(spacing: 8) {
            Image(
                systemName: failed > 0
                    ? "xmark.circle.fill"
                    : exchange.checks.isEmpty ? "info.circle" : "checkmark.circle.fill"
            )
            .foregroundStyle(color)
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(color).lineLimit(1)
            Spacer(minLength: 6)
            if !compact && !exchange.checks.isEmpty && section != "Checks" {
                Button("Review checks") { section = "Checks" }.font(.caption)
            }
        }
        .help(
            failed > 0
                ? "HTTP \(exchange.status) was received, but configured validation failed. Review individual checks for details."
                : exchange.checks.isEmpty
                    ? "HTTP status alone does not validate the result. Configure request checks to validate responses."
                    : "The response satisfied every configured check."
        )
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
        .padding(.horizontal, compact ? 0 : 16).padding(.top, compact ? 0 : 8).padding(
            .bottom, compact ? 0 : 4)
    }

    private func copyBody(_ exchange: Exchange, formatted: Bool) {
        MessageClipboard.copyBytes {
            guard formatted, !exchange.previewIsTruncated, exchange.bodyWasTruncated != true,
                ResponseInspection.kind(exchange) == .json,
                String(data: exchange.body, encoding: .utf8) != nil
            else { return exchange.body }
            return Data(exchange.prettyText.utf8)
        }
    }
    private func exportPrepared(_ summary: PreparedRequestSummary) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "prepared-request.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do { try await Task.detached { try summary.write(to: url) }.value } catch {
                NSAlert(error: error).runModal()
            }
        }
    }
    private func export(_ exchange: Exchange) {
        MessageClipboard.export("response.bin") { exchange.body }
    }
}
