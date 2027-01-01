import AppKit
import RillCore

@MainActor final class ResponseTextCoordinator: NSObject {
    private weak var view: NSTextView?
    private var enabled = false
    private var highlight = false
    private var requestFormat: RequestRepresentation?
    var renderSize: Double?
    private var painted: NSRange?
    private var tintScheduled = false

    func attach(_ view: NSTextView, in scroll: NSScrollView) {
        self.view = view
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(scheduleTint), name: NSView.frameDidChangeNotification,
            object: scroll.contentView)
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(tintVisibleText), name: NSView.boundsDidChangeNotification,
            object: scroll.contentView)
    }

    func update(text: String, highlight: Bool, requestFormat: RequestRepresentation?) {
        guard let view else { return }
        let changed = !view.string.utf8.elementsEqual(text.utf8)
        guard changed || highlight != self.highlight || requestFormat != self.requestFormat else {
            return
        }
        enabled = false
        clear()
        if changed {
            view.string = text
            view.setSelectedRange(NSRange(location: 0, length: 0))
            view.scrollToBeginningOfDocument(nil)
        }
        self.highlight = highlight
        self.requestFormat = requestFormat
        enabled = !text.isEmpty
        scheduleTint()
    }

    // A replacement split pane can receive its response before it has a viewport.
    // Coalesce sizing changes and wait until AppKit has finished the layout pass.
    @objc private func scheduleTint() {
        guard enabled, !tintScheduled else { return }
        tintScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            tintScheduled = false
            tintVisibleText()
        }
    }

    func prepareForDisplay() {
        if painted == nil { scheduleTint() }
    }

    private func clear() {
        if let painted, let view, NSMaxRange(painted) <= (view.textStorage?.length ?? 0) {
            view.layoutManager?.removeTemporaryAttribute(
                .foregroundColor, forCharacterRange: painted)
            view.layoutManager?.removeTemporaryAttribute(
                .underlineStyle, forCharacterRange: painted)
        }
        painted = nil
    }

    // Limit coloring to the viewport and a small buffer. Temporary colors leave
    // the payload, Find results and selection alone when the user scrolls.
    @objc private func tintVisibleText() {
        guard enabled, let view, let layout = view.layoutManager,
            let container = view.textContainer, let storage = view.textStorage, storage.length > 0
        else { return }
        let visible: NSRange
        if storage.length <= 8192 {
            // A short response can arrive before the split has its first visible rect.
            visible = NSRange(location: 0, length: storage.length)
        } else {
            guard !view.visibleRect.isEmpty else { return }
            let glyphs = layout.glyphRange(
                forBoundingRect: view.visibleRect, in: container)
            guard glyphs.location != NSNotFound, glyphs.length > 0 else { return }
            visible = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            guard visible.location != NSNotFound, visible.length > 0,
                NSMaxRange(visible) <= storage.length
            else { return }
        }
        if let painted, NSLocationInRange(visible.location, painted),
            NSMaxRange(visible) <= NSMaxRange(painted)
        {
            return
        }
        clear()
        let start = max(0, visible.location - 2048)
        let range = NSRange(
            location: start, length: min(32768, storage.length - start, visible.length + 4096))
        painted = range
        let string = storage.mutableString.substring(with: range)
        for link in MessageLink.find(in: string, baseURL: (view as? MessageTextView)?.baseURL) {
            let location = NSRange(location: start + link.range.location, length: link.range.length)
            layout.addTemporaryAttribute(
                .underlineStyle, value: NSUnderlineStyle.single.rawValue,
                forCharacterRange: location)
        }
        guard highlight || requestFormat != nil else { return }
        let paint: (NSColor, NSRange) -> Void = { color, location in
            layout.addTemporaryAttribute(
                .foregroundColor, value: color, forCharacterRange: location)
        }
        if let requestFormat, requestFormat != .body {
            highlightRequest(string, format: requestFormat, offset: start, paint: paint)
        } else {
            RillSyntax.highlightJSON(string, offset: start, limit: 2400, paint: paint)
        }
    }

    // Only scan the same bounded region as response highlighting. Each expression
    // captures a keyword, field/option, quoted value or literal, in that order.
    private static let httpTokens = try! NSRegularExpression(
        pattern:
            #"(?m)^([^\s:]{1,64})(?= )|^([^\s:]{1,256})(?=:)|((?<= )/[^ \r\n]*|(?<=: )(?!\[redacted)[^\r\n]+)|(HTTP/1\.1|\[redacted[^\]\r\n]*\]|\[upload deferred\])"#
    )
    private static let commandTokens = try! NSRegularExpression(
        pattern: #"(?m)^(curl|http|printf)\b|(--[a-z][a-z-]*)|('[^'\r\n]*')|(\b\d+(?:\.\d+)?\b)"#)
    private static let clientTokens = try! NSRegularExpression(
        pattern:
            #"\b(import|from|use|using|require|const|let|var|fn|func|class|package|public|private|static|void|async|await|new|return|if|try|throws)\b|(\b[a-zA-Z_]\w*)(?=\()|("(?:[^"\\\r\n]|\\.)*"|'(?:[^'\\\r\n]|\\.)*')|\b(true|false|False|True|null|None|nil|\d+(?:\.\d+)?)\b"#
    )

    private func highlightRequest(
        _ string: String, format: RequestRepresentation, offset: Int,
        paint: @escaping (NSColor, NSRange) -> Void
    ) {
        let tokens: NSRegularExpression
        switch format {
        case .http: tokens = Self.httpTokens
        case .command: tokens = Self.commandTokens
        case .client: tokens = Self.clientTokens
        case .body: return
        }
        let colors = [RillSyntax.violet, RillSyntax.key, RillSyntax.value, RillSyntax.amber]
        var remaining = 2400
        let body = format == .http ? string.range(of: "\r\n\r\n")?.upperBound : nil
        let length = body.map { $0.utf16Offset(in: string) } ?? string.utf16.count
        tokens.enumerateMatches(
            in: string, range: NSRange(location: 0, length: length)
        ) { match, _, stop in
            guard let match, remaining > 0 else {
                stop.pointee = true
                return
            }
            remaining -= 1
            for index in colors.indices where match.range(at: index + 1).location != NSNotFound {
                var range = match.range
                range.location += offset
                paint(colors[index], range)
                break
            }
        }
        if let body, remaining > 0 {
            let payload = string[body...]
            if payload.hasPrefix("[redacted") || payload.hasPrefix("[upload deferred]") {
                paint(
                    RillSyntax.amber,
                    NSRange(location: offset + length, length: payload.utf16.count))
            } else {
                RillSyntax.highlightJSON(
                    String(payload), offset: offset + length, limit: remaining, paint: paint)
            }
        }
    }
}
