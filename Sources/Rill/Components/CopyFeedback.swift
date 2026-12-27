import SwiftUI

/// A single notice in the initiating window or sheet. It never takes focus, intercepts
/// clicks, or includes clipboard contents in its text or accessibility announcement.
private struct CopyNotice: View {
    let success: Bool
    var title: String { success ? "Copied" : "Copy failed" }

    var body: some View {
        Label(
            title, systemImage: success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
        )
        .font(.callout.weight(.semibold))
        .foregroundStyle(success ? Color.primary : .orange)
        .padding(.horizontal, 16).padding(.vertical, 9)
        .background(RillPalette.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(RillPalette.line))
        .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
        .padding(8).fixedSize()
    }
}

private final class CopyFeedbackHost: NSHostingView<CopyNotice> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor enum CopyFeedback {
    static func show(_ success: Bool, in window: NSWindow?) {
        let notice = CopyNotice(success: success)
        AccessibilityNotification.Announcement(notice.title).post()
        guard let root = window?.contentView else { return }
        for old in root.subviews where old is CopyFeedbackHost { old.removeFromSuperview() }
        let host = CopyFeedbackHost(rootView: notice)
        let size = host.fittingSize
        host.frame = NSRect(
            x: (root.bounds.width - size.width) / 2,
            y: root.isFlipped ? root.bounds.height - size.height - 24 : 24,
            width: size.width, height: size.height)
        host.autoresizingMask = [
            .minXMargin, .maxXMargin, root.isFlipped ? .minYMargin : .maxYMargin,
        ]
        let animated = RillMotion.enabled(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if animated { host.alphaValue = 0 }
        root.addSubview(host, positioned: .above, relativeTo: nil)
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                host.animator().alphaValue = 1
            }
        }
        Task { [weak host] in
            try? await Task.sleep(for: .milliseconds(success ? 1500 : 3000))
            guard let host, host.superview != nil else { return }
            if animated {
                await NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.18
                    host.animator().alphaValue = 0
                }
            }
            host.removeFromSuperview()
        }
    }

    #if DEBUG
        static func visible(in window: NSWindow) -> Bool {
            let hosts = window.contentView?.subviews.compactMap { $0 as? CopyFeedbackHost }
            guard let hosts, hosts.count == 1, let host = hosts.first else { return false }
            return host.rootView.success && !host.frame.isEmpty && !host.visibleRect.isEmpty
                && host.alphaValue > 0
        }
    #endif
}
