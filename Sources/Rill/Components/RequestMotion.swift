import SwiftUI

/// A continuous outbound sweep follows the address field without obscuring
/// its focus ring. The field and its controls keep their normal hit areas.
struct RequestActivity: View {
    let running: Bool
    let responseID: UUID?

    let focused: Bool
    let visible: Bool
    @SwiftUI.Environment(\.isEnabled) private var enabled
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        ZStack {
            if visible && enabled && contrast != .increased {
                RillMotionCanvas(period: 1.65, playback: running ? .activity : .still) {
                    context, size, phase in
                    let width = min(1000, size.width)
                    let start = width * phase / (2 * .pi)
                    let ink = GraphicsContext.Shading.linearGradient(
                        RillSpectrum.spectrum,
                        startPoint: CGPoint(x: start, y: 0),
                        endPoint: CGPoint(x: start + width, y: 0), options: .repeat)
                    let rect = CGRect(origin: .zero, size: size).insetBy(dx: 3, dy: 3)
                    let path = RoundedRectangle(cornerRadius: 23).path(in: rect)
                    context.opacity = running ? 0.94 : focused ? 0.67 : 0.39
                    context.stroke(path, with: ink, lineWidth: running ? 1.8 : 1)
                    if running && !opaque {
                        context.opacity = 0.09
                        context.stroke(path, with: ink, lineWidth: 6)
                    }
                }
                .padding(-4)
            }
            ResponseArrival(id: running ? nil : responseID, address: true)
        }
        .allowsHitTesting(false)
    }
}

/// The exchange identity changes even for a loopback response faster than a
/// single frame. Never hold a result back just to play the flight animation.
struct ResponseArrival: View {
    let id: UUID?
    var address = false
    @SwiftUI.Environment(\.appearsActive) private var active
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if active && RillMotion.enabled(reduceMotion) {
            KeyframeAnimator(initialValue: 1.0, trigger: id) { progress in
                if id != nil && progress < 1 { sweep(progress) }
            } keyframes: { _ in
                MoveKeyframe(0)
                LinearKeyframe(1, duration: RillMotion.accentDuration)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func sweep(_ progress: Double) -> some View {
        Canvas { context, size in
            let width = size.width
            let x = width * CGFloat(address ? 1 - progress : progress)
            let ink = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [
                    .clear, RillPalette.accent, Color(nsColor: RillSyntax.sky), .clear,
                ]),
                startPoint: CGPoint(x: x - width / 2, y: 0),
                endPoint: CGPoint(x: x + width / 2, y: 0))
            let bounds = CGRect(origin: .zero, size: size)
            let area = RoundedRectangle(cornerRadius: address ? 22 : 0).path(in: bounds)
            let strength = min(1, (1 - progress) * 3)
            context.opacity = strength
            if address {
                context.stroke(area, with: ink, lineWidth: 3)
            } else {
                context.fill(Path(CGRect(x: 0, y: 0, width: width, height: 3)), with: ink)
            }
            if contrast != .increased {
                context.opacity = strength * 0.085
                context.fill(area, with: ink)
            }
        }
    }
}

/// The plane banks through a current of light. Speed lines and the ribbons
/// behind the fold keep moving on long requests, with no implied percentage.
struct RequestFlight: View {
    var body: some View {
        PaperScene(period: 2.3, height: 140, playback: .activity) { context, phase in
            let x: CGFloat = 185 + 42 * sin(phase)
            let y: CGFloat = 69 - 15 * sin(2 * phase)
            let origin = CGPoint(x: x, y: y)
            let violet = Color(nsColor: RillSyntax.violet)
            context.fill(
                Path(CGRect(x: 0, y: 0, width: 380, height: 140)),
                with: .radialGradient(
                    Gradient(colors: [.cyan.opacity(0.25), violet.opacity(0.09), .clear]),
                    center: origin, startRadius: 0, endRadius: 81))

            Self.streaks(in: &context, phase: phase)
            let bank: CGFloat = 9 - 10 * cos(2 * phase)
            let bend: CGFloat = 76 - 44 * cos(2 * phase)
            let tail: CGFloat = 80 + 20 * sin(3 * phase)
            let ribbon = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [.clear, violet, .cyan, RillPalette.accent]),
                startPoint: .zero, endPoint: CGPoint(x: origin.x, y: 0))
            for index in -3...3 {
                let offset = CGFloat(index) * 6
                var path = Path()
                path.move(to: CGPoint(x: 6, y: tail + offset))
                path.addCurve(
                    to: origin, control1: CGPoint(x: 59, y: bend + offset),
                    control2: CGPoint(x: origin.x - 70, y: origin.y + offset + 12))
                context.stroke(path, with: ribbon, lineWidth: index == 0 ? 3 : 1)
            }

            context.translateBy(x: origin.x, y: origin.y)
            context.rotate(by: .degrees(Double(bank)))
            context.scaleBy(x: 0.56, y: 0.56)
            context.translateBy(x: -158, y: -104)
            ChatIllustration.drawPlane(in: &context)
        }
    }

    private static func streaks(in context: inout GraphicsContext, phase: CGFloat) {
        for index in 0..<11 {
            let i = CGFloat(index)
            let t = (i * 0.618 + phase / CGFloat.pi).truncatingRemainder(dividingBy: 1)
            let x: CGFloat = 342 - t * 336
            let y: CGFloat = 12 + 11 * i + 4 * sin(phase + i)
            let tint = RillSpectrum.accents[index % RillSpectrum.accents.count]
            let length: CGFloat = index.isMultiple(of: 2) ? 32 : 16
            let streak = CGRect(x: x, y: y, width: length, height: 2)
            let opacity = 0.65 * sin(Double.pi * Double(t))
            context.fill(
                Path(roundedRect: streak, cornerRadius: 1), with: .color(tint.opacity(opacity)))
        }
    }
}
