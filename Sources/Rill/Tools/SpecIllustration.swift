import SwiftUI

/// A folded spec becomes a paper plane. Play the short flight once on entry.
struct SpecIllustration: View {
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    var walkthrough = false
    var loading = false
    @ViewState private var launched = false

    var body: some View {
        ZStack {
            drawing(plane: false)
            if loading {
                RillMotionCanvas(period: 2.8, playback: .activity) { context, size, phase in
                    let scale = min(size.width / 300, size.height / 174)
                    context.translateBy(
                        x: (size.width - 300 * scale) / 2, y: (size.height - 174 * scale) / 2)
                    context.scaleBy(x: scale, y: scale)
                    let y = 71 - 36 * cos(phase * 2)
                    let beam = Path(
                        roundedRect: CGRect(x: 47, y: y - 1.5, width: 105, height: 3),
                        cornerRadius: 1.5)
                    context.fill(
                        beam,
                        with: .linearGradient(
                            RillSpectrum.spectrum,
                            startPoint: CGPoint(x: 47, y: y), endPoint: CGPoint(x: 152, y: y)))
                    var trail = Path()
                    trail.move(to: CGPoint(x: 154, y: 110))
                    trail.addQuadCurve(to: CGPoint(x: 205, y: 77), control: CGPoint(x: 170, y: 54))
                    context.stroke(
                        trail, with: .color(RillPalette.accent),
                        style: StrokeStyle(
                            lineWidth: 4, lineCap: .round, dash: [3, 13],
                            dashPhase: -phase * 16 / .pi))
                    context.translateBy(x: -12 + 12 * cos(phase), y: 9 * sin(phase))
                    paint(&context, plane: true)
                }
            } else {
                drawing(plane: true)
                    .scaleEffect(launched || !walkthrough ? 1 : 0.58, anchor: .center)
                    .rotationEffect(.degrees(launched || !walkthrough ? 0 : 22))
                    .offset(
                        x: launched ? 0 : walkthrough ? -62 : -14,
                        y: launched ? 0 : walkthrough ? 38 : 9
                    )
                    .animation(
                        RillMotion.enabled(reduceMotion)
                            ? .spring(duration: 0.9, bounce: 0.23) : nil,
                        value: launched)
            }
        }
        .onAppear { launched = true }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func drawing(plane: Bool) -> some View {
        Canvas { context, size in
            let scale = min(size.width / 300, size.height / 174)
            context.translateBy(
                x: (size.width - 300 * scale) / 2, y: (size.height - 174 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            paint(&context, plane: plane)
        }
    }

    private func paint(_ context: inout GraphicsContext, plane: Bool) {
        let ink = Color(red: 0.01, green: 0.29, blue: 0.30)
        let green = Color(red: 0.02, green: 0.56, blue: 0.51)
        let mint = Color(red: 0.34, green: 0.87, blue: 0.74)
        let paper = Color(red: 1, green: 0.97, blue: 0.86)
        let gold = Color(red: 1, green: 0.71, blue: 0.34)
        let coral = Color(red: 1, green: 0.43, blue: 0.26)
        func fold(_ color: Color, _ coords: (CGFloat, CGFloat)...) {
            var path = Path()
            path.addLines(coords.map { CGPoint(x: $0.0, y: $0.1) })
            path.closeSubpath()
            context.fill(path, with: .color(color))
        }
        if plane {
            fold(gold, (177, 47), (290, 12), (226, 69))
            fold(coral, (217, 59), (290, 12), (211, 96))
            fold(ink, (211, 96), (227, 65), (238, 74))
            fold(paper, (225, 65), (290, 12), (258, 91))
            return
        }
        var flight = Path()
        flight.move(to: CGPoint(x: 112, y: 100))
        flight.addCurve(
            to: CGPoint(x: 211, y: 133), control1: CGPoint(x: 163, y: 63),
            control2: CGPoint(x: 248, y: 120))
        flight.addCurve(
            to: CGPoint(x: 201, y: 77), control1: CGPoint(x: 177, y: 157),
            control2: CGPoint(x: 154, y: 105))
        context.stroke(
            flight, with: .color(RillPalette.accent),
            style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [5, 9]))
        fold(ink, (7, 120), (93, 94), (166, 135), (80, 167))
        fold(mint, (7, 120), (58, 116), (166, 135), (72, 146))
        fold(green, (7, 120), (72, 146), (166, 135), (80, 158))
        fold(ink, (13, 42), (100, 21), (122, 124), (36, 134))
        fold(mint, (32, 27), (116, 14), (132, 123), (49, 134))
        fold(paper, (55, 9), (113, 9), (143, 39), (143, 128), (55, 128))
        fold(gold, (113, 9), (143, 39), (113, 39))
        for (row, width) in [39, 61, 48, 58].enumerated() {
            let rect = CGRect(x: 69, y: 47 + row * 15, width: width, height: 6)
            context.fill(
                Path(roundedRect: rect, cornerRadius: 3), with: .color(row == 0 ? ink : green))
        }
        guard !loading else { return }
        context.fill(
            Path(ellipseIn: CGRect(x: 108, y: 97, width: 46, height: 46)), with: .color(green))
        var check = Path()
        check.addLines([
            CGPoint(x: 120, y: 120), CGPoint(x: 128, y: 127), CGPoint(x: 142, y: 112),
        ])
        context.stroke(
            check, with: .color(paper),
            style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
    }
}
