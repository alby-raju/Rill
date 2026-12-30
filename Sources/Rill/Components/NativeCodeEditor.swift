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
    @AppStorage("editorFontSize") private var baseSize = 12.0
    @PayloadTextSize private var fontSize
    @AppStorage("editorWrap") private var wrap = true
    @ViewState private var finder = RillTextFinder()
    @ViewState private var editStep = 0
    var body: some View {
        VStack(spacing: 0) {
            if let requestHeader, !finder.isPresented {
                compactHeader(requestHeader)
            } else {
                searchBar
            }
            Divider()
            NativeCodeEditor(
                text: $text, contentType: contentType, fontSize: fontSize, wrap: wrap,
                finder: finder,
                completions: completions, baseURL: baseURL,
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
                .accessibilityAddTraits(.isHeader).help(header.title)
            Spacer(minLength: 0)
            PayloadZoom().padding(.trailing, 5)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    if let format = header.format {
                        Button(format.title, systemImage: "text.alignleft", action: format.action)
                            .labelStyle(.iconOnly).help(format.title)
                    } else {
                        Toggle("Wrap", isOn: $wrap).rillExplain("Wrap").font(.callout)
                    }
                    findButton
                    editButton(header)
                }.fixedSize()
                HStack(spacing: 4) {
                    findButton
                    RillMenu {
                        if let format = header.format {
                            Button(
                                format.title, systemImage: "text.alignleft", action: format.action)
                        }
                        Toggle("Wrap", isOn: $wrap).rillExplain("Wrap")
                        Button("Edit \(header.title)", systemImage: "pencil") { editStep += 1 }
                    } label: {
                        Image(systemName: "ellipsis")
                    }.rillMenu(size: .compactIcon).accessibilityLabel("Editor options")
                }
            }
        }
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 3)
        .background(Color.primary.opacity(0.035))
    }

    private var findButton: some View {
        Button("Find in \(label)", systemImage: "magnifyingglass") {
            finder.open()
        }.labelStyle(.iconOnly).help("Search and editor options")
    }

    private func editButton(_ header: RequestHeader) -> some View {
        Button("Edit \(header.title)", systemImage: "pencil") {
            editStep += 1
        }.labelStyle(.iconOnly).help("Edit \(header.title)")
    }

    private var searchBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                searchField
                Spacer(minLength: 0)
                searchOptions
            }
            VStack(alignment: .trailing, spacing: 4) {
                searchField
                searchOptions
            }
        }
        .font(.callout).padding(RillSpacing.controls).background(Color.primary.opacity(0.025))
    }

    private var searchField: some View {
        RillTextFindBar(
            finder: finder, text: text, label: "Find in \(label)",
            showsDone: false
        )
        .frame(minWidth: 212, maxWidth: 440)
    }

    private var searchOptions: some View {
        HStack(spacing: 4) {
            MessageToolsButton(
                text: $text,
                kind: contentType.contains("xml")
                    ? .xml : contentType.contains("html") ? .html : .json,
                baseURL: baseURL)
            PayloadZoom()
            RillMenu {
                Toggle("Wrap", isOn: $wrap).rillExplain("Wrap")
                Divider()
                Button("Decrease base text size") { baseSize = max(10, baseSize - 1) }
                    .disabled(baseSize <= 10)
                Button("Increase base text size") { baseSize = min(26, baseSize + 1) }
                    .disabled(baseSize >= 26)
            } label: {
                Image(systemName: "textformat.size")
            }.rillMenu(size: .compactIcon)
                .accessibilityLabel("Editor font size and wrapping")
                .help("Editor font size and wrapping")
            if requestHeader != nil {
                Button("Close search", systemImage: "xmark") {
                    finder.close()
                }
                .labelStyle(.iconOnly)
                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                .help("Close search")
            }
        }
    }
}

private struct NativeCodeEditor: NSViewRepresentable {
    @Binding var text: String
    let contentType: String
    let fontSize: Double
    let wrap: Bool
    let finder: RillTextFinder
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
        view.identifier = NSUserInterfaceItemIdentifier("rill.payload.text")
        view.isRichText = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.attachFinder(finder)
        view.drawsBackground = false
        // With the ruler and TextKit's line padding, text starts under the toolbar title.
        view.textContainerInset = NSSize(width: 3, height: 10)
        view.textContainer?.lineFragmentPadding = 5
        view.insertionPointColor = NSColor(RillPalette.accent)
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.delegate = context.coordinator
        scroll.documentView = view
        let ruler = LineNumberRuler(scrollView: scroll, orientation: .verticalRuler)
        ruler.reservedThicknessForMarkers = 0
        ruler.ruleThickness = LineNumberRuler.minimumWidth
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
            || coordinator.parent.baseURL != baseURL
        coordinator.parent = self
        guard let view = coordinator.view else { return }
        if view.isEditable != context.environment.isEnabled {
            view.isEditable = context.environment.isEnabled
            if !view.isEditable { coordinator.suggestionTask?.cancel() }
        }
        if focus {
            Task { @MainActor [weak view] in
                guard let view, view.isEditable else { return }
                view.window?.makeFirstResponder(view)
            }
        }
        (view as? MessageTextView)?.baseURL = baseURL
        let replaced = !view.string.utf8.elementsEqual(text.utf8)
        if replaced {
            coordinator.applying = true
            if view.isEditable {
                let range = NSRange(location: 0, length: (view.string as NSString).length)
                view.insertText(text, replacementRange: range)
            } else {
                // A pending operation can replace the model while user edits are disabled.
                view.string = text
            }
            coordinator.applying = false
        }
        let font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        if view.font != font {
            // Changing the font preserves syntax and link attributes without parsing again.
            if replaced || view.font == nil {
                view.font = font
            } else {
                resize(view, in: scroll, to: font)
            }
            scroll.verticalRulerView?.needsDisplay = true
        }
        view.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor]
        view.isHorizontallyResizable = !wrap
        view.textContainer?.widthTracksTextView = wrap
        scroll.hasHorizontalScroller = !wrap
        if wrap {
            // An overlaid line ruler takes up part of the clip view's width.
            let insets = scroll.contentView.contentInsets
            view.setFrameSize(
                NSSize(
                    width: max(100, scroll.contentSize.width - insets.left - insets.right),
                    height: max(scroll.contentSize.height, view.frame.height)))
        } else {
            view.textContainer?.containerSize = NSSize(
                width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        }
        // textDidChange already painted local edits. Autosave notifications and
        // divider drags should not reparse the payload.
        if replaced || syntaxChanged { coordinator.highlight() }
    }
    // Keep the same passage in view when wrapped lines reflow, even when the
    // insertion point is elsewhere in the document.
    private func resize(_ view: NSTextView, in scroll: NSScrollView, to font: NSFont) {
        let clip = scroll.contentView
        let insets = clip.contentInsets
        var target = clip.bounds
        let visible = NSRect(
            x: target.minX + insets.left, y: target.minY + insets.top,
            width: target.width - insets.left - insets.right,
            height: target.height - insets.top - insets.bottom)
        guard !visible.isEmpty, visible.minY > 0 || (!wrap && visible.minX > 0),
            let layout = view.layoutManager, let container = view.textContainer,
            let length = view.textStorage?.length, length > 0
        else {
            view.font = font
            return
        }
        // NSTextView's insertion lookup hit-tests the window, which can reenter
        // SwiftUI layout during updateNSView. Read the scrolled anchor from TextKit.
        let origin = view.textContainerOrigin
        let center = NSPoint(x: visible.midX - origin.x, y: visible.midY - origin.y)
        let index = layout.characterIndex(
            for: center, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        guard index < length else {
            view.font = font
            return
        }
        func position() -> NSPoint {
            let glyph = layout.glyphIndexForCharacter(at: index)
            return layout.boundingRect(
                forGlyphRange: NSRange(location: glyph, length: 1), in: container
            ).origin
        }
        let before = position()
        view.font = font
        let after = position()
        // AppKit can put the ruler inside the clip view. At the leading edge
        // its bounds start at -leftInset, so scrolling to zero covers the gutter.
        if wrap || visible.minX <= 0 {
            target.origin.x = -insets.left
        } else {
            target.origin.x += after.x - before.x
        }
        if visible.minY > 0 { target.origin.y += after.y - before.y }
        clip.scroll(to: clip.constrainBoundsRect(target).origin)
        scroll.reflectScrolledClipView(clip)
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeCodeEditor
        weak var view: NSTextView?
        var applying = false
        var suggestionTask: Task<Void, Never>?
        init(_ parent: NativeCodeEditor) { self.parent = parent }
        func textView(
            _ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
            replacementString: String?
        ) -> Bool {
            applying || textView.isEditable
        }
        func textDidChange(_ notification: Notification) {
            guard !applying, let view, view.isEditable else { return }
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
                    guard let self, let view, view.isEditable,
                        view.string.utf8.elementsEqual(text.utf8),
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
            (view.enclosingScrollView?.verticalRulerView as? LineNumberRuler)?.updateWidth(
                for: view)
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
        if isEditable && event.keyCode == 49
            && event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .control
        {
            complete(nil)
        } else {
            super.keyDown(with: event)
        }
    }
}

private final class LineNumberRuler: NSRulerView {
    static let minimumWidth: CGFloat = 23
    override var isOpaque: Bool { true }

    // Reserve two digits from the first keystroke. The ruler font stays at or below 12 pt
    // regardless of zoom. Bound the work for large, unhighlighted payloads.
    func updateWidth(for view: NSTextView) {
        let length = view.textStorage?.length ?? 0
        let lines = length > 1024 * 1024 ? length + 1 : view.string.utf8.count { $0 == 10 } + 1
        let width = Self.minimumWidth + CGFloat(max(0, String(lines).count - 2)) * 8
        if ruleThickness != width { ruleThickness = width }
        needsDisplay = true
    }

    // The default NSRulerView drawing pass adds a vertical baseline that can
    // extend into the search bar. Keep native ruler positioning and draw only numbers.
    override func draw(_ dirtyRect: NSRect) {
        // Unwrapped text can scroll behind an overlay ruler.
        NSColor.textBackgroundColor.setFill()
        dirtyRect.fill()
        guard let view = clientView as? NSTextView, let layout = view.layoutManager,
            let container = view.textContainer
        else { return }
        let visible = layout.glyphRange(forBoundingRect: view.visibleRect, in: container)
        let string = view.string as NSString
        let font = NSFont.monospacedSystemFont(
            ofSize: min(12, view.font?.pointSize ?? 12), weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let right = bounds.maxX - 3
        let top =
            view.textContainerOrigin.y - (view.enclosingScrollView?.contentView.bounds.minY ?? 0)
        func drawNumber(_ line: Int, in frame: NSRect) {
            let number = String(line) as NSString
            let size = number.size(withAttributes: attributes)
            number.draw(
                at: NSPoint(x: right - size.width, y: top + frame.midY - size.height / 2),
                withAttributes: attributes)
        }
        // The insertion line of an empty document has no glyphs to enumerate.
        if string.length == 0 {
            var firstLine = layout.extraLineFragmentRect
            if firstLine.height == 0 {
                firstLine.size.height = layout.defaultLineHeight(for: view.font ?? font)
            }
            drawNumber(1, in: firstLine)
            return
        }
        // Count the off-screen prefix once per draw, not once per visible row.
        var previous = 0
        var line = 1
        layout.enumerateLineFragments(forGlyphRange: visible) { frame, _, _, glyphRange, _ in
            let index = layout.characterIndexForGlyph(at: glyphRange.location)
            guard index == 0 || string.character(at: index - 1) == 10 else { return }
            let gap = NSRange(location: previous, length: index - previous)
            line += string.substring(with: gap).utf8.count { $0 == 10 }
            previous = index
            drawNumber(line, in: frame)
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
