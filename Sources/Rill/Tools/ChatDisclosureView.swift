import RillCore
import SwiftUI

/// A separate decision from API approval. The frozen message below is the one bound
/// to the grant. Switching windows, editing the draft or changing settings cannot reuse it.
struct ChatDisclosureView: View {
    let consent: AgentChat.Disclosure
    @ObservedObject var settings: AgentSettings
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Label(
                        "Share with " + settings.provider.displayName + "?", systemImage: "network"
                    )
                    .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    ChatQuestion(text: AgentMessageInput.displayText(consent.message))
                    Divider()
                    Text("Included with this message").font(.callout.weight(.semibold))
                    Text(
                        "Limited request settings, workspace counts, Help references, recent results and pending review details (action, scope, repeats and concurrency). Up to two lookups can share tool names, counts, item types and whether a choice is needed."
                    )
                    if settings.includeExternalHistory {
                        Label("Up to four recent turns may also be shared.", systemImage: "clock")
                            .foregroundStyle(.orange)
                    }
                    Text(
                        "Attachment contents, API destinations, saved credentials and raw request and response bodies stay local. Check your message for private information."
                    )
                    .foregroundStyle(.secondary)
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
                Spacer()
                Button("Share once", action: confirm)
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .rillControlProbe("chat.shareOnce")
            }
        }
        .padding(18)
        .frame(maxWidth: 600)
        .onExitCommand(perform: cancel)
    }
}
