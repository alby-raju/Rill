import SwiftUI

/// A folded map and a brass compass in the paper landscape from Home.
struct HelpMapIllustration: View {
    @SwiftUI.Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 380, size.height / 250)
            context.translateBy(
                x: (size.width - 380 * scale) / 2, y: (size.height - 250 * scale) / 2)
            context.scaleBy(x: scale, y: scale)

            let paper = Color(red: 1, green: 0.97, blue: 0.88)
            let gold = Color(red: 1, green: 0.73, blue: 0.38)
            let coral = Color(red: 1, green: 0.45, blue: 0.30)
            let mint = Color(red: 0.35, green: 0.83, blue: 0.71)
            let teal = Color(red: 0.02, green: 0.46, blue: 0.40)
            let ink = Color(red: 0.03, green: 0.26, blue: 0.28)

            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
            func fold(_ color: Color, _ points: (CGFloat, CGFloat)...) {
                var shape = Path()
                shape.addLines(points.map { point($0.0, $0.1) })
                shape.closeSubpath()
                context.fill(shape, with: .color(color))
            }
            func disc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ fill: Color) {
                context.fill(
                    Path(
                        ellipseIn: CGRect(
                            x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)),
                    with: .color(fill))
            }

            context.fill(
                Path(ellipseIn: CGRect(x: 15, y: 188, width: 348, height: 44)),
                with: .color((scheme == .dark ? Color.black : teal).opacity(0.14)))
            disc(256, 70, 54, gold)
            fold(
                teal, (18, 216), (43, 75), (138, 38), (226, 70), (307, 40), (330, 186),
                (221, 225), (126, 191))
            fold(paper, (16, 209), (43, 68), (138, 31), (126, 184))
            fold(paper, (138, 31), (226, 63), (221, 218), (126, 184))
            fold(gold.opacity(0.42), (138, 31), (226, 63), (221, 218), (126, 184))
            fold(paper, (226, 63), (307, 33), (330, 179), (221, 218))

            // A river cuts across the folds. The dashed trail ends at the pin.
            fold(
                mint, (30, 138), (74, 157), (132, 113), (177, 134), (224, 92), (312, 61),
                (314, 76), (224, 103), (183, 155), (131, 136), (76, 186), (26, 159))
            fold(
                teal.opacity(0.45), (132, 113), (177, 134), (224, 92), (224, 103), (183, 155),
                (131, 136))
            var trail = Path()
            trail.move(to: point(251, 127))
            trail.addCurve(to: point(173, 112), control1: point(205, 128), control2: point(229, 83))
            trail.addCurve(to: point(89, 111), control1: point(131, 144), control2: point(139, 73))
            context.stroke(
                trail, with: .color(ink),
                style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [7, 12]))
            disc(89, 66, 30, coral)
            fold(coral, (63, 81), (115, 81), (89, 117))
            disc(89, 66, 12, paper)

            disc(284, 163, 73, ink)
            disc(284, 156, 72, gold)
            disc(284, 156, 62, ink)
            disc(284, 156, 56, paper)
            for index in 0..<16 {
                let angle = CGFloat(index) * .pi / 8
                let length: CGFloat = index.isMultiple(of: 4) ? 39 : 46
                var tick = Path()
                tick.move(to: point(284 + 52 * cos(angle), 156 + 52 * sin(angle)))
                tick.addLine(to: point(284 + length * cos(angle), 156 + length * sin(angle)))
                context.stroke(tick, with: .color(teal), lineWidth: 3)
            }
            fold(teal, (270, 148), (298, 164), (259, 199))
            fold(ink, (270, 148), (284, 156), (259, 199))
            fold(coral, (270, 148), (298, 164), (309, 113))
            fold(gold, (270, 148), (284, 156), (309, 113))
            disc(284, 156, 8, ink)
            disc(284, 156, 4, paper)
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}
