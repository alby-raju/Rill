import SwiftUI

/// Filtering only affects the list. Never change the active environment, the editor
/// selection or a credential because another row happened to match a search.
struct ToolSidebar<Item: Identifiable, Row: View>: View where Item.ID == UUID {
    let title: String
    let items: [Item]
    let selection: UUID?
    let name: KeyPath<Item, String>
    var limit: Int?
    @ViewBuilder var row: (Item) -> Row
    @ViewState private var query = ""

    var body: some View {
        let phrase = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches =
            phrase.isEmpty
            ? items
            : items.filter {
                $0[keyPath: name].localizedCaseInsensitiveContains(phrase)
            }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.system(size: 16, weight: .semibold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(
                    phrase.isEmpty
                        ? "\(items.count)" + (limit.map { "/\($0)" } ?? "")
                        : "\(matches.count) of \(items.count)"
                )
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }.padding(.horizontal, 4)
            if items.count > 5 || !query.isEmpty {
                RillSearchField(
                    "Filter by name", text: $query, size: .compact, probe: "tools.filter")
            }
            ScrollViewReader { reader in
                RillScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(matches) { item in row(item).id(item.id) }
                        if matches.isEmpty {
                            Text(items.isEmpty ? "No saved items" : "No matching names")
                                .font(.callout).foregroundStyle(.secondary).padding(.vertical, 12)
                        }
                    }
                }
                .onChange(of: selection, initial: true) { _, next in
                    guard let next else { return }
                    if !matches.contains(where: { $0.id == next }) { query = "" }
                    reader.scrollTo(next)
                }
                .onChange(of: query) { _, text in
                    if text.isEmpty, let selection { reader.scrollTo(selection) }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(12).frame(minWidth: 210, idealWidth: 244, maxWidth: 264, maxHeight: .infinity)
        .rillToolPanel()
    }
}
