import AppKit
import SwiftUI

/// Action and choice menus draw the same pointer and keyboard highlight.
struct DropdownHighlight: View {
    let active: Bool
    var destructive = false
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let tint = destructive ? RillPalette.destructive : Color.primary
        shape.fill(tint.opacity(active ? 0.12 : 0))
            .overlay {
                if active && contrast == .increased { shape.strokeBorder(tint) }
            }
            .scaleEffect(x: active ? 1 : 0.96, y: active ? 1 : 0.8)
            .animation(RillMotion.transition(reduceMotion), value: active)
            .allowsHitTesting(false)
    }
}

/// A popover's preferred edge is advisory on macOS. A child panel lets us keep the
/// top of the list below its trigger even inside a clipped native split pane.
extension View {
    func rillDropdown<Panel: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder panel: @escaping (CGFloat, @escaping () -> Void) -> Panel
    ) -> some View {
        background {
            if isPresented.wrappedValue {
                DropdownAnchor(isPresented: isPresented, panel: panel)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

private struct DropdownAnchor<Panel: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    var panel: (CGFloat, @escaping () -> Void) -> Panel

    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ anchor: Anchor, context: Context) {
        // The child panel has its own hosting controller and environment.
        let requestAccent = context.environment.rillRequestAccent
        // Wait for the actual button bounds, including a newly inserted List row.
        anchor.present = { [weak anchor] in
            guard let anchor, isPresented, anchor.panel == nil, let owner = anchor.window,
                !anchor.visibleRect.isEmpty
            else { return }
            let trigger = owner.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            let point = NSPoint(x: trigger.midX, y: trigger.midY)
            guard
                let screen = NSScreen.screens.first(where: { $0.frame.contains(point) })
                    ?? owner.screen
            else { return }
            let visible = screen.visibleFrame.insetBy(dx: 8, dy: 8)
            let top = min(visible.maxY, trigger.minY - 6)
            let space = floor(top - visible.minY)
            // At the physical screen edge there may not even be room for one item.
            // Let a sheet descend from the window instead of reversing the menu.
            let useSheet = space < 56
            let maxHeight = useSheet ? min(360, visible.height) : min(380, space)
            let surface = DropdownWindow()
            let close: () -> Void = { [weak anchor] in anchor?.dismiss() }
            let content = panel(maxHeight, close)
                .environment(\.menuOrigin, CopyFeedback(anchor))
                .environment(\.rillRequestAccent, requestAccent)
                .foregroundStyle(Color.primary)
                .tint(requestAccent ?? RillPalette.accent)
                .modifier(RillGlassSurface(role: .menu, cornerRadius: 16))
                .modifier(DropdownReveal(motion: surface.motion, sheet: useSheet))
                .onExitCommand { close() }
            // Track the presenting window even if the theme changes with the menu open.
            surface.appearanceSource = owner
            let host = NSHostingController(rootView: content)
            host.sizingOptions = []
            let size = host.sizeThatFits(in: NSSize(width: visible.width, height: maxHeight))
            let width = min(visible.width, ceil(size.width))
            let height = min(maxHeight, ceil(size.height))
            let origin = NSPoint(
                x: max(visible.minX, min(trigger.minX, visible.maxX - width)),
                y: max(visible.minY, top - height))
            // The right edge of the screen can push the list left of the button.
            surface.motion.pivot = UnitPoint(
                x: min(1, max(0, (trigger.midX - origin.x) / max(width, 1))), y: 0)
            surface.contentViewController = host
            surface.setFrame(
                NSRect(origin: origin, size: NSSize(width: width, height: height)), display: false)
            anchor.panel = surface
            anchor.onDismiss = { isPresented = false }
            surface.delegate = anchor
            if useSheet {
                owner.beginSheet(surface)
            } else {
                owner.addChildWindow(surface, ordered: .above)
                surface.makeKeyAndOrderFront(nil)
                surface.reveal()
            }
            anchor.observe(owner)
        }
        anchor.schedulePresentation()
    }
    static func dismantleNSView(_ anchor: Anchor, coordinator: ()) {
        anchor.present = nil
        anchor.onDismiss = nil
        anchor.dismiss()
    }

    final class Anchor: NSView, NSWindowDelegate {
        var present: (() -> Void)?
        var panel: DropdownWindow?
        func schedulePresentation() {
            guard panel == nil, window != nil else { return }
            DispatchQueue.main.async { [weak self] in self?.present?() }
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            schedulePresentation()
        }
        override func layout() {
            super.layout()
            schedulePresentation()
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        var onDismiss: (() -> Void)?
        private var monitor: Any?

        func observe(_ owner: NSWindow) {
            for name in [
                NSWindow.willStartLiveResizeNotification, NSWindow.willCloseNotification,
                NSWindow.willMoveNotification,
            ] {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(ownerChanged(_:)),
                    name: name, object: owner)
            }
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
            ) { [weak self] event in
                guard let self, let panel, event.window !== panel else { return event }
                let trigger =
                    event.window === window
                    && bounds.contains(convert(event.locationInWindow, from: nil))
                dismiss()
                return trigger && event.type == .leftMouseDown ? nil : event
            }
        }
        func windowDidResignKey(_ notification: Notification) {
            // AppKit can temporarily resign a sheet while attaching it or switching apps.
            // Only transient child panels should disappear on loss of key status.
            guard panel?.sheetParent == nil else { return }
            dismiss()
        }
        @objc private func ownerChanged(_ notification: Notification) { dismiss() }
        func dismiss() {
            guard let panel else { return }
            present = nil
            self.panel = nil
            panel.delegate = nil
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            NotificationCenter.default.removeObserver(self)
            if let parent = panel.sheetParent {
                parent.endSheet(panel)
            } else {
                let owner = panel.parent
                let restore = panel.isKeyWindow
                owner?.removeChildWindow(panel)
                // The action can replace the trigger's entire view hierarchy. A detached
                // panel must be offscreen before that happens, even if animations stop.
                panel.orderOut(nil)
                if restore { owner?.makeKey() }
            }
            onDismiss?()
            onDismiss = nil
        }
    }
}

/// Transform the live glass and its contents together. The native window and
/// scroll viewport keep their final size throughout the transition.
@Observable @MainActor private final class DropdownMotion {
    var pivot = UnitPoint.top
    var expanded = false
}

private struct DropdownReveal: ViewModifier {
    let motion: DropdownMotion
    let sheet: Bool
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let open = sheet || !RillMotion.enabled(reduceMotion) || motion.expanded
        content
            .scaleEffect(x: open ? 1 : 0.82, y: open ? 1 : 0.68, anchor: motion.pivot)
            // A zero-opacity control cannot receive focus when the panel first opens.
            .opacity(open ? 1 : 0.08)
    }
}

private final class DropdownWindow: NSPanel {
    let motion = DropdownMotion()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        // The standard borderless panel shadow draws a square outside the glass.
        if #available(macOS 26.0, *) { hasShadow = false } else { hasShadow = true }
        animationBehavior = .none
        worksWhenModal = true
    }
    override var canBecomeKey: Bool { true }

    func reveal() {
        // Commit the collapsed state before animating the first visible frame.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.parent != nil else { return }
            withAnimation(.spring(duration: 0.24, bounce: 0.04)) { self.motion.expanded = true }
        }
    }

}
