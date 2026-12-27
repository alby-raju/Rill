import AppKit
import SwiftUI

/// Size the host from the pane in one direction only. Autoresizing-mask constraints
/// from a newly inserted editor must not resize the split or the outer sidebar.
private final class RequestPaneContainer: NSView {
    override func layout() {
        super.layout()
        if let host = subviews.first, host.frame != bounds {
            host.frame = bounds
        }
    }
}

/// Fixed native hosting boundaries keep tab-specific intrinsic sizes out of divider layout.
struct RequestSplitView<Leading: View, Trailing: View>: NSViewControllerRepresentable {
    let vertical: Bool
    let size: CGSize
    let leadingMinimum: CGFloat
    let trailingMinimum: CGFloat
    let leading: Leading
    let trailing: Trailing

    func makeNSViewController(context: Context) -> Controller {
        Controller(vertical: vertical, size: size, leading: leading, trailing: trailing)
    }
    // The editor's GeometryReader owns this viewport. Otherwise the split's
    // preferred size can survive a window expansion and leave a blank margin.
    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: Controller, context: Context)
        -> CGSize?
    {
        size
    }
    func updateNSViewController(_ controller: Controller, context: Context) {
        controller.leadingHost.rootView = leading
        controller.trailingHost.rootView = trailing
        for (item, minimum) in zip(controller.splitViewItems, [leadingMinimum, trailingMinimum])
        where item.minimumThickness != minimum {
            item.minimumThickness = minimum
        }
    }
    final class Controller: NSSplitViewController {
        let leadingHost: NSHostingView<Leading>
        let trailingHost: NSHostingView<Trailing>
        init(vertical: Bool, size: CGSize, leading: Leading, trailing: Trailing) {
            leadingHost = NSHostingView(rootView: leading)
            trailingHost = NSHostingView(rootView: trailing)
            super.init(nibName: nil, bundle: nil)
            splitView.isVertical = vertical
            #if DEBUG
                splitView.identifier = NSUserInterfaceItemIdentifier("rill.request.split")
            #endif
            splitView.dividerStyle = .thin
            // Seed both hosts before AppKit distributes space or restores a saved divider.
            // preferredThicknessFraction alone doesn't position a newly opened split.
            splitView.setFrameSize(size)
            let half = max(
                0, ((vertical ? size.width : size.height) - splitView.dividerThickness) / 2)
            // SwiftUI's default hosting sizing options publish new minimum/intrinsic sizes
            // when tabs change. Disable those at the entire native pane boundary.
            leadingHost.sizingOptions = []
            trailingHost.sizingOptions = []
            for host in [leadingHost as NSView, trailingHost as NSView] {
                host.setFrameSize(
                    vertical
                        ? CGSize(width: half, height: size.height)
                        : CGSize(width: size.width, height: half))
                // Keep Auto Layout inside the hosting view. A tab inserting a native
                // control must never contribute constraints to the split item itself.
                let container = RequestPaneContainer(frame: host.frame)
                container.autoresizesSubviews = false
                host.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(host)
                let child = NSViewController()
                child.view = container
                let item = NSSplitViewItem(viewController: child)
                // Outrank content hugging while leaving AppKit's divider drag in control.
                item.holdingPriority = NSLayoutConstraint.Priority(rawValue: 489)
                item.preferredThicknessFraction = 0.5
                addSplitViewItem(item)
            }
            if !RillPreview.isRendering {
                splitView.autosaveName = NSSplitView.AutosaveName(
                    vertical ? "rill.request.horizontal" : "rill.request.vertical")
            }
        }
        required init?(coder: NSCoder) { nil }
    }
}
