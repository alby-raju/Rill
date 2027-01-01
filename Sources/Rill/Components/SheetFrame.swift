import SwiftUI

/// Short decisions grow to a form when needed. Editors fit their controls,
/// while scrollable reviews reserve space for lists and side-by-side content.
enum RillDialogLayout: Layout {
    case decision, prompt, form, editor, review

    var width: CGFloat { self == .review ? 756 : 580 }
    var height: CGFloat {
        switch self {
        case .decision: 248
        case .prompt: 368
        case .form, .editor: 424
        case .review: 540
        }
    }
    var inset: CGFloat { 24 }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        var size = CGSize(width: width, height: height)
        if (self == .decision || self == .editor), let content = subviews.first {
            let ideal = content.sizeThatFits(.init(width: width, height: nil))
            if ideal.height > height {
                size.height = self == .decision ? Self.form.height : ideal.height
            }
        }
        return size
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: .init(bounds.size))
    }
}

extension NSEvent {
    @MainActor var isRillEscape: Bool {
        type == .keyDown && keyCode == 53
            && modifierFlags.intersection([.control, .option, .command, .shift]).isEmpty
            && (window?.firstResponder as? NSTextView)?.hasMarkedText() != true
    }
}

/// In-window overlays share the workbench's first responder. A native text editor
/// underneath can otherwise consume Escape before SwiftUI sees the cancel command.
private struct OverlayEscape: NSViewRepresentable {
    let dismiss: () -> Void
    @FocusedValue(\.cancelNumberEntry) private var cancelNumberEntry

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {
        view.dismiss = context.environment.isEnabled ? (cancelNumberEntry ?? dismiss) : nil
    }
    static func dismantleNSView(_ view: Anchor, coordinator: ()) { view.stop() }

    final class Anchor: NSView {
        var dismiss: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let dismiss, let owner = window, event.window === owner,
                    owner.attachedSheet == nil, !isHiddenOrHasHiddenAncestor, event.isRillEscape
                else { return event }
                if !event.isARepeat { dismiss() }
                return nil
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

extension View {
    func rillOverlayEscape(_ dismiss: @escaping () -> Void) -> some View {
        background { OverlayEscape(dismiss: dismiss).accessibilityHidden(true) }
            .onExitCommand(perform: dismiss)
    }
}

/// A SwiftUI action must return to AppKit before the next mouse or key event is delivered.
/// Only this sheet's owner may end it. The first decision wins, even during dismissal.
@MainActor private final class RillSheetPanel: NSPanel {
    private var finished = false

    func finish(_ response: NSApplication.ModalResponse) {
        guard !finished, let owner = sheetParent else { return }
        finished = true
        owner.endSheet(self, returnCode: response)
    }

    override func cancelOperation(_ sender: Any?) { finish(.cancel) }
    override func performClose(_ sender: Any?) { finish(.cancel) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let cancelShortcut =
            event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
            && event.charactersIgnoringModifiers == "."
        if attachedSheet == nil, event.isRillEscape || cancelShortcut {
            finish(.cancel)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor func presentRillDialog<Content: View>(
    in window: NSWindow? = nil,
    @ViewBuilder content: (_ finish: @escaping (NSApplication.ModalResponse) -> Void) -> Content
) async -> NSApplication.ModalResponse {
    guard !Task.isCancelled, let owner = window ?? NSApp.keyWindow ?? NSApp.mainWindow,
        owner.isVisible, owner.attachedSheet == nil, !(owner is RillSheetPanel)
    else { return .cancel }
    let panel = RillSheetPanel(
        contentRect: .zero, styleMask: [.titled, .fullSizeContentView],
        backing: .buffered, defer: true)
    panel.titleVisibility = .hidden
    panel.titlebarAppearsTransparent = true
    panel.appearance = owner.appearance
    let host = NSHostingView(rootView: content { [weak panel] result in panel?.finish(result) })
    host.safeAreaRegions = []
    let size = host.fittingSize
    panel.contentView = host
    panel.setFrame(NSRect(origin: .zero, size: size), display: false)
    let responder = owner.firstResponder
    let response: NSApplication.ModalResponse = await withTaskCancellationHandler {
        await owner.beginSheet(panel)
    } onCancel: {
        Task { @MainActor [weak panel] in panel?.finish(.cancel) }
    }
    // Avoid taking focus from a new window or restoring a detached field editor.
    if owner.isKeyWindow, owner.attachedSheet == nil, let view = responder as? NSView,
        view.window === owner, (view as? NSTextView)?.isFieldEditor != true
    {
        owner.makeFirstResponder(view)
    }
    return Task.isCancelled ? .cancel : response
}

@MainActor func presentImportSheet<Content: View>(
    in window: NSWindow, @ViewBuilder content: (_ finish: @escaping (Bool) -> Void) -> Content
) async -> Bool {
    await presentRillDialog(in: window) { finish in
        content { finish($0 ? .OK : .cancel) }
    } == .OK
}

struct RillDialogCloseButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(.primary.opacity(0.10), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 14))
        .accessibilityLabel("Close").help("Close")
        .rillControlProbe("dialog.close")
    }
}

private struct DialogFrame: ViewModifier {
    @SwiftUI.Environment(\.dismiss) private var dismiss
    let layout: RillDialogLayout
    let onClose: (() -> Void)?

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    func body(content: Content) -> some View {
        layout {
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(layout.inset)
        }
        .environment(\.rillFooterSpacing, 16)
        .environment(\.rillDialog, true)
        .rillControls()
        .environment(\.rillToolWindow, true)
        .environment(\.rillRequestAccent, nil)
        .overlay(alignment: .topTrailing) {
            RillDialogCloseButton(action: close)
                .padding(17)
        }
        .onExitCommand(perform: close)
        .background(RillPalette.dialog)
        .presentationSizing(.fitted)
    }
}

/// Match the Library canvas in both appearances. Reserve color for actions and artwork.
struct RillToolBackdrop: View {
    var body: some View {
        RillPalette.request.accessibilityHidden(true).allowsHitTesting(false)
    }
}

extension View {
    func rillDialogFrame(
        _ layout: RillDialogLayout = .decision,
        onClose: (() -> Void)? = nil
    ) -> some View {
        modifier(DialogFrame(layout: layout, onClose: onClose))
    }

    /// Let the sheet fit a shorter display while keeping the intended size on a large one.
    /// Tool forms and results scroll independently inside this frame.
    func rillSheetFrame(width: CGFloat, height: CGFloat, empty: Bool = false) -> some View {
        // Keep the editor alive when the first item is added or the last one is removed.
        let layout = empty ? AnyLayout(RillDialogLayout.decision) : AnyLayout(VStackLayout())
        return layout {
            self.frame(
                minWidth: empty ? nil : min(width, 980), idealWidth: empty ? nil : width,
                maxWidth: empty ? nil : width,
                minHeight: empty ? nil : min(height, 600), idealHeight: empty ? nil : height,
                maxHeight: empty ? nil : height)
        }
        .presentationSizing(.fitted)
    }
}
