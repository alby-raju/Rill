import AppKit
import SwiftUI

/// A tab can replace its whole editor without feeding its intrinsic size back into the split.
private final class RequestPaneContainer: NSView {
    override func layout() {
        super.layout()
        if let host = subviews.first, host.frame != bounds {
            host.frame = bounds
        }
    }
}

/// Use native divider tracking and autosave, but keep the panes out of the
/// split view controller's constraint solver when a tab changes its content.
private final class RequestDivider: NSSplitView {
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let parent = superview,
            hitTest(parent.convert(event.locationInWindow, from: nil)) === self
        {
            let extent = isVertical ? bounds.width : bounds.height
            setPosition((extent - dividerThickness) / 2, ofDividerAt: 0)
        } else {
            super.mouseDown(with: event)
        }
    }
}

struct RequestSplitView<Leading: View, Trailing: View>: NSViewControllerRepresentable {
    let vertical: Bool
    let size: CGSize
    let leading: Leading
    let trailing: Trailing

    func makeNSViewController(context: Context) -> Controller {
        Controller(vertical: vertical, size: size, leading: leading, trailing: trailing)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: Controller, context: Context)
        -> CGSize?
    {
        size
    }
    func updateNSViewController(_ controller: Controller, context: Context) {
        controller.leadingHost.rootView = leading
        controller.trailingHost.rootView = trailing
    }

    final class Controller: NSViewController, NSSplitViewDelegate {
        let leadingHost: NSHostingView<Leading>
        let trailingHost: NSHostingView<Trailing>
        private var fraction: CGFloat = 0.5
        private var lastLayout: CGFloat?

        init(vertical: Bool, size: CGSize, leading: Leading, trailing: Trailing) {
            leadingHost = NSHostingView(rootView: leading)
            trailingHost = NSHostingView(rootView: trailing)
            super.init(nibName: nil, bundle: nil)
            view = NSView(frame: CGRect(origin: .zero, size: size))
            let split = RequestDivider(frame: view.bounds)
            split.isVertical = vertical
            split.dividerStyle = .thin
            split.autoresizingMask = [.width, .height]
            #if DEBUG
                split.identifier = NSUserInterfaceItemIdentifier("rill.request.split")
            #endif
            view.addSubview(split)
            leadingHost.sizingOptions = []
            trailingHost.sizingOptions = []
            for host in [leadingHost as NSView, trailingHost as NSView] {
                let container = RequestPaneContainer(frame: .zero)
                container.autoresizesSubviews = false
                host.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(host)
                split.addArrangedSubview(container)
            }
            split.delegate = self
            splitView(split, resizeSubviewsWithOldSize: .zero)
            if !RillPreview.isRendering {
                split.autosaveName = NSSplitView.AutosaveName(
                    vertical ? "rill.request.horizontal" : "rill.request.vertical")
            }
        }
        required init?(coder: NSCoder) { nil }

        private func limits(_ split: NSSplitView) -> ClosedRange<CGFloat> {
            let extent = split.isVertical ? split.bounds.width : split.bounds.height
            let span = max(0, extent - split.dividerThickness)
            if split.isVertical {
                let minimum = min(350, span / 2)
                return minimum...(span - minimum)
            }
            let first = min(140, extent * 0.35, span)
            return first...max(first, span - min(180, extent * 0.4))
        }

        func splitView(
            _ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat,
            ofSubviewAt index: Int
        ) -> CGFloat {
            max(proposed, limits(splitView).lowerBound)
        }

        func splitView(
            _ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat,
            ofSubviewAt index: Int
        ) -> CGFloat {
            min(proposed, limits(splitView).upperBound)
        }

        func splitView(_ split: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
            let panes = split.arrangedSubviews
            guard panes.count == 2 else { return }
            let vertical = split.isVertical
            let previous = vertical ? panes[0].frame.width : panes[0].frame.height
            let oldSpan = (vertical ? oldSize.width : oldSize.height) - split.dividerThickness
            // Respect a drag or restored position. Keep the original ratio across
            // temporary clamps while shrinking and expanding the window.
            if oldSpan > 0, previous != lastLayout {
                fraction = previous / oldSpan
            }
            let extent = vertical ? split.bounds.width : split.bounds.height
            let span = max(0, extent - split.dividerThickness)
            let range = limits(split)
            let first = min(range.upperBound, max(range.lowerBound, (span * fraction).rounded()))
            lastLayout = first
            let edge: CGRectEdge = vertical ? .minXEdge : .minYEdge
            let (leading, remainder) = split.bounds.divided(atDistance: first, from: edge)
            panes[0].frame = leading
            panes[1].frame =
                remainder.divided(atDistance: split.dividerThickness, from: edge).remainder
        }
    }
}
