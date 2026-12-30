import RillCore
import SwiftUI

@MainActor
final class HTTPieSelection: ObservableObject {
    @Published var ids: Set<String>
    @Published var shape = HTTPieDesktopDocument.Shape.automatic
    @Published var embed = false
    @Published var editingData = false
    init(_ ids: Set<String>) { self.ids = ids }
}

struct HTTPiePicker: View {
    @ObservedObject var selection: HTTPieSelection
    let rows: [HTTPieDesktopDocument.Row]
    var title = "Export to HTTPie Desktop"
    var subtitle =
        "Show private items to select unfiled requests and local environments. Auth passwords and common credential fields are masked. URLs, bodies, custom fields and ordinary environment values may contain private data. Uploads include names only."
    var exporting = false
    var canEmbed = false
    var canRestore = false
    var hasMetadata = false
    let finish: (NSApplication.ModalResponse) -> Void
    @ViewState private var showPrivate = false
    @ViewState private var filter = ""

    var body: some View {
        let term = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = rows.filter {
            (!exporting || !$0.isPrivate || showPrivate)
                && (term.isEmpty || $0.group.localizedCaseInsensitiveContains(term)
                    || $0.name.localizedCaseInsensitiveContains(term))
        }
        let visibleSelection = visible.count { selection.ids.contains($0.id) }
        let hidden = selection.ids.count - visibleSelection
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillToolHeading(
                title: title, subtitle: subtitle,
                icon: exporting ? "square.and.arrow.up" : "square.and.arrow.down",
                guide: exporting ? .exportItems : .importReview)
            items(visible, selected: visibleSelection).rillControls(size: .compact)
            RillToolFooter {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(selection.ids.count) selected").foregroundStyle(.secondary)
                    if hidden > 0 {
                        Text("\(hidden) hidden by filter")
                            .font(.caption.weight(.medium)).foregroundStyle(.orange)
                    }
                }.monospacedDigit().accessibilityElement(children: .combine)
                Spacer()
                if exporting {
                    let disabled = selection.shape != .workspace && selection.ids.isEmpty
                    Button("Copy as JSON") { finish(.alertThirdButtonReturn) }
                        .disabled(disabled)
                    Button("Save JSON File") { finish(.alertSecondButtonReturn) }
                        .buttonStyle(RillButtonStyle(emphasis: .primary))
                        .disabled(disabled)
                } else {
                    Button("Review Import") { finish(.OK) }
                        .buttonStyle(RillButtonStyle(emphasis: .primary))
                        .disabled(!hasMetadata && selection.ids.isEmpty)
                        .rillControlProbe("dialog.review")
                }
                Button("Cancel") { finish(.cancel) }.keyboardShortcut(.cancelAction)
            }
        }
        .rillDialogFrame(.review, scrolling: true, onClose: { finish(.cancel) })
    }

    private func items(_ visible: [HTTPieDesktopDocument.Row], selected: Int) -> some View {
        VStack(alignment: .leading, spacing: RillSpacing.controls) {
            if exporting {
                HStack {
                    Text("Export as")
                    RillSelect(
                        title: "Export as", value: selection.shape.rawValue,
                        selection: $selection.shape, size: .compact,
                        options: HTTPieDesktopDocument.Shape.allCases.map { ($0, $0.rawValue) }
                    )
                }
                HStack {
                    Toggle("Show private items", isOn: $showPrivate)
                        .onChange(of: showPrivate) { _, value in
                            if !value { selection.ids.subtract(rows.filter(\.isPrivate).map(\.id)) }
                        }
                    Toggle("Embed environment values", isOn: $selection.embed).rillExplain(
                        "Embed environment values"
                    ).disabled(!canEmbed)
                }
                Toggle("Include Rill editing data for round trips", isOn: $selection.editingData)
                    .rillExplain("Include Rill editing data for round trips")
                    .help(
                        "Includes alternate forms, GraphQL source, media types, timeout and environment parents. Other clients may discard it."
                    )
            } else if canRestore {
                Toggle(
                    "Restore Rill editing data for unchanged items", isOn: $selection.editingData
                ).rillExplain("Restore Rill editing data for unchanged items")
                    .help(
                        "Includes alternate form fields, GraphQL source, media types, timeout and parent relationships."
                    )
            }
            HStack(spacing: RillSpacing.controls) {
                RillSearchField(
                    "Filter items", text: $filter, size: .compact, status: "\(visible.count)")
                Button("Select visible") { selection.ids.formUnion(visible.map(\.id)) }
                    .disabled(selected == visible.count)
                Button("Clear visible") { selection.ids.subtract(visible.map(\.id)) }
                    .disabled(selected == 0)
            }
            List(visible) { row in
                Toggle(
                    isOn: Binding(
                        get: { selection.ids.contains(row.id) },
                        set: { enabled in
                            if enabled {
                                selection.ids.insert(row.id)
                            } else {
                                selection.ids.remove(row.id)
                            }
                        })
                ) {
                    HStack {
                        Image(
                            systemName: row.isEnvironment ? "square.stack.3d.up" : "arrow.up.right"
                        )
                        .foregroundStyle(RillPalette.accent)
                        if row.isPrivate {
                            Image(systemName: "lock").accessibilityLabel("Private item")
                                .help("Private item")
                        }
                        Text(row.name).lineLimit(1).help(row.name)
                        Spacer()
                        Text(row.group).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                            .help(row.group)
                    }
                }
            }.listStyle(.inset).scrollContentBackground(.hidden).rillToolPanel()
                .overlay {
                    if visible.isEmpty {
                        Text(
                            rows.isEmpty && hasMetadata
                                ? "Workspace details only" : "No matching items"
                        )
                        .foregroundStyle(.secondary)
                    }
                }
        }
    }
}

extension WorkbenchStore {
    func selectHTTPie(_ document: HTTPieDesktopDocument, in window: NSWindow) async throws
        -> (Set<String>, Bool)?
    {
        guard !document.rows.isEmpty || !document.availableMetadata.isEmpty else {
            throw HTTPieDesktopImportError.invalid
        }
        return await chooseImport(
            document.rows, in: window, title: "Choose HTTPie items",
            description:
                "Choose HTTPie requests, drafts, collections and environments. Choose the destination and space metadata next.",
            canRestore: document.hasEditingData, hasMetadata: !document.availableMetadata.isEmpty
        )
    }
    func selectDump(_ archive: ForeignDump, in window: NSWindow) async -> Set<String>? {
        let rows = archive.members.map { HTTPieDesktopDocument.Row($0.id, "Document", $0.path) }
        return await chooseImport(
            rows, in: window, title: "Choose ZIP documents",
            description:
                "\(archive.skipped) metadata or unrelated file(s) skipped. A failed document blocks the entire selection. No files are extracted."
        )?.0
    }
    private func chooseImport(
        _ rows: [HTTPieDesktopDocument.Row], in window: NSWindow, title: String,
        description: String,
        canRestore: Bool = false, hasMetadata: Bool = false
    ) async -> (Set<String>, Bool)? {
        let selection = HTTPieSelection(Set(rows.map(\.id)))
        let choice = await presentRillDialog(in: window) { finish in
            HTTPiePicker(
                selection: selection, rows: rows, title: title, subtitle: description,
                canRestore: canRestore, hasMetadata: hasMetadata, finish: finish)
        }
        guard choice == .OK, hasMetadata || !selection.ids.isEmpty
        else {
            return nil
        }
        return (selection.ids, selection.editingData)
    }

    func exportHTTPie() {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        Task { await exportHTTPie(in: window) }
    }

    private func exportHTTPie(in window: NSWindow) async {
        guard canEdit else { return }
        let document = HTTPieDesktopDocument(workspace: workspace, drafts: editor.drafts)
        let currentEnvironment = environment
        let current = self.selection
        let selection = HTTPieSelection(
            Set(
                document.rows.filter {
                    !$0.isPrivate && $0.requestID != nil && $0.requestID == current
                }.map(\.id)))
        let choice = await presentRillDialog(in: window) { finish in
            HTTPiePicker(
                selection: selection, rows: document.rows, exporting: true,
                canEmbed: currentEnvironment != nil, finish: finish)
        }
        guard choice == .alertSecondButtonReturn || choice == .alertThirdButtonReturn,
            selection.shape == .workspace || !selection.ids.isEmpty
        else {
            return
        }
        let destination: URL?
        if choice == .alertSecondButtonReturn {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "Rill.httpie.json"
            guard window.isVisible, await panel.beginSheetModal(for: window) == .OK,
                let url = panel.url
            else { return }
            destination = url
        } else {
            destination = nil
        }
        let ids = selection.ids
        let shape = selection.shape
        let embedding = selection.embed ? currentEnvironment : nil
        let includeEditingData = selection.editingData
        do {
            let bytes = try await Task.detached {
                guard let destination else {
                    return try document.encoded(
                        ids, shape: shape, embedding: embedding,
                        includeEditingData: includeEditingData)
                }
                try document.export(
                    ids, to: destination, shape: shape, embedding: embedding,
                    includeEditingData: includeEditingData)
                return Data()
            }.value
            if destination == nil {
                guard MessageClipboard.copy(String(decoding: bytes, as: UTF8.self)) else {
                    throw WorkspaceError.unavailable
                }
            }
        } catch { self.error = error.localizedDescription }
    }
}
