import SwiftUI

/// Keep the decision and its consequences together, including in nested tool sheets.
struct RillConfirmation<Actions: View>: View {
    let title: String
    let message: String
    let icon: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 20) {
            let details = VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(
                            icon == "trash" ? RillPalette.destructive : RillPalette.info
                        )
                        .accessibilityHidden(true)
                    Text(verbatim: title)
                        .font(.system(size: 16, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                        .rillControlProbe("confirmation.title")
                }
                Text(verbatim: message).font(.body).foregroundStyle(.secondary).lineSpacing(3)
                    .rillControlProbe("confirmation.message")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .vertical) {
                details
                RillScrollView { details.padding(.trailing, 12) }
            }
            .frame(maxHeight: 162)
            .rillControlProbe("confirmation.text")
            HStack(spacing: RillSpacing.controls, content: actions)
                .frame(maxWidth: .infinity)
                .rillControlProbe("confirmation.footer")
        }
        .fixedSize(horizontal: false, vertical: true)
        .rillDialogFrame(.decision)
    }
}

/// Keep decision buttons together on one baseline. Destructive choices never own Return.
struct RillConfirmationButton: View {
    enum Kind { case cancel, save, confirm(ButtonRole?) }
    let title: String
    let kind: Kind
    let action: () -> Void

    var body: some View {
        switch kind {
        case .cancel:
            button(role: .cancel)
                .keyboardShortcut(.cancelAction)
                .rillControlProbe("confirmation.cancel")
        case .save:
            button(role: nil, primary: true)
                .keyboardShortcut(.defaultAction)
                .rillControlProbe("confirmation.accept")
        case .confirm(let role):
            button(role: role, primary: role == nil)
                .rillControlProbe("confirmation.accept")
        }
    }

    private func button(role: ButtonRole?, primary: Bool = false) -> some View {
        Button(role: role, action: action) {
            let label = Text(title).font(.body.weight(.semibold))
                .fixedSize().frame(maxWidth: .infinity)
            if role == .destructive {
                label.foregroundStyle(RillPalette.destructive)
            } else {
                label
            }
        }
        .buttonStyle(RillButtonStyle(emphasis: primary ? .primary : .secondary))
    }
}

/// Preserve the synchronous decision point of AppKit commands. Only an explicit
/// acceptance can authorize the operation, including for security warnings.
@MainActor func confirmRillAction(
    _ title: String, message: String, action: String, icon: String = "exclamationmark.triangle",
    destructive: Bool = false
) -> Bool {
    runRillDialog { finish in
        RillConfirmation(title: title, message: message, icon: icon) {
            RillConfirmationActions(
                actionTitle: action, role: destructive ? .destructive : nil,
                cancel: { finish(.cancel) }, confirm: { finish(.OK) })
        }
    } == .OK
}

/// The heading owns the symbol. Keep short labels balanced and allow longer actions to grow.
struct RillConfirmationActions: View {
    let actionTitle: String
    let role: ButtonRole?
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        HStack(spacing: RillSpacing.controls) {
            RillConfirmationButton(title: "Cancel", kind: .cancel, action: cancel)
            RillConfirmationButton(title: actionTitle, kind: .confirm(role), action: confirm)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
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
