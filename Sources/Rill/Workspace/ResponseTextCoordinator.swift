import AppKit

@MainActor final class ResponseTextCoordinator: NSObject {
    var previous: Int
    private weak var view: NSTextView?
    private var enabled = false
    private var painted: NSRange?
    private static let tokens = try! NSRegularExpression(
        pattern:
            #""(?:[^"\\]|\\.)*"(\s*:)?|(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)|\b(true|false|null)\b"#)
    init(_ previous: Int) { self.previous = previous }

    func attach(_ view: NSTextView, in scroll: NSScrollView) {
        self.view = view
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(tintVisibleText), name: NSView.boundsDidChangeNotification,
            object: scroll.contentView)
    }

    func update(text: String, highlight: Bool) {
        guard let view else { return }
        let changed = view.string != text
        guard changed || highlight != enabled else { return }
        enabled = false
        clear()
        if changed {
            view.string = text
            view.setSelectedRange(NSRange(location: 0, length: 0))
            view.scrollToBeginningOfDocument(nil)
        }
        enabled = highlight
        if highlight {
            Task { @MainActor [weak self] in
                await Task.yield()
                self?.view?.displayIfNeeded()
                self?.tintVisibleText()
            }
        }
    }

    private func clear() {
        if let painted, let view, NSMaxRange(painted) <= (view.textStorage?.length ?? 0) {
            view.layoutManager?.removeTemporaryAttribute(
                .foregroundColor, forCharacterRange: painted)
        }
        painted = nil
    }

    // Limit coloring to the viewport and a small buffer. Temporary colors leave
    // the payload, Find results and selection alone when the user scrolls.
    @objc private func tintVisibleText() {
        guard enabled, let view, let layout = view.layoutManager,
            let container = view.textContainer,
            let storage = view.textStorage, !view.visibleRect.isEmpty, storage.length > 0
        else { return }
        let glyphs = layout.glyphRange(
            forBoundingRectWithoutAdditionalLayout: view.visibleRect, in: container)
        guard glyphs.location != NSNotFound, glyphs.length > 0 else { return }
        let visible = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        guard visible.location != NSNotFound, visible.length > 0,
            NSMaxRange(visible) <= storage.length
        else { return }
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
        var remaining = 2400
        Self.tokens.enumerateMatches(
            in: string, range: NSRange(location: 0, length: (string as NSString).length)
        ) { token, _, stop in
            guard let token, remaining > 0 else {
                stop.pointee = true
                return
            }
            remaining -= 1
            var location = token.range
            location.location += start
            let color: NSColor
            if token.range(at: 1).location != NSNotFound {
                location.length -= token.range(at: 1).length
                color = .systemBlue
            } else if token.range(at: 2).location != NSNotFound {
                color = .systemPurple
            } else if token.range(at: 3).location != NSNotFound {
                color = .systemOrange
            } else {
                color = NSColor(RillPalette.accent)
            }
            layout.addTemporaryAttribute(
                .foregroundColor, value: color, forCharacterRange: location)
        }
    }
}
