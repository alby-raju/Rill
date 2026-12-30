#if DEBUG
    import RillCore
    import SwiftUI

    extension RillPreview {
        static func verifyNumbers(store: WorkbenchStore, window: NSWindow) async throws {
            let original = store.responseSettings
            var expected = original
            store.settingsSection = .limits
            try await Task.sleep(for: .milliseconds(550))
            guard let panel = find("settings.panel", in: window.contentView) else {
                throw fail("missing settings panel")
            }
            let size = panel.bounds.size

            func enter(_ text: String, in title: String = "Preview") async throws {
                try await click("stepper." + title + ".value", in: window)
                guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else {
                    throw fail("numeric \(title) before \(text) failed to focus a text field")
                }
                guard
                    editor.selectedRange()
                        == NSRange(location: 0, length: editor.string.utf16.count)
                else {
                    throw fail(
                        "numeric \(title) before \(text) selected \(editor.selectedRange()) of \(editor.string.utf16.count) digits"
                    )
                }
                editor.insertText(text, replacementRange: editor.selectedRange())
                try await Task.sleep(for: .milliseconds(130))
            }

            func check(_ step: String) throws {
                guard store.settingsSection == .limits, panel.bounds.size == size,
                    !store.running, store.responseSettings == expected
                else { throw fail("numeric settings \(step)") }
            }

            try await enter("1024")
            try check("pending")
            try await key("\r", 36, in: window)
            expected.previewBytes = 1024 * 1024
            try check("Return")
            try await click("stepper.Preview.in", in: window)
            expected.previewBytes = 1152 * 1024
            try check("increase")
            try await click("stepper.Preview.out", in: window)
            expected.previewBytes = 1024 * 1024
            try check("decrease")

            try await enter("777")
            try await key("\t", 48, in: window)
            expected.previewBytes = 777 * 1024
            try check("non-step value")
            try await enter("8193")
            try await key("\r", 36, in: window)
            try check("out of range")

            try await enter("99", in: "Download")
            guard
                let escape = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                    isARepeat: false, keyCode: 53)
            else { throw fail("cancel number key") }
            NSApp.sendEvent(escape)
            try await Task.sleep(for: .milliseconds(180))
            try check("Escape")

            try await enter("1024")
            try await key("\r", 36, in: window)
            expected.previewBytes = 1024 * 1024
            try check("final")
            print("RILL_NUMBERS_OK preview=1024 units=KiB arbitrary=777 bounds=1 cancel=1")
        }
    }
#endif
