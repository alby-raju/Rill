import AppKit
import RillCore
import SwiftUI

/// The suffix is a hint only. Selection, undo, accessibility and the model continue to use
/// the original text field. A menu selection or restored workspace value never starts a hint.
struct SuggestedField: View {
    let placeholder: String
    @Binding var text: String
    var items: [String] = []
    var variables: [String] = []
    var headers = false
    var grouped = true
    @FocusState private var focused: Bool
    @ViewState private var typing = false
    @ViewState private var selection: TextSelection?
    @ViewState private var visibleCompletion: String?

    private var completion: String? {
        guard focused, typing, !text.isEmpty else { return nil }
        if let selection {
            guard case .selection(let range) = selection.indices,
                range.isEmpty, range.lowerBound == text.endIndex
            else { return nil }
        }
        if text.hasPrefix("{") {
            return InputSuggestions.inlineCompletion(for: text, choices: variables)
        }
        return InputSuggestions.inlineCompletion(for: text, choices: items, ignoringCase: headers)
    }

    var body: some View {
        let proposal = completion
        let hintText =
            proposal == visibleCompletion
            ? proposal.map { "Press Tab to complete \($0)" } ?? "" : ""
        let editing = Binding(
            get: { text },
            set: { next in
                typing = true
                text = next
            })
        TextField(placeholder, text: editing, selection: $selection)
            .focused($focused)
            .onChange(of: focused) { _, active in if !active { typing = false } }
            .accessibilityHint(hintText)
            .overlay(alignment: .leading) {
                if let proposal {
                    ViewThatFits(in: .horizontal) {
                        hint(proposal, showsKey: true)
                        hint(proposal, showsKey: false)
                        Color.clear.frame(width: 0)
                    }
                    // The zero-width fallback has no CompletionKeys. Tab moves focus
                    // normally there, so only announce a completion that actually fits.
                    .onGeometryChange(for: String?.self) {
                        $0.size.width > 0 ? proposal : nil
                    } action: {
                        visibleCompletion = $0
                    }
                    .onDisappear { visibleCompletion = nil }
                    .padding(.horizontal, grouped ? 0 : RillControlSize.standard.inset)
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            #if DEBUG
                .background {
                    if proposal != nil {
                        Color.clear.rillControlProbe(
                            hintText.isEmpty ? "suggest.clipped" : "suggest.tabHint")
                    }
                }
            #endif
    }

    private func hint(_ proposal: String, showsKey: Bool) -> some View {
        HStack(spacing: 0) {
            Text(verbatim: text).hidden()
            Text(verbatim: String(proposal.dropFirst(text.count)))
                .foregroundStyle(Color(nsColor: RillSyntax.sky))
            if showsKey {
                Text("Tab").font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(RillPalette.info)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                    .padding(.leading, 7)
            }
        }
        .fixedSize()
        .background {
            CompletionKeys(prefix: text, proposal: proposal, dismiss: { typing = false })
        }
        .rillControlProbe("suggest.suffix")
    }
}

/// A SwiftUI TextField's native editor consumes Tab before onKeyPress. Intercept it only
/// while the full suggestion fits, with the insertion point at the end of this field.
private struct CompletionKeys: NSViewRepresentable {
    let prefix: String
    let proposal: String
    let dismiss: () -> Void

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.keys = self }
    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.stop() }

    final class Anchor: NSView {
        var keys: CompletionKeys?
        private var monitor: Any?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            NotificationCenter.default.addObserver(
                self, selector: #selector(dismiss), name: NSWindow.didResignKeyNotification,
                object: window)
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self] event in
                guard let self, let keys else { return event }
                guard event.type == .keyDown else {
                    dismiss()
                    return event
                }
                guard event.window === self.window, !visibleRect.isEmpty,
                    let editor = self.window?.firstResponder as? NSTextView, editor.isFieldEditor,
                    !editor.hasMarkedText(), editor.string == keys.prefix,
                    editor.selectedRange() == NSRange(location: keys.prefix.utf16.count, length: 0),
                    convert(bounds, to: editor).intersects(editor.visibleRect)
                else { return event }
                if event.isRillEscape {
                    dismiss()
                    return nil
                }
                guard event.keyCode == 48,
                    event.modifierFlags.intersection([.shift, .option, .command, .control]).isEmpty
                else { return event }
                dismiss()
                editor.insertText(
                    keys.proposal,
                    replacementRange: NSRange(location: 0, length: keys.prefix.utf16.count))
                return nil
            }
        }

        @objc private func dismiss() {
            stop()
            keys?.dismiss()
        }

        func stop() {
            NotificationCenter.default.removeObserver(self)
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

/// Workspaces can contain thousands of variable references. Build the lazy
/// choice list only for the open field, keeping the other rows inexpensive.
struct FieldSuggestions: View {
    let title: String
    let icon: String
    @Binding var selection: String
    let items: [String]
    var variables: [String] = []
    var headerNames = false
    @ViewState private var showing = false

    private var options: [(String, String)] {
        let prefix = selection.lowercased()
        let matches = items.filter { $0.lowercased().hasPrefix(prefix) }
        // The explicit browser also lets someone replace a finished or custom entry.
        let showAll = matches.isEmpty || matches.contains { $0.lowercased() == prefix }
        return ((showAll ? items : matches) + variables).map { ($0, $0) }
    }

    var body: some View {
        Button {
            showing = true
        } label: {
            Image(systemName: icon)
        }
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
        .disabled(items.isEmpty && variables.isEmpty)
        .accessibilityLabel(title)
        .rillDropdown(isPresented: $showing, trailing: headerNames) { limit, close in
            RillChoiceList<String>(
                title: title, selection: $selection, options: options, optionColor: nil,
                optionDetail: details, extra: nil,
                maxHeight: headerNames ? min(limit, 326) : limit, close: close)
        }
    }

    private var details: ((String) -> String)? {
        guard headerNames else { return nil }
        return { Self.explanation($0) }
    }

    private static func explanation(_ name: String) -> String {
        switch name {
        case "Accept": "Response formats the client can read"
        case "Accept-Encoding": "Compression formats the client can decode"
        case "Accept-Language": "Preferred languages for the response"
        case "Authorization": "Credentials for this request"
        case "Cache-Control": "Rules for storing or reusing a response"
        case "Content-Disposition": "How to present a file or form part"
        case "Content-Encoding": "Compression applied to the body"
        case "Content-Language": "Language of the body"
        case "Content-Length": "Size of the body in bytes"
        case "Content-Type": "Format of the body, such as application/json"
        case "Cookie": "Name and value pairs sent back to a server"
        case "Idempotency-Key": "Identify retries of the same operation"
        case "If-Match": "Proceed if the resource version matches"
        case "If-Modified-Since": "Fetch changes since a date"
        case "If-None-Match": "Proceed if the resource version differs"
        case "If-Range": "Request a range if the version matches"
        case "If-Unmodified-Since": "Proceed if unchanged since a date"
        case "Origin": "Where the request originated"
        case "Pragma": "Legacy caching instructions"
        case "Prefer": "Preferred handling of a request"
        case "Range": "Part of a resource to retrieve"
        case "Referer": "Page that led to this request"
        case "User-Agent": "Name and version of the client"
        case "X-API-Key": "API key expected by some services"
        case "X-CSRF-Token": "Token to verify a request came from your app"
        case "X-Correlation-ID": "Group related requests across services"
        case "X-Request-ID": "Trace one request in server logs"
        case "X-Requested-With": "Identify the client making the request"
        default: "Custom header used in this workspace"
        }
    }
}
