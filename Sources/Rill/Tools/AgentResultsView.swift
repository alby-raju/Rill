import RillCore
import SwiftUI

struct AgentReviewView: View {
    let run: AgentRun
    let configuration: AgentRunConfiguration?
    let collection: AgentChatTarget?
    let hasEditablePrompt: Bool
    let edit: () -> Void
    let approve: () -> Void
    private var heading: String {
        if run.intent.kind == .load { return "Review load test" }
        if let collection {
            let label = collection.allCollections ? "Review collections" : "Review collection"
            return label + (run.total == 1 ? " · 1 request" : " · \(run.total) requests")
        }
        return run.total == 1 ? "Review request" : "Review \(run.total) requests"
    }

    private var caution: String {
        if collection != nil {
            return run.usesCredentials
                ? "Credentials detected. Check that each destination may receive its request and credentials."
                : "Check each destination before approving. Requests can change data."
        }
        return run.usesCredentials
            ? "Credentials detected. Confirm this server may receive them and all request data."
            : "Only approve if this server should receive the request data. Requests can change data."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: collection == nil ? 13 : 10) {
            VStack(alignment: .leading, spacing: 5) {
                Label(heading, systemImage: "checkmark.shield")
                    .font(.headline).foregroundStyle(RillPalette.accent)
                if run.intent.kind == .load {
                    Text(
                        "\(run.total) total · \(run.intent.count) per step · up to \(run.intent.concurrency) at once"
                    )
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if let collection {
                AgentCollectionReview(run: run, collection: collection)
            } else if let configuration {
                VStack(alignment: .leading, spacing: 7) {
                    Text(verbatim: configuration.name).fontWeight(.semibold)
                    Text(verbatim: configuration.summary.endpoint)
                        .font(.callout.monospaced()).textSelection(.enabled)
                    Label(configuration.environment, systemImage: "square.3.layers.3d")
                        .font(.callout).foregroundStyle(.secondary)
                    Text(verbatim: configuration.summary.configuration)
                        .font(.callout).foregroundStyle(.secondary)
                    if configuration.changedServer {
                        Label(
                            "This server overrides the saved destination.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.callout).foregroundStyle(RillPalette.destructive)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(RillPalette.canvas.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
            } else {
                Text(run.origin).font(.system(.title3, design: .monospaced)).fontWeight(.semibold)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(run.steps.indices, id: \.self) { index in
                            let step = run.steps[index].components(separatedBy: "  ")
                            HStack(spacing: 12) {
                                Text("\(index + 1)").font(.caption.monospacedDigit())
                                    .foregroundStyle(
                                        .secondary
                                    )
                                    .frame(minWidth: 16, alignment: .trailing)
                                Text(step.first ?? "HTTP")
                                    .font(.caption.monospaced().bold()).foregroundStyle(
                                        RillPalette.accent
                                    )
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(RillPalette.accent.opacity(0.12), in: Capsule())
                                Text(step.dropFirst().joined(separator: "   ")).lineLimit(1)
                                    .truncationMode(.middle).textSelection(.enabled)
                                    .help(run.steps[index])
                            }.frame(height: 31)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: min(124, CGFloat(run.steps.count) * 31))
                    .padding(8).background(
                        RillPalette.canvas.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
            }
            if collection == nil {
                Text("Does this configuration look right?").fontWeight(.medium)
            }
            Text(caution)
                .font(.callout).foregroundStyle(
                    run.usesCredentials ? RillPalette.destructive : Color.secondary)
            HStack(spacing: 10) {
                Spacer()
                Button(
                    hasEditablePrompt ? "Edit" : "Cancel",
                    systemImage: hasEditablePrompt ? "pencil" : "xmark", action: edit
                )
                .buttonStyle(RillButtonStyle())
                .rillControlProbe("chat.cancelRun")
                Button("Approve & Run", systemImage: "play.fill", action: approve)
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .rillControlProbe("chat.approve")
            }
        }.padding(19)
            .background(RillPalette.accent.opacity(0.045), in: RoundedRectangle(cornerRadius: 19))
            .overlay(RoundedRectangle(cornerRadius: 19).stroke(RillPalette.accent.opacity(0.3)))
    }
}

/// Show each prepared destination next to its step. An approval for several
/// servers must never present a single server as the target for the whole run.
private struct AgentCollectionReview: View {
    let run: AgentRun
    let collection: AgentChatTarget

    var body: some View {
        let count = Set(run.stepOrigins).count
        VStack(alignment: .leading, spacing: 8) {
            Label(collection.title, systemImage: "folder").fontWeight(.semibold)
            if let scope = collection.collectionScope {
                Text(verbatim: scope).font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Label(
                    RunConsole.label(collection.environment?.name ?? "No environment"),
                    systemImage: "square.3.layers.3d")
                Spacer(minLength: 0)
                Text(count == 1 ? "1 server" : "\(count) servers")
                    .fixedSize().monospacedDigit()
            }.font(.callout).foregroundStyle(.secondary)
            if collection.address != nil {
                Label(
                    "This server overrides every saved destination.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.callout).foregroundStyle(RillPalette.destructive)
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(run.steps.indices, id: \.self) { index in
                        step(index)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(
                height: min(162, CGFloat(run.steps.count) * (collection.allCollections ? 76 : 54)))
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(RillPalette.canvas.opacity(0.7), in: RoundedRectangle(cornerRadius: 12))
    }

    private func step(_ index: Int) -> some View {
        let request = collection.requests[index]
        let origin = run.stepOrigins[index]
        return HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text("\(index + 1)").font(.caption.monospacedDigit())
                .foregroundStyle(.secondary).frame(minWidth: 15, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                if let label = collection.collectionLabel(for: request) {
                    Text(verbatim: label).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(verbatim: request.method.rawValue)
                        .font(.caption.monospaced().bold())
                        .foregroundStyle(methodColor(request.method))
                    Text(
                        verbatim: RunConsole.label(
                            request.name.isEmpty ? "Untitled request" : request.name)
                    )
                    .font(.callout.weight(.medium))
                }
                Text(verbatim: origin).font(.callout.monospaced())
                    .foregroundStyle(.secondary).textSelection(.enabled)
            }.fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct AgentMessageView: View {
    @EnvironmentObject private var store: WorkbenchStore
    let message: AgentChat.Message

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if message.fromUser {
                Spacer(minLength: 48)
                VStack(alignment: .trailing, spacing: 7) {
                    if !message.files.isEmpty {
                        Label(message.files.joined(separator: "  ·  "), systemImage: "paperclip")
                            .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(
                                .middle)
                    }
                    Text(message.text).padding(12)
                        .background(
                            RillPalette.info.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
                }
            } else {
                Image(systemName: message.error ? "exclamationmark.circle" : "sparkles")
                    .foregroundStyle(message.error ? RillPalette.destructive : RillPalette.accent)
                if let topic = message.guide {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(topic.title).font(.headline).accessibilityAddTraits(.isHeader)
                        Button("Read in Rill Help", systemImage: "book") {
                            store.openGuide(topic.id)
                        }
                        .buttonStyle(.link)
                        .rillControlProbe("chat.guide." + topic.id)
                        if message.text == topic.answer {
                            Text(verbatim: topic.body).fixedSize(horizontal: false, vertical: true)
                            ForEach(topic.steps.indices, id: \.self) { index in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("\(index + 1).").font(.body.bold()).foregroundStyle(
                                        RillPalette.accent)
                                    Text(verbatim: topic.steps[index]).fixedSize(
                                        horizontal: false, vertical: true)
                                }.accessibilityElement(children: .combine)
                            }
                            if let note = topic.note {
                                Text(verbatim: note).font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            Text(verbatim: message.text).lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let prompt = topic.prompt, store.agentChat.canReviewCollection,
                            store.agentChat.awaitingName == nil
                        {
                            Button {
                                store.openAgentChat(prompt: prompt)
                            } label: {
                                Label(prompt, systemImage: "arrow.up.left")
                                    .multilineTextAlignment(.leading).fixedSize(
                                        horizontal: false, vertical: true)
                            }
                            .buttonStyle(.link)
                            .help("Put this suggestion in the message box for review.")
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                } else if let receipt = message.receipt {
                    results(receipt)
                } else {
                    Text(verbatim: message.text)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 0)
                }
            }
        }.textSelection(.enabled)
    }

    private func results(_ receipt: AgentReceipt) -> some View {
        let issues = receipt.failed > 0 || receipt.cancelled
        let status =
            receipt.cancelled
            ? "Run stopped" : issues ? "Run completed with failures" : "All requests passed"
        let checks = receipt.checkCount == 1 ? "1 check" : "\(receipt.checkCount) checks"
        let elapsed =
            receipt.duration < 1
            ? String(format: "%.1f ms", receipt.duration * 1000)
            : String(format: "%.2f s", receipt.duration)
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
                stat("Elapsed", elapsed)
                stat("p95 latency", receipt.p95.map { String(format: "%.1f ms", $0 * 1000) } ?? "—")
            }
            Text(
                "\(receipt.passed + receipt.failed) of \(receipt.total) completed · \(checks) · \(receipt.failedChecks) failed"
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
