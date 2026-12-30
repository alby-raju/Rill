import SwiftUI

/// Keep precise keyboard input alongside repeatable, bounded adjustments.
struct RunnerNumber: View {
    let title: String
    @Binding private var value: Int
    let range: ClosedRange<Int>
    let step: Int
    let unit: String
    let icon: String
    let hint: String
    @FocusState private var focused: Bool
    @SwiftUI.Environment(\.isEnabled) private var enabled

    init(
        _ title: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int = 1,
        unit: String = "", icon: String, hint: String
    ) {
        self.title = title
        _value = value
        self.range = range
        self.step = step
        self.unit = unit
        self.icon = icon
        self.hint = hint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                    .frame(width: 14, height: 14)
                    .foregroundStyle(focused ? RillPalette.accent : RillPalette.info)
                    .accessibilityHidden(true)
                Text(title).font(.callout.weight(.medium))
            }.rillExplain(title)
            HStack(spacing: 6) {
                TextField(title, value: $value, format: .number)
                    .textFieldStyle(.plain)
                    .font(.body.monospacedDigit().weight(.medium))
                    .foregroundStyle(
                        range.contains(value) ? Color.primary : RillPalette.destructive
                    )
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .focused($focused)
                    .accessibilityLabel(unit.isEmpty ? title : title + " in milliseconds")
                    .accessibilityHint(hint)
                if !unit.isEmpty {
                    Text(unit).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .fixedSize().accessibilityHidden(true)
                }
                HStack(spacing: 0) {
                    adjust(increase: false)
                    Rectangle().fill(RillPalette.line).frame(width: 1, height: 13)
                    adjust(increase: true)
                }
                .buttonStyle(RillInlineButtonStyle(radius: 8))
                .buttonRepeatBehavior(.enabled)
                .background(RillPalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(.leading, 11).padding(.trailing, 3)
            .frame(height: RillControlSize.standard.height)
            .modifier(RillFieldSurface(focused: focused))
            .opacity(enabled ? 1 : 0.52)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .help(hint + " Range \(range.lowerBound.formatted())–\(range.upperBound.formatted())")
    }

    private func adjust(increase: Bool) -> some View {
        let limit = increase ? value >= range.upperBound : value <= range.lowerBound
        let action = (increase ? "Increase " : "Decrease ") + title.lowercased()
        let label = action + " by \(step)" + (unit.isEmpty ? "" : " \(unit)")
        return Button {
            focused = false
            guard !limit else { return }
            let adjusted = increase ? value + step : value - step
            value = min(range.upperBound, max(range.lowerBound, adjusted))
        } label: {
            Image(systemName: increase ? "plus" : "minus")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(limit ? Color.secondary : RillPalette.accent)
                .frame(width: 27, height: RillControlSize.compact.height)
                .contentShape(Rectangle())
        }
        .disabled(limit)
        .accessibilityLabel(label).help(label)
        .rillControlProbe("runner." + title + (increase ? ".increase" : ".decrease"))
    }
}
