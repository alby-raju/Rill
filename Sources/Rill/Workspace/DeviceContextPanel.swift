import RillCore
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
        .help("\(usage.detail). Each model call starts fresh.")
    }
}

struct DeviceContextPanel: View {
    @ObservedObject var chat: AgentChat
    var body: some View {
        let issue = AgentSettings.deviceIssue
        let usage = chat.usage
        RillSection(
            title: issue == nil ? "Ready on this Mac" : "Apple Intelligence unavailable",
            subtitle: issue ?? "Chat works offline. There’s no daily or monthly message quota.",
            icon: issue == nil ? "checkmark.circle" : "info.circle"
        ) {
            if issue == nil {
                if let capacity = usage?.capacity ?? AgentSettings.deviceCapacity {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text(
                                usage.map {
                                    ($0.complete ? "Last call" : "Current call") + " · " + $0.stage
                                } ?? "Model context"
                            )
                            .fontWeight(.medium)
                            Spacer()
                            if let usage {
                                Text("\(usage.used) / \(capacity) tokens").monospacedDigit()
                            } else {
                                Text("\(capacity) tokens per call").monospacedDigit()
                            }
                        }
                        if let usage {
                            ProgressView(value: usage.fraction).accessibilityLabel("Context used")
                                .tint(RillPalette.accent)
                            Text(usage.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(
                            "Each call starts fresh. Instructions, input and output share the limit. One message can use separate calls to understand it and write the reply."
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
