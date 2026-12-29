import RillCore
import SwiftUI

struct ClearHistoryButton: View {
    @EnvironmentObject private var store: WorkbenchStore
    @ViewState private var confirmingClear = false

    var body: some View {
        Button("Clear history…", systemImage: "trash", role: .destructive) {
            confirmingClear = true
        }
        .sheet(isPresented: $confirmingClear) {
            RillDeleteConfirmation(
                title: "Clear response history?",
                message:
                    "This clears the session history and saved snapshots. You can still inspect the current response.",
                actionTitle: "Clear history"
            ) { store.clearHistory() }
        }
    }
}

struct HistoryView: View {
    @PayloadTextSize(.response) private var comparisonSize
    @ViewState<String?> private var comparison: String?
    @ViewState<HistoryComparison?> private var pair: HistoryComparison?
    @ViewState<Bool> private var comparing = false
    @ViewState<Task<Void, Never>?> private var comparisonTask: Task<Void, Never>? = nil
    @EnvironmentObject var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(spacing: 16) {
            HStack {
                RillToolHeading(
                    title: "Response history",
                    subtitle: "Inspect captured responses and compare JSON snapshots.",
                    icon: "clock.arrow.circlepath")
                Spacer()
                if let selected = store.workspace.history.first(where: {
                    $0.id == store.inspectedHistoryID
                }) {
                    RillMenu {
                        ForEach(store.workspace.history.filter { $0.id != selected.id }) { other in
                            Button(
                                other.requestName + " · "
                                    + other.date.formatted(date: .omitted, time: .standard)
                            ) {
                                compare(selected, other)
                            }
                        }
                    } label: {
                        Label(
                            comparing ? "Comparing…" : "Compare JSON with…",
                            systemImage: "arrow.left.arrow.right")
                    }.disabled(comparing || store.workspace.history.count < 2)
                }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            if store.workspace.history.isEmpty {
                RillToolEmpty(
                    title: "No responses captured",
                    detail: "Send a request in the Workbench to start your response history.",
                    icon: "clock.arrow.circlepath"
                ).rillToolPanel()
            } else {
                HSplitView {
                    List(selection: $store.inspectedHistoryID) {
                        ForEach(store.workspace.history) { exchange in
                            historyRow(exchange).tag(exchange.id)
                        }
                    }
                    .listStyle(.plain).scrollContentBackground(.hidden)
                    .padding(6).frame(minWidth: 224, idealWidth: 260, maxWidth: 320)
                    .rillToolPanel().padding(.trailing, 12)
                    ResponseView(
                        exchange: store.workspace.history.first {
                            $0.id == store.inspectedHistoryID
                        },
                        running: false
                    ).id(store.inspectedHistoryID).frame(minWidth: 500).padding(.leading, 12)
                }
            }
            RillToolFooter {
                Label(store.historyStatus, systemImage: "archivebox")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                ClearHistoryButton()
            }
        }.padding(RillSpacing.sheet).rillSheetFrame(width: 1000, height: 600).rillToolControls()
            .onChange(of: store.inspectedHistoryID) { resetComparison() }
            .onChange(of: store.workspace.history.map(\.id)) {
                if let pair, !isCurrent(pair) { resetComparison() }
            }
            .onChange(of: store.syncGeneration) { resetComparison() }
            .onDisappear {
                resetComparison()
                store.inspectedHistoryID = nil
            }
            .sheet(
                isPresented: Binding(
                    get: { comparison != nil }, set: { if !$0 { resetComparison() } })
            ) {
                VStack {
                    HStack {
                        RillToolHeading(
                            title: "Semantic JSON comparison",
                            subtitle: "Compare values across two response snapshots.",
                            icon: "arrow.left.arrow.right")
                        Spacer()
                        PayloadZoom(.response)
                        Button("Done") { resetComparison() }.keyboardShortcut(.defaultAction)
                    }
                    Text(pair?.summary ?? "").font(.callout).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ScrollView([.vertical, .horizontal]) {
                        Text(comparison ?? "").font(
                            .system(size: comparisonSize, design: .monospaced)
                        )
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(RillSpacing.section)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .rillToolPanel()
                }.padding(RillSpacing.sheet).frame(width: 750, height: 550).rillToolControls()
            }
    }

    private func isCurrent(_ pair: HistoryComparison) -> Bool {
        pair.isCurrent(
            in: store.workspace.history, selected: store.inspectedHistoryID,
            revision: store.syncGeneration)
    }

    private func compare(_ first: Exchange, _ second: Exchange) {
        resetComparison()
        let selection = HistoryComparison(first, second, revision: store.syncGeneration)
        guard isCurrent(selection) else {
            comparison =
                "A selected response is no longer available. Choose two retained responses."
            return
        }
        pair = selection
        comparing = true
        comparisonTask = Task {
            let worker = Task.detached { try selection.compare().text }
            let text: String
            do {
                text = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
            } catch {
                text = error.localizedDescription
            }
            guard !Task.isCancelled else { return }
            guard isCurrent(selection) else {
                resetComparison()
                return
            }
            comparing = false
            comparison = text
        }
    }

    private func resetComparison() {
        comparisonTask?.cancel()
        comparisonTask = nil
        comparing = false
        comparison = nil
        pair = nil
    }

    private func historyRow(_ exchange: Exchange) -> some View {
        let selected = store.inspectedHistoryID == exchange.id
        let status = exchange.status < 400 ? RillPalette.accent : RillPalette.destructive
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Text(exchange.method.rawValue)
                    .font(.system(.caption, design: .monospaced).bold())
                    .foregroundStyle(selected ? Color.primary : methodColor(exchange.method))
                    .lineLimit(1).truncationMode(.middle).frame(maxWidth: 62, alignment: .leading)
                    .layoutPriority(1)
                Text(exchange.requestName).font(.body.weight(.medium)).lineLimit(2)
            }
            HStack(spacing: 7) {
                Text("HTTP \(exchange.status)")
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(selected ? Color.primary : status)
                Text(String(format: "%.0f ms", exchange.duration * 1000))
                Spacer(minLength: 0)
                Text(exchange.date.formatted(date: .omitted, time: .standard))
                    .help(exchange.date.formatted(date: .long, time: .standard))
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Text(exchange.evidence == nil ? "Snapshot · limited trace" : "Session · live trace")
                .font(.caption2).foregroundStyle(.secondary)
                .help(exchange.finding.summary)
        }.padding(.vertical, 7).accessibilityElement(children: .combine)
    }
}
