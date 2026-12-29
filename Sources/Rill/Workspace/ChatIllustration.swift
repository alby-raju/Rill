import SwiftUI

/// A folded plane tracing a loop across the evening sky.
struct ChatIllustration: View {
    @SwiftUI.Environment(\.colorScheme) private var scheme

    private static let cream = Color(red: 1, green: 0.97, blue: 0.88)
    private static let amber = Color(red: 1, green: 0.72, blue: 0.39)
    private static let coral = Color(red: 1, green: 0.46, blue: 0.32)
    private static let mint = Color(red: 0.35, green: 0.83, blue: 0.71)
    private static let teal = Color(red: 0.02, green: 0.46, blue: 0.40)
    private static let ink = Color(red: 0.03, green: 0.26, blue: 0.28)

    var body: some View {
        PaperScene(period: 5.5, height: 190) { context, phase in
            let dark = scheme == .dark
            let accent = dark ? Self.mint : Self.teal
            let drift = sin(phase)
            let sunset = CGPoint(x: 233, y: 78 + 6 * cos(phase))
            context.fill(
                Path(CGRect(x: 0, y: 0, width: 380, height: 190)),
                with: .radialGradient(
                    Gradient(colors: [
                        Self.amber.opacity(dark ? 0.24 : 0.36), Self.coral.opacity(0),
                    ]),
                    center: sunset, startRadius: 48, endRadius: sunset.y))
            context.fill(
                Path(
                    ellipseIn: CGRect(x: sunset.x - 67, y: sunset.y - 67, width: 134, height: 134)),
                with: .linearGradient(
                    Gradient(colors: [Self.amber, Self.coral, Self.coral.opacity(0.12)]),
                    startPoint: CGPoint(x: 233, y: 15), endPoint: CGPoint(x: 233, y: 143)))

            func cloud(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, tint: Color) {
                func point(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
                    CGPoint(x: x + width * u, y: y - height * v)
                }
                var path = Path()
                path.move(to: point(0, 0))
                path.addCurve(
                    to: point(0.28, 0.48), control1: point(0.08, 0.13),
                    control2: point(0.12, 0.62))
                path.addCurve(
                    to: point(0.71, 0.32), control1: point(0.37, 1.25),
                    control2: point(0.62, 1.22))
                path.addCurve(
                    to: point(1, 0.1), control1: point(0.83, 0.52),
                    control2: point(0.87, 0.12))
                path.addQuadCurve(to: point(0, 0), control: point(0.47, -0.21))
                context.fill(
                    path,
                    with: .linearGradient(
                        Gradient(colors: [tint.opacity(dark ? 0.42 : 0.30), tint.opacity(0.05)]),
                        startPoint: point(0, 1), endPoint: point(0, 0)))
            }
            cloud(x: 26 - 22 * drift, y: 101, width: 154, height: 41, tint: accent)
            cloud(
                x: 208 + 22 * drift, y: 118, width: 146, height: 37,
                tint: dark ? Self.cream : Self.coral)
            cloud(x: 216 - 24 * drift, y: 150, width: 136, height: 47, tint: accent)

            // Keep the loop on the horizon while the plane banks.
            let flight = CGAffineTransform(
                translationX: 186 + 39 * drift,
                y: 108 - 13 * sin(phase * 2)
            ).rotated(by: -0.14 * cos(phase * 2))
                .translatedBy(x: -186, y: -106)
            let violet = Color(nsColor: RillSyntax.violet)
            for (x, y, radius, tint) in [
                (137.0, 34.0, 14.0, violet), (113, 51, 6, accent),
                (319, 62, 10, accent), (336, 47, 5, violet),
            ] {
                let point = CGPoint(x: x, y: y + 6 * cos(phase * 2 + x))
                context.paperStar(
                    at: point, radius: radius * (1 + 0.52 * sin(phase * 3 + x)), tint: tint)
            }
            Self.contrail(in: &context, phase: phase, end: CGPoint(x: 167, y: 119).applying(flight))
            context.concatenate(flight)
            Self.drawPlane(in: &context)
        }
    }

    private static func contrail(in context: inout GraphicsContext, phase: CGFloat, end: CGPoint) {
        let start = CGPoint(x: 12, y: 112 + 17 * cos(phase * 2))
        let light = GraphicsContext.Shading.linearGradient(
            Gradient(colors: [.clear] + RillSpectrum.colors),
            startPoint: start, endPoint: CGPoint(x: max(135, end.x), y: 143))
        let loop = 75 + 12 * sin(phase)
        var trail = Path()
        trail.move(to: start)
        trail.addCurve(
            to: CGPoint(x: loop + 18, y: 136), control1: CGPoint(x: 39, y: 183),
            control2: CGPoint(x: loop + 23, y: 184))
        trail.addCurve(
            to: CGPoint(x: loop - 17, y: 140), control1: CGPoint(x: loop + 15, y: 106),
            control2: CGPoint(x: loop - 25, y: 116))
        trail.addCurve(
            to: end, control1: CGPoint(x: loop - 7, y: 177),
            control2: CGPoint(x: end.x - 29, y: end.y + 23))
        var halo = context
        halo.opacity = 0.20
        halo.stroke(trail, with: light, lineWidth: 12)
        context.stroke(
            trail, with: light,
            style: StrokeStyle(
                lineWidth: 4.5, lineCap: .round, dash: [0.1, 9.9],
                dashPhase: -phase * 150 / .pi))
    }

    /// Shared with the in-flight request. The nose is at (276, 39).
    static func drawPlane(in context: inout GraphicsContext) {
        let nose = CGPoint(x: 276, y: 39)
        func facet(_ fill: Color, _ a: CGPoint, _ b: CGPoint, _ c: CGPoint) {
            var path = Path()
            path.addLines([a, b, c])
            path.closeSubpath()
            context.fill(path, with: .color(fill))
        }
        let farWing = CGPoint(x: 98, y: 77)
        let ridge = CGPoint(x: 158, y: 104)
        let keel = CGPoint(x: 166, y: 148)
        let root = CGPoint(x: 188, y: 114)
        let nearWing = CGPoint(x: 220, y: 151)
        facet(amber, farWing, ridge, nose)
        facet(cream, farWing, CGPoint(x: 150, y: 92), nose)
        facet(coral, ridge, keel, nose)
        facet(ink, keel, root, nose)
        facet(teal, root, nearWing, nose)
        facet(ink, CGPoint(x: 204, y: 132.5), nearWing, nose)
    }
}
