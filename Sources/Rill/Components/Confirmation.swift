import SwiftUI

/// Keep the decision and its consequences together, including in nested tool sheets.
struct RillConfirmation<Actions: View>: View {
    let title: String
    let message: String
    let icon: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(icon == "trash" ? RillPalette.destructive : RillPalette.info)
                    .frame(width: 44, height: 44)
                    .modifier(RillGlassSurface(cornerRadius: 14))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: title).font(.title2.weight(.semibold))
                        .lineLimit(3).truncationMode(.middle).help(title)
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: message).foregroundStyle(.secondary).lineSpacing(2)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            RillToolFooter(actions: actions)
        }
        .padding(RillSpacing.sheet).frame(width: 460).rillToolControls()
    }
}

struct RillDeleteConfirmation: View {
    @SwiftUI.Environment(\.dismiss) private var dismiss
    let title: String
    let message: String
    let actionTitle: String
    let confirm: () -> Void

    var body: some View {
        RillConfirmation(title: title, message: message, icon: "trash") {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
                .rillControlProbe("delete.cancel")
            Button(actionTitle, systemImage: "trash", role: .destructive) {
                dismiss()
                confirm()
            }
            .rillControlProbe("delete.confirm")
        }
    }
}
