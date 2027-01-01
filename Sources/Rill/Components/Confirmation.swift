import SwiftUI

/// A neutral certificate and ribbon, independent of the server's verification result.
private struct CertificateGlyph: View {
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 4).stroke(lineWidth: 1.8)
                .frame(width: 26, height: 19).padding(.bottom, 5)
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        Capsule().frame(width: 14, height: 1.6)
                        Capsule().frame(width: 7, height: 1.6)
                        Capsule().frame(width: 5, height: 1.6)
                    }.padding(4)
                }
            Image(systemName: "rosette")
                .font(.system(size: 15, weight: .medium))
                .background(RillPalette.dialog, in: Circle())
                .padding(.trailing, 1)
        }
    }
}

struct RillDialogHeading: View {
    let title: String
    var detail: String?
    let icon: String
    var artwork: ToolArtwork? = nil
    var guide: RillGuide? = nil

    private var tint: Color {
        switch icon {
        case "trash", "trash.fill": RillPalette.destructive
        case "exclamationmark.triangle": .orange
        case "sparkles": .purple
        default: RillPalette.accent
        }
    }

    var body: some View {
        HStack(spacing: artwork == nil ? 15 : 12) {
            if let artwork {
                ToolIllustration(scene: artwork).frame(width: 72, height: 48)
            } else {
                Group {
                    if icon == "certificate" { CertificateGlyph() } else { Image(systemName: icon) }
                }
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 46, height: 46)
                .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 13))
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(verbatim: title)
                        .font(
                            .system(
                                size: 20, weight: artwork == nil ? .semibold : .bold,
                                design: artwork == nil ? .default : .rounded)
                        )
                        .accessibilityAddTraits(.isHeader)
                        .rillControlProbe("confirmation.title")
                    if let guide { RillGuideButton(guide) }
                }
                if let detail, !detail.isEmpty {
                    Text(verbatim: detail)
                        .font(
                            icon == "certificate" ? .system(size: 14, design: .monospaced) : .body
                        )
                        .foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.trailing, 34)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
    }
}

extension EnvironmentValues {
    @Entry var rillDeleteDecision = false
}

struct RillDialogButtonFace<Label: View>: View {
    let primary: Bool
    let destructive: Bool
    let pressed: Bool
    let enabled: Bool
    @ViewBuilder var label: () -> Label
    @SwiftUI.Environment(\.colorScheme) private var scheme
    @SwiftUI.Environment(\.rillDeleteDecision) private var deleteDecision

    var body: some View {
        let filledDelete = destructive && deleteDecision
        let size = RillControlSize.standard
        let ink: Color =
            filledDelete || primary
            ? (scheme == .dark ? .black : .white)
            : (destructive ? RillPalette.destructive : .primary)
        label()
            .font(.callout.weight(.semibold))
            .foregroundStyle(ink)
            .multilineTextAlignment(.center)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, size.inset).padding(.vertical, 4)
            .frame(minWidth: 94, minHeight: size.height)
            .modifier(
                RillButtonResponse(
                    pressed: pressed, role: filledDelete || primary ? .primary : .control,
                    radius: size.height / 2, destructive: destructive && !filledDelete,
                    primaryFill: filledDelete ? RillPalette.destructive : nil)
            )
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.42)
    }
}

/// Keep the footer pinned and the whole message available at large type sizes.
struct RillConfirmation<Actions: View>: View {
    let title: String
    let message: String
    let icon: String
    var detail: String?
    var onClose: (() -> Void)?
    @ViewBuilder var actions: () -> Actions

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            RillDialogHeading(title: title, detail: detail, icon: icon)
            Text(verbatim: message).font(.system(size: 15))
                .foregroundStyle(.primary.opacity(0.82)).lineSpacing(2)
                .textSelection(.enabled)
                .rillControlProbe("confirmation.message")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        VStack(spacing: 8) {
            ViewThatFits(in: .vertical) {
                details
                RillScrollView { details.padding(.trailing, 12) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .rillControlProbe("confirmation.text")
            RillToolFooter(actions: actions)
                .environment(\.rillFooterSpacing, 10)
                .fixedSize(horizontal: false, vertical: true)
                .rillControlProbe("confirmation.footer")
        }
        .rillDialogFrame(.decision, onClose: onClose)
    }
}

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
        Button(role: role, action: action) { Text(verbatim: title) }
            .buttonStyle(RillButtonStyle(emphasis: primary ? .primary : .secondary))
    }
}

@MainActor func confirmRillActionAsync(
    _ title: String, message: String, action: String, icon: String = "exclamationmark.triangle",
    destructive: Bool = false, detail: String? = nil, in window: NSWindow? = nil
) async -> Bool {
    await presentRillDialog(in: window) { finish in
        RillConfirmation(
            title: title, message: message, icon: icon, detail: detail,
            onClose: { finish(.cancel) }
        ) {
            RillConfirmationActions(
                actionTitle: action, role: destructive ? .destructive : nil,
                cancel: { finish(.cancel) }, confirm: { finish(.OK) })
        }
    } == .OK
}

struct RillNoticeDialog: View {
    let title: String
    let message: String
    let dismiss: () -> Void

    var body: some View {
        RillConfirmation(title: title, message: message, icon: "info.circle", onClose: dismiss) {
            Button("Close", action: dismiss)
                .buttonStyle(RillButtonStyle(emphasis: .primary))
                .keyboardShortcut(.cancelAction)
        }
    }
}

@MainActor func showRillNotice(_ title: String, message: String) async {
    _ = await presentRillDialog { finish in
        RillNoticeDialog(title: title, message: message, dismiss: { finish(.cancel) })
    }
}

struct RillConfirmationActions: View {
    let actionTitle: String
    let role: ButtonRole?
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        RillConfirmationButton(title: actionTitle, kind: .confirm(role), action: confirm)
        RillConfirmationButton(title: "Cancel", kind: .cancel, action: cancel)
    }
}

extension View {
    func rillConfirmationDialog(
        _ title: String, message: String, icon: String, isPresented: Binding<Bool>,
        actionTitle: String, role: ButtonRole? = nil, action: @escaping () -> Void
    ) -> some View {
        sheet(isPresented: isPresented) {
            RillConfirmation(
                title: title, message: message, icon: icon,
                onClose: { isPresented.wrappedValue = false }
            ) {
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
        .environment(\.rillDeleteDecision, true)
    }
}
