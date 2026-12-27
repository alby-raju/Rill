import RillCore
import SwiftUI

struct AgentReviewView: View {
    let run: AgentRun
    let edit: () -> Void
    let approve: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(
                run.intent.kind == .load ? "Review load test" : "Review requests",
                systemImage: "checkmark.shield"
            )
            .font(.headline).foregroundStyle(RillPalette.accent)
            Text(run.origin).font(.system(.title3, design: .monospaced)).bold()
                .textSelection(.enabled)
            Text(
                "\(run.total) total · \(run.intent.count) per step · up to \(run.intent.concurrency) at once"
            )
            .monospacedDigit()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(run.steps.indices, id: \.self) { index in
                        Text("\(index + 1)   \(run.steps[index])")
                            .font(.system(.callout, design: .monospaced))
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: min(104, CGFloat(run.steps.count) * 23))
            Divider()
            Text(
                run.usesCredentials
                    ? "Credentials detected. Confirm this server may receive them and all request data."
                    : "Check this destination is authorized to receive all headers, parameters and bodies. Requests can change data."
            )
            .font(.callout).foregroundStyle(
                run.usesCredentials ? RillPalette.destructive : Color.secondary)
            HStack {
                Button("Edit", action: edit)
                Spacer()
                Button("Approve & Run", systemImage: "play.fill", action: approve)
                    .buttonStyle(.borderedProminent)
            }
        }.padding(18).background(
            RillPalette.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 16)
        )
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(RillPalette.accent.opacity(0.34)))
    }
}

struct AgentMessageView: View {
    let message: AgentChat.Message

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if message.fromUser {
                Spacer(minLength: 48)
                Text(message.text).padding(12)
                    .background(
                        RillPalette.info.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
            } else {
                Image(systemName: message.error ? "exclamationmark.circle" : "sparkles")
                    .foregroundStyle(message.error ? RillPalette.destructive : RillPalette.accent)
                if let receipt = message.receipt {
                    results(receipt)
                } else {
                    Text(message.text)
                    Spacer()
                }
            }
        }.textSelection(.enabled)
    }

    private func results(_ receipt: AgentReceipt) -> some View {
        let issues = receipt.failed > 0 || receipt.cancelled
        let status =
            receipt.cancelled
            ? "Run stopped" : issues ? "Run completed with failures" : "All requests passed"
        let codes = receipt.statuses.keys.sorted().map {
            "HTTP \($0) × \(receipt.statuses[$0] ?? 0)"
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text(status).font(.headline).foregroundStyle(
                issues ? RillPalette.destructive : RillPalette.accent)
            Text(message.text).font(.callout).foregroundStyle(.secondary)
            HStack {
                stat("Passed", String(receipt.passed), RillPalette.accent)
                stat(
                    "Failed", String(receipt.failed),
                    receipt.failed > 0 ? RillPalette.destructive : .primary)
                stat("Elapsed", String(format: "%.2f s", receipt.duration))
                stat("p95 latency", receipt.p95.map { String(format: "%.1f ms", $0 * 1000) } ?? "—")
            }
            Text(
                "\(receipt.passed + receipt.failed) of \(receipt.total) completed · \(receipt.checkCount) checks · \(receipt.failedChecks) failed"
            )
            if !codes.isEmpty {
                Text(codes.joined(separator: "   ·   ")).font(.callout.monospaced())
            }
            ForEach(receipt.issues, id: \.self) { issue in
                Text(issue).foregroundStyle(RillPalette.destructive)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stat(_ label: String, _ value: String, _ color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(color)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
            .background(RillPalette.info.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}
