import RillCore
import SwiftUI

struct HTTPMethodPicker: View {
    @Binding var method: HTTPMethod
    @State private var editing = false

    var body: some View {
        let methods = HTTPMethod.allCases
        let isCustom = !methods.contains(method)
        let choices = isCustom ? methods + [method] : methods
        let color = methodColor(method)
        RillChoiceButton(
            title: "HTTP method", selection: $method, options: choices.map { ($0, $0.rawValue) },
            optionColor: methodColor,
            extra: (isCustom ? "Edit custom method" : "Custom method", { editing = true })
        ) {
            HStack(spacing: 4) {
                Text(method.rawValue).font(.system(.body, design: .monospaced).bold())
                    .lineLimit(1).minimumScaleFactor(0.85).truncationMode(.middle)
                Spacer(minLength: 0)
                RillChevron().font(.caption2.bold())
            }
            .foregroundStyle(color)
        }
        .buttonStyle(RillButtonStyle())
        .background(color.opacity(0.12), in: Capsule())
        .accessibilityLabel("HTTP method")
        .accessibilityValue(method.rawValue)
        .help(method.rawValue)
        .sheet(isPresented: $editing) {
            CustomMethodEditor(method: $method)
        }
    }
}

private struct CustomMethodEditor: View {
    @Binding var method: HTTPMethod
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @SwiftUI.Environment(\.colorScheme) private var scheme
    @FocusState private var tokenFocused: Bool
    @State private var token: String
    @State private var choice: MethodSwatch?

    init(method: Binding<HTTPMethod>) {
        _method = method
        let current = method.wrappedValue
        _token = State(initialValue: HTTPMethod.allCases.contains(current) ? "" : current.rawValue)
    }

    var body: some View {
        let value = HTTPMethod(rawValue: token)
        let standard = value.map(HTTPMethod.allCases.contains) == true
        let saved = value.map(MethodColors.shared.swatch) ?? .gray
        let selected = standard ? saved : choice ?? saved
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillToolHeading(
                title: "Custom HTTP method",
                subtitle: "Enter an HTTP token of up to 64 ASCII characters. Case is preserved.",
                icon: "textformat", guide: .method)
            TextField("PROPFIND", text: $token).accessibilityLabel("HTTP method")
                .environment(\.rillRequestAccent, selected.color)
                .tint(selected.color)
                .focused($tokenFocused)
                .onAppear { tokenFocused = true }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Method color").font(.headline)
                    Spacer()
                    Text(selected.name).font(.callout.weight(.medium)).foregroundStyle(
                        selected.color)
                }
                HStack(spacing: 0) {
                    ForEach(MethodSwatch.choices, id: \.name) { swatch in
                        colorButton(swatch, selected: swatch == selected)
                    }
                }
                .disabled(standard)
                Text(
                    standard
                        ? "Built-in methods have fixed colors."
                        : "Applies to this exact method name across Rill on this Mac."
                )
                .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            RillToolFooter {
                Spacer()
                if !HTTPMethod.allCases.contains(method) {
                    Button("Remove and use GET", systemImage: "arrow.uturn.backward") {
                        method = .GET
                        dismiss()
                    }
                    .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                    .help("Replace the custom method on this request only")
                    .rillControlProbe("method.remove")
                }
                Button("Apply Method") {
                    guard let value else { return }
                    if let choice { MethodColors.shared.set(choice, for: value) }
                    if method != value { method = value }
                    dismiss()
                }
                .disabled(value == nil)
                .buttonStyle(RillButtonStyle(emphasis: .primary, primaryFill: selected.color))
                .keyboardShortcut(.defaultAction)
                .rillControlProbe("method.apply")
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }.rillDialogFrame(.form)
    }

    private func colorButton(_ swatch: MethodSwatch, selected: Bool) -> some View {
        Button {
            choice = swatch
        } label: {
            Circle().fill(swatch.color).frame(width: 23, height: 23)
                .overlay {
                    if selected {
                        Circle().strokeBorder(swatch.color, lineWidth: 1.5).padding(-4)
                        Image(systemName: "checkmark").font(.caption.bold())
                            .foregroundStyle(scheme == .dark ? Color.black : .white)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 10))
        .help(swatch.name).accessibilityLabel(swatch.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        #if DEBUG
            .background {
                if RillPreview.checkingControls {
                    ControlProbe(name: "method.color." + swatch.name, selected: selected)
                }
            }
        #endif
    }
}
