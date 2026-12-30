import SwiftUI

/// Keep the action that produced the error visible, even with a long server message.
struct ToolProblem: View {
    let message: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(RillPalette.destructive).accessibilityLabel("Error")
            ViewThatFits(in: .vertical) {
                content
                RillScrollView { content.padding(.trailing, 10) }
            }.frame(maxHeight: 64, alignment: .topLeading)
        }
        .padding(.vertical, 8).padding(.horizontal, 10)
        .background(RillPalette.destructive.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
    }

    private var content: some View {
        Text(verbatim: message).font(.callout).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
