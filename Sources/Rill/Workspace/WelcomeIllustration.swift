import SwiftUI

/// A paper boat on a stream. The illustration scales as a unit and never sits behind text.
struct WelcomeIllustration: View {
    @SwiftUI.Environment(\.colorScheme) private var scheme

    var body: some View {
        PaperScene(period: 6) { context, phase in
            let dark = scheme == .dark
            let amber = Color(red: 1, green: 0.68, blue: 0.38)
            let peach = Color(red: 1, green: 0.48, blue: 0.29)
            let teal = Color(red: 0.02, green: 0.46, blue: 0.40)
            let mint = Color(red: 0.35, green: 0.83, blue: 0.71)
            let ink = Color(red: 0.03, green: 0.26, blue: 0.28)
            let water = dark ? mint : teal

            let sunCenter = CGPoint(x: 267, y: 68 + 11 * cos(phase))
            let sun = Path(
                ellipseIn: CGRect(x: sunCenter.x - 47, y: sunCenter.y - 47, width: 94, height: 94))
            context.fill(
                Path(CGRect(x: 0, y: 0, width: 380, height: 250)),
                with: .radialGradient(
                    Gradient(colors: [amber.opacity(0.28), amber.opacity(0)]),
                    center: sunCenter, startRadius: 37, endRadius: sunCenter.y))
            context.fill(
                sun,
                with: .linearGradient(
                    Gradient(colors: [amber, peach]),
                    startPoint: CGPoint(x: 267, y: 18), endPoint: CGPoint(x: 267, y: 105)))
            for (x, y, width) in [(151.0, 36.0, 18.0), (177, 51, 12), (115, 56, 10)] {
                let x = x + 54 * sin(phase)
                let y = y + 10 * sin(2 * phase + width)
                let tip = 8 * sin(phase * 7 + width)
                var bird = Path()
                bird.move(to: CGPoint(x: x - width, y: y + tip))
                bird.addQuadCurve(
                    to: CGPoint(x: x, y: y + 6), control: CGPoint(x: x - 6, y: y - 2))
                bird.addQuadCurve(
                    to: CGPoint(x: x + width, y: y - 4 + tip), control: CGPoint(x: x + 3, y: y - 4))
                context.stroke(
                    bird, with: .color(water),
                    style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            }

            // Nested curves echo the three waves in the Home button.
            for layer in 0..<3 {
                let swell = phase * 2 + CGFloat(layer)
                let offset = CGFloat(layer) * 25 + 10 * sin(swell)
                let crest = 28 * cos(swell)
                var bank = Path()
                bank.move(to: CGPoint(x: 6, y: 124 + offset))
                bank.addCurve(
                    to: CGPoint(x: 192, y: 99 + offset),
                    control1: CGPoint(x: 83 + crest, y: 40 + offset),
                    control2: CGPoint(x: 119, y: 142 + offset - crest))
                bank.addCurve(
                    to: CGPoint(x: 374, y: 82 + offset),
                    control1: CGPoint(x: 270, y: 48 + offset + crest),
                    control2: CGPoint(x: 300 + crest, y: 117 + offset))
                bank.addCurve(
                    to: CGPoint(x: 6, y: 124 + offset),
                    control1: CGPoint(x: 320, y: 177 + offset),
                    control2: CGPoint(x: 86, y: 194 + offset))
                let shade = [mint, water, teal][layer]
                context.fill(
                    bank,
                    with: .linearGradient(
                        Gradient(colors: [
                            shade.opacity(0.12), shade.opacity(0.60), shade.opacity(0.16),
                        ]),
                        startPoint: .zero, endPoint: CGPoint(x: 368, y: 100)))
            }

            let glint = 190 + 133 * cos(phase * 2)
            for index in 0..<11 {
                let y = 157 + CGFloat(index) * 7 + 8 * sin(3 * phase - CGFloat(index) * 0.44)
                let width = CGFloat(162 - index * 10)
                var wave = Path()
                wave.move(to: CGPoint(x: 190 - width, y: y))
                wave.addCurve(
                    to: CGPoint(x: 190 + width, y: y - 18),
                    control1: CGPoint(x: 124, y: y + 40), control2: CGPoint(x: 260, y: y - 47))
                let opacity = 0.7 - Double(index) * 0.055
                let shade = water.opacity(opacity)
                let x = glint + 15 * cos(phase * 4 + CGFloat(index))
                context.stroke(
                    wave,
                    with: .linearGradient(
                        Gradient(colors: [shade, mint, amber.opacity(opacity), shade]),
                        startPoint: CGPoint(x: x - 32, y: y), endPoint: CGPoint(x: x + 32, y: y)),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }

            // Pitch about the hull at the waterline.
            context.translateBy(
                x: 186 + 28 * sin(phase),
                y: 156 + 11 * sin(phase * 2 + 1))
            context.rotate(by: .degrees(8 * sin(phase * 2)))
            context.translateBy(x: -186, y: -156)
            func fold(_ color: Color, _ points: [(CGFloat, CGFloat)]) {
                var facet = Path()
                facet.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
                facet.closeSubpath()
                context.fill(facet, with: .color(color))
            }
            let paper = Color(red: 1, green: 0.97, blue: 0.88)
            fold(ink, [(97, 119), (177, 108), (275, 101), (186, 167)])
            fold(paper, [(134, 144), (181, 72), (236, 130), (181, 163)])
            fold(amber, [(181, 72), (236, 130), (186, 156)])
            fold(peach, [(97, 119), (187, 142), (188, 177), (139, 169)])
            fold(paper, [(97, 119), (187, 142), (139, 169)])
            fold(ink, [(275, 101), (233, 163), (188, 177), (187, 142)])
            fold(teal, [(275, 101), (233, 163), (187, 142)])
        }
    }
}
