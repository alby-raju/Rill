import SwiftUI

/// Menu commands can request a name without committing edits on Cancel.
@MainActor func promptRillName(
    _ title: String, detail: String, initial: String, action: String
) -> String? {
    var value: String?
    let result = runRillDialog { finish in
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
        VStack(alignment: .leading, spacing: 22) {
            RillToolHeading(title: title, subtitle: detail, icon: "pencil")
            TextField("Name", text: $name).focused($focused)
                .onAppear { focused = true }
                .rillControlProbe("dialog.input")
            RillToolFooter {
                Spacer()
                Button("Cancel") { finish(nil) }.keyboardShortcut(.cancelAction)
                Button(action) { finish(name) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .rillDialogFrame()
    }
}

/// Keep long option titles readable, including the explicit unmasked export option.
enum RillDialogChoice { case first, second, cancel }

@MainActor func chooseRillAction(
    _ title: String, detail: String, icon: String, first: String, second: String
) -> RillDialogChoice {
    let result = runRillDialog { finish in
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            HStack(spacing: 14) {
                RillToolIcon(icon: icon)
                Text(verbatim: title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            }
            RillScrollView {
                Text(verbatim: detail).lineSpacing(2).padding(.trailing, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(spacing: RillSpacing.controls) {
                Button {
                    finish(.alertFirstButtonReturn)
                } label: {
                    Text(first).frame(maxWidth: .infinity)
                }
                Button {
                    finish(.alertSecondButtonReturn)
                } label: {
                    Text(second).frame(maxWidth: .infinity)
                }.rillControlProbe("dialog.second")
                Button(role: .cancel) {
                    finish(.cancel)
                } label: {
                    Text("Cancel").frame(maxWidth: .infinity)
                }.keyboardShortcut(.cancelAction)
            }
        }
        .rillDialogFrame(.form, scrolling: true)
    }
    switch result {
    case .alertFirstButtonReturn: return .first
    case .alertSecondButtonReturn: return .second
    default: return .cancel
    }
}
