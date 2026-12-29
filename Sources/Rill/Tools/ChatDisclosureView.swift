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
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Label(
                        "Share with " + consent.sharing.provider.displayName + "?",
                        systemImage: "network"
                    )
                    .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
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
            Divider()
            HStack {
                Button("Keep local", action: cancel)
                    .buttonStyle(RillButtonStyle())
                    .rillControlProbe("chat.keepLocal")
                ChatSettingsButton(open: openSettings).labelStyle(.iconOnly)
                Spacer(minLength: 0)
                Button("Share for this chat") { confirm(.chat) }
                    .buttonStyle(RillButtonStyle())
                    .rillControlProbe("chat.shareForChat")
                Button("Share once") { confirm(.once) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .rillControlProbe("chat.shareOnce")
            }
        }
        .padding(18)
        .frame(maxWidth: 600)
        .onExitCommand(perform: cancel)
    }
}
