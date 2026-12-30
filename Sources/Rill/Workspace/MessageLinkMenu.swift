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

/// The toolbar button and native text context menu expose the same link operations.
@MainActor struct MessageLinkMenu {
    struct Action {
        let title: String
        let perform: @MainActor () -> Void
    }

    let url: URL
    var requestActions = [Action]()
    private var title: String { String(url.absoluteString.prefix(100)) }
    private var linkActions: [Action] {
        [
            Action(title: "Copy URL") { MessageClipboard.copy(url.absoluteString) },
            Action(title: "Open in Browser") { NSWorkspace.shared.open(url) },
        ]
    }

    @ViewBuilder var buttons: some View {
        Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            .truncationMode(.middle)
        ForEach(linkActions, id: \.title) { action in
            Button(action.title, action: action.perform)
        }
        if !requestActions.isEmpty {
            Divider()
            ForEach(requestActions, id: \.title) { action in
                Button(action.title, action: action.perform)
            }
        }
    }

    var nativeMenu: NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let heading = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        heading.isEnabled = false
        menu.addItem(heading)
        for action in linkActions {
            menu.addItem(MessageMenuItem(action.title, perform: action.perform))
        }
        if !requestActions.isEmpty {
            menu.addItem(.separator())
            for action in requestActions {
                menu.addItem(MessageMenuItem(action.title, perform: action.perform))
            }
        }
        return menu
    }
}

extension WorkbenchStore {
    func responseLinkMenu(_ url: URL, for exchange: Exchange) -> NSMenu {
        requestLinkMenu(url, source: exchange.requestID)
    }

    func requestLinkMenu(_ url: URL, source: UUID) -> NSMenu {
        linkActions(url, source: source).nativeMenu
    }

    func linkActions(_ url: URL, source: UUID) -> MessageLinkMenu {
        var menu = MessageLinkMenu(url: url)
        guard canEdit else { return menu }
        func add(_ title: String, _ action: ResponseLinkAction) {
            menu.requestActions.append(
                MessageLinkMenu.Action(title: title) { [weak self] in
                    Task { await self?.openResponseLink(url, source: source, destination: action) }
                })
        }
        add("Create New Request", .newDraft)
        if let request = editor.request(source, in: workspace) {
            add("Duplicate as Unfiled Request…", .duplicateDraft)
            if request.collectionID != nil,
                workspace.requests.contains(where: { $0.id == request.id })
            {
                add("Duplicate in Collection…", .duplicateInCollection)
            }
        }
        return menu
    }

    private func openResponseLink(_ url: URL, source: UUID, destination: ResponseLinkAction) async {
        guard canEdit else { return }
        if destination != .newDraft {
            let generation = syncGeneration
            let drafts = draftRevision
            let credentials = secretRevision
            guard
                await confirmRillActionAsync(
                    "Duplicate for a new host?",
                    message:
                        """
                        The copy retains the current headers, body, credentials and TLS settings. Sending it may expose these to a different server. Review the destination before sending.

                        \(url.absoluteString.prefix(512))
                        """,
                    action: "Duplicate Request", icon: "doc.on.doc", detail: url.host)
            else { return }
            guard canEdit, generation == syncGeneration, drafts == draftRevision,
                credentials == secretRevision
            else {
                error = "Request settings changed. Review the destination again."
                return
            }
        }
        attempt {
            var document = workspace
            var session = editor
            let id = try destination.apply(
                url, source: source, session: &session, workspace: &document)
            try session.adoptDrafts(in: &document, replacingExisting: false)
            workspace = document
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
    private weak var finder: RillTextFinder?

    func attachFinder(_ finder: RillTextFinder) {
        self.finder = finder
        finder.view = self
        usesFindBar = false
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let finder, window?.firstResponder === self,
            event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
            event.charactersIgnoringModifiers == "f"
        {
            finder.open()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func performTextFinderAction(_ sender: Any?) {
        guard let finder, let item = sender as? NSValidatedUserInterfaceItem else {
            super.performTextFinderAction(sender)
            return
        }
        switch NSTextFinder.Action(rawValue: item.tag) {
        case .showFindInterface: finder.open()
        case .hideFindInterface: finder.close()
        case .nextMatch: finder.advance(1)
        case .previousMatch: finder.advance(-1)
        default: super.performTextFinderAction(sender)
        }
    }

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
        return linkMenu?(url) ?? MessageLinkMenu(url: url).nativeMenu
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
