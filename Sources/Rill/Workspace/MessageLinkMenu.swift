import RillCore
import SwiftUI

@MainActor private final class MessageMenuItem: NSMenuItem {
    let operation: @MainActor () -> Void
    init(_ title: String, perform: @escaping @MainActor () -> Void) {
        operation = perform
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) {
        operation = {}
        super.init(coder: coder)
    }
    @objc private func invoke() {
        RunLoop.main.perform(inModes: [.default]) { [operation] in
            MainActor.assumeIsolated { operation() }
        }
    }
}

@MainActor enum MessageLinkMenu {
    static func make(_ url: URL) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let title = NSMenuItem(
            title: String(url.absoluteString.prefix(100)), action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(MessageMenuItem("Copy URL") { MessageClipboard.copy(url.absoluteString) })
        menu.addItem(MessageMenuItem("Open in Browser") { NSWorkspace.shared.open(url) })
        return menu
    }
}

extension WorkbenchStore {
    func responseLinkMenu(_ url: URL, for exchange: Exchange) -> NSMenu {
        requestLinkMenu(url, source: exchange.requestID)
    }

    func requestLinkMenu(_ url: URL, source: UUID) -> NSMenu {
        let menu = MessageLinkMenu.make(url)
        guard canEdit else { return menu }
        menu.addItem(.separator())
        func add(_ title: String, _ action: ResponseLinkAction) {
            menu.addItem(
                MessageMenuItem(title) { [weak self] in
                    self?.openResponseLink(url, source: source, destination: action)
                })
        }
        add("Create New Draft", .newDraft)
        if let request = editor.request(source, in: workspace) {
            add("Duplicate as Draft…", .duplicateDraft)
            if request.collectionID != nil,
                workspace.requests.contains(where: { $0.id == request.id })
            {
                add("Duplicate in Collection…", .duplicateInCollection)
            }
        }
        return menu
    }

    private func openResponseLink(_ url: URL, source: UUID, destination: ResponseLinkAction) {
        guard canEdit else { return }
        if destination != .newDraft {
            let alert = NSAlert()
            alert.messageText =
                "Duplicate the current request for \(url.host ?? "this destination")?"
            alert.informativeText = """
                The copy retains the current headers, body, credentials and TLS settings. Sending it may expose these to a different server. Review the destination before sending.

                \(url.absoluteString.prefix(512))
                """
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Duplicate")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        attempt {
            var document = workspace
            var session = editor
            let id = try destination.apply(
                url, source: source, session: &session, workspace: &document)
            if destination == .duplicateInCollection { workspace = document }
            editor = session
            selection = id
            showHistory = false
        }
    }
}

/// No system link attributes or URL auto-detection. Navigation is always a menu
/// choice. Limit hit testing to the current neighborhood even for long lines.
class MessageTextView: NSTextView {
    var baseURL: String?
    var linkMenu: ((URL) -> NSMenu)?
    var renderedLinks: [(range: NSRange, url: URL)] = []
    var rendered = false
    private func actions(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        let text = string as NSString
        guard index != NSNotFound, index < text.length else { return nil }
        let url: URL?
        if rendered {
            url = renderedLinks.first { NSLocationInRange(index, $0.range) }?.url
        } else {
            let start = max(0, index - 8193)
            let range = NSRange(location: start, length: min(text.length - start, 16_386))
            let nearby = MessageLink.find(in: text.substring(with: range), baseURL: baseURL)
            url = nearby.first { NSLocationInRange(index - start, $0.range) }?.url
        }
        guard let url else { return nil }
        return linkMenu?(url) ?? MessageLinkMenu.make(url)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        actions(for: event) ?? super.menu(for: event)
    }
    override func mouseDown(with event: NSEvent) {
        if (rendered || event.modifierFlags.contains(.command)), let menu = actions(for: event) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        } else {
            super.mouseDown(with: event)
        }
    }
}
