import RillCore
import SwiftUI

struct OfflineHelpView: View {
    private struct Page: Equatable {
        var id: String?
        var query = ""
    }

    private let guide = HelpGuide.bundled
    private let ask: ((String) -> Void)?
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState private var page: Page
    @ViewState private var history = [Page]()
    @ViewState private var forward = [Page]()
    @ViewState private var showTerms = false
    @FocusState private var searching: Bool
    @FocusState private var focusedTopic: String?

    init(initialTopic: String? = nil, initialQuery: String = "", ask: ((String) -> Void)? = nil) {
        _page = ViewState(
            initialValue: Page(
                id: initialTopic ?? HelpGuide.bundled.sections.first?.id, query: initialQuery))
        self.ask = ask
    }

    var body: some View {
        let filtering = !page.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let matches = filtering ? guide.search(page.query) : guide.sections
        let topic = matches.first { $0.id == page.id } ?? matches.first
        GeometryReader { size in
            HStack(spacing: 0) {
                sidebar(matches, selected: topic?.id, filtering: filtering)
                    .frame(width: min(290, max(232, size.size.width * 0.29)))
                    .background(RillPalette.request)
                Divider()
                VStack(spacing: 0) {
                    toolbar(topic)
                    if let topic {
                        HelpArticle(
                            topic: topic, related: topic.related.compactMap { guide.section($0) },
                            compact: size.size.width < 900 || size.size.height < 650,
                            open: { open($0) },
                            ask: ask.map { action in
                                { prompt in
                                    dismiss()
                                    Task { @MainActor in
                                        await Task.yield()
                                        action(prompt)
                                    }
                                }
                            }
                        )
                        .id(topic.id)
                    } else if guide.sections.isEmpty {
                        RillToolEmpty(
                            title: "The offline guide is unavailable",
                            detail: "Reinstall Rill to restore the bundled guide.",
                            icon: "book.closed")
                    } else {
                        noMatches
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RillPalette.response)
            }
        }
        .frame(
            minWidth: 740, idealWidth: 960, maxWidth: 1060,
            minHeight: 500, idealHeight: 680, maxHeight: 760
        )
        .presentationSizing(.fitted)
        .rillToolControls()
    }

    private func toolbar(_ topic: HelpSection?) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                Button("Back", systemImage: "chevron.left") {
                    guard let previous = history.popLast() else { return }
                    forward.append(page)
                    display(previous)
                }.disabled(history.isEmpty).keyboardShortcut("[")
                    .help("Back (⌘[)").rillControlProbe("help.back")
                Button("Forward", systemImage: "chevron.right") {
                    guard let next = forward.popLast() else { return }
                    history.append(page)
                    display(next)
                }.disabled(forward.isEmpty).keyboardShortcut("]")
                    .help("Forward (⌘])")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
            Divider().frame(height: 16)
            Text(topic?.category ?? "Rill Help")
                .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            Spacer()
            Button("Explain a term", systemImage: "text.magnifyingglass") {
                showTerms.toggle()
            }
            .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
            .rillControlProbe("help.terms")
            .rillDropdown(isPresented: $showTerms, trailing: true, placement: .adaptive) {
                room, close in
                RillGlossary(article: topic?.id ?? "basics", close: close)
                    .frame(width: 364, height: min(room, 350))
            }
            RillDialogCloseButton { dismiss() }.keyboardShortcut(.cancelAction)
                .rillControlProbe("help.done")
        }
        .padding(.horizontal, 22).frame(height: 62)
    }

    private func sidebar(_ matches: [HelpSection], selected: String?, filtering: Bool) -> some View
    {
        let rows = filtering ? matches : matches.filter { $0.id != "contact" }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                RillToolIcon(icon: "book.pages", side: 32, tint: RillPalette.accent)
                    .accessibilityHidden(true)
                Text("Rill Help").accessibilityAddTraits(.isHeader)
            }
            .font(.system(.title2, design: .rounded, weight: .bold))
            .padding(.horizontal, 20).frame(height: 62)
            searchField(selected: selected).padding(.horizontal, 14).padding(.bottom, 6)
            ScrollViewReader { proxy in
                RillScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if filtering {
                            heading(rows.count == 1 ? "1 result" : "\(rows.count) results")
                        }
                        ForEach(rows.indices, id: \.self) { index in
                            let item = rows[index]
                            if !filtering
                                && (index == 0 || rows[index - 1].category != item.category)
                            {
                                heading(item.category)
                            }
                            row(item, selected: selected == item.id).id(item.id)
                        }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 14)
                }
                .onChange(of: Page(id: selected, query: page.query), initial: true) { _, current in
                    if let id = current.id { proxy.scrollTo(id) }
                }
            }
            if guide.section("contact") != nil {
                Divider()
                Button {
                    open("contact")
                } label: {
                    Label("Contact & feedback", systemImage: "bubble.left.and.bubble.right")
                        .font(.body.weight(.semibold)).foregroundStyle(RillPalette.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10).contentShape(Rectangle())
                }
                .buttonStyle(RillInlineButtonStyle())
                .accessibilityAddTraits(selected == "contact" ? .isSelected : [])
                .rillControlProbe("help.contact")
                .padding(.horizontal, 10).padding(.vertical, 9)
            }
        }
        .onKeyPress(keys: [.upArrow, .downArrow]) { key in
            guard !rows.isEmpty, searching || focusedTopic != nil,
                key.modifiers.intersection([.command, .control, .option, .shift]).isEmpty
            else { return .ignored }
            let origin = searching ? selected : focusedTopic
            let index = rows.firstIndex { $0.id == origin } ?? -1
            let next = min(rows.count - 1, max(0, index + (key.key == .upArrow ? -1 : 1)))
            page.id = rows[next].id
            if searching {
                // Keep the insertion point in the field while browsing results.
                AccessibilityNotification.Announcement(rows[next].title).post()
            } else {
                focusedTopic = rows[next].id
            }
            return .handled
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.leading, 10).padding(.top, 14).padding(.bottom, 5)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ item: HelpSection, selected: Bool) -> some View {
        Button {
            open(item.id, query: page.query)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.icon).frame(width: 18).accessibilityHidden(true)
                    .foregroundStyle(selected ? RillPalette.accent : RillPalette.info)
                Text(item.title).font(.body.weight(selected ? .semibold : .regular))
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(
                RillPalette.accent.opacity(selected ? 0.13 : 0),
                in: RoundedRectangle(cornerRadius: 9)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 9))
        .focused($focusedTopic, equals: item.id)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .rillControlProbe("help.topic." + item.id)
    }

    private func searchField(selected: String?) -> some View {
        HStack(spacing: 6) {
            Button("Focus search", systemImage: "magnifyingglass") { searching = true }
                .keyboardShortcut("f").help("Search offline help (⌘F)")
            TextField(
                "Search offline help",
                text: Binding(
                    get: { page.query },
                    set: {
                        page = Page(id: $0.isEmpty ? selected : nil, query: String($0.prefix(512)))
                    })
            )
            .textFieldStyle(.plain).focused($searching)
            .accessibilityLabel("Search offline help")
            .accessibilityHint(
                "Use the up and down arrows to browse. Press Return to open a topic."
            )
            .onSubmit { if let selected { open(selected) } }
            .rillControlProbe("help.search")
            if !page.query.isEmpty {
                Button("Clear search", systemImage: "xmark.circle.fill") {
                    page = Page(id: selected)
                    searching = true
                }
                .help("Clear search").rillControlProbe("help.clear")
            } else {
                Text("⌘F").font(.caption).foregroundStyle(.secondary)
                    .padding(.trailing, 10).accessibilityHidden(true)
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
        .font(.callout)
        .padding(.horizontal, 4).frame(height: RillControlSize.standard.height)
        .modifier(RillFieldSurface(focused: searching, radius: RillControlSize.standard.height / 2))
    }

    private var noMatches: some View {
        VStack(spacing: 12) {
            LibraryIllustration().frame(width: 176, height: 116)
            Text("No matching topics").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text("Try a shorter phrase, such as “import” or “TLS”.").foregroundStyle(.secondary)
            Button("Browse all topics") {
                page = Page(id: nil)
                searching = true
            }.padding(.top, 8)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func open(_ id: String, query: String = "") {
        searching = false
        let next = Page(id: id, query: query)
        guard page != next else { return }
        history.append(page)
        forward.removeAll()
        if history.count > 50 { history.removeFirst() }
        display(next)
    }

    private func display(_ target: Page) {
        searching = false
        page = target
        // A history entry can be a live search with its first match implicitly selected.
        if let topic = target.id.flatMap({ guide.section($0) }) ?? guide.search(target.query).first
        {
            AccessibilityNotification.Announcement(topic.title).post()
        }
    }
}
