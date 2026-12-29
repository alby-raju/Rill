import RillCore
import SwiftUI

struct CommandImportView: View {
    @PayloadTextSize private var payloadSize
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState<Bool> private var har = false
    @ViewState<[CommandImport]> private var entries = []
    @ViewState<Int> private var entryIndex = 0
    @ViewState<String> private var input = ""
    @ViewState<CommandImport?> private var preview: CommandImport?
    @ViewState<String?> private var error: String?
    @ViewState<Bool> private var parsing = false
    @ViewState<Task<Void, Never>?> private var parseTask: Task<Void, Never>? = nil
    @ViewState private var needed: CommandFileInput?
    @ViewState private var files: [CommandFileInput: Data] = [:]
    @ViewState private var showDetails = false
    @ViewState private var operation = UUID()

    private func reset() {
        operation = UUID()
        parseTask?.cancel()
        parsing = false
        entries = []
        preview = nil
        needed = nil
        files.removeAll()
        error = nil
        showDetails = false
    }

    private func review(selecting selection: (CommandFileInput, URL)? = nil) {
        let snapshot = input
        let isHAR = har
        let prior = files
        let id = UUID()
        operation = id
        parsing = true
        error = nil
        preview = nil
        needed = nil
        parseTask?.cancel()
        parseTask = Task {
            defer { if id == operation { parsing = false } }
            do {
                var available = prior
                if let (requested, url) = selection {
                    let bytes = try await Task.detached {
                        try BoundedFileInput.read(url, limit: 1024 * 1024)
                    }.value
                    guard operation == id && !Task.isCancelled else { return }
                    available[requested] = bytes
                    files = available
                }
                let chosen = available
                let worker = Task.detached {
                    try isHAR
                        ? HARImporter.parse(Data(snapshot.utf8))
                        : [CommandImporter.parse(snapshot, selectedFiles: chosen)]
                }
                let result = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard operation == id && !Task.isCancelled else { return }
                entries = result
                entryIndex = 0
                preview = result.first
            } catch {
                guard operation == id && !Task.isCancelled else { return }
                if let required = error as? CommandFileInput {
                    needed = required
                } else {
                    self.error = error.localizedDescription
                }
            }
        }
    }

    private func choose(_ file: CommandFileInput) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.message =
            "Choose a UTF-8 file up to 1 MiB. Review its contents before importing. The pasted path is never opened."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        review(selecting: (file, url))
    }
    private func openRequest(_ item: CommandImport) {
        guard store.canEdit, !store.running else { return }
        do {
            var draft = item.request
            draft.id = UUID()
            draft.collectionID = nil
            draft.inheritsCollectionAuth = false
            try store.addRequest(draft)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                RillToolHeading(
                    title: "Import request",
                    subtitle:
                        "Paste a command or HAR log, then review the request before importing.",
                    icon: "square.and.arrow.down")
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                RillSegments(
                    title: "Input mode", selection: $har,
                    options: [(false, "cURL / HTTPie"), (true, "HAR 1.2 JSON")]
                )
                .frame(maxWidth: 310)
                Spacer()
                PayloadZoom()
                Button(parsing ? "Parsing…" : "Preview import", systemImage: "eye") {
                    review()
                }.disabled(parsing || input.isEmpty)
            }
            TextEditor(text: $input).font(.system(size: payloadSize, design: .monospaced))
                .scrollContentBackground(.hidden).padding(10).rillToolPanel().frame(minHeight: 135)
                .accessibilityLabel(har ? "HAR JSON log" : "cURL or HTTPie command")
            if let needed {
                Text(needed.localizedDescription).font(.callout)
                Button("Select replacement file…") { choose(needed) }
            }
            if !files.isEmpty {
                HStack(spacing: RillSpacing.controls) {
                    Text("Reviewed file inputs: " + String(files.count)).font(.caption)
                    Button("Clear file inputs", systemImage: "trash", role: .destructive) {
                        reset()
                    }
                }
            }
            if har && !entries.isEmpty {
                RillSelect(
                    title: "Captured request",
                    value: entries.indices.contains(entryIndex)
                        ? entries[entryIndex].request.name : "Choose a request",
                    selection: $entryIndex,
                    options: entries.indices.map { ($0, entries[$0].request.name) }
                ).onChange(of: entryIndex) { _, index in
                    if entries.indices.contains(index) { preview = entries[index] }
                }
            }
            if let preview {
                RillScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            RequestMethodBadge(method: preview.request.method.rawValue)
                            Text(preview.request.url).textSelection(.enabled)
                        }
                        Text(
                            "Body: " + (preview.request.bodyMode?.rawValue ?? "Raw text")
                                + " · Auth: " + preview.request.auth.rawValue)
                        Text(
                            har
                                ? "Only this request is imported. Captured responses and timing stay out of history."
                                : "Only the parsed request is imported. Rill never runs the command or opens a pasted file path."
                        )
                        .font(.caption).foregroundStyle(.secondary)
                        if !preview.request.credential.isEmpty {
                            Text("The imported auth value will be stored in Keychain on Apply.")
                                .font(.caption)
                        }
                        DisclosureGroup(
                            "Review request data (may contain private text)",
                            isExpanded: $showDetails
                        ) {
                            if showDetails {
                                Text(verbatim: preview.reviewText).textSelection(.enabled).font(
                                    .system(size: payloadSize, design: .monospaced))
                            }
                        }
                        ForEach(Array(preview.warnings.enumerated()), id: \.offset) {
                            Text($0.element).font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                        .padding(RillSpacing.section)
                }.frame(maxHeight: 190).rillToolPanel()
                RillToolFooter {
                    Spacer()
                    Button("Open as request") { openRequest(preview) }.disabled(store.running)
                    Button("Apply import", systemImage: "checkmark") {
                        Task { if await store.importCommand(preview) { dismiss() } }
                    }.buttonStyle(RillButtonStyle(emphasis: .primary)).keyboardShortcut(
                        .defaultAction)
                }
            }
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
        }.padding(RillSpacing.sheet).frame(width: 800, height: 620).rillToolControls().disabled(
            store.importing
        )
        .onAppear {
            input = store.commandImportText
            store.commandImportText = ""
        }
        .onChange(of: input) { _, _ in reset() }
        .onChange(of: har) { _, _ in reset() }
        .onDisappear {
            reset()
            input = ""
        }
    }
}
