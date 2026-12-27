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
    @ViewState<String?> private var comparison: String?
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
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            HStack {
                Text(store.historyStatus).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let selected = store.workspace.history.first(where: {
                    $0.id == store.inspectedHistoryID
                }) {
                    RillMenu(comparing ? "Comparing…" : "Compare JSON with…") {
                        ForEach(store.workspace.history.filter { $0.id != selected.id }) { other in
                            Button(
                                other.requestName + " · "
                                    + other.date.formatted(date: .omitted, time: .standard)
                            ) {
                                comparing = true
                                comparisonTask?.cancel()
                                comparisonTask = Task {
                                    let worker = Task.detached {
                                        try ResponseComparator.compare(selected, other).text
                                    }
                                    do {
                                        let result = try await withTaskCancellationHandler {
                                            try await worker.value
                                        } onCancel: {
                                            worker.cancel()
                                        }
                                        if !Task.isCancelled { comparison = result }
                                    } catch {
                                        if !Task.isCancelled {
                                            comparison = error.localizedDescription
                                        }
                                    }
                                    comparing = false
                                }
                            }
                        }
                    }.rillMenu(size: .compact)
                        .disabled(comparing || store.workspace.history.count < 2)
                }
            }
            HSplitView {
                List(selection: $store.inspectedHistoryID) {
                    ForEach(store.workspace.history) { exchange in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(exchange.requestName).font(.body.weight(.medium)).lineLimit(2)
                            HStack {
                                Text("HTTP \(exchange.status)").fontWeight(.semibold)
                                    .foregroundStyle(
                                        exchange.status < 400 ? RillPalette.accent : Color.orange)
                                Text(exchange.date.formatted(date: .omitted, time: .standard))
                                    .foregroundStyle(.secondary)
                            }.font(.caption.monospacedDigit())
                        }.tag(exchange.id).padding(.vertical, 5)
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .frame(minWidth: 200, idealWidth: 250, maxWidth: 320)
                if store.workspace.history.isEmpty {
                    RillToolEmpty(
                        title: "No responses captured",
                        detail: "Send a request in the Workbench to start your response history.",
                        icon: "clock"
                    ).frame(minWidth: 500)
                } else {
                    ResponseView(
                        exchange: store.workspace.history.first {
                            $0.id == store.inspectedHistoryID
                        },
                        running: false
                    ).id(store.inspectedHistoryID).frame(minWidth: 500)
                }
            }
            RillToolFooter {
                Spacer()
                ClearHistoryButton()
            }
        }.padding(RillSpacing.sheet).rillSheetFrame(width: 1000, height: 600).rillToolControls()
            .onDisappear {
                comparisonTask?.cancel()
                store.inspectedHistoryID = nil
            }
            .sheet(
                isPresented: Binding(
                    get: { comparison != nil }, set: { if !$0 { comparison = nil } })
            ) {
                VStack {
                    HStack {
                        Label("Semantic JSON comparison", systemImage: "arrow.left.arrow.right")
                            .font(.title2.weight(.semibold))
                        Spacer()
                        Button("Done") { comparison = nil }.keyboardShortcut(.defaultAction)
                    }
                    ScrollView([.vertical, .horizontal]) {
                        Text(comparison ?? "").font(.system(.body, design: .monospaced))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(RillSpacing.section)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .rillToolPanel()
                }.padding(RillSpacing.sheet).frame(width: 750, height: 550).rillToolControls()
            }
    }
}
