import AppKit
import RillCore
import SwiftUI

private struct GraphQLHint {
    let source: String
    let candidates: [String]
    let insert: @MainActor (String) -> Void
}

struct CodeEditor: View {
    struct RequestHeader {
        let title: String
        let icon: String
        var format: (title: String, action: () -> Void)?
    }
    @Binding var text: String
    var contentType: String
    var completions: [String]
    var baseURL: String?
    var label = "Request body editor"
    var graphQLSchema: GraphQLSchema?
    var requestHeader: RequestHeader?
    var focusOnAppear = false
    @ViewState<GraphQLHint?> private var hint: GraphQLHint?
    @AppStorage("editorFontSize") private var fontSize = 12.0
    @AppStorage("editorWrap") private var wrap = true
    @ViewState<String> private var query = ""
    @ViewState<Int> private var searchStep = 0
    @FocusState private var finding: Bool
    @ViewState private var showSearch = false
    @ViewState private var editStep = 0
    var body: some View {
        VStack(spacing: 0) {
            if let requestHeader, !showSearch {
                compactHeader(requestHeader)
            } else {
                searchBar
            }
            Divider()
            NativeCodeEditor(
                text: $text, contentType: contentType, fontSize: fontSize, wrap: wrap, query: query,
                searchStep: searchStep, completions: completions, baseURL: baseURL,
                graphQLSchema: graphQLSchema, hint: $hint, focusStep: editStep
            )
            .accessibilityLabel(label)
            .onAppear { if focusOnAppear { editStep += 1 } }
            if graphQLSchema != nil, let hint, hint.source.utf8.elementsEqual(text.utf8) {
                ScrollView(.horizontal) {
                    HStack(spacing: RillSpacing.controls) {
                        ForEach(hint.candidates, id: \.self) { item in
                            Button(item) { hint.insert(item) }
                                .accessibilityLabel("Complete with \(item)")
                        }
                    }.rillControls(size: .compact).padding(.horizontal, RillSpacing.controls)
                }.frame(height: RillControlSize.compact.height + 4)
            }
        }.background(RillPalette.canvas)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay { RillOutline(shape: RoundedRectangle(cornerRadius: 12)) }
            .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
    }

    private func compactHeader(_ header: RequestHeader) -> some View {
        HStack(spacing: 4) {
            Image(systemName: header.icon).foregroundStyle(RillPalette.info).accessibilityHidden(
                true)
            Text(header.title).font(.callout.weight(.semibold)).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let format = header.format {
                Button(format.title, systemImage: "text.alignleft", action: format.action)
                    .labelStyle(.iconOnly).help(format.title)
            } else {
                Toggle("Wrap", isOn: $wrap).font(.callout).fixedSize()
            }
            Button("Find in \(label)", systemImage: "magnifyingglass") {
                showSearch = true
            }.labelStyle(.iconOnly).help("Search and editor options")
            Button("Edit \(header.title)", systemImage: "pencil") {
                editStep += 1
            }.labelStyle(.iconOnly).help("Edit \(header.title)")
        }
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 3)
        .background(Color.primary.opacity(0.035))
    }

    private var searchBar: some View {
        HStack(spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Find", text: $query)
                    .textFieldStyle(.plain).focused($finding)
                    .accessibilityLabel("Find in \(label)")
                    .onSubmit { searchStep += 1 }
            }
            .padding(.horizontal, RillControlSize.compact.inset)
            .frame(
                minWidth: 84, maxWidth: RillControlWidth.search,
                minHeight: RillControlSize.compact.height
            )
            .modifier(RillFieldSurface(focused: finding, radius: 9))
            Button {
                searchStep += 1
            } label: {
                Image(systemName: "chevron.down")
            }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                .help("Find next").accessibilityLabel("Find next match")
            MessageToolsButton(
                text: $text,
                kind: contentType.contains("xml")
                    ? .xml : contentType.contains("html") ? .html : .json,
                baseURL: baseURL)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RillSpacing.controls) {
                    Toggle("Wrap", isOn: $wrap)
                    HStack(spacing: 2) {
                        Button("A−") { fontSize = max(10, fontSize - 1) }
                            .help("Decrease editor text size").disabled(fontSize <= 10)
                            .accessibilityLabel("Decrease editor text size")
                        Text(fontSize, format: .number).font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button("A+") { fontSize = min(26, fontSize + 1) }
                            .help("Increase editor text size").disabled(fontSize >= 26)
                            .accessibilityLabel("Increase editor text size")
                    }
                    .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                    .background(Color.primary.opacity(0.05), in: Capsule())
                }.fixedSize()
                RillMenu {
                    Button(
                        wrap ? "Disable wrapping" : "Enable wrapping", systemImage: "text.wrap"
                    ) { wrap.toggle() }
                    Divider()
                    Button("Decrease editor text size") { fontSize = max(10, fontSize - 1) }
                        .disabled(fontSize <= 10)
                    Button("Increase editor text size") { fontSize = min(26, fontSize + 1) }
                        .disabled(fontSize >= 26)
                } label: {
                    Image(systemName: "textformat.size")
                }.rillMenu(size: .compactIcon)
                    .accessibilityLabel("Editor font size and wrapping")
                    .help("Editor font size and wrapping")
            }
            if requestHeader != nil {
                Button("Close search", systemImage: "xmark") {
                    showSearch = false
                    editStep += 1
                }
                .labelStyle(.iconOnly)
                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                .help("Close search")
            }
        }.font(.callout).padding(RillSpacing.controls).background(Color.primary.opacity(0.025))
            .onAppear { if showSearch { finding = true } }
    }
}

private struct NativeCodeEditor: NSViewRepresentable {
    @Binding var text: String
    let contentType: String
    let fontSize: Double
    let wrap: Bool
    let query: String
    let searchStep: Int
    let completions: [String]
    let baseURL: String?
    let graphQLSchema: GraphQLSchema?
    @Binding var hint: GraphQLHint?
    let focusStep: Int
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.clipsToBounds = true
        let view = CompletionTextView(frame: .zero)
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 10, height: 10)
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.delegate = context.coordinator
        scroll.documentView = view
        let ruler = LineNumberRuler(scrollView: scroll, orientation: .verticalRuler)
        ruler.clipsToBounds = true
        ruler.clientView = view
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        context.coordinator.view = view
        updateNSView(scroll, context: context)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        let focus = coordinator.parent.focusStep != focusStep
        let syntaxChanged =
            coordinator.parent.contentType != contentType
            || coordinator.parent.baseURL != baseURL || coordinator.parent.fontSize != fontSize
        coordinator.parent = self
        guard let view = coordinator.view else { return }
        if focus {
            Task { @MainActor [weak view] in
                guard let view else { return }
                view.window?.makeFirstResponder(view)
            }
        }
        (view as? MessageTextView)?.baseURL = baseURL
        let replaced = !view.string.utf8.elementsEqual(text.utf8)
        if replaced {
            coordinator.applying = true
            let range = NSRange(location: 0, length: (view.string as NSString).length)
            view.insertText(text, replacementRange: range)
            coordinator.applying = false
        }
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        if view.font != font { view.font = font }
        view.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
        view.isHorizontallyResizable = !wrap
        view.textContainer?.widthTracksTextView = wrap
        view.textContainer?.containerSize = NSSize(
            width: wrap ? max(100, scroll.contentSize.width) : CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude)
        scroll.hasHorizontalScroller = !wrap
        if wrap {
            view.setFrameSize(
                NSSize(
                    width: max(100, scroll.contentSize.width),
                    height: max(scroll.contentSize.height, view.frame.height)))
        }
        // textDidChange already painted local edits. Autosave notifications and
        // divider drags should not reparse the payload.
        if replaced || syntaxChanged { coordinator.highlight() }
        if coordinator.lastSearch != searchStep {
            coordinator.lastSearch = searchStep
            let string = view.string as NSString
            let length = string.length
            let start = min(NSMaxRange(view.selectedRange()), length)
            var range = string.range(
                of: query, options: .caseInsensitive,
                range: NSRange(location: start, length: length - start))
            if range.location == NSNotFound {
                range = string.range(of: query, options: .caseInsensitive)
            }
            if !query.isEmpty && range.location != NSNotFound {
                view.setSelectedRange(range)
                view.scrollRangeToVisible(range)
            }
        }
    }
    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeCodeEditor
        weak var view: NSTextView?
        var applying = false
        var suggestionTask: Task<Void, Never>?
        var lastSearch = 0
        init(_ parent: NativeCodeEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard !applying, let view else { return }
            parent.text = view.string
            highlight()
            suggest(in: view)
        }
        private func suggest(in view: NSTextView) {
            suggestionTask?.cancel()
            guard let schema = parent.graphQLSchema else { return }
            parent.hint = nil
            let text = view.string
            let selection = view.selectedRange()
            guard !view.hasMarkedText(), selection.length == 0,
                text.utf8.count <= 128 * 1024,
                let end = Range(selection, in: text)?.lowerBound
            else { return }
            var start = end
            while start > text.startIndex {
                let previous = text.index(before: start)
                let character = text[previous]
                guard
                    character.isASCII
                        && (character.isLetter || character.isNumber || character == "_")
                else { break }
                start = previous
            }
            let partial = String(text[start..<end])
            let before = String(text[..<start])
            let replacement = NSRange(start..<end, in: text)
            suggestionTask = Task { [weak self, weak view] in
                try? await Task.sleep(for: .milliseconds(140))
                guard !Task.isCancelled else { return }
                let task = Task.detached(priority: .userInitiated) {
                    schema.completions(before: before, prefix: partial, after: String(text[end...]))
                }
                let candidates = await withTaskCancellationHandler {
                    await task.value
                } onCancel: {
                    task.cancel()
                }
                guard !Task.isCancelled, let self, let view,
                    view.string.utf8.elementsEqual(text.utf8), view.selectedRange() == selection,
                    !candidates.isEmpty && candidates != [partial]
                else { return }
                parent.hint = GraphQLHint(source: text, candidates: candidates) {
                    [weak self, weak view] item in
                    guard let self, let view, view.string.utf8.elementsEqual(text.utf8),
                        view.selectedRange() == selection
                    else { return }
                    self.parent.hint = nil
                    view.window?.makeFirstResponder(view)
                    view.insertText(item, replacementRange: replacement)
                }
            }
        }
        func textViewDidChangeSelection(_ notification: Notification) {
            guard !applying, parent.hint != nil else { return }
            parent.hint = nil
        }
        func highlight() {
            guard let view, let storage = view.textStorage else { return }
            let range = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.setAttributes(
                [
                    .font: NSFont.monospacedSystemFont(ofSize: parent.fontSize, weight: .regular),
                    .foregroundColor: NSColor.textColor,
                ], range: range)
            if view.string.utf8.count <= 1024 * 1024 {
                for link in MessageLink.find(in: view.string, baseURL: parent.baseURL) {
                    storage.addAttribute(
                        .underlineStyle, value: NSUnderlineStyle.single.rawValue, range: link.range)
                }
                var rules: [(String, NSColor)] = []
                if parent.contentType.contains("json") {
                    RillSyntax.highlightJSON(view.string, limit: 32_768) { color, location in
                        storage.addAttribute(.foregroundColor, value: color, range: location)
                    }
                } else if parent.contentType.contains("graphql") {
                    rules = [
                        (
                            #"\b(?:query|mutation|subscription|fragment|on|true|false|null)\b"#,
                            RillSyntax.violet
                        ),
                        (#"[$@][_A-Za-z][_A-Za-z0-9]*"#, RillSyntax.amber),
                        (#"\"(?:\\.|[^\"\\\r\n])*+\""#, RillSyntax.value),
                        (#"#[^\r\n]*"#, .secondaryLabelColor),
                    ]
                } else if parent.contentType.contains("xml") {
                    rules = [(#"</?[^>]+>"#, RillSyntax.key), (#"\"[^\"]*\""#, RillSyntax.value)]
                } else if parent.contentType.contains("form") {
                    rules = [(#"(?:^|&)[^=&]+(?==)"#, RillSyntax.key)]
                }
                rules.append((#"\{\{[^{}]+\}\}"#, RillSyntax.rose))
                for (pattern, color) in rules {
                    if let regex = try? NSRegularExpression(pattern: pattern) {
                        for match in regex.matches(in: view.string, range: range) {
                            storage.addAttribute(.foregroundColor, value: color, range: match.range)
                        }
                    }
                }
            }
            storage.endEditing()
            view.enclosingScrollView?.verticalRulerView?.needsDisplay = true
        }
        func textView(
            _ textView: NSTextView, completions words: [String],
            forPartialWordRange charRange: NSRange,
            indexOfSelectedItem index: UnsafeMutablePointer<Int>?
        ) -> [String] {
            let prefix = (textView.string as NSString).substring(with: charRange).lowercased()
            let source = textView.string as NSString
            if let schema = parent.graphQLSchema, charRange.location <= 128 * 1024 {
                return schema.completions(
                    before: source.substring(to: charRange.location),
                    prefix: source.substring(with: charRange),
                    after: source.substring(from: NSMaxRange(charRange)))
            }
            let hasOpening =
                charRange.location >= 2
                && source.substring(with: NSRange(location: charRange.location - 2, length: 2))
                    == "{{"
            let end = NSMaxRange(charRange)
            let hasClosing =
                end + 2 <= source.length
                && source.substring(with: NSRange(location: end, length: 2)) == "}}"
            return parent.completions.filter {
                $0.lowercased().hasPrefix(prefix) || $0.lowercased().hasPrefix("{{" + prefix)
            }.map { value in
                var result = value
                if hasOpening && result.hasPrefix("{{") { result.removeFirst(2) }
                if hasClosing && result.hasSuffix("}}") { result.removeLast(2) }
                return result
            }
        }
    }
}

private final class CompletionTextView: MessageTextView {
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49
            && event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .control
        {
            complete(nil)
        } else {
            super.keyDown(with: event)
        }
    }
}

private final class LineNumberRuler: NSRulerView {
    override var requiredThickness: CGFloat { 44 }
    override var isOpaque: Bool { false }

    // The default NSRulerView drawing pass adds a vertical baseline that can
    // extend into the search bar. Keep native ruler positioning and draw only numbers.
    override func draw(_ dirtyRect: NSRect) {
        guard let view = clientView as? NSTextView, let layout = view.layoutManager,
            let container = view.textContainer
        else { return }
        let visible = layout.glyphRange(forBoundingRect: view.visibleRect, in: container)
        let string = view.string as NSString
        let font = view.font ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
        layout.enumerateLineFragments(forGlyphRange: visible) { frame, _, _, glyphRange, _ in
            let index = layout.characterIndexForGlyph(at: glyphRange.location)
            guard string.lineRange(for: NSRange(location: index, length: 0)).location == index
            else { return }
            let number =
                String(string.substring(to: index).filter { $0 == "\n" }.count + 1) as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: NSColor.secondaryLabelColor,
            ]
            let size = number.size(withAttributes: attributes)
            let y =
                frame.minY + view.textContainerOrigin.y
                - (view.enclosingScrollView?.contentView.bounds.minY ?? 0)
            number.draw(at: NSPoint(x: 36 - size.width, y: y), withAttributes: attributes)
        }
    }
}

struct SplitAutosave: NSViewRepresentable {
    let name: String
    let vertical: Bool
    func makeNSView(context: Context) -> SplitProbe { SplitProbe(name: name, vertical: vertical) }
    func updateNSView(_ view: SplitProbe, context: Context) { view.attach() }
    final class SplitProbe: NSView {
        let name: String
        let vertical: Bool
        init(name: String, vertical: Bool) {
            self.name = name
            self.vertical = vertical
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attach()
        }
        func attach() {
            guard !RillPreview.isRendering else { return }
            var ancestor = superview
            while let current = ancestor {
                if let split = current as? NSSplitView, split.isVertical == vertical {
                    if split.autosaveName == nil {
                        split.autosaveName = NSSplitView.AutosaveName(name)
                    }
                    return
                }
                ancestor = current.superview
            }
        }
    }
}
