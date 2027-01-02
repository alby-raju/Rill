import SwiftUI

/// Redraw the artwork only. Decorative scenes play one seamless cycle,
/// then drop the timeline entirely. Only an outstanding operation can loop.
struct RillMotionCanvas: View {
    enum Playback { case still, once, activity }

    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.Environment(\.appearsActive) private var active
    @SwiftUI.Environment(\.isEnabled) private var enabled
    @ViewState private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @ViewState private var started: Date?
    var period: TimeInterval
    var playback: Playback = .once
    let paint: (inout GraphicsContext, CGSize, CGFloat) -> Void

    var body: some View {
        let moving = active && enabled && RillMotion.enabled(reduceMotion) && !lowPower
        Group {
            if moving && playback == .activity {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
                    let seconds = tick.date.timeIntervalSinceReferenceDate
                    artwork(seconds.truncatingRemainder(dividingBy: period) / period)
                }
            } else if moving && playback == .once, let started {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
                    artwork(min(1, max(0, tick.date.timeIntervalSince(started) / period)))
                }
            } else {
                artwork(0)
            }
        }
        .task {
            guard moving, playback == .once else { return }
            started = .now
            defer { started = nil }
            try? await Task.sleep(for: .seconds(period))
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) {
            _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func artwork(_ fraction: Double) -> some View {
        Canvas { context, size in
            paint(&context, size, fraction * 2 * .pi)
        }
    }
}

/// Animate the panel or newest message inside its final frame. In particular,
/// inserting a turn must not change the geometry of any review controls.
struct RillArrival: ViewModifier {
    var panel = false
    var enabled = true
    var anchor: UnitPoint = .bottomTrailing
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var arrived = false

    func body(content: Content) -> some View {
        let entering = enabled && RillMotion.enabled(reduceMotion) && !arrived
        content
            .opacity(entering ? 0.75 : 1)
            .scaleEffect(entering && panel ? 0.97 : 1, anchor: anchor)
            .offset(y: entering ? (panel ? 9 : 4) : 0)
            .onAppear {
                let motion =
                    panel ? RillMotion.panel(reduceMotion) : RillMotion.transition(reduceMotion)
                withAnimation(entering ? motion : nil) {
                    arrived = true
                }
            }
    }
}

/// A short acknowledgement inside a control that stays on screen after a
/// choice. Never animate the previous value or hold a menu open for feedback.
struct RillChoiceFeedback<Value: Equatable>: View {
    let value: Value
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.Environment(\.appearsActive) private var active
    @SwiftUI.Environment(\.rillControlAccent) private var accent

    var body: some View {
        if active && RillMotion.enabled(reduceMotion) {
            KeyframeAnimator(initialValue: 0.0, trigger: value) { amount in
                if amount > 0 {
                    Capsule().fill(accent.opacity(0.15 * amount))
                        .scaleEffect(x: 0.94 + 0.06 * amount, y: 1)
                }
            } keyframes: { _ in
                CubicKeyframe(1, duration: RillMotion.accentDuration / 4)
                CubicKeyframe(0, duration: RillMotion.accentDuration * 3 / 4)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Soft, overlapping waves for a pending turn. The endpoints stay pinned
/// while each crest travels and changes height at its own pace.
struct ThinkingWave: View {
    @SwiftUI.Environment(\.colorScheme) private var scheme
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var opaque
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let dark = scheme == .dark
        let glow = !opaque && contrast != .increased
        let colors =
            dark
            ? RillSpectrum.colors
            : [Color.teal, .blue, .indigo, .purple, .pink, .orange]
        RillMotionCanvas(period: 4.8, playback: .activity) { context, size, phase in
            let mid = size.height / 2
            if dark && glow { context.blendMode = .plusLighter }
            for layer in 0..<3 {
                let offset = CGFloat(layer) * 2 * .pi / 3
                let travel = phase * (layer == 1 ? -2 : 2) + offset
                let height = mid * (0.60 + 0.23 * sin(phase * 3 + offset))
                let ink = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [
                        .clear, colors[layer], colors[layer + 2], colors[layer + 3], .clear,
                    ]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
                var wave = Path()
                wave.move(to: CGPoint(x: 0, y: mid))
                for sample in 1...48 {
                    let t = CGFloat(sample) / 48
                    let envelope = sin(.pi * t)
                    let bend = 0.65 * sin(phase + offset + 2 * .pi * t)
                    let crest = sin(3 * .pi * t - travel + bend)
                    wave.addLine(
                        to: CGPoint(
                            x: size.width * t, y: mid + height * envelope * envelope * crest))
                }
                if glow {
                    context.opacity = dark ? 0.10 : 0.08
                    context.stroke(wave, with: ink, lineWidth: 4)
                    context.opacity = 0.21
                    context.stroke(wave, with: ink, lineWidth: 2.2)
                }
                context.opacity = glow ? 0.9 : 1
                context.stroke(wave, with: ink, lineWidth: glow ? 1.15 : 1.5)
            }
        }
        .frame(width: 44, height: 16)
    }
}

/// The wave travels through the frame instead of only changing amplitude.
/// Layers converge at each edge, so it also works behind narrow tool icons.
struct RillWaveform: View {
    var spectrum = true

    var body: some View {
        let colors = spectrum ? RillSpectrum.colors : [RillPalette.accent, .cyan, .indigo]
        RillMotionCanvas(period: 3.6) { context, size, phase in
            let ink = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [.clear] + colors + [.clear]), startPoint: .zero,
                endPoint: CGPoint(x: size.width, y: 0))
            let mid = size.height / 2
            for band in -5...5 {
                let k = CGFloat(band) / 5
                let shift = phase * 2 + k * 1.4
                let reach = mid * (0.73 + 0.2 * cos(phase + k * 3))
                var path = Path()
                path.move(to: CGPoint(x: 0, y: mid))
                for sample in 1...64 {
                    let t = CGFloat(sample) / 64
                    let wave = sin(t * 4 * .pi - shift)
                    let detail = cos(t * 6 * .pi + phase + k)
                    let y = mid + reach * sin(.pi * t) * (0.76 * wave + 0.24 * detail)
                    path.addLine(to: CGPoint(x: size.width * t, y: y))
                }
                context.opacity = 0.92 - abs(k) * 0.6
                context.stroke(path, with: ink, lineWidth: band == 0 ? 2 : 0.9)
            }
        }
    }
}

struct AgentWave: View {
    var body: some View {
        ZStack {
            RillWaveform()
            Image(systemName: "sparkles")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(RillSpectrum.gradient)
                .frame(width: 28, height: 28)
                .background(RillPalette.canvas, in: Circle())
                .overlay(Circle().strokeBorder(RillSpectrum.gradient.opacity(0.55)))
                .shadow(color: .indigo.opacity(0.18), radius: 5)
        }
        .accessibilityHidden(true)
    }
}
