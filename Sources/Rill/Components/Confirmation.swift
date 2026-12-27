import SwiftUI

/// Keep the decision and its consequences together, including in nested tool sheets.
struct RillConfirmation<Actions: View>: View {
    let title: String
    let message: String
    let icon: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        let tint = icon == "trash" ? RillPalette.destructive : RillPalette.info
        HStack(alignment: .top, spacing: RillSpacing.section) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 13))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: RillSpacing.sheet) {
                VStack(alignment: .leading, spacing: RillSpacing.controls) {
                    Text(verbatim: title).font(.title2.weight(.semibold))
                        .lineLimit(3).truncationMode(.middle).help(title)
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: message).foregroundStyle(.secondary).lineSpacing(3)
                }
                .fixedSize(horizontal: false, vertical: true)
                .rillControlProbe("confirmation.text")
                RillToolFooter(actions: actions)
                    .rillControlProbe("confirmation.footer")
            }
        }
        .rillDialogFrame()
    }
}

/// The heading owns the symbol. Keep short labels balanced and allow longer actions to grow.
struct RillConfirmationActions: View {
    let actionTitle: String
    let role: ButtonRole?
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        Spacer()
        Button(role: .cancel, action: cancel) {
            Text("Cancel").frame(minWidth: 96)
        }
        .keyboardShortcut(.cancelAction)
        .rillControlProbe("confirmation.cancel")
        Button(role: role, action: confirm) {
            Text(actionTitle).frame(minWidth: 96)
        }
        .rillControlProbe("confirmation.accept")
    }
}

/// Present a two-action decision using the same layout as the workbench prompts.
extension View {
    func rillConfirmationDialog(
        _ title: String, message: String, icon: String, isPresented: Binding<Bool>,
        actionTitle: String, role: ButtonRole? = nil, action: @escaping () -> Void
    ) -> some View {
        sheet(isPresented: isPresented) {
            RillConfirmation(title: title, message: message, icon: icon) {
                RillConfirmationActions(
                    actionTitle: actionTitle, role: role,
                    cancel: { isPresented.wrappedValue = false }
                ) {
                    isPresented.wrappedValue = false
                    action()
                }
            }
        }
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
            RillConfirmationActions(
                actionTitle: actionTitle, role: .destructive, cancel: { dismiss() }
            ) {
                dismiss()
                confirm()
            }
        }
    }
}
