import RillCore
import SwiftUI

struct ForeignScriptReviewView: View {
    @PayloadTextSize private var payloadSize
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    var body: some View {
        if store.selected?.foreignScripts?.isEmpty != false {
            RillNoticeDialog(
                title: "Imported scripts", message: "This request has no imported scripts.",
                dismiss: { dismiss() })
        } else {
            review
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                RillToolHeading(
                    title: "Imported scripts",
                    subtitle: "Scripts are disabled. Rill keeps their source for review only.",
                    icon: "doc.text", guide: .importReview)
                Spacer()
                PayloadZoom()
            }.padding(.trailing, 34)
            RillNotice(
                text:
                    "Scripts may contain secrets and remain plain text in workspace exports and backups.",
                icon: "exclamationmark.shield")
            RillScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(
                        Array((store.selected?.foreignScripts ?? []).enumerated()), id: \.offset
                    ) { _, script in
                        Text(script.origin + " · " + script.stage).font(.headline)
                        Text(script.source).font(.system(size: payloadSize, design: .monospaced))
                            .textSelection(
                                .enabled
                            ).padding(RillSpacing.section)
                            .frame(maxWidth: .infinity, alignment: .leading).rillToolPanel()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            RillToolFooter {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.rillDialogFrame(.review)
    }
}
