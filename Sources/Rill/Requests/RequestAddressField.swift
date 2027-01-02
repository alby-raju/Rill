import AppKit
import RillCore
import SwiftUI

/// A single native field owns editing, accessibility, selection and horizontal scrolling.
/// Color the original text in place, including while the user edits a partial URL.
struct RequestAddressField: NSViewRepresentable {
    @Binding var text: String
    var prompting: Bool
    var focused: Bool
    let target: FocusTarget
    var submit: () -> Void

    /// ⌘L must reach this window's field before the next keyboard event, even
    /// while the rest of the selected editor is being laid out.
    @MainActor final class FocusTarget {
        weak var field: NSTextField?

        func focus() {
            guard let field, field.isEnabled, let window = field.window,
                window.isKeyWindow, window.attachedSheet == nil,
                field.currentEditor() == nil
            else { return }
            window.makeFirstResponder(field)
        }
    }
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    private var highlight: Bool { !prompting && contrast != .increased }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: "")
        target.field = field
        field.delegate = context.coordinator
        context.coordinator.field = field
        field.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.allowsEditingTextAttributes = false
        field.importsGraphics = false
        field.isAutomaticTextCompletionEnabled = false
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let previous = context.coordinator.parent
        context.coordinator.parent = self
        field.isEnabled = context.environment.isEnabled
        if field.placeholderString == nil || prompting != previous.prompting {
            field.placeholderString =
                prompting
                ? "Describe a request without secrets" : "Enter a URL or describe a request"
            field.setAccessibilityLabel(prompting ? "Request description" : "Request URL")
        }

        let editor = field.currentEditor() as? NSTextView
        guard editor?.hasMarkedText() != true else { return }
        let value = text
        let changed = !(editor?.string ?? field.stringValue).utf8.elementsEqual(value.utf8)
        guard changed || focused != previous.focused || highlight != previous.highlight else {
            return
        }
        if let editor {
            // Don't replace the field editor's string on each binding echo. The
            // selection, undo group and horizontal scroll position belong to AppKit.
            if changed { field.stringValue = value }
            color(editor)
        } else {
            let tokens = highlight ? RequestURLToken.highlights(in: value) : []
            guard !tokens.isEmpty, let font = field.font else {
                field.stringValue = value
                return
            }
            let display = NSMutableAttributedString(
                string: value,
                attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
            for token in tokens {
                display.addAttribute(.foregroundColor, value: token.part.color, range: token.range)
            }
            field.attributedStringValue = display
        }
    }

    /// Apply only rendering attributes. Avoid switching the window's shared field
    /// editor to TextKit 1 when TextKit 2 is available.
    private func color(_ editor: NSTextView) {
        let tokens = highlight ? RequestURLToken.highlights(in: editor.string) : []
        if let layout = editor.textLayoutManager, let content = layout.textContentManager {
            let whole = content.documentRange
            layout.removeRenderingAttribute(.foregroundColor, for: whole)
            guard !tokens.isEmpty else { return }
            layout.addRenderingAttribute(
                .foregroundColor, value: NSColor.secondaryLabelColor, for: whole)
            for token in tokens {
                guard let start = content.location(whole.location, offsetBy: token.range.location),
                    let end = content.location(start, offsetBy: token.range.length),
                    let range = NSTextRange(location: start, end: end)
                else { continue }
                layout.addRenderingAttribute(.foregroundColor, value: token.part.color, for: range)
            }
        } else if let layout = editor.layoutManager {
            let whole = NSRange(location: 0, length: editor.string.utf16.count)
            layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: whole)
            guard !tokens.isEmpty else { return }
            layout.addTemporaryAttribute(
                .foregroundColor, value: NSColor.secondaryLabelColor, forCharacterRange: whole)
            for token in tokens {
                layout.addTemporaryAttribute(
                    .foregroundColor, value: token.part.color, forCharacterRange: token.range)
            }
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: RequestAddressField
        weak var field: NSTextField?
        init(_ parent: RequestAddressField) { self.parent = parent }

        // The shared field editor can undo or redo a change without delivering
        // controlTextDidChange. Keep the URL submitted by Send in sync in both cases.
        private let historyChanges: [Notification.Name] = [
            .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange,
        ]

        func controlTextDidBeginEditing(_ notification: Notification) {
            guard let manager = field?.currentEditor()?.undoManager else { return }
            for name in historyChanges {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(synchronize), name: name, object: manager)
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            for name in historyChanges {
                NotificationCenter.default.removeObserver(self, name: name, object: nil)
            }
        }

        func controlTextDidChange(_ notification: Notification) { synchronize() }

        @objc private func synchronize() {
            guard let editor = field?.currentEditor() as? NSTextView, !editor.hasMarkedText()
            else { return }
            parent.color(editor)
            if !parent.text.utf8.elementsEqual(editor.string.utf8) { parent.text = editor.string }
        }

        func control(
            _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
        ) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)), !textView.hasMarkedText()
            else { return false }
            parent.submit()
            return true
        }
    }
}

private extension RequestURLToken.Part {
    var color: NSColor {
        switch self {
        case .scheme: RillSyntax.amber
        case .host: RillSyntax.key
        case .port: RillSyntax.violet
        case .path: RillSyntax.sky
        case .queryName: RillSyntax.value
        case .queryValue: .labelColor
        case .parameter, .variable: RillSyntax.rose
        }
    }
}
