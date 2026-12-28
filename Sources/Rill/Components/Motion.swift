import SwiftUI

/// Redraw only the vector artwork. No model, request or layout state is
/// driven by this clock. Inactive windows and reduced motion need no ticks.
struct RillMotionCanvas: View {
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.Environment(\.appearsActive) private var active
    var period: TimeInterval = 8
    let paint: (inout GraphicsContext, CGSize, CGFloat) -> Void

    var body: some View {
        let moving = active && RillMotion.enabled(reduceMotion)
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !moving)) { tick in
            let seconds = tick.date.timeIntervalSinceReferenceDate
            let fraction = seconds.truncatingRemainder(dividingBy: period) / period
            Canvas { context, size in
                paint(&context, size, moving ? fraction * 2 * .pi : 0)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Animate the panel or newest message inside its final frame. In particular,
/// inserting a turn must not change the geometry of any review controls.
struct RillArrival: ViewModifier {
    var panel = false
    var enabled = true
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var arrived = false

    func body(content: Content) -> some View {
        let entering = enabled && RillMotion.enabled(reduceMotion) && !arrived
        content
            .opacity(entering ? 0.25 : 1)
            .scaleEffect(entering && panel ? 0.95 : 1, anchor: .bottomTrailing)
            .offset(y: entering ? (panel ? 18 : 8) : 0)
            .onAppear {
                withAnimation(entering ? .smooth(duration: panel ? 0.24 : 0.18) : nil) {
                    arrived = true
                }
            }
    }
}

/// Indeterminate activity, never a simulated percentage. The moving light
/// fades at both edges so each pass joins the next without a jump.
struct RequestActivity: View {
    var body: some View {
        RillMotionCanvas(period: 1.35) { context, size, phase in
            let track = Path(
                roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2)
            context.fill(track, with: .color(RillPalette.accent.opacity(0.13)))
            let travel = (phase / (2 * .pi) + 0.5).truncatingRemainder(dividingBy: 1)
            let width = min(size.width * 0.48, 270)
            let start = (size.width + width) * travel - width
            context.fill(
                track,
                with: .linearGradient(
                    Gradient(colors: [.clear, RillPalette.accent, .cyan, .clear]),
                    startPoint: CGPoint(x: start, y: 0), endPoint: CGPoint(x: start + width, y: 0)))
        }
    }
}

/// Each bar follows the one before it. Its frame stays fixed as the chat
/// changes from a submitted prompt to an answer or a review.
struct ThinkingWave: View {
    var body: some View {
        RillMotionCanvas(period: 1.45) { context, size, phase in
            let step = size.width / 7
            let stroke = step * 0.67
            let ink = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [RillPalette.accent, .cyan, Color(nsColor: RillSyntax.violet)]),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
            for index in 0..<7 {
                let center = CGFloat(index) - 3
                let amplitude = 1 - abs(center) / 4
                let beat = (1 + cos(phase - center * 0.95)) / 2
                let height = stroke + (size.height - stroke) * amplitude * (0.24 + 0.76 * beat)
                let rect = CGRect(
                    x: (CGFloat(index) + 0.5) * step - stroke / 2, y: (size.height - height) / 2,
                    width: stroke, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: stroke / 2), with: ink)
            }
        }
    }
}

/// An in-flight request follows the tangent of the dotted arc between endpoints.
struct RequestFlight: View {
    var body: some View {
        RillMotionCanvas(period: 2.2) { context, size, phase in
            let ink = RillPalette.accent
            let base = size.height * 0.74
            let height = size.height * 0.44
            let span = size.width - 16
            var arc = Path()
            arc.move(to: CGPoint(x: 8, y: base))
            arc.addQuadCurve(
                to: CGPoint(x: size.width - 8, y: base),
                control: CGPoint(x: size.width / 2, y: base - 2 * height))
            context.stroke(
                arc, with: .color(ink.opacity(0.48)),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 6]))
            for x in [8.0, size.width - 8] {
                context.fill(
                    Path(ellipseIn: CGRect(x: x - 3, y: base - 3, width: 6, height: 6)),
                    with: .color(ink))
            }
            let position = (phase / (2 * .pi) + 0.5).truncatingRemainder(dividingBy: 1)
            context.translateBy(
                x: 8 + span * position, y: base - 4 * height * position * (1 - position))
            context.rotate(by: .radians(atan2(4 * height * (2 * position - 1), span)))
            context.opacity = min(1, min(position, 1 - position) * 7)
            var upper = Path()
            upper.addLines([CGPoint(x: -10, y: -8), CGPoint(x: 12, y: 0), CGPoint(x: -4, y: 0)])
            var lower = Path()
            lower.addLines([CGPoint(x: -10, y: 8), CGPoint(x: 12, y: 0), CGPoint(x: -4, y: 0)])
            context.fill(upper, with: .color(.mint))
            context.fill(lower, with: .color(ink))
        }
    }
}
