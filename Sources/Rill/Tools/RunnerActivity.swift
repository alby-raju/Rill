import RillCore
import SwiftUI
import Synchronization

/// Every run gets its own counters. Parallel environments contribute individual
/// outcomes, and even a fast load test never queues per-sample work on MainActor.
final class RunnerActivity: Sendable {
    struct Counts: Sendable {
        var passed = 0
        var failed = 0
        var skipped = 0
        var total: Int { passed + failed + skipped }
    }

    let title: String
    let sampleCount: Int?
    let started = ProcessInfo.processInfo.systemUptime
    private let counts = Mutex(Counts())

    init(mode: String, sampleCount: Int?) {
        title =
            switch mode {
            case "Environment matrix": "Comparing environments"
            case "Load test": "Running load test"
            default: "Running collection"
            }
        self.sampleCount = sampleCount
    }

    func record(_ progress: RunProgress) {
        counts.withLock {
            switch progress.state {
            case .passed: $0.passed += 1
            case .failed: $0.failed += 1
            case .skipped: $0.skipped += 1
            case .cancelled, .notRun: break
            }
        }
    }

    var snapshot: Counts { counts.withLock { $0 } }
}

struct RunnerActivityView: View {
    let activity: RunnerActivity

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(spacing: 6) {
                RunnerFlight().frame(width: 320, height: 112)
                readout
            }
            HStack(spacing: 22) {
                RunnerFlight().frame(width: 204, height: 72)
                readout
            }
        }
        .modifier(RillArrival())
    }

    private var readout: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { _ in
            let counts = activity.snapshot
            let elapsed = ProcessInfo.processInfo.systemUptime - activity.started
            VStack(spacing: 8) {
                Text(activity.title)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                HStack(spacing: 8) {
                    Text(summary(counts.total))
                    Text("·")
                    Text("\(elapsed, specifier: "%.1f") s elapsed")
                }
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    Label("\(counts.passed) passed", systemImage: "checkmark.circle")
                        .foregroundStyle(RillPalette.accent)
                    Label("\(counts.failed) failed", systemImage: "xmark.circle")
                        .foregroundStyle(
                            counts.failed > 0 ? RillPalette.destructive : Color.secondary)
                    if counts.skipped > 0 {
                        Label("\(counts.skipped) skipped", systemImage: "forward.end")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.callout.monospacedDigit().weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Color.primary.opacity(0.05), in: Capsule())
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func summary(_ count: Int) -> String {
        // Collections may branch and retry. Only a load test has a fixed total.
        if let total = activity.sampleCount {
            return "\(count) of \(total) " + (total == 1 ? "request" : "requests")
        }
        return count == 1 ? "1 attempt complete" : "\(count.formatted()) attempts complete"
    }
}

/// A formation of folded planes rides three currents. This is an activity
/// indicator, so the motion never implies a percentage or delays the report.
private struct RunnerFlight: View {
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var opaque
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        PaperScene(period: 4.4, height: 134, playback: .activity) { context, phase in
            let mint = RillPalette.accent
            let sky = Color(nsColor: RillSyntax.sky)
            let lead = CGPoint(x: 207 + 22 * sin(phase), y: 67 - 13 * sin(phase * 2))
            if !opaque && contrast != .increased {
                context.fill(
                    Path(CGRect(x: 0, y: 0, width: 380, height: 134)),
                    with: .radialGradient(
                        Gradient(colors: [mint.opacity(0.2), .clear]), center: lead,
                        startRadius: 0, endRadius: 80))
            }
            for index in 0..<14 {
                let i = CGFloat(index)
                let t = (i * 0.618 + phase / .pi).truncatingRemainder(dividingBy: 1)
                let x = 350 - 328 * t
                let y = 10 + i * 8.8 + 4 * cos(phase + i)
                let tint = (index.isMultiple(of: 2) ? sky : mint).opacity(
                    0.65 * sin(Double.pi * Double(t)))
                if index.isMultiple(of: 4) {
                    context.paperStar(at: CGPoint(x: x, y: y), radius: 5, tint: tint)
                } else {
                    let rect = CGRect(x: x, y: y, width: 12 + i, height: 1.5)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(tint))
                }
            }
            for lane in [-1, 1, 0] {
                let drift = phase - 0.5 * CGFloat(lane)
                let point =
                    lane == 0
                    ? lead
                    : CGPoint(
                        x: 115 + 16 * sin(drift), y: 67 + 39 * CGFloat(lane) - 9 * sin(drift * 2))
                var layer = context
                let ink = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [.clear, sky, mint]), startPoint: .zero,
                    endPoint: CGPoint(x: point.x, y: 0))
                for band in -1...1 {
                    let y = point.y + 10 * CGFloat(band)
                    var trail = Path()
                    trail.move(to: CGPoint(x: 0, y: y))
                    trail.addCurve(
                        to: point, control1: CGPoint(x: 50, y: y + 13 * sin(drift)),
                        control2: CGPoint(x: point.x - 56, y: y + 15 * cos(2 * drift)))
                    layer.opacity = band == 0 ? 0.75 : 0.32
                    layer.stroke(trail, with: ink, lineWidth: band == 0 ? 2 : 1)
                }
                layer.opacity = 1
                layer.translateBy(x: point.x, y: point.y)
                layer.rotate(by: .degrees(13 - 10 * cos(2 * Double(drift))))
                let scale: CGFloat = lane == 0 ? 0.56 : 0.27
                layer.scaleBy(x: scale, y: scale)
                layer.translateBy(x: -158, y: -104)
                ChatIllustration.drawPlane(in: &layer)
            }
        }
    }
}
