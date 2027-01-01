import RillCore
import SwiftUI

private extension EnvironmentValues {
    @Entry var explainingTool = false
}

/// Highlight just the name while keeping the entire tool row available to Option-click.
struct ExplainableToolTitle: View {
    let title: String
    @SwiftUI.Environment(\.explainingTool) private var highlighted

    var body: some View {
        Text(verbatim: title).font(.body.weight(.medium))
            .underline(highlighted, color: RillPalette.accent)
    }
}

extension View {
    /// The tool browser can explain a destination before the user opens it.
    func rillExplainTool(_ title: String, detail: String, example: String) -> some View {
        modifier(ExplainLabel(term: RillTerm("workspace", title, detail, example), tool: true))
    }

    /// Attach only to product labels. A field's editable value and standard
    /// text context menu should never participate in a glossary lookup.
    @ViewBuilder func rillExplain(_ label: String) -> some View {
        if let term = RillTerm.named(label) {
            modifier(ExplainLabel(term: term))
        } else {
            self
        }
    }
}

/// A first-use cue lives in the existing status line. Keep the shortcut available
/// in the guide after the user has tried it or dismissed the hint.
struct ExplanationShortcut: View {
    static let learnedKey = "rill.learnedOptionClick"
    @AppStorage(learnedKey) private var learned = false
    @State private var optionDown = false
    @State private var showing = false
    @State private var hovering = false
    var article: String = "basics"

    var body: some View {
        if !learned || showing {
            HStack(spacing: 6) {
                Button {
                    showing.toggle()
                } label: {
                    ViewThatFits(in: .horizontal) {
                        hint(compact: false)
                        hint(compact: true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Explain a term")
                .accessibilityHint(
                    "Hold Option to highlight labels, then click one for an explanation."
                )
                .help("Browse explanations or hold Option and click a highlighted label.")
                .rillControlProbe("explain.shortcut")
                .rillDropdown(isPresented: $showing, placement: .adaptive) { room, close in
                    RillGlossary(article: article, close: close)
                        .frame(width: 364, height: min(room, 350))
                }
                if !learned {
                    Button {
                        learned = true
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                            .frame(width: 14).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .opacity(hovering ? 1 : 0.6)
                    .accessibilityLabel("Dismiss shortcut tip").help("Dismiss shortcut tip")
                    .rillControlProbe("explain.shortcut.dismiss")
                }
            }
            .onHover { hovering = $0 }
            .onModifierKeysChanged(mask: [.option, .command, .control, .shift]) { _, keys in
                optionDown = keys == .option
            }
        }
    }

    private func hint(compact: Bool) -> some View {
        HStack(spacing: 5) {
            if !compact && !optionDown { Text("Hold") }
            Text("⌥ Option")
                .fontWeight(.semibold)
                .foregroundStyle(RillPalette.accent)
                .padding(.horizontal, 5)
                .background {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(RillPalette.accent.opacity(optionDown || hovering ? 0.2 : 0.1))
                        .padding(.vertical, -2)
                }
            if optionDown {
                Text(compact ? "Click a label" : "Click an underlined label for help")
            } else {
                Text(compact ? "+ click for help" : "to highlight labels, then click one for help")
            }
        }
        .fixedSize()
    }
}

private struct ExplainLabel: ViewModifier {
    let term: RillTerm
    var tool = false
    @State private var showing = false
    @State private var highlighted = false

    func body(content: Content) -> some View {
        content
            .environment(\.explainingTool, tool && (highlighted || showing))
            .overlay(alignment: .bottom) {
                if !tool && (highlighted || showing) {
                    Capsule().fill(RillPalette.accent).frame(height: 1.5)
                        .offset(y: 2).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .onModifierKeysChanged(mask: [.option, .command, .control, .shift]) { _, flags in
                highlighted = flags == .option
            }
            .highPriorityGesture(
                TapGesture().modifiers(.option).onEnded {
                    showing = true
                    if !RillPreview.preferences.bool(forKey: ExplanationShortcut.learnedKey) {
                        RillPreview.preferences.set(true, forKey: ExplanationShortcut.learnedKey)
                    }
                }
            )
            .contextMenu {
                Button("Explain “\(term.title)”", systemImage: "text.magnifyingglass") {
                    showing = true
                }
            }
            .accessibilityAction(named: "Explain \(term.title)") { showing = true }
            .help(term.meaning + "\nOption-click for an example.")
            .rillControlProbe("explain." + term.title)
            .rillDropdown(isPresented: $showing, placement: .adaptive) { room, close in
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Label("Quick explanation", systemImage: "text.magnifyingglass")
                            .font(.callout.weight(.semibold)).foregroundStyle(RillPalette.accent)
                        Spacer()
                        TermCloseButton(close: close)
                    }.padding(.horizontal, 16).padding(.top, 12)
                    ViewThatFits(in: .vertical) {
                        TermDefinition(term: term).fixedSize(horizontal: false, vertical: true)
                        RillScrollView { TermDefinition(term: term) }.frame(
                            height: max(1, room - 36))
                    }
                }
                .frame(width: 348)
            }
    }
}

private struct TermDefinition: View {
    let term: RillTerm
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: term.title)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .accessibilityAddTraits(.isHeader)
                .rillControlProbe("definition." + term.title)
            Text(verbatim: term.meaning)
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(RillPalette.accent.opacity(0.65))
                    .frame(width: 3).accessibilityHidden(true)
                Text(verbatim: term.example).foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.body).lineSpacing(2).textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 18)
    }
}

private struct TermCloseButton: View {
    let close: () -> Void
    var body: some View {
        Button(action: close) {
            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary).frame(width: 24, height: 24).contentShape(Circle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 12))
        .accessibilityLabel("Close").help("Close (Esc)")
        .rillControlProbe("terms.close")
    }
}

struct RillGlossary: View {
    let article: String
    var back: (() -> Void)?
    let close: () -> Void
    @State private var query = ""
    @State private var selected: RillTerm?
    @State private var chapter: HelpSection?
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if selected != nil || back != nil {
                    Button {
                        if chapter != nil {
                            chapter = nil
                        } else if selected != nil {
                            selected = nil
                        } else {
                            back?()
                        }
                    } label: {
                        Label(
                            chapter != nil
                                ? "Definition" : selected == nil ? "Quick guide" : "Terms",
                            systemImage: "chevron.left"
                        )
                        .font(.callout.weight(.semibold)).foregroundStyle(RillPalette.accent)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RillInlineButtonStyle(radius: 8))
                    .rillControlProbe("terms.back")
                    Divider().frame(height: 12)
                }
                Text(chapter == nil ? "Explain a term" : "Rill Help").font(
                    .callout.weight(.semibold))
                Spacer(minLength: 0)
                TermCloseButton(close: close)
            }.padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 10)
            if let chapter {
                Divider()
                GuideReading(article: chapter)
            } else if let selected {
                Divider()
                RillScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        TermDefinition(term: selected)
                        if let related = HelpGuide.bundled.section(selected.article) {
                            chapterLink(related)
                        }
                    }
                }
            } else {
                let terms = RillTerm.matches(query, near: article)
                RillSearchField(
                    "Find a term across Rill", text: $query, focus: $searching,
                    size: .compact, probe: "terms.search"
                )
                .onSubmit { selected = terms.first }
                .padding(.horizontal, 14).padding(.bottom, 8)
                .onAppear { searching = true }
                if terms.isEmpty {
                    Spacer()
                    Text("No matching terms").font(.headline)
                    Text("Try a shorter name or abbreviation.").foregroundStyle(.secondary)
                        .font(.callout).padding(.top, 4)
                    Spacer()
                } else {
                    RillScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(terms) { term in
                                if query.isEmpty
                                    && term.id == terms.first(where: { $0.article != article })?.id
                                {
                                    heading("Across Rill")
                                } else if query.isEmpty && term.id == terms.first?.id {
                                    heading("In this section")
                                }
                                Button {
                                    selected = term
                                } label: {
                                    HStack {
                                        Text(verbatim: term.title).font(.body.weight(.medium))
                                            .multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                        Image(systemName: "chevron.right").font(.caption)
                                            .foregroundStyle(.secondary)
                                    }.padding(.horizontal, 9).padding(.vertical, 8)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(RillInlineButtonStyle(radius: 8))
                                .rillControlProbe("terms.pick." + term.title)
                            }
                        }.padding(.horizontal, 8)
                    }.id(query)
                }
                Divider().padding(.horizontal, 14)
                Text("Hold Option to highlight labels. Click one to explain it.")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.vertical, 10)
            }
        }
    }

    private func chapterLink(_ related: HelpSection) -> some View {
        Button {
            chapter = related
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "book")
                    Text(verbatim: related.title).font(.callout.weight(.semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption)
                }.foregroundStyle(RillPalette.accent)
                Text(verbatim: related.body).font(.callout).lineLimit(2).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            .padding(12)
            .background(RillPalette.accent.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 10))
        .accessibilityHint("Read this chapter offline")
        .rillControlProbe("terms.chapter." + related.id)
        .padding(.horizontal, 14).padding(.bottom, 14)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(RillPalette.accent)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9).padding(.vertical, 6)
    }
}
