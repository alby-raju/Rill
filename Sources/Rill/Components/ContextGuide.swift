import RillCore
import SwiftUI

/// Short, task-specific instructions. The optional longer reading comes from the same
/// local handbook as Rill Help. No request, credentials or provider are needed.
struct RillGuide: Sendable {
    let article: String
    let question: String
    let purpose: String
    let steps: [String]

    init(_ article: String, _ question: String, _ purpose: String, _ steps: String...) {
        self.article = article
        self.question = question
        self.purpose = purpose
        self.steps = steps
    }
}

struct RillGuideButton: View {
    let guide: RillGuide
    @ViewState private var showing = false
    @ViewState private var hovered = false

    init(_ guide: RillGuide) { self.guide = guide }

    var body: some View {
        Button {
            showing.toggle()
        } label: {
            Image(systemName: showing ? "questionmark.circle.fill" : "questionmark.circle")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(hovered || showing ? RillPalette.accent : Color.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 12, showsGlass: false))
        .onHover { hovered = $0 }
        .accessibilityLabel("Help · " + guide.question)
        .help(guide.question + "\nBrowse terms here or Option-click a highlighted label.")
        .rillControlProbe("guide." + guide.article)
        .rillDropdown(isPresented: $showing, placement: .adaptive) { room, close in
            GuideCard(guide: guide, close: close)
                .frame(width: 364, height: min(room, 350))
        }
        .onChange(of: guide.question) { showing = false }
    }
}

/// Keep both reading depths in one panel so a draft or a live session stays open.
private struct GuideCard: View {
    let guide: RillGuide
    let close: () -> Void
    @ViewState private var reading = false
    @ViewState private var terms = false

    var body: some View {
        let chapter = HelpGuide.bundled.section(guide.article)
        let article = reading ? chapter : nil
        if terms {
            RillGlossary(article: guide.article, back: { terms = false }, close: close)
        } else {
            guideContent(chapter, article)
        }
    }

    private func guideContent(_ chapter: HelpSection?, _ article: HelpSection?) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: chapter?.icon ?? "book")
                    .accessibilityHidden(true)
                Text(reading ? "Rill Help" : "Quick guide")
                    .font(.system(.callout, design: .rounded, weight: .semibold))
                Spacer()
                Button("Explain a term") { terms = true }
                    .font(.callout.weight(.medium))
                    .buttonStyle(RillInlineButtonStyle(radius: 8))
                    .rillControlProbe("guide.terms")
                Divider().frame(height: 14)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24).contentShape(Circle())
                        .foregroundStyle(Color.primary.opacity(0.75))
                }
                .buttonStyle(RillInlineButtonStyle(radius: 12))
                .accessibilityLabel("Close guide").help("Close guide (Esc)")
                .rillControlProbe("guide.close")
            }
            .foregroundStyle(RillPalette.accent)
            .padding(.leading, 18).padding(.trailing, 12).padding(.top, 12)
            if let article {
                GuideReading(article: article)
            } else {
                GuideReading(guide: guide)
            }
            if let chapter {
                Divider().padding(.horizontal, 16)
                Button {
                    reading.toggle()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: reading ? "arrow.left" : "book")
                        Text(reading ? "Back to quick guide" : chapter.title)
                            .font(.callout.weight(.semibold)).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if !reading { Image(systemName: "chevron.right").font(.caption) }
                    }
                    .foregroundStyle(RillPalette.accent).padding(10).contentShape(Rectangle())
                }
                .buttonStyle(RillInlineButtonStyle())
                .help(reading ? "Return to the first steps" : "Read this chapter offline")
                .rillControlProbe("guide.read")
                .padding(.horizontal, 8).padding(.vertical, 4)
            }
        }
    }
}

struct GuideReading: View {
    private let title: String
    private let summary: String
    private let steps: [String]
    private let note: String?
    private let isChapter: Bool

    init(guide: RillGuide) {
        title = guide.question
        summary = guide.purpose
        steps = guide.steps
        note = nil
        isChapter = false
    }

    init(article: HelpSection) {
        title = article.title
        summary = article.body
        steps = article.steps
        note = article.note
        isChapter = true
    }

    var body: some View {
        RillScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: title)
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                        .rillControlProbe(isChapter ? "guide.chapter" : "guide.summary")
                    Text(verbatim: summary)
                        .foregroundStyle(.secondary)
                }

                ForEach(steps.indices, id: \.self) { index in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(index + 1)")
                            .font(.system(.caption, design: .rounded, weight: .bold))
                            .foregroundStyle(RillPalette.accent)
                            .frame(width: 20, height: 20)
                            .background(RillPalette.accent.opacity(0.13), in: Circle())
                            .accessibilityLabel("Step \(index + 1)")
                        Text(verbatim: steps[index])
                    }.accessibilityElement(children: .combine)
                }
                if let note {
                    Divider()
                    Text(verbatim: note).foregroundStyle(.secondary)
                }
            }
            .font(.body).lineSpacing(2).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 18).padding(.vertical, 10)

        }
    }
}
