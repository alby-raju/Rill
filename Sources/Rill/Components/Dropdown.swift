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

/// Ordinary controls open below, definitions can flip, and footer actions prefer the card.
enum DropdownPlacement {
    case below, adaptive, footer

    func opensAbove(above: CGFloat, below: CGFloat) -> Bool {
        switch self {
        case .below: false
        case .adaptive: below < 350 && above > below
        case .footer: above >= 56
        }
    }
}

extension View {
    func rillDropdown<Panel: View>(
        isPresented: Binding<Bool>, trailing: Bool = false, placement: DropdownPlacement = .below,
        @ViewBuilder panel: @escaping (CGFloat, @escaping () -> Void) -> Panel
    ) -> some View {
        background {
            if isPresented.wrappedValue {
                DropdownAnchor(
                    isPresented: isPresented, trailing: trailing, placement: placement, panel: panel
                )
                .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }
}

private struct DropdownAnchor<Panel: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let trailing: Bool
    let placement: DropdownPlacement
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
            // A sheet can sit well inside the screen. Keep even a trailing field's
            // menu inside its content edges while still opening below the field.
            let bounds = owner.convertToScreen(owner.contentLayoutRect).insetBy(dx: 12, dy: 8)
            let available = visible.intersection(bounds)
            let top = min(visible.maxY, trigger.minY - 6)
            let bottom = max(visible.minY, trigger.maxY + 6)
            let below = floor(top - visible.minY)
            // Footer menus should stay inside the owning card, even on a tall display.
            let above = floor((placement == .footer ? available.maxY : visible.maxY) - bottom)
            // A definition beside a low control needs room for a complete sentence.
            // Ordinary choice menus keep their existing placement.
            let opensAbove = placement.opensAbove(above: above, below: below)
            let space = opensAbove ? above : below
            // At the physical screen edge there may not even be room for one item.
            // Let a sheet descend from the window instead of reversing the menu.
            let useSheet = space < 56
            let roomInSheet = floor(top - available.minY)
            let limit =
                placement == .below && owner.isSheet && roomInSheet >= 80
                ? min(space, roomInSheet) : space
            let maxHeight = useSheet ? min(360, visible.height) : min(380, limit)
            let surface = DropdownWindow()
            let close: () -> Void = { [weak anchor] in anchor?.dismiss() }
            surface.dismissMenu = close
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
            let horizontal = available.width >= width ? available : visible
            let origin = NSPoint(
                x: max(
                    horizontal.minX,
                    min(trailing ? trigger.maxX - width : trigger.minX, horizontal.maxX - width)),
                y: opensAbove ? bottom : max(visible.minY, top - height))
            // The right edge of the screen can push the list left of the button.
            surface.motion.pivot = UnitPoint(
                x: min(1, max(0, (trigger.midX - origin.x) / max(width, 1))), y: opensAbove ? 1 : 0)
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
            .scaleEffect(x: open ? 1 : 0.97, y: open ? 1 : 0.94, anchor: motion.pivot)
            // A zero-opacity control cannot receive focus when the panel first opens.
            .opacity(open ? 1 : 0.72)
            .animation(sheet ? nil : RillMotion.panel(reduceMotion), value: motion.expanded)
    }
}

private final class DropdownWindow: NSPanel {
    let motion = DropdownMotion()
    var dismissMenu: (() -> Void)?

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

    override func cancelOperation(_ sender: Any?) { dismissMenu?() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.isRillEscape, attachedSheet == nil {
            dismissMenu?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    func reveal() {
        // Commit the collapsed state before animating the first visible frame.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.parent != nil else { return }
            self.motion.expanded = true
        }
    }

}
