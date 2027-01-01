import RillCore
import SwiftUI

struct RequestSearch: View {
    @EnvironmentObject var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) var dismiss
    @ViewState<String> private var query = ""
    @ViewState private var selectedID: String?
    @FocusState private var focused: Bool
    var body: some View {
        let results = store.searchResults(query)
        if query.isEmpty && results.isEmpty {
            RillNoticeDialog(
                title: "Nothing to search yet",
                message: "Create a request or import a collection to get started.",
                dismiss: { dismiss() })
        } else {
            search(results)
        }
    }

    private func search(_ results: [WorkspaceSearchResult]) -> some View {
        let selected = results.first { $0.id == selectedID } ?? results.first
        return VStack(alignment: .leading, spacing: 10) {
            RillDialogHeading(
                title: "Find request", detail: "Requests, collections, environments and history",
                icon: "magnifyingglass", artwork: .search, guide: .find)
            RillSearchField(
                "Search by name, method, URL or status code", text: $query, focus: $focused,
                status: results.count == 1 ? "1 result" : "\(results.count) results"
            )
            .onChange(of: query) { selectedID = nil }
            .onSubmit { if let selected { open(selected) } }
            List(
                results,
                selection: Binding(
                    get: { selected?.id }, set: { selectedID = $0 })
            ) { result in
                row(result, selected: selected?.id == result.id)
                    .tag(result.id)
                    .listRowInsets(EdgeInsets(top: 3, leading: 6, bottom: 3, trailing: 6))
            }
            .environment(\.defaultMinListRowHeight, 38)
            .contentMargins(.vertical, 5, for: .scrollContent)
            .listStyle(.inset).scrollContentBackground(.hidden).rillToolPanel()
            .contextMenu(forSelectionType: String.self) { _ in
                EmptyView()
            } primaryAction: { ids in
                if let result = results.first(where: { ids.contains($0.id) }) { open(result) }
            }
            .overlay {
                if results.isEmpty {
                    RillToolEmpty(
                        title: "No matches",
                        detail: "Try a different name, URL or status code.",
                        icon: "magnifyingglass")
                }
            }
            RillToolFooter {
                Spacer()
                Button(actionTitle(for: selected)) {
                    if let selected { open(selected) }
                }
                .buttonStyle(RillButtonStyle(emphasis: .primary))
                .disabled(selected == nil)
                .keyboardShortcut(.defaultAction)
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.rillDialogFrame(.form)
            .onAppear { focused = true }
    }

    private func row(_ result: WorkspaceSearchResult, selected: Bool) -> some View {
        let request =
            result.kind == .request
            ? store.editor.request(result.targetID, in: store.workspace) : nil
        return HStack(spacing: 12) {
            if let method = request?.method {
                Text(verbatim: method.rawValue)
                    .font(.callout.monospaced().bold()).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(methodColor(method)).padding(.horizontal, 5)
                    .frame(width: 68).padding(.vertical, 4)
                    .background(methodColor(method).opacity(0.11), in: Capsule())
                    .help(method.rawValue)
            } else {
                resultIcon(result.kind).frame(width: 68)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: result.title).font(.body.weight(.semibold)).lineLimit(1)
                Text(verbatim: request?.url ?? result.detail)
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(RillPalette.accent)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(result.kind.rawValue.capitalized), \(result.title), \(result.detail)"
        )
        .help(result.title)
    }

    @ViewBuilder private func resultIcon(_ kind: SearchKind) -> some View {
        switch kind {
        case .request: Image(systemName: "network").foregroundStyle(RillPalette.accent)
        case .collection: Image(systemName: "folder.fill").foregroundStyle(MethodSwatch.blue.color)
        case .environment: Image(systemName: "cube.fill").foregroundStyle(MethodSwatch.violet.color)
        case .history: Image(systemName: "clock.arrow.circlepath").foregroundStyle(RillPalette.info)
        }
    }

    private func actionTitle(for result: WorkspaceSearchResult?) -> String {
        if let result, result.kind == .environment,
            result.targetID != store.workspace.selectedEnvironmentID
        {
            return "Use Environment"
        }
        return "Open " + (result?.kind.rawValue.capitalized ?? "Request")
    }

    private func open(_ result: WorkspaceSearchResult) {
        dismiss()
        Task { @MainActor in
            await Task.yield()
            store.activateSearch(result)
        }
    }
}
