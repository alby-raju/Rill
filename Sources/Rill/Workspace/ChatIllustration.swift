import SwiftUI

/// A folded plane tracing a loop across the evening sky.
struct ChatIllustration: View {
    @SwiftUI.Environment(\.colorScheme) private var scheme

    var body: some View {
        RillMotionCanvas(period: 7) { context, size, phase in
            let scale = min(size.width / 380, size.height / 190)
            context.translateBy(
                x: (size.width - 380 * scale) / 2, y: (size.height - 190 * scale) / 2)
            context.scaleBy(x: scale, y: scale)

            let dark = scheme == .dark
            let cream = Color(red: 1, green: 0.97, blue: 0.88)
            let amber = Color(red: 1, green: 0.72, blue: 0.39)
            let coral = Color(red: 1, green: 0.46, blue: 0.32)
            let mint = Color(red: 0.35, green: 0.83, blue: 0.71)
            let teal = Color(red: 0.02, green: 0.46, blue: 0.40)
            let ink = Color(red: 0.03, green: 0.26, blue: 0.28)
            let accent = dark ? mint : teal

            let sunset = CGPoint(x: 233, y: 78)
            context.fill(
                Path(CGRect(x: 0, y: 0, width: 380, height: 190)),
                with: .radialGradient(
                    Gradient(colors: [amber.opacity(dark ? 0.15 : 0.32), coral.opacity(0)]),
                    center: sunset, startRadius: 10, endRadius: 78))
            context.fill(
                Path(ellipseIn: CGRect(x: 166, y: 11, width: 134, height: 134)),
                with: .linearGradient(
                    Gradient(colors: [amber, coral, coral.opacity(0.12)]),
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
                        Gradient(colors: [tint.opacity(dark ? 0.31 : 0.24), tint.opacity(0.05)]),
                        startPoint: point(0, 1), endPoint: point(0, 0)))
            }
            let drift = sin(phase)
            cloud(x: 14 + 11 * drift, y: 101, width: 154, height: 41, tint: accent)
            cloud(x: 215 - 8 * drift, y: 118, width: 146, height: 37, tint: dark ? cream : coral)
            cloud(x: 236 + 6 * drift, y: 150, width: 136, height: 47, tint: accent)

            let horizon = context.transform
            context.translateBy(x: 186 + 7 * drift, y: 106 - 7 * sin(phase * 2))
            context.rotate(by: .degrees(3 * cos(phase * 2)))
            context.translateBy(x: -186, y: -106)
            var trail = Path()
            trail.move(to: CGPoint(x: 18, y: 119))
            trail.addCurve(
                to: CGPoint(x: 108, y: 136), control1: CGPoint(x: 44, y: 179),
                control2: CGPoint(x: 112, y: 180))
            trail.addCurve(
                to: CGPoint(x: 75, y: 140), control1: CGPoint(x: 105, y: 110),
                control2: CGPoint(x: 67, y: 116))
            trail.addCurve(
                to: CGPoint(x: 151, y: 121), control1: CGPoint(x: 85, y: 170),
                control2: CGPoint(x: 126, y: 152))
            context.stroke(
                trail,
                with: .linearGradient(
                    Gradient(colors: [accent.opacity(0.3), accent]),
                    startPoint: CGPoint(x: 18, y: 119), endPoint: CGPoint(x: 151, y: 121)),
                style: StrokeStyle(
                    lineWidth: 3.3, lineCap: .round, dash: [0.1, 8],
                    dashPhase: -phase * 81 / (2 * .pi)))

            // The two wings and the folded keel meet at a single sharp point.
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

            let violet = Color(nsColor: RillSyntax.violet)
            context.transform = horizon
            for (x, y, radius, tint) in [
                (137.0, 34.0, 14.0, violet), (113, 51, 6, accent),
                (319, 62, 10, accent), (336, 47, 5, violet),
            ] {
                let radius = radius * (1 + 0.21 * sin(phase * 3 + x))
                var star = Path()
                star.move(to: CGPoint(x: x, y: y - radius))
                for point in [
                    CGPoint(x: x + radius * 0.8, y: y), CGPoint(x: x, y: y + radius),
                    CGPoint(x: x - radius * 0.8, y: y), CGPoint(x: x, y: y - radius),
                ] {
                    star.addQuadCurve(to: point, control: CGPoint(x: x, y: y))
                }
                context.fill(star, with: .color(tint))
            }
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}
