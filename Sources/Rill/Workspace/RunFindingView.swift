import RillCore
import SwiftUI

/// Summarize the executed revision. A newer draft is never consulted for this view.
struct RunFindingView: View {
    let finding: RunFinding
    let evidence: AttemptEvidence?
    var scale: Double = 1
    var inline = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !inline {
                Label("Run evidence", systemImage: "list.bullet.clipboard")
                    .font(.callout.weight(.semibold))
            }
            Text(finding.summary)
                .font(scale == 1 ? .callout : .system(size: 12 * scale))
                .fixedSize(horizontal: false, vertical: true)
            if let evidence {
                if inline {
                    observations(evidence)
                } else {
                    DisclosureGroup("Attempt \(evidence.id.uuidString.prefix(8))") {
                        observations(evidence)
                    }
                    .font(scale == 1 ? .caption : .system(size: 11 * scale))
                }
            }
        }
        .textSelection(.enabled)
        .accessibilityElement(children: .contain)
        .padding(.vertical, 6)
    }

    private func observations(_ evidence: AttemptEvidence) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(evidence.rules.indices, id: \.self) { index in
                let rule = evidence.rules[index]
                let kind = rule.label
                let reference = rule.id.map { " · " + $0.uuidString.prefix(8) } ?? ""
                Label(
                    "Check \(index + 1) · \(kind)\(reference)",
                    systemImage: rule.passed ? "checkmark.circle" : "xmark.circle"
                )
                .accessibilityValue(rule.passed ? "Passed" : "Failed")
            }
            ForEach(evidence.captures, id: \.id) { capture in
                let action =
                    switch capture.decision {
                    case .committed: "committed to run"
                    case .notCommitted: "not committed"
                    case .skippedAfterFailedCheck: "skipped after a failed check"
                    }
                Text(
                    "Capture \(capture.id.uuidString.prefix(8)) · binding \(capture.slot) · \(action)"
                )
            }
            ForEach(evidence.reads, id: \.slot) { read in
                Text("Read binding \(read.slot) · \(read.origin.rawValue)")
            }
            Text("Input identifiers apply only to this run. Values are omitted.")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
        .font(scale == 1 ? .caption : .system(size: 11 * scale))
    }
}
