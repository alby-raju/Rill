import RillCore
import SwiftUI

struct AgentReviewView: View {
    let run: AgentRun
    let configuration: AgentRunConfiguration?
    let collection: AgentChatTarget?
    let hasEditablePrompt: Bool
    let edit: () -> Void
    let approve: () -> Void
    private var operation: AgentCapabilityCatalog.Operation {
        run.intent.operation(isCollection: collection != nil)
    }
    private var heading: String {
        switch operation {
        case .load: return "Review load test"
        case .collection:
            let label =
                collection?.allCollections == true ? "Review collections" : "Review collection"
            return label + (run.total == 1 ? " · 1 request" : " · \(run.total) requests")
        case .request:
            return run.total == 1 ? "Review request" : "Review \(run.total) requests"
        }
    }

    private var caution: String {
        if run.usesCookieJar {
            let cookie =
                run.sendsStoredCookies
                ? "Matching Workbench cookies will be sent."
                : "No automatic cookies are included in this preview."
            let scope =
                collection == nil
                ? "The response can update your Workbench session."
                : "Steps share Workbench cookies and stop on a failed request or check."
            let credentials =
                run.usesCredentials
                ? "Check each destination before sharing credentials."
                : "Check each destination before approving."
            return [cookie, scope, credentials].joined(separator: " ")
        }
        if collection != nil {
            return run.usesCredentials
                ? "Credentials detected. Check that each destination may receive its request and credentials."
                : "Check each destination before approving. Requests can change data."
        }
        return run.usesCredentials
            ? "Credentials detected. Confirm this server may receive them and all request data."
            : "Only approve if this server should receive the request data. Requests can change data."
    }

    private func endpointLabel(_ endpoint: String) -> Text {
        let token = String(endpoint.prefix { $0 != " " })
        guard let method = HTTPMethod(rawValue: token) else { return Text(verbatim: endpoint) }
        let verb = Text(verbatim: token).foregroundStyle(methodColor(method))
        let destination = Text(verbatim: String(endpoint.dropFirst(token.count)))
        return Text("\(verb)\(destination)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: collection == nil ? 13 : 10) {
            VStack(alignment: .leading, spacing: 5) {
                Label(heading, systemImage: "checkmark.shield")
                    .font(.headline).foregroundStyle(RillPalette.accent)
                if operation == .load {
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
                    endpointLabel(configuration.summary.endpoint)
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
                            let token = step.first ?? "HTTP"
                            let color =
                                HTTPMethod(rawValue: token).map(methodColor) ?? RillPalette.accent
                            HStack(spacing: 12) {
                                Text("\(index + 1)").font(.caption.monospacedDigit())
                                    .foregroundStyle(
                                        .secondary
                                    )
                                    .frame(minWidth: 16, alignment: .trailing)
                                Text(token)
                                    .font(.caption.monospaced().bold()).foregroundStyle(color)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(color.opacity(0.12), in: Capsule())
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
                Button("Approve & Run", systemImage: "play.fill", action: approve)
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .rillControlProbe("chat.approve")
                Button(
                    hasEditablePrompt ? "Edit" : "Cancel",
                    systemImage: hasEditablePrompt ? "pencil" : "xmark", action: edit
                )
                .buttonStyle(RillButtonStyle())
                .rillControlProbe("chat.cancelRun")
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

    private var detail: String? {
        if message.guide != nil { return "Offline Help" }
        if message.receipt != nil { return "Run results" }
        return nil
    }

    var body: some View {
        if message.fromUser {
            ChatQuestion(text: message.text, files: message.files)
        } else {
            ChatTurnView(sender: .rill, detail: detail, error: message.error) {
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
                }
            }
        }
    }

    private func results(_ receipt: AgentReceipt) -> some View {
        let issues = receipt.failed > 0 || receipt.cancelled || receipt.uncertain > 0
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
            if receipt.uncertain > 0 {
                Label(
                    "\(receipt.uncertain) dispatched without a confirmed response. Check the service before retrying.",
                    systemImage: "exclamationmark.triangle"
                )
                .foregroundStyle(RillPalette.destructive)
            }
            Label(status, systemImage: issues ? "exclamationmark.circle" : "checkmark.circle.fill")
                .font(.headline).foregroundStyle(
                    issues ? RillPalette.destructive : RillPalette.accent)
            Text(verbatim: message.text).font(.callout).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 126), spacing: 8)], spacing: 8) {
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
                Text(verbatim: issue).foregroundStyle(RillPalette.destructive)
            }
            if !receipt.samples.isEmpty {
                DisclosureGroup {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(receipt.samples, id: \.ordinal) { sample in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Sample \(sample.ordinal) · Step \(sample.step)")
                                        .font(.caption.weight(.semibold)).monospacedDigit()
                                    Text(verbatim: sample.finding.summary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .accessibilityElement(children: .combine)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.padding(.vertical, 6)
                    }.frame(height: min(216, CGFloat(receipt.samples.count) * 98))
                } label: {
                    Text("Run evidence · \(receipt.dispatched) dispatched")
                        .font(.callout.weight(.semibold))
                }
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
