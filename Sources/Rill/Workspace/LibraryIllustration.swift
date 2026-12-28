import SwiftUI

/// A pop-up mountain valley unfolding from the Library's open book.
struct LibraryIllustration: View {
    @SwiftUI.Environment(\.colorScheme) private var scheme

    var body: some View {
        RillMotionCanvas(period: 10) { context, size, phase in
            let scale = min(size.width / 380, size.height / 250)
            context.translateBy(
                x: (size.width - 380 * scale) / 2, y: (size.height - 250 * scale) / 2)
            context.scaleBy(x: scale, y: scale)

            let dark = scheme == .dark
            let cream = Color(red: 1, green: 0.97, blue: 0.88)
            let gold = Color(red: 1, green: 0.72, blue: 0.39)
            let coral = Color(red: 1, green: 0.45, blue: 0.30)
            let mint = Color(red: 0.35, green: 0.83, blue: 0.71)
            let teal = Color(red: 0.02, green: 0.46, blue: 0.40)
            let ink = Color(red: 0.03, green: 0.26, blue: 0.28)
            let pine = Color(red: 0.04, green: 0.34, blue: 0.33)
            let violet = Color(nsColor: RillSyntax.violet)
            let sky = dark ? mint : teal

            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
            func fold(_ color: Color, _ corners: CGPoint...) {
                var shape = Path()
                shape.addLines(corners)
                shape.closeSubpath()
                context.fill(shape, with: .color(color))
            }

            let sun = point(219, 68 + 7 * sin(phase))
            context.fill(
                Path(ellipseIn: CGRect(x: 136, y: 0, width: 166, height: 146)),
                with: .radialGradient(
                    Gradient(colors: [gold.opacity(dark ? 0.28 : 0.45), gold.opacity(0)]),
                    center: sun, startRadius: 34, endRadius: 68))
            context.fill(
                Path(ellipseIn: CGRect(x: 165, y: sun.y - 54, width: 108, height: 108)),
                with: .linearGradient(
                    Gradient(colors: [gold, coral]), startPoint: point(219, 16),
                    endPoint: point(219, 104)))
            for (x, y, radius, tint) in [
                (78.0, 49.0, 17.0, violet), (103, 29, 8, sky), (45, 76, 6, sky),
                (301, 41, 12, sky), (328, 62, 7, violet),
            ] {
                let radius = radius * (1 + 0.20 * sin(phase * 3 + x))
                var star = Path()
                star.move(to: point(x, y - radius))
                for tip in [
                    point(x + radius * 0.82, y), point(x, y + radius),
                    point(x - radius * 0.82, y), point(x, y - radius),
                ] {
                    star.addQuadCurve(to: tip, control: point(x, y))
                }
                context.fill(star, with: .color(tint))
            }

            // Each layer fans farther out at the fore-edge than at the spine.
            func leaf(_ side: CGFloat, depth: CGFloat, fan: CGFloat) -> Path {
                func page(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                    point(190 + x * side, y + depth)
                }
                var path = Path()
                path.move(to: page(0, 126))
                path.addCurve(
                    to: page(132 + fan, 103), control1: page(41, 95), control2: page(91, 93))
                path.addLine(to: page(159 + fan, 175))
                path.addCurve(
                    to: page(0, 207), control1: page(107, 168), control2: page(47, 175))
                path.closeSubpath()
                return path
            }
            context.fill(
                Path(ellipseIn: CGRect(x: 34, y: 191, width: 312, height: 37)),
                with: .color((dark ? Color.black : ink).opacity(0.10)))
            let binding = dark ? teal : ink
            context.fill(
                Path(ellipseIn: CGRect(x: 171, y: 209, width: 38, height: 25)),
                with: .color(binding))
            let edge = Color(red: 0.79, green: 0.65, blue: 0.47)
            for side: CGFloat in [-1, 1] {
                func layer(_ depth: CGFloat, _ fan: CGFloat, _ color: Color) {
                    context.fill(leaf(side, depth: depth, fan: fan), with: .color(color))
                }
                layer(22, 18, binding)
                layer(17, 18, dark ? mint : teal)
                layer(14, 10, edge)
                layer(12, 10, cream)
                layer(8, 6, edge)
                layer(6, 6, cream)
                layer(2, 2, edge)
                let paper = leaf(side, depth: 0, fan: 0)
                context.fill(
                    paper,
                    with: .linearGradient(
                        Gradient(colors: [edge, cream, side < 0 ? cream : .white]),
                        startPoint: point(190, 160), endPoint: point(190 + side * 120, 160)))
                context.stroke(paper, with: .color(edge.opacity(0.55)), lineWidth: 1.2)
            }
            fold(
                coral, point(269, 177), point(286, 175), point(299, 223),
                point(288, 217), point(281, 227))
            fold(gold, point(269, 177), point(286, 175), point(288, 183))

            // Folded ridges and a snowcap frame the narrow end of the valley.
            fold(violet.opacity(0.80), point(124, 124), point(196, 72), point(251, 127))
            fold(cream.opacity(0.75), point(196, 72), point(211, 87), point(187, 102))
            fold(mint, point(174, 137), point(254, 60), point(316, 134))
            fold(teal, point(254, 60), point(316, 134), point(264, 139))
            fold(
                cream, point(231, 82), point(254, 60), point(271, 81),
                point(256, 75), point(250, 85), point(244, 78))
            let peak = point(145, 36)
            fold(mint, point(63, 132), peak, point(226, 140))
            fold(teal, peak, point(226, 140), point(132, 132))
            fold(pine, peak, point(132, 132), point(109, 137))
            fold(
                cream, point(112, 74), peak, point(143, 74), point(134, 67),
                point(121, 83), point(122, 70))
            fold(gold, peak, point(172, 71), point(155, 65), point(143, 74))
            fold(teal, point(173, 146), point(266, 95), point(319, 150))
            fold(mint, point(173, 146), point(266, 95), point(245, 137))
            fold(pine, point(54, 148), point(118, 105), point(222, 146))
            fold(mint, point(54, 148), point(118, 105), point(97, 149))
            fold(
                mint.opacity(0.86), point(92, 148), point(197, 130), point(306, 152),
                point(227, 164), point(156, 162))

            // A paper stream widens into a curling ribbon across the left page.
            var river = Path()
            river.move(to: point(195, 130))
            river.addCurve(
                to: point(151, 150), control1: point(232, 144),
                control2: point(121, 138))
            river.addCurve(
                to: point(75, 170), control1: point(190, 164),
                control2: point(112, 148))
            river.addCurve(
                to: point(167, 148), control1: point(128, 158),
                control2: point(242, 176))
            river.addCurve(
                to: point(195, 130), control1: point(152, 143),
                control2: point(249, 146))
            context.fill(
                river,
                with: .linearGradient(
                    Gradient(colors: [teal, mint, cream]), startPoint: point(82, 160),
                    endPoint: point(206, 136)))

            // Move a band of sunlight downstream, clipped to the winding river.
            var light = context
            light.clip(to: river)
            let glint = 250 - 220 * (phase / .pi).truncatingRemainder(dividingBy: 1)
            light.fill(
                river,
                with: .linearGradient(
                    Gradient(colors: [.clear, cream.opacity(0.75), .clear]),
                    startPoint: point(glint - 32, 145), endPoint: point(glint + 32, 145)))

            func fir(_ x: CGFloat, _ base: CGFloat, _ height: CGFloat) {
                func tree(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
                    let sway = sin(phase * 2 + x * 0.022) * v * v * 0.033
                    return point(x + (u + sway) * height, base - v * height)
                }
                fold(ink, tree(-0.035, 0), tree(0.035, 0), tree(0.035, 0.25), tree(-0.035, 0.25))
                for tier in 0..<3 {
                    let bottom = 0.14 + CGFloat(tier) * 0.21
                    let width = 0.29 - CGFloat(tier) * 0.055
                    let tip = tree(0, bottom + 0.44)
                    fold(ink, tree(-width, bottom), tip, tree(width, bottom))
                    let lit = x < 190 ? width : -width
                    fold(teal, tree(0, bottom), tip, tree(lit, bottom))
                }
            }
            fir(63, 149, 49)
            fir(91, 153, 79)
            fir(265, 149, 52)
            fir(295, 157, 85)
            fir(322, 158, 43)
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}
