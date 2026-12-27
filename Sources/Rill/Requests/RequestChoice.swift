import SwiftUI

/// A low-emphasis trigger for the workbench's standard choice list.
struct RequestChoice<Value: Hashable>: View {
    let title: String
    let value: String
    @Binding var selection: Value
    var icon: String?
    var size: RillControlSize = .compact
    let options: [(Value, String)]

    var body: some View {
        RillChoiceButton(title: title, selection: $selection, options: options) {
            HStack(spacing: RillSpacing.controls) {
                if let icon {
                    Image(systemName: icon).accessibilityHidden(true)
                }
                Text(value).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                RillChevron().font(.caption.bold()).foregroundStyle(.secondary)
            }
            .font(.callout.weight(.medium))
        }
        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: size))
        .modifier(RillFieldSurface(focused: false, radius: size.height / 2))
        .accessibilityValue(value)
        .help(value)
    }
}
