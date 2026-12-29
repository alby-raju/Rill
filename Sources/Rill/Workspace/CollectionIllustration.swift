import SwiftUI

/// A folded-paper lighthouse above the same water as the Home screen's boat.
struct CollectionIllustration: View {
    @SwiftUI.Environment(\.colorScheme) private var scheme

    private let cream = Color(red: 1, green: 0.97, blue: 0.86)
    private let gold = Color(red: 1, green: 0.77, blue: 0.44)
    private let coral = Color(red: 1, green: 0.47, blue: 0.28)
    private let rust = Color(red: 0.84, green: 0.28, blue: 0.19)
    private let mint = Color(red: 0.35, green: 0.83, blue: 0.71)
    private let teal = Color(red: 0.02, green: 0.46, blue: 0.40)
    private let ink = Color(red: 0.03, green: 0.26, blue: 0.28)

    var body: some View {
        PaperScene(period: 5.6) { context, phase in
            let water = scheme == .dark ? mint : teal

            let sunset = CGPoint(x: 218, y: 61 + 10 * cos(phase))
            context.fill(
                Path(ellipseIn: CGRect(origin: sunset, size: CGSize(width: 104, height: 104))),
                with: .linearGradient(
                    Gradient(colors: [gold, coral]),
                    startPoint: CGPoint(x: 270, y: 61), endPoint: CGPoint(x: 270, y: 144)))
            // As the beacon turns toward us the beam shortens to a flare.
            let direction = cos(phase)
            let reach = direction * (170 + 38 * direction)
            let lantern = CGPoint(x: 148, y: 54)
            if abs(reach) > 1 {
                let x = lantern.x + reach
                let y = 80 + 17 * sin(phase)
                let spread = 35 * abs(direction)
                var beam = Path()
                beam.addLines([lantern, CGPoint(x: x, y: y - spread), CGPoint(x: x, y: y + spread)])
                context.fill(
                    beam,
                    with: .linearGradient(
                        Gradient(colors: [cream, gold.opacity(0.65), gold.opacity(0)]),
                        startPoint: lantern, endPoint: CGPoint(x: x, y: lantern.y)))
            }

            for (x, y, span) in [(78.0, 51.0, 19.0), (47, 74, 12)] {
                let x = x + 24 * sin(phase)
                let y = y + 11 * sin(phase * 2 + span)
                let tip = 7 * sin(phase * 7 + span)
                var bird = Path()
                bird.move(to: CGPoint(x: x - span, y: y - 4 + tip))
                bird.addQuadCurve(
                    to: CGPoint(x: x, y: y + 4), control: CGPoint(x: x - 5, y: y - 4))
                bird.addQuadCurve(
                    to: CGPoint(x: x + span, y: y + tip), control: CGPoint(x: x + 7, y: y - 3))
                context.stroke(
                    bird, with: .color(water), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            }

            // Swells behind the headland, with a few slivers of reflected sunset.
            for layer in 0..<2 {
                let offset = CGFloat(layer * 21) + 12 * sin(phase * 2 + CGFloat(layer))
                var swell = Path()
                swell.move(to: CGPoint(x: 6, y: 147 + offset))
                swell.addCurve(
                    to: CGPoint(x: 199, y: 109 + offset),
                    control1: CGPoint(x: 77, y: 144 + offset),
                    control2: CGPoint(x: 80, y: 78 + offset))
                swell.addCurve(
                    to: CGPoint(x: 374, y: 103 + offset),
                    control1: CGPoint(x: 278, y: 134 + offset),
                    control2: CGPoint(x: 291, y: 138 + offset))
                swell.addCurve(
                    to: CGPoint(x: 6, y: 147 + offset),
                    control1: CGPoint(x: 293, y: 205 + offset),
                    control2: CGPoint(x: 104, y: 212 + offset))
                let shade = layer == 0 ? mint : teal
                context.fill(
                    swell,
                    with: .linearGradient(
                        Gradient(colors: [
                            shade.opacity(0.12), shade.opacity(0.72), shade.opacity(0.22),
                        ]),
                        startPoint: .zero, endPoint: CGPoint(x: 374, y: 100)))
            }

            func fold(_ color: Color, _ points: [(CGFloat, CGFloat)]) {
                var path = Path()
                path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
                path.closeSubpath()
                context.fill(path, with: .color(color))
            }
            let horizon = context.transform
            context.translateBy(x: 13 * sin(phase * 3), y: 6 * sin(phase * 2))
            fold(cream, [(228, 130), (313, 128), (262, 133)])
            fold(gold, [(253, 138), (293, 136), (277, 140)])
            fold(cream, [(235, 147), (271, 144), (258, 148)])
            context.transform = horizon

            // A lower outcrop catches the last sunlight on its western edge.
            fold(ink, [(258, 171), (299, 149), (320, 154), (348, 167), (312, 179)])
            fold(teal, [(258, 171), (299, 149), (312, 179)])
            fold(mint, [(299, 149), (320, 154), (306, 161)])

            // The tower's vertical crease continues through the painted stripe.
            fold(cream, [(126, 72), (170, 72), (185, 160), (110, 160)])
            fold(gold, [(126, 72), (148, 77), (148, 160), (110, 160)])
            fold(coral, [(122, 94), (148, 100), (174, 94), (178, 119), (148, 126), (117, 119)])
            fold(rust, [(122, 94), (148, 100), (148, 126), (117, 119)])
            fold(ink, [(128, 135), (139, 137), (139, 157), (126, 154)])
            fold(ink, [(156, 83), (163, 82), (164, 91), (156, 93)])

            // Lantern, gallery and folded roof.
            fold(ink, [(128, 42), (168, 42), (168, 68), (128, 68)])
            fold(gold, [(133, 45), (163, 45), (163, 64), (133, 64)])
            fold(cream, [(133, 64), (146, 45), (163, 45), (152, 64)])
            fold(ink, [(111, 64), (185, 64), (170, 76), (126, 76)])
            fold(teal, [(111, 64), (185, 64), (148, 71)])
            fold(ink, [(146, 10), (150, 10), (151, 27), (145, 27)])
            fold(rust, [(115, 43), (148, 20), (181, 43)])
            fold(coral, [(148, 20), (181, 43), (156, 43)])
            fold(gold, [(148, 20), (181, 43), (168, 43)])
            let flare = max(0, sin(phase))
            context.fill(
                Path(ellipseIn: CGRect(x: 95, y: 1, width: 106, height: 106)),
                with: .radialGradient(
                    Gradient(colors: [gold, gold.opacity(0)]),
                    center: lantern, startRadius: 2, endRadius: 17 + 36 * flare))
            context.paperStar(at: lantern, radius: 8 + 18 * flare, tint: cream)

            // The crags overlap the foot of the tower and dip below the foreground current.
            fold(
                ink,
                [
                    (39, 180), (100, 144), (140, 153), (185, 142), (212, 160), (255, 186),
                    (161, 201), (92, 193),
                ])
            fold(teal, [(39, 180), (100, 144), (86, 188)])
            fold(mint, [(100, 144), (140, 153), (93, 166)])
            fold(teal, [(93, 166), (140, 153), (161, 201)])
            fold(teal, [(161, 201), (185, 142), (212, 160)])
            fold(mint, [(185, 142), (212, 160), (175, 164)])
            fold(teal, [(212, 160), (255, 186), (224, 181)])

            context.translateBy(x: 0, y: 7 * sin(phase * 2))
            var current = Path()
            current.move(to: CGPoint(x: 7, y: 163))
            current.addCurve(
                to: CGPoint(x: 198, y: 182), control1: CGPoint(x: 63, y: 206),
                control2: CGPoint(x: 135, y: 162))
            current.addCurve(
                to: CGPoint(x: 373, y: 142), control1: CGPoint(x: 289, y: 211),
                control2: CGPoint(x: 327, y: 161))
            current.addCurve(
                to: CGPoint(x: 7, y: 163), control1: CGPoint(x: 282, y: 247),
                control2: CGPoint(x: 80, y: 246))
            context.fill(
                current,
                with: .linearGradient(
                    Gradient(colors: [mint.opacity(0.34), teal, mint.opacity(0.44)]),
                    startPoint: CGPoint(x: 10, y: 163), endPoint: CGPoint(x: 363, y: 187)))
            for index in 0..<8 {
                let y = CGFloat(183 + index * 6) + 6 * sin(phase * 3 - CGFloat(index) * 0.5)
                let inset = CGFloat(index * 17)
                var ripple = Path()
                ripple.move(to: CGPoint(x: 26 + inset, y: y))
                ripple.addCurve(
                    to: CGPoint(x: 355 - inset, y: y - 16),
                    control1: CGPoint(x: 116 + inset * 0.5, y: y + 30),
                    control2: CGPoint(x: 265 - inset * 0.5, y: y - 18))
                let shade = index < 3 ? mint : water
                context.stroke(
                    ripple, with: .color(shade.opacity(0.82 - Double(index) * 0.09)),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
        }
    }
}
