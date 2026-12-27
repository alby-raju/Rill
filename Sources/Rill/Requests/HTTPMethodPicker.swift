import RillCore
import SwiftUI

/// One palette for the selector, the open list, drafts, mock routes and previews.
/// Deeper light-mode hues keep small method labels readable on a white canvas.
func methodColor(_ method: HTTPMethod) -> Color {
    switch method {
    case .GET: RillPalette.accent
    case .POST: MethodPalette.orange
    case .PUT, .PATCH: MethodPalette.blue
    case .DELETE: MethodPalette.red
    default: .secondary
    }
}

private enum MethodPalette {
    static let orange = adaptive(0xAC4C00, 0xFFAA54)
    static let blue = adaptive(0x155DB7, 0x6FB7FF)
    static let red = adaptive(0xBE2635, 0xFF7779)

    static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let rgb =
                    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
                return NSColor(
                    srgbRed: CGFloat(rgb >> 16) / 255,
                    green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
            })
    }
}

struct HTTPMethodPicker: View {
    @Binding var method: HTTPMethod
    @State private var editing = false
    @State private var token = ""
    @FocusState private var tokenFocused: Bool

    var body: some View {
        let methods = HTTPMethod.allCases
        let choices = methods.contains(method) ? methods : methods + [method]
        RillChoiceButton(
            title: "HTTP method", selection: $method, options: choices.map { ($0, $0.rawValue) },
            optionColor: methodColor,
            extra: (
                "Custom method…",
                {
                    token = methods.contains(method) ? "" : method.rawValue
                    editing = true
                }
            )
        ) {
            HStack(spacing: 4) {
                Text(method.rawValue).font(.system(.body, design: .monospaced).bold())
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                RillChevron().font(.caption2.bold())
            }
            .foregroundStyle(methodColor(method))
        }
        .buttonStyle(RillButtonStyle())
        .background(methodColor(method).opacity(0.12), in: Capsule())
        .accessibilityLabel("HTTP method")
        .accessibilityValue(method.rawValue)
        .help(method.rawValue)
        .sheet(isPresented: $editing) {
            VStack(alignment: .leading, spacing: RillSpacing.section) {
                RillToolHeading(
                    title: "Custom HTTP method",
                    subtitle:
                        "Enter an HTTP token of up to 64 ASCII characters. Case is preserved.",
                    icon: "textformat")
                TextField("PROPFIND", text: $token).accessibilityLabel("HTTP method")
                    .focused($tokenFocused)
                    .onAppear { tokenFocused = true }
                RillToolFooter {
                    Spacer()
                    Button("Cancel", role: .cancel) { editing = false }
                        .keyboardShortcut(.cancelAction)
                    Button("Apply", systemImage: "checkmark") {
                        guard let value = HTTPMethod(rawValue: token) else { return }
                        method = value
                        editing = false
                    }
                    .disabled(HTTPMethod(rawValue: token) == nil)
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .keyboardShortcut(.defaultAction)
                }
            }.rillDialogFrame()
        }
    }
}
