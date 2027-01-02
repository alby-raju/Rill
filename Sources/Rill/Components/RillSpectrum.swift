import SwiftUI

enum RillSpectrum {
    /// Keep the spectrum on fine outlines and artwork, away from control fills and text.
    static let colors = [
        Color(red: 0.32, green: 0.87, blue: 0.73),
        Color(red: 0.32, green: 0.77, blue: 0.94),
        Color(red: 0.53, green: 0.57, blue: 0.98),
        Color(red: 0.76, green: 0.55, blue: 0.96),
        Color(red: 0.96, green: 0.55, blue: 0.72),
        Color(red: 1, green: 0.73, blue: 0.44),
    ]

    /// Controls use the same appearance-aware inks as the workbench.
    static let accents = [
        RillPalette.accent, Color(nsColor: RillSyntax.sky), Color(nsColor: RillSyntax.violet),
    ]
    static let gradient = LinearGradient(
        colors: accents, startPoint: .topLeading, endPoint: .bottomTrailing)
    private static let calm = Gradient(colors: accents + [accents[0]])
    static let spectrum = Gradient(colors: colors + [colors[0]])

    static func light(size: CGSize, phase: CGFloat, colorful: Bool) -> GraphicsContext.Shading {
        // Offset by one complete gradient per cycle so the loop has no seam.
        let fraction = phase / (2 * .pi)
        let start = CGPoint(x: -size.width * fraction, y: -size.height * fraction)
        let end = CGPoint(x: start.x + size.width, y: start.y + size.height)
        return .linearGradient(
            colorful ? spectrum : calm, startPoint: start, endPoint: end, options: .repeat)
    }

    enum Intensity { case quiet, standard, bright, action, activation }
}

/// Reserve a soft halo for enabling AI and for the assistant while it works.
private struct SpectrumEdge: View {
    let radius: CGFloat
    let intensity: RillSpectrum.Intensity
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if contrast == .increased {
            shape.strokeBorder(Color.primary, lineWidth: 1.5)
        } else if intensity == .quiet {
            RillOutline(shape: shape)
        } else {
            let busy = intensity == .bright
            let activation = intensity == .activation
            let action = intensity == .action || activation
            let line: CGFloat = busy || activation ? 1.5 : action ? 1.35 : 1
            let halo: CGFloat = activation && !opaque ? 7 : 0
            RillMotionCanvas(
                period: action ? 3.8 : busy ? 4.2 : 5.4, playback: busy ? .activity : .once
            ) { context, size, phase in
                let bounds = CGRect(origin: .zero, size: size).insetBy(dx: halo, dy: halo)
                let edge = shape.inset(by: line / 2).path(in: bounds)
                let ink = RillSpectrum.light(size: size, phase: phase, colorful: busy || action)
                if (busy || activation) && !opaque {
                    for width: CGFloat in activation ? [4, 8, 12] : [4, 10, 18] {
                        context.opacity = (activation ? 0.55 : 0.34) / width
                        context.stroke(edge, with: ink, lineWidth: width)
                    }
                }
                context.opacity = action ? 0.9 : busy ? 0.85 : 0.55
                context.stroke(edge, with: ink, lineWidth: line)
            }
            // Leave layout and hit testing at the button's actual size.
            .padding(-halo)
        }
    }
}

extension View {
    func rillSpectrum(radius: CGFloat, intensity: RillSpectrum.Intensity) -> some View {
        overlay {
            SpectrumEdge(radius: radius, intensity: intensity)
                .accessibilityHidden(true).allowsHitTesting(false)
        }
    }
}

struct AskRillActionStyle: ButtonStyle {
    private let size: RillControlSize
    private let edge: RillSpectrum.Intensity

    static var activation: Self { Self(size: .standard, edge: .activation) }
    static var compactActivation: Self { Self(size: .compact, edge: .activation) }
    static func launcher(chatVisible: Bool) -> Self {
        Self(size: .send, edge: chatVisible ? .quiet : .action)
    }

    @SwiftUI.Environment(\.isEnabled) private var enabled
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let radius = size.height / 2
        let moves = enabled && RillMotion.enabled(reduceMotion)
        configuration.label
            .font(size == .send ? .headline : .callout.weight(.semibold))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, size.inset)
            .frame(minWidth: size == .send ? 108 : nil, minHeight: size.height)
            .background(RillPalette.assistant, in: Capsule())
            .rillSpectrum(radius: radius, intensity: enabled ? edge : .quiet)
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.42)
            .scaleEffect(moves && configuration.isPressed ? 0.98 : 1)
            .overlay {
                Capsule().fill(Color.primary.opacity(enabled && hovering ? 0.045 : 0))
                    .allowsHitTesting(false)
            }
            .animation(
                RillMotion.press(configuration.isPressed, reduceMotion: reduceMotion),
                value: configuration.isPressed
            )
            .animation(RillMotion.transition(reduceMotion), value: hovering)
            .onHover { hovering = $0 }
    }
}
