import RillCore
import SwiftUI

struct HelpArticle: View {
    let topic: HelpSection
    let related: [HelpSection]
    let compact: Bool
    let open: (String) -> Void
    let ask: ((String) -> Void)?

    var body: some View {
        RillScrollView {
            VStack(alignment: .leading, spacing: compact ? 18 : 24) {
                introduction
                if topic.id == "contact" { HelpContacts() }
                if !topic.steps.isEmpty {
                    Divider()
                    steps
                }
                if let note = topic.note {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "lightbulb").font(.headline)
                            .foregroundStyle(RillPalette.accent)
                            .accessibilityLabel("Tip")
                        Text(verbatim: note).lineSpacing(3).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(15)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RillPalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                }
                if let prompt = topic.prompt, let ask {
                    suggestion(prompt, action: ask)
                }
                if !related.isEmpty { relatedTopics }
            }
            .frame(maxWidth: 660, alignment: .leading)
            .padding(.horizontal, compact ? 24 : 36)
            .padding(.top, compact ? 4 : 12).padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
    }

    private var introduction: some View {
        HStack(spacing: compact ? 12 : 20) {
            VStack(alignment: .leading, spacing: 10) {
                Text(topic.title)
                    .font(.system(size: compact ? 24 : 29, weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                    .rillControlProbe("help.article." + topic.id)
                Text(verbatim: topic.body)
                    .font(.system(size: compact ? 14 : 15))
                    .lineSpacing(3).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            illustration
                .aspectRatio(1.52, contentMode: .fit)
                .frame(width: compact ? 122 : 170)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var illustration: some View {
        switch topic.id {
        case "welcome", "install", "changes", "release", "accessibility", "license":
            HelpMapIllustration()
        case "workspace", "collection", "sidebar", "import", "backup", "history", "reports":
            LibraryIllustration()
        case "ask-rill", "apple", "bob", "chat-history", "sharing", "contact":
            ChatIllustration()
        case "runner", "mocks", "api", "graphql", "streams", "grpc", "brokers", "cli", "cli-run":
            CollectionIllustration()
        default:
            WelcomeIllustration()
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: compact ? 14 : 18) {
            ForEach(topic.steps.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(index + 1)").font(.system(.body, design: .rounded, weight: .bold))
                        .monospacedDigit().foregroundStyle(RillPalette.accent)
                        .frame(width: 26, height: 26)
                        .background(RillPalette.accent.opacity(0.12), in: Circle())
                        .accessibilityLabel("Step \(index + 1)")
                    Text(verbatim: topic.steps[index])
                        .font(.system(size: 14)).lineSpacing(4).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func suggestion(_ prompt: String, action: @escaping (String) -> Void) -> some View {
        Button {
            action(prompt)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "sparkles").font(.title2)
                    .foregroundStyle(Color(nsColor: RillSyntax.violet))
                VStack(alignment: .leading, spacing: 5) {
                    Text("Ask Rill").font(.headline)
                    Text(verbatim: prompt).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
            }
            .padding(16)
            .background(
                LinearGradient(
                    colors: [.purple.opacity(0.10), .cyan.opacity(0.07), .mint.opacity(0.08)],
                    startPoint: .leading, endPoint: .trailing),
                in: RoundedRectangle(cornerRadius: 14)
            )
            .overlay { RillOutline(shape: RoundedRectangle(cornerRadius: 14)) }
            .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 14))
        .help("Open an editable question in Ask Rill without sending it.")
        .accessibilityLabel("Ask Rill").accessibilityValue(prompt)
        .accessibilityHint("Opens a draft for review. Nothing is sent.")
        .rillControlProbe("help.ask")
    }

    private var relatedTopics: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Related topics").font(.headline).accessibilityAddTraits(.isHeader)
                .padding(.bottom, 6)
            ForEach(related) { item in
                Button {
                    open(item.id)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.icon).frame(width: 20).accessibilityHidden(true)
                        Text(item.title).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption)
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(RillPalette.accent).font(.body.weight(.medium))
                    .padding(.vertical, 7).padding(.horizontal, 8).contentShape(Rectangle())
                }
                .buttonStyle(RillInlineButtonStyle())
                .rillControlProbe("help.related." + item.id)
            }
        }
    }
}

/// Only fixed project URLs leave the guide. Never include a search, message or workspace context.
private struct HelpContacts: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Public on GitHub").font(.headline).accessibilityAddTraits(.isHeader)
            Text("Remove credentials, private URLs and personal details before posting.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            link("Report a bug", "ladybug", "issues/new?template=bug_report.yml", "public.bug")
            link(
                "Request a feature", "lightbulb", "issues/new?template=feature_request.yml",
                "public.feature")
            link(
                "Ask a question", "bubble.left.and.bubble.right", "discussions/categories/q-a",
                "public.question")
            link(
                "Request a private conversation", "envelope", "issues/new?template=contact.yml",
                "public.contact",
                detail:
                    "The request is public. Use a neutral title and leave out names and sensitive details."
            )
            Divider().padding(.vertical, 6)
            Text("Private security report").font(.headline).accessibilityAddTraits(.isHeader)
            link(
                "Report a vulnerability privately", "lock.shield", "security/advisories/new",
                "private")
        }
    }

    @ViewBuilder private func link(
        _ title: String, _ icon: String, _ path: String, _ probe: String, detail: String? = nil
    ) -> some View {
        if let destination = URL(string: "https://github.com/alby-raju/Rill/" + path) {
            Link(destination: destination) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: icon).frame(width: 20).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.body.weight(.semibold))
                        if let detail {
                            Text(detail).font(.callout).foregroundStyle(Color.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }.multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right").font(.callout).accessibilityHidden(true)
                }
                .foregroundStyle(RillPalette.accent)
                .padding(9).contentShape(Rectangle())
            }
            .buttonStyle(RillInlineButtonStyle())
            .help("Open GitHub in your browser. Nothing is submitted automatically.")
            .accessibilityHint("Opens GitHub in your browser.")
            .rillControlProbe("help." + probe)
        }
    }
}
