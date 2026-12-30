import RillCore
import SwiftUI

/// Show the same recipient, history choice and message that the host will verify.
struct ChatDisclosureView: View {
    let consent: AgentChat.Disclosure
    let openSettings: () -> Void
    let cancel: () -> Void
    let confirm: (AgentChat.SharingDuration) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                RillToolHeading(
                    title: "Share with " + consent.sharing.provider.displayName + "?",
                    subtitle: "Ask Rill", icon: "sparkles")
                Spacer(minLength: 0)
                ChatSettingsButton(open: openSettings).labelStyle(.iconOnly)
                RillDialogCloseButton(action: cancel).keyboardShortcut(.cancelAction)
            }
            RillScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ChatQuestion(text: AgentMessageInput.displayText(consent.message))
                    Divider()
                    Text("Included with this message").font(.callout.weight(.semibold))
                    Text(
                        "Limited request settings, workspace counts, Help references, recent results, the last offered action and pending review details (action, scope, repeats and concurrency). Up to two lookups can share tool names, counts, item types and whether a choice is needed."
                    )
                    if consent.sharing.includeHistory {
                        Label("Up to four recent turns may also be shared.", systemImage: "clock")
                            .foregroundStyle(.orange)
                    }
                    Text(
                        "Attachment contents, API destinations, saved credentials and raw request and response bodies stay local. Check your message for private information."
                    )
                    .foregroundStyle(.secondary)
                    Text(
                        "With **Share for this chat**, Rill sends future messages and the context above without asking again. Choose **Stop sharing** below the message box or start a new chat to reset this choice."
                    )
                    Text("Sharing does not approve any workspace change or API run.")
                        .fontWeight(.medium)
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            RillToolFooter {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: RillSpacing.controls) { actions }.fixedSize()
                    VStack(alignment: .trailing, spacing: RillSpacing.controls) { actions }
                }
            }
        }
        .environment(\.rillDialog, true)
        .padding(18)
        .frame(maxWidth: RillDialogLayout.form.width, maxHeight: RillDialogLayout.form.height)
        .background(RillPalette.dialog, in: RoundedRectangle(cornerRadius: 20))
        .padding(12)
        .frame(maxHeight: .infinity)
        .rillOverlayEscape(cancel)
    }

    @ViewBuilder private var actions: some View {
        Button("Share for This Chat") { confirm(.chat) }
            .rillExplain("Share for this chat").rillControlProbe("chat.shareForChat")
        Button("Share Once") { confirm(.once) }
            .buttonStyle(RillButtonStyle(emphasis: .primary))
            .rillExplain("Share once").rillControlProbe("chat.shareOnce")
        Button("Keep Local", action: cancel).rillExplain("Keep local").rillControlProbe(
            "chat.keepLocal")
    }
}
