import SwiftUI

/// Use the button's bounds for both keyboard and pointer activation. The mouse may have
/// moved by the time a large response finishes formatting.
struct CopyButton<Content: View>: View {
    var beside = false
    let action: () -> Void
    @ViewBuilder var label: () -> Content
    @ViewState private var anchor = Anchor()

    var body: some View {
        Button {
            CopyFeedback.$source.withValue(
                CopyFeedback(anchor.view, beside: beside), operation: action)
        } label: {
            label()
        }
        .background(Marker(anchor: anchor).allowsHitTesting(false).accessibilityHidden(true))
    }

    private final class Anchor {
        weak var view: NSView?
    }
    private struct Marker: NSViewRepresentable {
        let anchor: Anchor
        func makeNSView(context: Context) -> NSView { NSView() }
        func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
    }
}

extension CopyButton where Content == Text {
    init(_ title: String, action: @escaping () -> Void) {
        self.init(action: action) { Text(title) }
    }
}

extension CopyButton where Content == Label<Text, Image> {
    init(_ title: String, systemImage: String, action: @escaping () -> Void) {
        self.init(action: action) { Label(title, systemImage: systemImage) }
    }
}

private struct CopyNotice: View {
    let success: Bool
    var title: String { success ? "Copied" : "Copy failed" }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(success ? RillPalette.accent : .orange)
            Text(title).foregroundStyle(.primary)
        }
        .font(.callout.weight(.semibold))
        .padding(.horizontal, 10).frame(height: 26)
        .background(RillPalette.surface, in: Capsule())
        .overlay { RillOutline(shape: Capsule()) }
        .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
        .padding(5).fixedSize()
    }
}

private final class CopyFeedbackHost: NSHostingView<CopyNotice> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A menu dismisses its panel before invoking the action. Carry its original trigger
/// through that action only, so another window can never inherit an old copy location.
@MainActor struct CopyFeedback {
    @TaskLocal static var source: CopyFeedback?
    private weak var window: NSWindow?
    private let trigger: NSRect?
    private let beside: Bool

    init(_ view: NSView? = nil, beside: Bool = false) {
        window =
            view?.window ?? NSApp.keyWindow ?? NSApp.mainWindow
            ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
        trigger = view.flatMap { $0.window == nil ? nil : $0.convert($0.bounds, to: nil) }
        self.beside = beside
    }

    /// Work in window coordinates (always bottom-up), then convert once for flipped hosts.
    private func frame(size: NSSize, in bounds: NSRect) -> NSRect {
        let target = trigger?.intersection(bounds) ?? .null
        guard !target.isNull else {
            // Commands in the macOS menu bar have no persistent in-window control.
            return NSRect(
                x: bounds.midX - size.width / 2, y: bounds.maxY - size.height - 6,
                width: size.width, height: size.height)
        }
        let x: CGFloat
        let y: CGFloat
        if beside && target.minX - size.width >= bounds.minX {
            x = target.minX - size.width
            y = target.midY - size.height / 2
        } else {
            x = target.midX - size.width / 2
            y =
                target.maxY + size.height <= bounds.maxY
                ? target.maxY : target.minY - size.height
        }
        return NSRect(
            x: max(bounds.minX, min(x, bounds.maxX - size.width)).rounded(),
            y: max(bounds.minY, min(y, bounds.maxY - size.height)).rounded(),
            width: size.width, height: size.height)
    }

    func show(_ success: Bool) {
        let notice = CopyNotice(success: success)
        AccessibilityNotification.Announcement(notice.title).post()
        guard let window, let root = window.contentView else { return }
        for old in root.subviews where old is CopyFeedbackHost { old.removeFromSuperview() }
        let host = CopyFeedbackHost(rootView: notice)
        let bounds = root.convert(root.visibleRect, to: nil).intersection(window.contentLayoutRect)
        host.frame = root.convert(frame(size: host.fittingSize, in: bounds), from: nil)
        let animated = RillMotion.enabled(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if animated { host.alphaValue = 0 }
        root.addSubview(host, positioned: .above, relativeTo: nil)
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = RillMotion.feedbackDuration
                host.animator().alphaValue = 1
            }
        }
        Task { [weak host] in
            try? await Task.sleep(for: .milliseconds(success ? 1500 : 3000))
            guard let host, host.superview != nil else { return }
            if animated {
                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = RillMotion.feedbackDuration
                    host.animator().alphaValue = 0
                }
            }
            host.removeFromSuperview()
        }
    }

    #if DEBUG
        static func visible(near button: NSView, beside: Bool = false, success: Bool = true) -> Bool
        {
            guard let root = button.window?.contentView else { return false }
            let hosts = root.subviews.compactMap { $0 as? CopyFeedbackHost }
            guard hosts.count == 1, let host = hosts.first, host.rootView.success == success,
                !host.frame.isEmpty, host.alphaValue > 0, root.bounds.contains(host.frame)
            else { return false }
            let rect = button.convert(button.bounds, to: root)
            let notice = host.frame
            if beside {
                return abs(notice.maxX - rect.minX) <= 1 && abs(notice.midY - rect.midY) <= 1
            }
            return notice.minX <= rect.midX && notice.maxX >= rect.midX
                && min(abs(notice.maxY - rect.minY), abs(notice.minY - rect.maxY)) <= 1
        }
    #endif
}
