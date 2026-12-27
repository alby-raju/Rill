import AppKit
import RillCore

@MainActor final class ResponseTextCoordinator: NSObject {
    var previous: Int
    private weak var view: NSTextView?
    private var enabled = false
    private var highlight = false
    var renderSize: Double?
    private var painted: NSRange?
    init(_ previous: Int) { self.previous = previous }

    func attach(_ view: NSTextView, in scroll: NSScrollView) {
        self.view = view
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(tintVisibleText), name: NSView.boundsDidChangeNotification,
            object: scroll.contentView)
    }

    func find(_ trigger: Int) {
        guard trigger != previous, let view else { return }
        previous = trigger
        view.window?.makeFirstResponder(view)
        let command = NSMenuItem()
        command.tag = Int(NSTextFinder.Action.showFindInterface.rawValue)
        view.performTextFinderAction(command)
    }

    func update(text: String, highlight: Bool) {
        guard let view else { return }
        let changed = !view.string.utf8.elementsEqual(text.utf8)
        guard changed || highlight != self.highlight else { return }
        enabled = false
        clear()
        if changed {
            view.string = text
            view.setSelectedRange(NSRange(location: 0, length: 0))
            view.scrollToBeginningOfDocument(nil)
        }
        self.highlight = highlight
        enabled = true
        if !text.isEmpty {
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
                forBoundingRectWithoutAdditionalLayout: view.visibleRect, in: container)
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
        guard highlight else { return }
        RillSyntax.highlightJSON(string, offset: start, limit: 2400) { color, location in
            layout.addTemporaryAttribute(
                .foregroundColor, value: color, forCharacterRange: location)
        }
    }
}
