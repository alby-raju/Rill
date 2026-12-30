import SwiftUI

extension FocusedValues {
    private struct NumberCancellation: FocusedValueKey { typealias Value = () -> Void }
    var cancelNumberEntry: (() -> Void)? {
        get { self[NumberCancellation.self] }
        set { self[NumberCancellation.self] = newValue }
    }
}

/// A precise edit and repeatable steps share one fixed footprint. Keep partial digits
/// out of the model. Applying each keystroke to a history limit would discard entries.
struct RillValueControl: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    let unit: String
    let probe: String
    var reset: Int?
    @SwiftUI.Environment(\.rillControlAccent) private var accent
    @SwiftUI.Environment(\.isEnabled) private var enabled
    @FocusState private var focused: Bool
    @ViewState private var draft: String?

    private var height: CGFloat { RillControlSize.compactIcon.height }
    private var compact: Bool { reset != nil || (unit.isEmpty && range.upperBound < 100) }
    private var label: String { unit.isEmpty ? title : "\(title) (\(unit))" }
    private var entry: Int? {
        guard let draft else { return value }
        guard let parsed = Int(draft.trimmingCharacters(in: .whitespacesAndNewlines)),
            range.contains(parsed)
        else { return nil }
        return parsed
    }

    var body: some View {
        HStack(spacing: 0) {
            adjust(false)
            HStack(spacing: 0) {
                field
                if let reset {
                    Button {
                        finish(reset)
                    } label: {
                        Text(unit)
                            .frame(width: 17, height: height, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .help("Reset \(title.lowercased()) to \(reset)\(unit)")
                    .accessibilityLabel("Reset \(title.lowercased()) to \(reset)\(unit)")
                    .rillControlProbe(probe + ".reset")
                } else if !unit.isEmpty {
                    Text(unit).fixedSize().padding(.leading, 4).padding(.trailing, 10)
                        .contentShape(Rectangle())
                        .onTapGesture { if enabled { focused = true } }
                        .accessibilityHidden(true)
                }
            }
            .font(.callout.monospacedDigit().weight(.semibold))
            .foregroundStyle(entry == nil ? RillPalette.destructive : accent)
            .frame(width: compact ? 44 : 78, height: height)
            .background(accent.opacity(0.09))
            .overlay(alignment: .leading) { divider }
            .overlay(alignment: .trailing) { divider }
            adjust(true)
        }
        .fixedSize()
        .buttonStyle(RillInlineButtonStyle(radius: height / 2))
        .background(Color.primary.opacity(0.045), in: Capsule())
        .overlay {
            if focused {
                Capsule().strokeBorder(
                    entry == nil ? RillPalette.destructive : accent, lineWidth: 1.5
                )
                .allowsHitTesting(false)
            } else {
                RillOutline(shape: Capsule())
            }
        }
        .opacity(enabled ? 1 : 0.48)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private var field: some View {
        // AppKit can write the display string back even if the user never typed.
        let text = Binding(
            get: { draft ?? String(value) },
            set: { draft = $0 == String(value) ? nil : $0 })
        let hint =
            "Enter a whole number from \(range.lowerBound) to \(range.upperBound). Press Return to apply or Escape to cancel."
        return TextField(label, text: text, prompt: Text(String(value)))
            .textFieldStyle(.plain)
            .multilineTextAlignment(unit.isEmpty ? .center : .trailing)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: height, maxHeight: height)
            .focused($focused)
            .overlay {
                // Focus after mouse-up so the initial click cannot collapse the selection.
                // Once focused, leave caret placement and selection entirely to AppKit.
                if !focused && enabled {
                    Color.clear.contentShape(Rectangle()).onTapGesture { focused = true }
                        .accessibilityHidden(true)
                }
            }
            // AppKit can initially focus a zoom field when presenting a sheet.
            // Only intercept Escape once the user has actually edited its value.
            .focusedValue(\.cancelNumberEntry, focused && draft != nil ? { finish(nil) } : nil)
            .onChange(of: focused) { _, editing in
                if editing {
                    DispatchQueue.main.async {
                        guard focused, draft == nil,
                            let editor = NSApp.keyWindow?.firstResponder as? NSTextView,
                            editor.isFieldEditor, editor.string == String(value)
                        else { return }
                        editor.selectAll(nil)
                    }
                } else if draft != nil {
                    finish(entry)
                }
            }
            .onSubmit { finish(entry) }
            .submitScope()
            .onKeyPress(.escape) {
                guard draft != nil else { return .ignored }
                finish(nil)
                return .handled
            }
            .onDisappear {
                if draft != nil { finish(entry) }
            }
            .help(hint)
            .accessibilityLabel(label)
            .accessibilityHint(hint)
            .rillControlProbe(probe + ".value")
    }

    private var divider: some View {
        Rectangle().fill(accent.opacity(0.19)).frame(width: 1, height: 14)
    }

    private func finish(_ number: Int?) {
        draft = nil
        focused = false
        if let number, enabled, number != value { value = number }
    }

    private func adjust(_ up: Bool) -> some View {
        let number = entry ?? value
        let limited = up ? number >= range.upperBound : number <= range.lowerBound
        let action = (up ? "Increase " : "Decrease ") + title.lowercased()
        return Button {
            // Values between steps are legal. A step moves to the next boundary.
            let next = up ? (number / step + 1) * step : ((number - 1) / step) * step
            finish(min(range.upperBound, max(range.lowerBound, next)))
        } label: {
            Image(systemName: up ? "plus" : "minus")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: height, height: height).contentShape(Rectangle())
        }
        .buttonRepeatBehavior(.enabled)
        .disabled(limited)
        .opacity(limited ? 0.36 : 1)
        .accessibilityLabel(action).help(action)
        .rillControlProbe(probe + (up ? ".in" : ".out"))
    }
}
