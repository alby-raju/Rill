import SwiftUI

/// A request field and its trailing action or status share one focus outline.
struct RequestInput<Field: View, Accessory: View>: View {
    var size: RillControlSize
    var trailing: CGFloat = 10
    @ViewBuilder var field: () -> Field
    @ViewBuilder var accessory: () -> Accessory
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            field().textFieldStyle(.plain).font(.system(.callout, design: .monospaced))
                .focused($focused)
            accessory()
        }
        .padding(.leading, size.inset).padding(.trailing, trailing)
        .frame(minHeight: size.height)
        .modifier(RillFieldSurface(focused: focused, radius: 9))
    }
}

struct RequestFieldTitle: View {
    let title: String
    let icon: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(RillPalette.info).accessibilityHidden(true)
            Text(title).foregroundStyle(.secondary).rillExplain(title)
        }.font(.callout.weight(.medium))
    }
}
