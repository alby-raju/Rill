import AppKit
import RillCore

extension InstallationCheck {
    enum SearchStart {
        case home, request, lostFocus
    }

    /// Dispatch through AppKit without opening the Workspace menu first.
    static func checkSearchInput(
        in window: NSWindow, store: WorkbenchStore, from start: SearchStart
    ) async throws {
        guard enabled, self.store === store, store.workspaceReady, !store.showPalette else {
            throw CocoaError(.coderInvalidValue)
        }
        func fail(_ step: String) -> CocoaError {
            let responder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
            fputs(
                "Rill installation verification failed: search \(start) \(step), key=\(window.isKeyWindow), responder=\(responder).\n",
                stderr)
            return CocoaError(.coderInvalidValue)
        }
        func key(_ text: String, _ code: UInt16, command: Bool = false) throws {
            guard window.isKeyWindow, NSApp.isActive, window.attachedSheet == nil,
                let event = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: command ? .command : [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil, characters: text, charactersIgnoringModifiers: text,
                    isARepeat: false, keyCode: code)
            else { throw fail("key event") }
            NSApp.sendEvent(event)
        }
        switch start {
        case .home:
            guard store.selection == nil, store.editor.openTabs.isEmpty else { throw fail("home") }
        case .request:
            guard let request = store.workspace.requests.first else { throw fail("request") }
            store.selection = request.id
            try await Task.sleep(for: .milliseconds(450))
        case .lostFocus:
            break
        }
        let request = store.selected
        let tabs = store.editor.openTabs
        if start == .lostFocus {
            store.showPalette = true
        } else {
            try key("k", 40, command: true)
        }
        try await Task.sleep(for: .milliseconds(450))
        guard store.showPalette else { throw fail("shortcut did not open Search") }
        guard let initial = window.firstResponder as? NSTextView,
            let query = initial.delegate as? NSTextField,
            query.accessibilityLabel() == "Search Rill", query.currentEditor() === initial,
            initial.string.isEmpty
        else { throw fail("focus after presentation") }
        if start == .lostFocus {
            // Simulate AppKit restoring window focus after presentation.
            guard window.makeFirstResponder(nil), window.firstResponder === window else {
                throw fail("window focus simulation")
            }
        }
        try key("m", 46)
        try key("o", 31)
        try await Task.sleep(for: .milliseconds(100))
        guard let editor = window.firstResponder as? NSTextView,
            editor.isFieldEditor, editor.string == "mo",
            query.currentEditor() === editor,
            store.selected == request, !store.running
        else { throw fail("typing") }
        try key("\u{1b}", 53)
        try await Task.sleep(for: .milliseconds(200))
        guard !store.showPalette, store.selected == request, store.editor.openTabs == tabs
        else { throw fail("dismissal") }
    }
}
