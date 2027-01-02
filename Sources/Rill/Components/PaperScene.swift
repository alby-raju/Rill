import SwiftUI

/// A shared 380-point drawing space. Hover changes only the color so the
/// artwork stays on its original path as the pointer crosses the scene.
struct PaperScene: View {
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.Environment(\.appearsActive) private var active
    @SwiftUI.Environment(\.isEnabled) private var enabled
    @ViewState private var hovered = false

    let period: TimeInterval
    var height: CGFloat = 250
    var playback: RillMotionCanvas.Playback = .once
    let paint: (inout GraphicsContext, CGFloat) -> Void

    var body: some View {
        let interactive = enabled && active && RillMotion.enabled(reduceMotion)
        RillMotionCanvas(period: period, playback: playback) { context, size, phase in
            let scale = min(size.width / 380, size.height / height)
            context.translateBy(
                x: (size.width - 380 * scale) / 2, y: (size.height - height * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            paint(&context, phase)
        }
        .saturation(interactive && hovered ? 1.12 : 1)
        .animation(RillMotion.transition(reduceMotion), value: hovered)
        .overlay {
            if interactive {
                Color.clear
                    .aspectRatio(380 / height, contentMode: .fit)
                    .contentShape(Rectangle())
                    .onHover { hovered = $0 }
                    .onDisappear { hovered = false }
            }
        }
        .accessibilityHidden(true)
    }
}

extension GraphicsContext {
    mutating func paperStar(at center: CGPoint, radius: CGFloat, tint: Color) {
        var star = Path()
        star.move(to: CGPoint(x: center.x, y: center.y - radius))
        for point in [
            CGPoint(x: center.x + radius * 0.8, y: center.y),
            CGPoint(x: center.x, y: center.y + radius),
            CGPoint(x: center.x - radius * 0.8, y: center.y),
            CGPoint(x: center.x, y: center.y - radius),
        ] {
            star.addQuadCurve(to: point, control: center)
        }
        fill(star, with: .color(tint))
    }
}
