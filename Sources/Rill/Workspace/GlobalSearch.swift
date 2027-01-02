import RillCore
import SwiftUI

/// Every entry point uses the same local index. A selection opens after search closes.
@MainActor
struct GlobalSearchResult: Identifiable {
    let id: String
    let title: String
    let detail: String
    let kind: String
    let icon: String
    var tool: WorkspaceTool?
    let action: @MainActor (WorkbenchStore) -> Void

    var subtitle: String {
        guard kind == "Request", let space = detail.firstIndex(of: " "),
            let url = URLComponents(string: String(detail[detail.index(after: space)...])),
            url.host != nil, !url.percentEncodedPath.isEmpty
        else { return detail }
        return String(detail[..<space]) + "   " + url.percentEncodedPath
    }

    func open(in store: WorkbenchStore) {
        guard tool?.isAvailable(in: store) != false else { return }
        action(store)
    }

    static func workspaceTool(_ tool: WorkspaceTool) -> Self {
        Self(
            id: tool.id, title: tool.title, detail: tool.detail, kind: "Tool",
            icon: tool.icon, tool: tool, action: tool.open)
    }

    static func results(_ text: String, in store: WorkbenchStore) -> [Self] {
        let term = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !term.isEmpty else { return [] }
        let tools = WorkspaceTool.search(term).map { workspaceTool($0) }
        let items = store.searchResults(term).map { item in
            let icon =
                switch item.kind {
                case .request: "network"
                case .collection: "folder"
                case .environment: "square.stack.3d.up"
                case .history: "clock.arrow.circlepath"
                }
            let use =
                item.kind == .environment && item.targetID != store.workspace.selectedEnvironmentID
            return Self(
                id: item.id, title: item.title, detail: item.detail,
                kind: use ? "Use environment" : item.kind.rawValue.capitalized, icon: icon
            ) {
                $0.activateSearch(item)
            }
        }
        var actions = navigation.filter {
            $0.title.localizedCaseInsensitiveContains(term)
                || $0.detail.localizedCaseInsensitiveContains(term)
        }
        for source in store.workspace.apiDefinitions ?? []
        where source.title.localizedCaseInsensitiveContains(term) {
            let id = source.id
            actions.append(
                Self(
                    id: "spec-" + id.uuidString, title: source.title,
                    detail: "Open saved definition offline", kind: "API spec",
                    icon: "doc.text.magnifyingglass"
                ) { store in
                    guard store.workspace.apiDefinitions?.contains(where: { $0.id == id }) == true
                    else { return }
                    store.apiSearchSource = id
                    store.showAPITools = true
                })
        }
        // Short queries otherwise match nearly every URL (https) and help article.
        // Keep longer queries searchable by aliases, path, description and help text.
        if term.count < 3 && term.allSatisfy({ $0.isLetter || $0.isNumber }) {
            let prefix = term.lowercased()
            func matches(_ result: Self) -> Bool {
                result.title.lowercased().split { !$0.isLetter && !$0.isNumber }
                    .contains { $0.hasPrefix(prefix) }
            }
            let named = items.filter(matches) + actions.filter(matches) + tools.filter(matches)
            if term.count == 1 || !named.isEmpty { return named }
        }
        let direct = tools.filter { $0.tool?.matchesName(term) == true }
        var results =
            direct + items + actions + tools.filter { $0.tool?.matchesName(term) == false }
        if store.workspace.requests.contains(where: {
            $0.name.localizedCaseInsensitiveContains(term)
                || $0.url.localizedCaseInsensitiveContains(term)
        }) {
            results.append(
                Self(
                    id: "filter", title: "Show matching requests in the sidebar",
                    detail: term, kind: "Filter", icon: "line.3.horizontal.decrease.circle"
                ) { $0.search = term })
        }
        let topics = HelpGuide.bundled.search(term)
        let titled = topics.filter { $0.title.localizedCaseInsensitiveContains(term) }
        let relevant =
            results.isEmpty ? topics : (titled.isEmpty ? Array(topics.prefix(1)) : titled)
        for topic in relevant {
            results.append(
                Self(
                    id: "help-" + topic.id, title: topic.title, detail: topic.category,
                    kind: "Help", icon: "book"
                ) { $0.openGuide(topic.id) })
        }
        return results
    }

    private static let navigation: [Self] =
        [
            Self(
                id: "catalog", title: "Workspace tools",
                detail: "Browse the tool catalog by category",
                kind: "Page", icon: "square.grid.2x2.fill"
            ) { $0.showToolBrowser = true },
            Self(
                id: "home", title: "Home", detail: "Return to quick actions", kind: "Page",
                icon: "house"
            ) {
                $0.selection = nil
                $0.focusedCollectionID = nil
            },
            Self(
                id: "library", title: "Library", detail: "Browse collections and requests",
                kind: "Page",
                icon: "books.vertical"
            ) { $0.openSpaceTab() },
            Self(
                id: "new", title: "New request", detail: "Start blank or use a template",
                kind: "Action",
                icon: "plus"
            ) { $0.chooseNewRequest() },
            Self(
                id: "import", title: "Import request", detail: "Paste cURL, HTTPie or HAR",
                kind: "Action",
                icon: "square.and.arrow.down"
            ) { $0.showCommandImport = true },
            Self(
                id: "postman", title: "Import Postman", detail: "Preview JSON or ZIP",
                kind: "Action",
                icon: "square.and.arrow.down"
            ) { $0.importForeign(.postman) },
            Self(
                id: "insomnia", title: "Import Insomnia", detail: "Preview JSON, YAML or ZIP",
                kind: "Action",
                icon: "square.and.arrow.down"
            ) { $0.importForeign(.insomnia) },
            Self(
                id: "bruno", title: "Import Bruno", detail: "Preview a file, folder or ZIP",
                kind: "Action",
                icon: "square.and.arrow.down"
            ) { $0.importForeign(.bruno) },
            Self(
                id: "help", title: "Help", detail: "Browse the guide", kind: "Page",
                icon: "book"
            ) { $0.showHelp = true },
        ]
        + RillSettingsSection.allCases.map { section in
            Self(
                id: "settings-" + section.rawValue, title: section.rawValue, detail: "Settings",
                kind: "Settings", icon: "gearshape"
            ) { $0.settingsSection = section }
        }
}

/// Keep the accent on the search affordance. Result labels use system text colors.
struct RillSearchInk: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        if environment.colorSchemeContrast == .increased { return AnyShapeStyle(Color.primary) }
        return AnyShapeStyle(
            LinearGradient(
                colors: environment.colorScheme == .dark
                    ? RillSpectrum.colors : [.teal, .blue, .indigo, .purple, .pink, .orange],
                startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

struct GlobalSearch: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var query = ""
    @ViewState private var selectedID: String?
    @ViewState private var focusRequest = 0
    @ViewState private var pendingResult: GlobalSearchResult?

    var body: some View {
        ZStack {
            Color.black.opacity(RillPalette.settingsDimming)
                .onTapGesture { store.showPalette = false }
                .accessibilityHidden(true)
            palette
                .modifier(RillArrival())
                .contentShape(Rectangle())
                .accessibilityAddTraits(.isModal)
                .rillOverlayEscape { store.showPalette = false }
                .onDisappear {
                    // Some results open a native file picker or another modal.
                    if store.workspaceReady { pendingResult?.open(in: store) }
                }
                // Reserve space for seven matches so the field stays still while typing.
                .frame(height: 452, alignment: .top)
        }
    }

    private var palette: some View {
        let expanded = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let results = GlobalSearchResult.results(query, in: store)
        let selected = results.first { $0.id == selectedID } ?? results.first
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "magnifyingglass").font(.system(size: 23, weight: .medium))
                    .foregroundStyle(RillSearchInk()).accessibilityHidden(true)
                    .rillExplain("Search Rill")
                SearchQueryField(
                    query: $query, focusRequest: focusRequest,
                    move: { step($0, in: results) },
                    submit: {
                        if let current = results.first(where: { $0.id == selectedID })
                            ?? results.first
                        {
                            open(current)
                        }
                    }
                )
                .help("Search by name or URL. Use the arrow keys to select and Return to open.")
                .accessibilityHint("Find requests, collections, tools, settings and help")
                .rillControlProbe("search.query")
                .onChange(of: query) { selectedID = nil }
                if !query.isEmpty {
                    Button {
                        query = ""
                        focusRequest += 1
                    } label: {
                        Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(
                            .secondary)
                    }.buttonStyle(.plain).accessibilityLabel("Clear search").help("Clear search")
                        .rillControlProbe("find.clear")
                }
                RillGuideButton(.universalSearch)
                Button {
                    store.showPalette = false
                } label: {
                    Text("esc").font(.callout).foregroundStyle(.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).keyboardShortcut("w")
                    .help("Close search").accessibilityLabel("Close search")
            }.padding(.horizontal, 20).frame(height: 68)
            if expanded {
                Divider()
                if results.isEmpty {
                    Text("No matches. Try a request name, URL or tool.")
                        .foregroundStyle(.secondary).padding(22)
                } else {
                    matches(results, selected: selected?.id)
                }
            }
        }.frame(width: 600).fixedSize(horizontal: false, vertical: true)
            .background { SearchSurface(expanded: expanded) }
            .rillControlProbe("search.palette")
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 18)
            .frame(height: 30).accessibilityAddTraits(.isHeader)
    }

    private func matches(_ results: [GlobalSearchResult], selected: String?) -> some View {
        let count = min(results.count, 7)
        let height = CGFloat(30 + 60 + (count > 1 ? 30 + 42 * (count - 1) : 0))
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    heading("Top hit")
                    ForEach(results) { result in
                        let top = result.id == results.first?.id
                        row(result, top: top, selected: selected == result.id).id(result.id)
                        if top && results.count > 1 { heading("Go to") }
                    }
                }
            }
            .frame(height: height)
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: selected) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }.padding(.horizontal, 10).padding(.bottom, 10)
            .id(query)
    }

    @ViewBuilder private func row(_ result: GlobalSearchResult, top: Bool, selected: Bool)
        -> some View
    {
        let available = result.tool?.isAvailable(in: store) != false
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let button = Button {
            open(result)
        } label: {
            HStack(spacing: 13) {
                Image(systemName: result.icon).font(.system(size: 17, weight: .medium))
                    .frame(width: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    ExplainableToolTitle(title: result.title).lineLimit(1)
                    if top || !available || result.kind == "Request" || result.kind == "History" {
                        Text(
                            verbatim: available
                                ? (top ? result.subtitle : result.detail)
                                : (store.canEdit
                                    ? "Select a request first" : "Workspace unavailable")
                        )
                        .font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
                if selected && available {
                    Image(systemName: "return").foregroundStyle(.secondary).accessibilityHidden(
                        true)
                }
            }.padding(.horizontal, 12).frame(height: top ? 60 : 42).contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 14))
        .background {
            shape.fill(.primary.opacity(selected ? 0.11 : 0))
                .overlay(shape.strokeBorder(.primary.opacity(selected ? 0.15 : 0), lineWidth: 0.7))
                .animation(RillMotion.transition(reduceMotion), value: selected)
                .allowsHitTesting(false)
        }
        .accessibilityHint(result.kind + ". " + result.detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(!available || !store.workspaceReady)
        if let tool = result.tool {
            button.rillExplainTool(tool.title, detail: tool.detail, example: tool.example)
        } else {
            button.help(result.detail)
        }
    }

    private func step(_ delta: Int, in results: [GlobalSearchResult]) {
        guard !results.isEmpty else { return }
        let index = results.firstIndex { $0.id == selectedID } ?? 0
        selectedID = results[min(max(0, index + delta), results.count - 1)].id
    }

    private func open(_ result: GlobalSearchResult) {
        guard store.workspaceReady, result.tool?.isAvailable(in: store) != false else { return }
        pendingResult = result
        store.showPalette = false
    }
}

/// The request editor and Search share a window and its native field editor.
/// Only presentation and Clear start a new handoff. Changing results must
/// preserve the caret and leave deliberate keyboard navigation alone.
private struct SearchQueryField: NSViewRepresentable {
    @Binding var query: String
    let focusRequest: Int
    let move: (Int) -> Void
    let submit: () -> Void

    func makeNSView(context: Context) -> Field {
        let field = Field(string: query)
        field.delegate = field
        let font = NSFont.systemFont(ofSize: 22)
        field.font = font
        field.placeholderAttributedString = NSAttributedString(
            string: "Search Rill",
            attributes: [
                .font: font, .foregroundColor: NSColor.labelColor.withAlphaComponent(0.62),
            ])
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.isAutomaticTextCompletionEnabled = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel("Search Rill")
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        field.input = self
        field.isEnabled = context.environment.isEnabled
        let editor = field.currentEditor() as? NSTextView
        if editor?.hasMarkedText() != true, (editor?.string ?? field.stringValue) != query {
            field.stringValue = query
        }
        if field.requestedFocus != focusRequest {
            field.requestedFocus = focusRequest
            field.requestInitialFocus()
        }
    }

    static func dismantleNSView(_ field: Field, coordinator: ()) {
        field.cancelInitialFocus()
        field.delegate = nil
        field.input = nil
    }

    final class Field: InitialFocusField, NSTextFieldDelegate {
        var input: SearchQueryField?
        var requestedFocus: Int?

        func controlTextDidChange(_ notification: Notification) {
            guard let editor = currentEditor() as? NSTextView, !editor.hasMarkedText() else {
                return
            }
            input?.query = editor.string
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector)
            -> Bool
        {
            guard let input, !textView.hasMarkedText() else { return false }
            switch selector {
            case #selector(NSResponder.moveDown(_:)): input.move(1)
            case #selector(NSResponder.moveUp(_:)): input.move(-1)
            case #selector(NSResponder.insertNewline(_:)): input.submit()
            default: return false
            }
            return true
        }
    }
}

/// Draw the glass over the workbench itself. A separate sheet adds a window
/// background and shadow with different corners, and obscures the glass backdrop.
private struct SearchSurface: View {
    let expanded: Bool
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: expanded ? 24 : 32, style: .continuous)
        if reduceTransparency || contrast == .increased {
            shape.fill(RillPalette.dialog)
                .overlay { RillOutline(shape: shape) }
        } else if #available(macOS 26.0, *) {
            // Regular glass diffuses underlying editor text while retaining live refraction.
            Color.clear.glassEffect(.regular, in: shape)
                .overlay {
                    if !expanded {
                        shape.fill(
                            RadialGradient(
                                colors: [.cyan.opacity(0.14), .indigo.opacity(0.06), .clear],
                                center: .leading, startRadius: 0, endRadius: 165))
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    .white.opacity(0.13), .clear, .clear, .white.opacity(0.05),
                                ],
                                startPoint: .top, endPoint: .bottom))
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    .white.opacity(0.6), .cyan.opacity(0.22), .clear,
                                    .purple.opacity(0.13), .white.opacity(0.52),
                                ],
                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    }
                }
        } else {
            shape.fill(.thinMaterial)
                .overlay { RillOutline(shape: shape) }
                .shadow(color: .black.opacity(0.22), radius: 20, y: 10)
        }
    }
}
