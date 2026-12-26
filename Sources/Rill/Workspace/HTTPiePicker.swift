import RillCore
import SwiftUI

@MainActor
private final class HTTPieSelection: ObservableObject {
    @Published var ids: Set<String>
    init(_ ids: Set<String>) { self.ids = ids }
}

private struct HTTPiePicker: View {
    @ObservedObject var selection: HTTPieSelection
    let rows: [HTTPieDesktopDocument.Row]
    @ViewState private var filter = ""

    var body: some View {
        let visible = rows.filter {
            filter.isEmpty || $0.group.localizedCaseInsensitiveContains(filter)
                || $0.name.localizedCaseInsensitiveContains(filter)
        }
        VStack(spacing: 8) {
            TextField("Filter by collection, request or environment", text: $filter)
                .textFieldStyle(.roundedBorder)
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
                        Text(row.name).lineLimit(1)
                        Spacer()
                        Text(row.group).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                    }
                }.toggleStyle(.checkbox)
            }.listStyle(.inset)
            HStack {
                Text("\(selection.ids.count) selected").foregroundStyle(.secondary)
                Spacer()
                Button("Select visible") { selection.ids.formUnion(visible.map(\.id)) }
                Button("Clear visible") { selection.ids.subtract(visible.map(\.id)) }
            }
        }
    }
}

extension WorkbenchStore {
    func selectHTTPie(_ document: HTTPieDesktopDocument, exporting: Bool) throws -> Set<String>? {
        guard !document.rows.isEmpty else { throw HTTPieDesktopImportError.invalid }
        let selection = HTTPieSelection(
            Set(
                document.rows.filter {
                    !exporting || ($0.requestID != nil && $0.requestID == self.selection)
                }.map(\.id)))
        let alert = NSAlert()
        alert.messageText = exporting ? "Export to HTTPie Desktop" : "Choose HTTPie items"
        alert.informativeText =
            exporting
            ? "Includes current edits. Auth passwords and common credential fields are masked. URLs, bodies, custom fields and variables may contain private data. Checks, hooks, scripts and history stay in Rill."
            : "Only selected requests and environments will be converted. Review the result before applying it."
        alert.accessoryView = NSHostingView(
            rootView: HTTPiePicker(selection: selection, rows: document.rows).frame(
                width: 480, height: 288))
        alert.addButton(withTitle: "Cancel")
        let proceed = alert.addButton(withTitle: exporting ? "Save As…" : "Review…")
        let observer = selection.$ids.sink { proceed.isEnabled = !$0.isEmpty }
        defer { observer.cancel() }
        guard alert.runModal() == .alertSecondButtonReturn, !selection.ids.isEmpty else {
            return nil
        }
        return selection.ids
    }

    func exportHTTPie() {
        guard canEdit else { return }
        let document = HTTPieDesktopDocument(workspace: workspace, drafts: editor.drafts)
        do {
            guard let ids = try selectHTTPie(document, exporting: true) else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "Rill.httpie.json"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            Task {
                do { try await Task.detached { try document.export(ids, to: url) }.value } catch {
                    self.error = error.localizedDescription
                }
            }
        } catch { self.error = error.localizedDescription }
    }
}
