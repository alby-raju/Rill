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
    @AppStorage("editorFontSize") private var editorSize = 12.0
    @AppStorage(PayloadZoom.Scope.response.key) private var zoomPercent = 100

    private var scale: Double { PayloadZoom.scale(zoomPercent) }
    private var fontSize: Double { editorSize * scale }

    var body: some View {
        GeometryReader { viewport in
            pane(
                compact: viewport.size.height < 360 && viewport.size.width >= 540,
                narrow: viewport.size.width < 420)
        }
    }
    private func pane(compact: Bool, narrow: Bool) -> some View {
        VStack(spacing: 0) {
            header(compact: compact, narrow: narrow)
            Divider()
            if running {
                VStack(spacing: 4) {
                    RequestFlight().frame(maxWidth: 380, maxHeight: 140)
                    Text("Request in progress…").font(.headline)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let exchange {
                if !compact {
                    validationBanner(exchange)
                        .padding(.top, workbench ? 12 : 8)
                        .padding(.bottom, workbench ? 12 : 4)
                }
                HStack(spacing: 0) {
                    HStack(spacing: 4) {
                        RillTabs(
                            titles: ["Body", "Headers", "Checks", "Request", "Timeline"]
                                + (workbench ? ["Preview"] : []),
                            selection: $section,
                            badges: [
                                "Headers": exchange.headers.count, "Checks": exchange.checks.count,
                            ]
                        )
                        RillGuideButton(.responseSection(section))
                    }
                    .padding(.horizontal, RillSpacing.section).accessibilityLabel(
                        "Response section")
                    if compact && section == "Body" {
                        bodyControls(exchange, compact: true).fixedSize()
                    }
                }
                .rillControlProbe("response.tabs")
                .padding(.bottom, RillSpacing.controls)
                GeometryReader { _ in
                    VStack(spacing: 0) {
                        if !compact && section == "Body" {
                            bodyControls(exchange, compact: false, narrow: narrow)
                        }
                        if section == "Body" {
                            if exchange.previewIsTruncated {
                                Text(
                                    "Preview limited to \(ByteCountFormatter.string(fromByteCount: Int64(exchange.previewByteLimit), countStyle: .file)). Export or copy retained bytes to inspect more."
                                )
                                .font(.caption).foregroundStyle(.secondary).padding(
                                    .horizontal, RillSpacing.section)
                            }
                            ResponseBodyPreview(
                                exchange: exchange, pretty: pretty, fontSize: fontSize,
                                scale: scale,
                                compactZoom: compact ? PayloadZoom(.response) : nil,
                                findTrigger: findTrigger)
                        } else if section == "Preview" && workbench {
                            LiveRequestPreview(showsOfflineStatus: true)
                        } else if section == "Headers" {
                            messageTools(
                                exchange.responseHeaderText, exchange, copyHeaders: true,
                                narrow: narrow)
                            List(exchange.headers) { field in
                                headerRow(field, exchange, narrow: narrow)
                            }
                            .listStyle(.plain).scrollContentBackground(.hidden)
                        } else if section == "Timeline" {
                            messageTools(
                                (exchange.events ?? []).map { $0.title }.joined(separator: "\n"),
                                exchange)
                            RillScrollView {
                                VStack(alignment: .leading, spacing: 12) {
                                    ForEach(exchange.events ?? []) { event in
                                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                                            Text(String(format: "%.1f ms", event.elapsed * 1000))
                                                .foregroundStyle(RillPalette.accent)
                                                .frame(minWidth: 100, alignment: .trailing)
                                            Image(systemName: "circle.fill")
                                                .font(.system(size: 6)).foregroundStyle(.secondary)
                                                .accessibilityHidden(true)
                                            Text(event.title)
                                        }
                                    }
                                    RillNotice(
                                        text:
                                            "Monotonic elapsed transport milestones. Local preparation precedes this timeline. DNS, connection and TLS phases are not separately measured.",
                                        icon: "clock")
                                }.font(.system(size: fontSize, design: .monospaced)).frame(
                                    maxWidth: .infinity, maxHeight: .infinity,
                                    alignment: .topLeading
                                ).padding(RillSpacing.section)
                            }
                        } else if section == "Request" {
                            messageTools(
                                exchange.url + "\n"
                                    + (exchange.preparedRequest?.maskedMessage ?? ""), exchange)
                            requestDetails(exchange)
                        } else if workbench, store.isWelcomeDemo,
                            exchange.requestID == store.selection
                        {
                            checksZoom
                            sampleChecks(exchange)
                        } else if exchange.checks.isEmpty {
                            checksZoom
                            RillScrollView {
                                VStack(alignment: .leading, spacing: RillSpacing.controls) {
                                    RunFindingView(
                                        finding: exchange.finding, evidence: exchange.evidence,
                                        scale: scale
                                    )
                                    .rillControlProbe("response.evidence")
                                    .padding(.horizontal, RillSpacing.section)
                                    RillToolEmpty(
                                        title: "Add response checks",
                                        detail:
                                            "Set an expected status or body match in the request’s Checks tab.",
                                        icon: "checkmark.seal"
                                    )
                                    .rillControlProbe("response.noChecks")
                                }
                            }
                        } else {
                            messageTools(
                                exchange.checks.map { $0.title }.joined(separator: "\n"), exchange)
                            List {
                                RunFindingView(
                                    finding: exchange.finding, evidence: exchange.evidence,
                                    scale: scale)
                                ForEach(exchange.checks) { check in
                                    Label(
                                        check.title,
                                        systemImage: check.passed
                                            ? "checkmark.circle.fill" : "xmark.circle.fill"
                                    ).foregroundStyle(check.passed ? RillPalette.accent : Color.red)
                                        .font(.system(size: 12 * scale, weight: .medium)).padding(
                                            .vertical, 6)
                                }
                            }.listStyle(.plain).scrollContentBackground(.hidden)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }.clipped()

            } else {
                if workbench {
                    LiveRequestPreview().id(store.selection)
                } else {
                    RillToolEmpty(
                        title: "Select a response",
                        detail: "Choose a response from history to inspect it.",
                        icon: "clock")
                }
            }
        }
        #if DEBUG
            .onAppear {
                guard workbench, let exchange, exchange.id == store.sampleResponseID else { return }
                if RillPreview.layoutReview {
                    section = "Preview"
                } else if RillPreview.interactive {
                    section = RillPreview.glassReview ? "Preview" : "Headers"
                }
            }
            .onReceive(RillPreview.responseSections) { section = $0 }
            .onReceive(RillPreview.responseFormatting) { pretty = $0 }
        #endif
    }

    private var checksZoom: some View {
        PayloadZoom(.response)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, RillSpacing.section)
    }

    private func sampleHint(for exchange: Exchange) -> String {
        guard let result = exchange.checks.first else {
            return "You can check this reply automatically. Choose Use 200, then Send."
        }
        return result.passed
            ? "HTTP 200 means OK. It matches your expected status. Try 201, then choose Send to see a failed check."
            : "The API still works. Only the expected status changed. Choose Use 200, then Send to make the check pass."
    }

    private func sampleChecks(_ exchange: Exchange) -> some View {
        let result = exchange.checks.first
        let passed = result?.passed == true
        let next = passed ? "201" : "200"
        return RillScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let result {
                    Label(
                        result.title,
                        systemImage: passed ? "checkmark.circle.fill" : "xmark.circle.fill"
                    )
                    .font(.system(size: 13 * scale, weight: .semibold))
                    .foregroundStyle(passed ? RillPalette.accent : RillPalette.destructive)
                }
                Text(exchange.finding.summary).font(.system(size: 12 * scale))
                    .fixedSize(horizontal: false, vertical: true)
                Text(sampleHint(for: exchange)).font(.system(size: 13 * scale))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: RillSpacing.controls) {
                    Button(passed ? "Try 201" : "Use 200") {
                        guard var request = store.selected, store.isWelcomeDemo,
                            request.id == exchange.requestID, store.response?.id == exchange.id
                        else { return }
                        request.expectedStatus = next
                        store.update(request)
                    }
                    .help("Set Expected status to \(next) without sending the request.")
                    .accessibilityHint(
                        "Changes the expected status to \(next). Choose Send to run the check."
                    )
                    .rillControlProbe("sample.change")
                    Button("View reply") { section = "Body" }
                    Button("Local Mocks") { store.showMocks = true }
                        .help("Inspect the sample API or stop it.")
                }
                .buttonStyle(RillButtonStyle(size: .compact))
            }
            .padding(RillSpacing.section)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func header(compact: Bool, narrow: Bool) -> some View {
        HStack(spacing: narrow || compact ? RillSpacing.controls : 14) {
            if (!narrow && !compact) || exchange == nil {
                HStack(spacing: 4) {
                    Text(workbench && !running && exchange == nil ? "LIVE PREVIEW" : "RESPONSE")
                        .font(.system(.caption, design: .monospaced, weight: .semibold))
                        .foregroundStyle(.secondary)
                    if workbench && !running && exchange == nil { RillGuideButton(.preview) }
                }
            }
            if compact, let exchange {
                if !exchange.checks.isEmpty && section != "Checks" {
                    Button {
                        section = "Checks"
                    } label: {
                        validationBanner(exchange, compact: true)
                    }.buttonStyle(RillInlineButtonStyle()).layoutPriority(1).help("Review checks")
                        .rillControlProbe("response.reviewChecks")
                } else {
                    validationBanner(exchange, compact: true).layoutPriority(1)
                }
            }
            if !narrow || exchange == nil { Spacer(minLength: 0) }
            if workbench && !running && exchange == nil { OfflinePreviewStatus() }
            if let exchange {
                let color: Color = exchange.status < 400 ? RillPalette.accent : .orange
                Text("HTTP \(exchange.status)").fontWeight(.semibold)
                    .foregroundStyle(color)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(color.opacity(0.12), in: Capsule())
                Text(String(format: "%.0f ms", exchange.duration * 1000))
                Text(
                    ByteCountFormatter.string(
                        fromByteCount: Int64(exchange.body.count), countStyle: .file))
                if narrow { Spacer(minLength: 0) }
                HStack(spacing: RillSpacing.controls) {
                    copyMenu(exchange)
                    if workbench {
                        Button {
                            store.makeResponseTest()
                        } label: {
                            Image(systemName: "plus.square.on.square")
                        }
                        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                        .help("Create a separate test request expecting HTTP \(exchange.status)")
                        .accessibilityLabel("Create test from this response")
                    }
                }
            }
        }
        .font(.system(.callout, design: .monospaced, weight: .medium)).lineLimit(1)
        .padding(.horizontal, RillSpacing.section)
        .frame(height: compact ? 34 : 42)
    }

    private func headerRow(_ field: Field, _ exchange: Exchange, narrow: Bool) -> some View {
        let stacked = narrow || scale > 1.25
        let layout =
            stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return HStack(alignment: .top, spacing: RillSpacing.controls) {
            layout {
                Text(field.name).fontWeight(.semibold)
                    .frame(width: stacked ? nil : 156, alignment: .leading)
                Text(field.value).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.textSelection(.enabled)
            if let link = MessageLink.find(in: field.value, baseURL: exchange.url).first {
                linkButton(link.url, exchange)
            }
            CopyButton(beside: true) {
                MessageClipboard.copy(field.value)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
            .help("Copy header value").accessibilityLabel("Copy \(field.name) value")
            .rillControlProbe("copy.value")
        }.font(.system(size: 12 * scale, design: .monospaced)).padding(.vertical, 5)
    }

    private func requestDetails(_ exchange: Exchange) -> some View {
        RillScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Effective response URL").font(.headline)
                    Spacer()
                    if let url = MessageLink.resolve(exchange.url, against: nil) {
                        linkButton(url, exchange)
                    }
                }
                Text(exchange.url).textSelection(.enabled)
                if let summary = exchange.preparedRequest {
                    VStack(alignment: .leading, spacing: 10) {
                        RequestMethodBadge(method: summary.method)
                        Text(summary.url).textSelection(.enabled)
                        Divider()
                        LabeledContent("TLS", value: summary.tlsPolicy ?? "System trust")
                        if let limit = exchange.downloadLimit {
                            LabeledContent(
                                "Download budget",
                                value: ByteCountFormatter.string(
                                    fromByteCount: Int64(limit), countStyle: .file))
                        }
                        LabeledContent(
                            "Prepared body",
                            value: summary.bodyBytes.map { "\($0) bytes" } ?? "None")
                        ForEach(summary.headers) { field in
                            Text(field.name + ": " + field.value).textSelection(.enabled)
                        }
                    }
                    .padding(14).rillToolPanel()
                    Button("Export redacted prepared request…", systemImage: "square.and.arrow.up")
                    {
                        exportPrepared(summary)
                    }.buttonStyle(RillButtonStyle(size: .compact))
                }
                RillNotice(
                    text:
                        "Prepared before redirects and transport-added headers. Query values and custom header values are masked. URL paths and response URLs may contain sensitive data. Timing includes the entire request. DNS, connection and TLS phases are not measured.",
                    icon: "lock.shield")
            }
            .font(.system(size: fontSize, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(RillSpacing.section)
        }
    }

    private func messageTools(
        _ text: String, _ exchange: Exchange, copyHeaders: Bool = false, narrow: Bool = false
    )
        -> some View
    {
        HStack(spacing: RillSpacing.controls) {
            PayloadZoom(.response)
            Spacer(minLength: 0)
            MessageToolsButton(
                readOnly: text, kind: .text, baseURL: exchange.url, showsLabel: !narrow,
                zoom: .response
            ) {
                store.responseLinkMenu($0, for: exchange)
            }
            if copyHeaders {
                CopyButton("Copy all", systemImage: "doc.on.doc") {
                    MessageClipboard.copy(exchange.responseHeaderFieldsText)
                }
                .buttonStyle(RillButtonStyle(size: .compact))
                .disabled(exchange.headers.isEmpty)
                .help("Copy all response header names and values, including sensitive values")
                .accessibilityLabel("Copy all response headers")
                .rillControlProbe("copy.headers")
            }
        }
        .padding(.horizontal, RillSpacing.section)
    }

    private func linkButton(_ url: URL, _ exchange: Exchange) -> some View {
        RillMenu {
            store.linkActions(url, source: exchange.requestID).buttons
        } label: {
            Image(systemName: "link")
        }
        .rillMenu(size: .compactIcon).help("Link actions").accessibilityLabel("Link actions")
    }

    private func copyMenu(_ exchange: Exchange) -> some View {
        RillMenu {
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
        }.rillMenu(size: .compactIcon)
            .rillControlProbe("copy.menu")
            .help("Copy or export message details including response values").accessibilityLabel(
                "Copy request or response")
    }

    private func bodyControls(_ exchange: Exchange, compact: Bool, narrow: Bool = false)
        -> some View
    {
        HStack(spacing: narrow ? 4 : RillSpacing.controls) {
            Toggle("Pretty JSON", isOn: $pretty).rillExplain("Pretty JSON")
            if !compact {
                Spacer(minLength: 0)
                PayloadZoom(.response)
            }
            Button {
                findTrigger += 1
            } label: {
                Image(systemName: "magnifyingglass")
            }.keyboardShortcut("f", modifiers: [.command, .option]).help("Find in response (⌥⌘F)")
                .accessibilityLabel("Find in response")
                .rillControlProbe("response.find")
            CopyButton {
                copyBody(exchange, formatted: pretty)
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }.help("Copy response body")
                .rillControlProbe("copy.body")
            Button {
                export(exchange)
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }.help("Export response")
        }.font(.callout).buttonStyle(RillButtonStyle(size: .compactIcon)).labelStyle(.iconOnly)
            .padding(.horizontal, RillSpacing.section).padding(.bottom, compact ? 0 : 6)
    }
    private func validationBanner(_ exchange: Exchange, compact: Bool = false) -> some View {
        let failed = exchange.checks.filter { !$0.passed }.count
        let color: Color =
            failed > 0 ? .red : exchange.checks.isEmpty ? .secondary : RillPalette.accent
        let title: String
        switch exchange.checks.count {
        case 0: title = "No checks configured"
        case 1: title = failed == 0 ? "1 check passed" : "1 check failed"
        case let total:
            title = failed == 0 ? "\(total) checks passed" : "\(failed) of \(total) checks failed"
        }
        return HStack(spacing: 8) {
            Image(
                systemName: failed > 0
                    ? "xmark.circle.fill"
                    : exchange.checks.isEmpty ? "info.circle" : "checkmark.circle.fill"
            )
            .foregroundStyle(color)
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(color).lineLimit(1)
            if !compact { Spacer(minLength: 6) }
            if !exchange.checks.isEmpty && section != "Checks" {
                if compact {
                    Image(systemName: "chevron.right").font(.caption2.bold())
                        .foregroundStyle(color).accessibilityHidden(true)
                } else {
                    Button("Review checks") { section = "Checks" }
                        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                        .rillControlProbe("response.reviewChecks")
                }
            }
        }
        .help(exchange.finding.summary)
        .accessibilityHint(exchange.finding.summary)
        .padding(.horizontal, 10).padding(.vertical, compact ? 4 : 6)
        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, compact ? 0 : RillSpacing.section)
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
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "prepared-request.json"
        Task {
            guard window.isVisible, window.attachedSheet == nil,
                await panel.beginSheetModal(for: window) == .OK, let url = panel.url
            else { return }
            do { try await Task.detached { try summary.write(to: url) }.value } catch {
                await showRillNotice(
                    "Couldn’t export the prepared request", message: error.localizedDescription)
            }
        }
    }
    private func export(_ exchange: Exchange) {
        MessageClipboard.export("response.bin") { exchange.body }
    }
}
