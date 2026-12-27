import SwiftUI

/// Keep scrolling discoverable when a form is taller than its split pane.
/// Respect permanent native scroll bars and provide a persistent overlay otherwise.
struct RillScrollView<Content: View>: View {
    var position: Binding<ScrollPosition>?
    @ViewState private var localPosition = ScrollPosition()
    @ViewBuilder var content: () -> Content
    var body: some View {
        if NSScroller.preferredScrollerStyle == .legacy {
            if let position {
                ScrollView(content: content).scrollPosition(position)
                    .scrollIndicators(.visible, axes: .vertical)
            } else {
                ScrollView(content: content).scrollIndicators(.visible, axes: .vertical)
            }
        } else {
            ScrollView(content: content)
                .modifier(RillVerticalScroll(position: position ?? $localPosition))
        }
    }
}

private struct RillVerticalScroll: ViewModifier {
    private struct Metrics: Equatable {
        var height: CGFloat = 0
        var extent: CGFloat = 0
        var offset: CGFloat = 0
    }

    @ViewState private var metrics = Metrics()
    @Binding var position: ScrollPosition
    @ViewState private var start: CGFloat?
    @ViewState private var hovering = false
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .scrollIndicators(.hidden, axes: .vertical)
            .onScrollGeometryChange(for: Metrics.self) { geometry in
                let height = geometry.containerSize.height
                let extent = geometry.contentSize.height - height
                guard extent > 1 else { return Metrics() }
                return Metrics(
                    height: height, extent: extent,
                    offset: min(extent, max(0, geometry.contentOffset.y)))
            } action: { _, next in
                metrics = next
            }
            .overlay(alignment: .trailing) {
                if metrics.extent > 0 && metrics.height > 36 {
                    let track = metrics.height - 8
                    let length = max(26, track * metrics.height / (metrics.height + metrics.extent))
                    let travel = track - length
                    let active = hovering || start != nil
                    Capsule()
                        .fill(Color.primary.opacity(active || contrast == .increased ? 0.54 : 0.28))
                        .frame(width: active ? 7 : 5, height: length)
                        .frame(width: 12).contentShape(Rectangle())
                        .onHover { hovering = $0 }
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                                .onChanged { gesture in
                                    let origin = start ?? metrics.offset
                                    start = origin
                                    let offset =
                                        origin + gesture.translation.height * metrics.extent
                                        / travel
                                    position.scrollTo(y: min(metrics.extent, max(0, offset)))
                                }
                                .onEnded { _ in start = nil }
                        )
                        .offset(y: travel * metrics.offset / metrics.extent)
                        .frame(height: track, alignment: .top)
                        .accessibilityHidden(true)
                }
            }
    }
}
