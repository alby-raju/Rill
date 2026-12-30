import RillCore
import SwiftUI

struct MessageToolsButton: View {
    private let source: Binding<String>
    private let editable: Bool
    private var incomplete = false
    private var showsLabel = false
    private var zoom: PayloadZoom.Scope = .payload
    let kind: ResponseKind
    let baseURL: String?
    var linkMenu: ((URL) -> NSMenu)?
    @ViewState private var open = false

    init(text: Binding<String>, kind: ResponseKind, baseURL: String?) {
        source = text
        editable = true
        self.kind = kind
        self.baseURL = baseURL
    }

    init(
        readOnly: String, kind: ResponseKind, baseURL: String?, incomplete: Bool = false,
        showsLabel: Bool = false, zoom: PayloadZoom.Scope = .payload,
        linkMenu: ((URL) -> NSMenu)? = nil
    ) {
        self.incomplete = incomplete
        self.showsLabel = showsLabel
        self.zoom = zoom
        source = .constant(readOnly)
        editable = false
        self.kind = kind
        self.baseURL = baseURL
        self.linkMenu = linkMenu
    }

    var body: some View {
        Button {
            open = true
        } label: {
            if showsLabel {
                Label("Search and filter", systemImage: "text.magnifyingglass")
            } else {
                Image(systemName: "text.magnifyingglass")
            }
        }
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: showsLabel ? .compact : .compactIcon))
        .help(title).accessibilityLabel(title)
        .sheet(isPresented: $open) {
            MessageTools(
                source: source, editable: editable, incomplete: incomplete, kind: kind,
                baseURL: baseURL, linkMenu: linkMenu, zoom: zoom)
        }
    }
    private var title: String {
        editable ? "Search, replace and filter…" : "Search, replace a copy and filter…"
    }
}

/// Keep changes local until Apply. A search result produced by a stale task
/// never edits the live request, and filtering never changes its source.
struct MessageTools: View {
    private struct Input: Equatable, Sendable {
        var text: String
        var kind: ResponseKind
        var path = ""
        var query = ""
        var regex = false
        var matchCase = false

        static func == (a: Self, b: Self) -> Bool {
            a.kind == b.kind && a.regex == b.regex && a.matchCase == b.matchCase
                && a.query.utf8.elementsEqual(b.query.utf8)
                && a.path.utf8.elementsEqual(b.path.utf8) && a.text.utf8.elementsEqual(b.text.utf8)
        }
        func inspect() throws -> MessageSearch {
            let result: String
            if path.isEmpty {
                result = text
            } else if kind == .json {
                result = try MessageJSONPath.filter(text, path: path)
            } else {
                result = try MessageMarkup.filter(text, xpath: path, html: kind == .html)
            }
            return try MessageSearch(result, query: query, regex: regex, matchCase: matchCase)
        }
    }
    @Binding var source: String
    let editable: Bool
    let incomplete: Bool
    @ViewState private var original: String
    let baseURL: String?
    let linkMenu: ((URL) -> NSMenu)?
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var input: Input
    @ViewState private var replacement = ""
    @ViewState private var completed: Input?
    @ViewState private var result: MessageSearch?
    @ViewState private var index = 0
    @ViewState private var error: String?
    @ViewState private var replacing = false
    @ViewState private var hasEdits = false
    @ViewState private var nextOffset: Int?
    @FocusState private var focused: Bool
    @PayloadTextSize private var fontSize
    private let zoom: PayloadZoom.Scope

    init(
        source: Binding<String>, editable: Bool, incomplete: Bool, kind: ResponseKind,
        baseURL: String?, linkMenu: ((URL) -> NSMenu)?, zoom: PayloadZoom.Scope = .payload
    ) {
        self.zoom = zoom
        _fontSize = PayloadTextSize(zoom)
        _source = source
        _original = ViewState(initialValue: source.wrappedValue)
        self.editable = editable
        self.incomplete = incomplete
        self.baseURL = baseURL
        self.linkMenu = linkMenu
        _input = ViewState(
            initialValue: Input(
                text: source.wrappedValue, kind: kind == .xml || kind == .html ? kind : .json))
    }

    private var ready: Bool { completed == input && !replacing }
    private var count: Int { result?.ranges.count ?? 0 }
    private var selection: NSRange? {
        guard ready, let result, result.ranges.indices.contains(index) else { return nil }
        return result.ranges[index]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: RillSpacing.controls) {
                Label(
                    editable ? "Find and replace" : "Inspect a copy",
                    systemImage: "text.magnifyingglass"
                )
                .font(.title2.weight(.semibold))
                Spacer()
                Button("Reset") {
                    input.text = original
                    input.path = ""
                    hasEdits = false
                    nextOffset = nil
                    index = 0
                }.disabled((!hasEdits && input.path.isEmpty) || replacing)
                CopyButton("Copy match") {
                    if let result, let selection {
                        MessageClipboard.copy((result.text as NSString).substring(with: selection))
                    }
                }.disabled(selection == nil)
                Button("Export Result") {
                    if let result {
                        MessageClipboard.export("result.txt") { Data(result.text.utf8) }
                    }
                }.disabled(!ready || result == nil)
                CopyButton("Copy result") {
                    if let result { MessageClipboard.copy(result.text) }
                }.disabled(!ready || result == nil)
            }
            .padding(.trailing, 34)
            HStack(spacing: RillSpacing.controls) {
                RillSelect(
                    title: "Filter",
                    value: input.kind == .json
                        ? "JSONPath" : input.kind == .xml ? "XML XPath" : "HTML XPath",
                    selection: $input.kind, size: .compact,
                    options: [(.json, "JSONPath"), (.xml, "XML XPath"), (.html, "HTML XPath")]
                ).frame(width: 144)
                TextField(
                    input.kind == .json ? "$.items[?(@.price < 10)].name" : "//item/@id",
                    text: $input.path
                )
                .accessibilityLabel("Filter expression")
                Button("Clear") { input.path = "" }.disabled(input.path.isEmpty)
            }.disabled(incomplete)
            if incomplete {
                Text("Searching only the retained preview. Filtering requires a complete document.")
                    .foregroundStyle(.orange)
            }
            HStack(spacing: RillSpacing.controls) {
                RillSearchField("Find", text: $input.query, focus: $focused, size: .compact)
                    .findNavigation(advance)
                Toggle("Regex", isOn: $input.regex).rillExplain("Regex")
                Toggle("Match case", isOn: $input.matchCase)
                Text(count == 0 ? "0 matches" : "\(index + 1) of \(count)")
                    .monospacedDigit().foregroundStyle(.secondary)
                RillMatchNavigation(enabled: selection != nil, advance: advance)
                PayloadZoom(zoom)
            }
            HStack(spacing: RillSpacing.controls) {
                TextField(
                    input.regex
                        ? "Replace with · $0 whole match, $1 first group" : "Replace with",
                    text: $replacement)
                Button("Replace") { replace(all: false) }
                Button("Replace all") { replace(all: true) }
            }.disabled(selection == nil || !input.path.isEmpty)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else if !ready {
                ProgressView().controlSize(.small)
            } else if !input.path.isEmpty {
                HStack {
                    Text("Clear the filter to replace source text.").foregroundStyle(.secondary)
                    Button("Work on filtered result") {
                        guard let result else { return }
                        input.text = result.text
                        input.path = ""
                        hasEdits = !input.text.utf8.elementsEqual(original.utf8)
                    }
                }
            } else if !editable {
                Text(
                    "Replacements affect this temporary copy only. Copy or export to keep your changes."
                ).foregroundStyle(.secondary)
            } else {
                Text(
                    "⌘-click or right-click a link for actions. Copying includes the displayed values."
                ).foregroundStyle(.secondary)
            }
            if let result, ready {
                ResponseTextView(
                    text: result.text, fontSize: fontSize, findTrigger: 0,
                    highlight: input.kind == .json && !input.path.isEmpty, baseURL: baseURL,
                    linkMenu: linkMenu,
                    selection: selection, previewLabel: "Search results"
                ).rillToolPanel()
            } else {
                Spacer()
            }
            RillToolFooter {
                Spacer()
                if editable {
                    Button("Apply changes", systemImage: "checkmark") {
                        guard original.utf8.elementsEqual(source.utf8) else {
                            error = "The source changed. Close this sheet and reopen it."
                            return
                        }
                        source = input.text
                        dismiss()
                    }.buttonStyle(RillButtonStyle(emphasis: .primary)).disabled(
                        !hasEdits || replacing)
                }
                Button(editable ? "Cancel" : "Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .rillControls(size: .compact)
        .rillDialogFrame(.review, scrolling: true)
        .onAppear { focused = true }
        .task(id: input) { [input] in
            if !input.query.isEmpty || !input.path.isEmpty {
                try? await Task.sleep(for: .milliseconds(180))
            }
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) { try input.inspect() }
            let outcome = await withTaskCancellationHandler {
                await worker.result
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            if input.query != completed?.query || input.path != completed?.path { index = 0 }
            completed = input
            switch outcome {
            case .success(let found):
                result = found
                if let nextOffset {
                    index = found.ranges.firstIndex { $0.location >= nextOffset } ?? 0
                    self.nextOffset = nil
                } else if index >= found.ranges.count {
                    index = 0
                }
                error = nil
            case .failure(let problem):
                result = nil
                error = problem.localizedDescription
            }
        }
    }

    private func advance(_ by: Int) {
        guard count > 0, ready else { return }
        index = (index + by + count) % count
    }

    private func replace(all: Bool) {
        guard ready, let result, input.path.isEmpty, selection != nil else { return }
        replacing = true
        Task { [input, replacement, index] in
            defer { replacing = false }
            do {
                let value = try await Task.detached(priority: .userInitiated) {
                    try result.replacing(all ? nil : index, with: replacement)
                }.value
                guard self.input == input else { return }
                if value.utf8.elementsEqual(input.text.utf8) {
                    if !all && count > 0 { self.index = (index + 1) % count }
                    return
                }
                if !all {
                    let match = result.ranges[index]
                    let difference = value.utf16.count - input.text.utf16.count
                    nextOffset = NSMaxRange(match) + difference + (match.length == 0 ? 1 : 0)
                }
                hasEdits = !value.utf8.elementsEqual(original.utf8)
                self.input.text = value
                error = nil
            } catch { self.error = error.localizedDescription }
        }
    }
}

@MainActor enum MessageClipboard {
    #if DEBUG
        static let previewBoard = NSPasteboard.withUniqueName()
    #endif
    private static var pasteboard: NSPasteboard {
        #if DEBUG
            if RillPreview.capturing { return previewBoard }
        #endif
        return .general
    }
    private static var pending: Task<Void, Never>?

    static func export(_ name: String, bytes: @escaping @Sendable () -> Data) {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.message =
            "The exported data can contain private values. Choose a private destination."
        Task {
            guard window.isVisible, window.attachedSheet == nil,
                await panel.beginSheetModal(for: window) == .OK, let url = panel.url
            else { return }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try MessageExport.write(bytes(), to: url)
                }.value
            } catch {
                await showRillNotice(
                    "Couldn’t export the message", message: error.localizedDescription)
            }
        }
    }
    static func copyBytes(_ bytes: @escaping @Sendable () -> Data) {
        // A slow formatter must not overwrite a subsequent Copy action.
        pending?.cancel()
        let feedback = CopyFeedback.source ?? CopyFeedback()
        let revision = pasteboard.changeCount
        pending = Task {
            let (data, text) = await Task.detached(priority: .userInitiated) {
                let data = bytes()
                return (data, String(data: data, encoding: .utf8))
            }.value
            guard !Task.isCancelled else { return }
            let item = NSPasteboardItem()
            guard pasteboard.changeCount == revision,
                item.setData(data, forType: NSPasteboard.PasteboardType("public.data")),
                text.map({ item.setString($0, forType: .string) }) ?? true
            else {
                feedback.show(false)
                return
            }
            pasteboard.clearContents()
            feedback.show(pasteboard.writeObjects([item]))
        }
    }

    @discardableResult static func copy(_ text: String) -> Bool {
        pending?.cancel()
        pasteboard.clearContents()
        let success = pasteboard.setString(text, forType: .string)
        (CopyFeedback.source ?? CopyFeedback()).show(success)
        return success
    }
}
