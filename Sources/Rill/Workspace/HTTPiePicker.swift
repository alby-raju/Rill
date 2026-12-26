import Combine
import RillCore
import SwiftUI

@MainActor
private final class HTTPieSelection: ObservableObject {
    @Published var ids: Set<String>
    @Published var shape = HTTPieDesktopDocument.Shape.automatic
    @Published var embed = false
    @Published var editingData = false
    init(_ ids: Set<String>) { self.ids = ids }
}

private struct HTTPiePicker: View {
    @ObservedObject var selection: HTTPieSelection
    let rows: [HTTPieDesktopDocument.Row]
    var exporting = false
    var canEmbed = false
    var canRestore = false
    @ViewState private var showPrivate = false
    @ViewState private var filter = ""

    var body: some View {
        let visible = rows.filter {
            (!exporting || !$0.isPrivate || showPrivate)
                && (filter.isEmpty || $0.group.localizedCaseInsensitiveContains(filter)
                    || $0.name.localizedCaseInsensitiveContains(filter))
        }
        VStack(spacing: 8) {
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
                    Toggle("Embed environment values", isOn: $selection.embed).disabled(!canEmbed)
                }
                Toggle("Include Rill editing data for round trips", isOn: $selection.editingData)
                    .help(
                        "Includes alternate forms, GraphQL source, media types, timeout and environment parents. Other clients may discard it."
                    )
            } else if canRestore {
                Toggle(
                    "Restore Rill editing data for unchanged items", isOn: $selection.editingData
                )
                .help(
                    "Includes alternate form fields, GraphQL source, media types, timeout and parent relationships."
                )
            }
            TextField("Filter items", text: $filter)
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
                        if row.isPrivate { Image(systemName: "lock") }
                        Text(row.name).lineLimit(1).help(row.name)
                        Spacer()
                        Text(row.group).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.listStyle(.inset).scrollContentBackground(.hidden).rillToolPanel()
            HStack {
                Text("\(selection.ids.count) selected").foregroundStyle(.secondary)
                Spacer()
                Button("Select visible") { selection.ids.formUnion(visible.map(\.id)) }
                Button("Clear visible") { selection.ids.subtract(visible.map(\.id)) }
            }
        }.rillControls(size: .compact)
    }
}

extension WorkbenchStore {
    func selectHTTPie(_ document: HTTPieDesktopDocument) throws -> (Set<String>, Bool)? {
        guard !document.rows.isEmpty || !document.availableMetadata.isEmpty else {
            throw HTTPieDesktopImportError.invalid
        }
        return chooseImport(
            document.rows, title: "Choose HTTPie items",
            description:
                "Choose requests, drafts, collections and environments. Choose the destination and space metadata next.",
            canRestore: document.hasEditingData, hasMetadata: !document.availableMetadata.isEmpty
        )
    }
    func selectDump(_ archive: ForeignDump) -> Set<String>? {
        let rows = archive.members.map { HTTPieDesktopDocument.Row($0.id, "Document", $0.path) }
        return chooseImport(
            rows, title: "Choose ZIP documents",
            description:
                "\(archive.skipped) metadata or unrelated file(s) skipped. A failed document blocks the entire selection. No files are extracted."
        )?.0
    }
    private func chooseImport(
        _ rows: [HTTPieDesktopDocument.Row], title: String, description: String,
        canRestore: Bool = false, hasMetadata: Bool = false
    ) -> (Set<String>, Bool)? {
        let selection = HTTPieSelection(Set(rows.map(\.id)))
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = description
        alert.accessoryView = NSHostingView(
            rootView: HTTPiePicker(selection: selection, rows: rows, canRestore: canRestore).frame(
                width: 480, height: 320))
        alert.addButton(withTitle: "Cancel")
        let proceed = alert.addButton(withTitle: "Review…")
        let observer = selection.$ids.sink { proceed.isEnabled = hasMetadata || !$0.isEmpty }
        defer { observer.cancel() }
        guard alert.runModal() == .alertSecondButtonReturn, hasMetadata || !selection.ids.isEmpty
        else {
            return nil
        }
        return (selection.ids, selection.editingData)
    }

    func exportHTTPie() {
        guard canEdit else { return }
        let document = HTTPieDesktopDocument(workspace: workspace, drafts: editor.drafts)
        let current = self.selection
        let selection = HTTPieSelection(
            Set(
                document.rows.filter {
                    !$0.isPrivate && $0.requestID != nil && $0.requestID == current
                }.map(\.id)))
        let alert = NSAlert()
        alert.messageText = "Export to HTTPie Desktop"
        alert.informativeText =
            "Show private items to select drafts, unfiled requests and local environments. Auth passwords and common credential fields are masked. URLs, bodies, custom fields and ordinary environment values may contain private data. Uploads include names only."
        alert.accessoryView = NSHostingView(
            rootView: HTTPiePicker(
                selection: selection, rows: document.rows,
                exporting: true, canEmbed: environment != nil
            ).frame(width: 510, height: 340))
        alert.addButton(withTitle: "Cancel")
        let save = alert.addButton(withTitle: "Save As…")
        let copy = alert.addButton(withTitle: "Copy as JSON")
        let observer = selection.$ids.combineLatest(selection.$shape).sink { ids, shape in
            let enabled = shape == .workspace || !ids.isEmpty
            save.isEnabled = enabled
            copy.isEnabled = enabled
        }
        defer { observer.cancel() }
        let choice = alert.runModal()
        guard choice == .alertSecondButtonReturn || choice == .alertThirdButtonReturn else {
            return
        }
        let destination: URL?
        if choice == .alertSecondButtonReturn {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "Rill.httpie.json"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            destination = url
        } else {
            destination = nil
        }
        let ids = selection.ids
        let shape = selection.shape
        let embedding = selection.embed ? environment : nil
        let includeEditingData = selection.editingData
        Task {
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
                    NSPasteboard.general.clearContents()
                    guard
                        NSPasteboard.general.setString(
                            String(decoding: bytes, as: UTF8.self), forType: .string)
                    else {
                        throw WorkspaceError.unavailable
                    }
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}
