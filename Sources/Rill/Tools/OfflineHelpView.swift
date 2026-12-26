import RillCore
import SwiftUI

struct HelpSection: Codable, Identifiable { let id: String, title: String, body: String }
struct OfflineHelpView: View {
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState<String> private var query = ""
    @ViewState<[HelpSection]> private var sections = []
    private var matches: [HelpSection] {
        sections.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
                || $0.body.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        let results = matches
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                RillToolHeading(
                    title: "Rill Help", subtitle: "Search the offline guide.",
                    icon: "book")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField("Search offline help", text: $query).accessibilityLabel("Search offline help")
            RillScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if results.isEmpty && !query.isEmpty {
                        RillToolEmpty(
                            title: "No matching topics",
                            detail: "Try a shorter phrase or clear the search field.",
                            icon: "magnifyingglass")
                    }
                    ForEach(results) { section in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(section.title).font(.headline).accessibilityAddTraits(.isHeader)
                            Text(section.body).lineSpacing(3).textSelection(.enabled).frame(
                                maxWidth: .infinity, alignment: .leading)
                        }.padding(RillSpacing.section).rillToolPanel()
                    }
                }
            }
        }.padding(RillSpacing.sheet).rillSheetFrame(width: 850, height: 720).rillToolControls()
            .onAppear {
                if let url = RillResources.url(forResource: "Help", withExtension: "json"),
                    let data = try? Data(contentsOf: url)
                {
                    sections = (try? JSONDecoder().decode([HelpSection].self, from: data)) ?? []
                }
            }
    }
}
