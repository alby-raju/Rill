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
    @ViewState private var query = ""
    @ViewState<Task<Void, Never>?> private var comparisonTask: Task<Void, Never>? = nil
    @EnvironmentObject var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) var dismiss
    private var results: [Exchange] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return store.workspace.history }
        return store.workspace.history.filter {
            $0.requestName.localizedCaseInsensitiveContains(term)
                || $0.method.rawValue.localizedCaseInsensitiveContains(term)
                || "HTTP \($0.status)".localizedCaseInsensitiveContains(term)
        }
    }

    var body: some View {
        let matches = results
        let selected = matches.first { $0.id == store.inspectedHistoryID }
        VStack(spacing: RillSpacing.section) {
            HStack {
                RillToolHeading(
                    title: "Response history",
                    subtitle: "Inspect captured responses and compare JSON snapshots.",
                    icon: "clock.arrow.circlepath", artwork: .history, guide: .history)
                Spacer()
                if let selected {
                    RillMenu {
                        ForEach(store.workspace.history.filter { $0.id != selected.id }) { other in
                            Button(
                                "\(other.requestName) · \(other.status) · "
                                    + other.date.formatted(date: .numeric, time: .standard)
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
                RillDialogCloseButton { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if store.workspace.history.isEmpty {
                RillToolEmpty(
                    title: "No responses captured",
                    detail: "Send a request in the Workbench to start your response history.",
                    icon: "clock.arrow.circlepath"
                ).rillToolPanel()
            } else {
                HSplitView {
                    VStack(alignment: .leading, spacing: 8) {
                        RillSearchField(
                            "Name, method or status", text: $query, size: .compact,
                            status: "\(matches.count)"
                        ).padding(.horizontal, 4)
                        List(selection: $store.inspectedHistoryID) {
                            ForEach(matches) { exchange in
                                historyRow(exchange).tag(exchange.id)
                            }
                        }.listStyle(.plain).scrollContentBackground(.hidden)
                    }
                    .padding(6).frame(minWidth: 250, idealWidth: 274, maxWidth: 320)
                    .rillToolPanel().padding(.trailing, 12)
                    Group {
                        if matches.isEmpty {
                            RillToolEmpty(
                                title: "No matching responses",
                                detail: "Try a request name, an HTTP method or a status code.",
                                icon: "magnifyingglass"
                            ).rillToolPanel()
                        } else if let selected {
                            ResponseView(exchange: selected, running: false).id(selected.id)
                        } else {
                            RillToolEmpty(
                                title: "Select a response",
                                detail: "Choose a response from the list to inspect or compare it.",
                                icon: "clock.arrow.circlepath"
                            ).rillToolPanel()
                        }
                    }.frame(minWidth: 500).padding(.leading, 12)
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
            .onChange(of: matches.map(\.id), initial: true) {
                if selected == nil { store.inspectedHistoryID = matches.first?.id }
            }
            .onChange(of: store.workspace.history.map(\.id)) {
                if let pair, !isCurrent(pair) { resetComparison() }
                if store.workspace.history.isEmpty { query = "" }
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
                    RillToolHeading(
                        title: "Semantic JSON comparison",
                        subtitle: "Compare values across two response snapshots.",
                        icon: "arrow.left.arrow.right", guide: .history)
                    HStack {
                        Text(pair?.summary ?? "").font(.callout).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        PayloadZoom(.response)
                    }
                    ScrollView([.vertical, .horizontal]) {
                        Text(comparison ?? "").font(
                            .system(size: comparisonSize, design: .monospaced)
                        )
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(RillSpacing.section)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .rillToolPanel()
                    RillToolFooter {
                        Spacer()
                        Button("Close") { resetComparison() }.keyboardShortcut(.cancelAction)
                    }
                }.rillDialogFrame(.review, scrolling: true, onClose: resetComparison)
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
            Label(
                exchange.evidence == nil ? "Snapshot · limited trace" : "Session · live trace",
                systemImage: exchange.evidence == nil ? "archivebox" : "waveform.path"
            )
            .font(.caption).foregroundStyle(.secondary)
            .help(exchange.finding.summary)
        }.padding(.vertical, 5).accessibilityElement(children: .combine)
    }
}
