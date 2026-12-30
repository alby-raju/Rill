import RillCore
import RillProviders
import SwiftUI

extension DeviceTokenUsage {
    var stage: String {
        switch purpose {
        case .intent: "Intent"
        case .answer: "Answer"
        case .edit: "Edit"
        case .draft: "Draft"
        }
    }
    var fraction: Double { min(1, Double(used) / Double(max(1, capacity))) }
    var remaining: Int { max(0, capacity - used) }
    var detail: String {
        if let input { return "\(input.formatted()) input · \((used - input).formatted()) output" }
        return "Includes instructions, input and output"
    }
}

struct DeviceTokenMeter: View {
    let usage: DeviceTokenUsage
    var body: some View {
        HStack(spacing: 7) {
            ProgressView(value: usage.fraction).accessibilityLabel("Context used")
                .tint(RillPalette.accent)
                .frame(width: 46)
            Text("\(usage.stage) · \(usage.used) / \(usage.capacity) tokens")
                .monospacedDigit().lineLimit(1)
        }
        .accessibilityElement(children: .combine)
        .help(
            "\(usage.detail). \(usage.remaining.formatted()) tokens left in this call. Each model call starts fresh."
        )
    }
}

struct DeviceContextPanel: View {
    @ObservedObject var chat: AgentChat
    var body: some View {
        #if DEBUG
            // Exercise the full token panel without running inference or requiring a device model.
            let issue = RillPreview.showingDeviceUsage ? nil : AgentSettings.deviceIssue
            let usage =
                RillPreview.showingDeviceUsage ? DeviceTokenUsage.settingsFixture : chat.usage
        #else
            let issue = AgentSettings.deviceIssue
            let usage = chat.usage
        #endif
        RillSection(
            title: issue == nil ? "Ready on this Mac" : "Apple Intelligence unavailable",
            subtitle: issue ?? "The on-device model works offline.",
            icon: issue == nil ? "cpu" : "info.circle"
        ) {
            if issue == nil {
                if let capacity = usage?.capacity ?? AgentSettings.deviceCapacity {
                    VStack(alignment: .leading, spacing: 7) {
                        Divider()
                        HStack(spacing: 10) {
                            Image(systemName: "gauge.with.dots.needle.50percent")
                                .foregroundStyle(RillPalette.info).frame(width: 20)
                                .accessibilityHidden(true)
                            Text(
                                usage.map {
                                    ($0.complete ? "Last call" : "Current call") + " · " + $0.stage
                                } ?? "Model context"
                            )
                            .fontWeight(.medium)
                            Spacer()
                            HStack(spacing: 6) {
                                Text(
                                    usage.map { "\($0.used.formatted()) / \(capacity.formatted())" }
                                        ?? capacity.formatted()
                                )
                                .font(.system(.body, design: .monospaced).weight(.medium))
                                .foregroundStyle(RillPalette.accent)
                                Text(usage == nil ? "tokens per call" : "tokens").foregroundStyle(
                                    .secondary)
                            }
                        }.accessibilityElement(children: .combine)
                        if let usage {
                            HStack(spacing: 12) {
                                ProgressView(value: usage.fraction).accessibilityLabel(
                                    "Context used"
                                )
                                .tint(RillPalette.accent)
                                .accessibilityValue(
                                    "\(usage.remaining.formatted()) tokens remaining")
                                Text(usage.detail).font(.caption.monospacedDigit()).foregroundStyle(
                                    .secondary)
                                Text("\(usage.remaining.formatted()) left")
                                    .font(.caption.monospacedDigit().weight(.medium))
                                    .fixedSize()
                            }
                        }
                        Text(
                            "Each call starts fresh. Instructions, input and output share the limit. Rill may use separate calls to understand a message and reply."
                        )
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.font(.callout)
                } else {
                    Text(
                        "Each model call starts fresh. Token counts are unavailable on this version."
                    )
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
