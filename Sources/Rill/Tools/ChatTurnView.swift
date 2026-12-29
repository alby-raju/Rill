import SwiftUI

/// The same local artwork represents the same sender in every conversation.
/// No account, contact image or provider identity is inferred from message text.
struct ChatAvatar: View {
    enum Sender { case user, rill }

    let sender: Sender
    var size: CGFloat = 30
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Group {
            if sender == .user {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.37, green: 0.36, blue: 0.78),
                                Color(red: 0.25, green: 0.20, blue: 0.58),
                            ],
                            startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .overlay {
                        Image(systemName: "person.fill")
                            .font(.system(size: size * 0.54, weight: .medium)).foregroundStyle(
                                .white)
                    }
                    .overlay(RillOutline(shape: Circle()))
            } else {
                let tile = RoundedRectangle(cornerRadius: size * 0.33, style: .continuous)
                tile.fill(RillPalette.response)
                    .overlay(tile.fill(RillSpectrum.gradient.opacity(0.16)))
                    .overlay {
                        Image(systemName: "water.waves")
                            .font(.system(size: size * 0.50, weight: .semibold))
                            .foregroundStyle(RillSpectrum.gradient)
                    }
                    .overlay(RillOutline(shape: tile))
            }
        }
        .frame(width: size, height: size)
        .contrast(contrast == .increased ? 1.25 : 1)
        .accessibilityHidden(true)
    }
}

/// Only the sender label and presentation are shared. Saved transcripts supply text
/// here without a live action, review, model or run object.
struct ChatTurnView<Content: View>: View {
    let sender: ChatAvatar.Sender
    var detail: String? = nil
    var date: Date? = nil
    var error = false
    @ViewBuilder var content: Content

    private var user: Bool { sender == .user }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if user {
                Spacer(minLength: 32)
            } else {
                ChatAvatar(sender: .rill)
            }
            VStack(alignment: user ? .trailing : .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(user ? "You" : "Rill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(
                            user ? Color(nsColor: RillSyntax.violet) : RillPalette.accent
                        )
                        .accessibilityAddTraits(.isHeader)
                    if error {
                        Label("Needs attention", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(RillPalette.destructive).fontWeight(.medium)
                    } else if let detail {
                        Text(verbatim: detail).lineLimit(1).truncationMode(.middle)
                    }
                    if let date {
                        Spacer(minLength: 0)
                        Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
                            .monospacedDigit()
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                .frame(minHeight: 19)
                .accessibilityElement(children: .combine)
                content
                    .textSelection(.enabled)
            }
            if user { ChatAvatar(sender: .user) }
        }
        .frame(maxWidth: .infinity, alignment: user ? .trailing : .leading)
        .accessibilityElement(children: .contain)
    }
}

struct ChatQuestion: View {
    let text: String
    var files: [String] = []

    var body: some View {
        ChatTurnView(sender: .user) {
            VStack(alignment: .leading, spacing: 7) {
                if !files.isEmpty {
                    let names = files.joined(separator: "  ·  ")
                    Label(names, systemImage: "paperclip")
                        .font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).help(names)
                }
                if !text.isEmpty {
                    Text(verbatim: text).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background {
                let shape = UnevenRoundedRectangle(
                    topLeadingRadius: 16, bottomLeadingRadius: 16,
                    bottomTrailingRadius: 16, topTrailingRadius: 5)
                shape.fill(Color(nsColor: RillSyntax.violet).opacity(0.12))
                    .overlay(RillOutline(shape: shape))
            }
        }
    }
}

struct ChatStarter: View {
    let title: String
    let detail: String
    let icon: String
    let color: Color
    let action: () -> Void
    @ViewState private var hovered = false
    @SwiftUI.Environment(\.controlSize) private var controlSize
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: icon).font(.body.weight(.medium))
                    .foregroundStyle(color).frame(width: 31, height: 31)
                    .background(
                        color.opacity(hovered ? 0.19 : 0.11), in: RoundedRectangle(cornerRadius: 9)
                    )
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold))
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(hovered ? color : Color.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12).padding(.vertical, controlSize == .small ? 6 : 9)
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 12))
        .animation(RillMotion.selection(reduceMotion), value: hovered)
        .onHover { hovered = $0 }
    }
}
