import AppKit
import Combine

/// A newly presented field can lose the shared field editor when AppKit
/// finishes tracking a menu, updating a List or activating the window.
/// Keep the handoff local to that window and stop on the first user choice.
@MainActor class InitialFocusField: NSTextField {
    private var pending = false
    private var replacingName = false
    private var monitor: Any?
    private var windowChanges: AnyCancellable?
    private var revision = 0

    func requestInitialFocus(selectName: Bool = false) {
        replacingName = selectName
        pending = true
        beginHandoff()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        beginHandoff()
    }

    func cancelInitialFocus() {
        pending = false
        stopObserving()
    }

    private func stopObserving() {
        revision &+= 1
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        windowChanges = nil
    }

    private func beginHandoff() {
        stopObserving()
        guard pending, let window else { return }
        let notifications = NotificationCenter.default
        windowChanges = notifications.publisher(
            for: NSWindow.didBecomeKeyNotification, object: window
        )
        .merge(with: notifications.publisher(for: NSWindow.didEndSheetNotification, object: window))
        .sink { [weak self] _ in self?.windowReady() }
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            guard let self, let owner = self.window, event.window === owner,
                owner.isKeyWindow, owner.attachedSheet == nil
            else { return event }
            // Let AppKit dispatch the original, unmodified event. A pointer
            // action or Tab traversal transfers ownership to the user.
            if event.type == .keyDown, event.keyCode != 48, event.keyCode != 53,
                !event.modifierFlags.contains(.command)
            {
                self.claimEditor()
            }
            self.cancelInitialFocus()
            return event
        }
        if !replacingName { claimEditor() }
        windowReady()
    }

    private func windowReady() {
        // Context menus and double-clicks can still be tracking on attachment.
        // Recheck once after this turn, without polling or an animation delay.
        let current = revision
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, current == self.revision else { return }
                self.claimEditor()
            }
        }
    }

    private func claimEditor() {
        guard pending, let window, window.isKeyWindow, window.attachedSheet == nil,
            isEnabled, isEditable, !isHiddenOrHasHiddenAncestor
        else { return }
        if let editor = currentEditor(), window.firstResponder === editor { return }
        guard window.makeFirstResponder(self), let editor = currentEditor(),
            window.firstResponder === editor
        else { return }
        if replacingName {
            editor.drawsBackground = false
            editor.selectAll(nil)
        }
    }
}
