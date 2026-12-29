import RillCore
import SwiftUI

struct RequestSearch: View {
    @EnvironmentObject var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) var dismiss
    @ViewState<String> private var query = ""
    @FocusState private var focused: Bool
    var body: some View {
        let results = store.searchResults(query)
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            HStack(spacing: RillSpacing.controls) {
                RillSearchField(
                    "Find requests, collections, environments or history", text: $query,
                    focus: $focused
                )
                .onSubmit {
                    if !query.isEmpty, results.count == 1, let match = results.first {
                        open(match)
                    }
                }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Divider()
            List(results) { result in
                Button {
                    open(result)
                } label: {
                    HStack {
                        Text(result.kind.rawValue.capitalized).font(.caption).foregroundStyle(
                            .secondary
                        ).frame(width: 90, alignment: .leading)
                        VStack(alignment: .leading) {
                            Text(result.title).font(.body.weight(.medium)).lineLimit(1)
                            Text(result.detail).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .row)).help(result.title)
            }
            .listStyle(.plain).scrollContentBackground(.hidden)
            .overlay {
                if results.isEmpty {
                    RillToolEmpty(
                        title: query.isEmpty ? "Nothing to search yet" : "No matches",
                        detail: query.isEmpty
                            ? "Create a request or import a collection to get started."
                            : "Try a different name, URL or status code.",
                        icon: "magnifyingglass")
                }
            }
        }.padding(RillSpacing.sheet).frame(width: 720, height: 400).rillToolControls()
            .onAppear { focused = true }
    }

    private func open(_ result: WorkspaceSearchResult) {
        dismiss()
        Task { @MainActor in
            await Task.yield()
            store.activateSearch(result)
        }
    }
}
