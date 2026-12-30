import SwiftUI

/// One sheet and one explicit completion, including when the user cancels from the keyboard.
@MainActor func promptRillName(
    _ title: String, detail: String, initial: String, action: String
) async -> String? {
    var value: String?
    let result = await presentRillDialog { finish in
        NameEntry(title: title, detail: detail, name: initial, action: action) { input in
            value = input
            finish(input == nil ? .cancel : .OK)
        }
    }
    return result == .OK ? value : nil
}

private struct NameEntry: View {
    let title: String
    let detail: String
    @ViewState var name: String
    let action: String
    let finish: (String?) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            RillToolHeading(title: title, subtitle: detail, icon: "pencil")
            TextField("Name", text: $name).focused($focused)
                .onAppear { focused = true }
                .rillControlProbe("dialog.input")
            Spacer(minLength: 0)
            RillToolFooter {
                Button(action) { finish(name) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.defaultAction)
                Button("Cancel") { finish(nil) }.keyboardShortcut(.cancelAction)
            }
        }
        .rillDialogFrame(.decision, onClose: { finish(nil) })
    }
}

enum RillDialogChoice { case first, second, cancel }

@MainActor func chooseRillAction(
    _ title: String, detail: String, icon: String, first: String, second: String
) async -> RillDialogChoice {
    let result = await presentRillDialog { finish in
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillDialogHeading(title: title, icon: icon)
            RillScrollView {
                Text(verbatim: detail).font(.system(size: 15)).lineSpacing(3)
                    .padding(.trailing, 14).frame(maxWidth: .infinity, alignment: .leading)
            }
            RillToolFooter {
                Button(second) { finish(.alertSecondButtonReturn) }
                    .rillControlProbe("dialog.second")
                Button(first) { finish(.alertFirstButtonReturn) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                Button("Cancel", role: .cancel) { finish(.cancel) }.keyboardShortcut(.cancelAction)
            }
        }
        .rillDialogFrame(.form, scrolling: true, onClose: { finish(.cancel) })
    }
    switch result {
    case .alertFirstButtonReturn: return .first
    case .alertSecondButtonReturn: return .second
    default: return .cancel
    }
}
