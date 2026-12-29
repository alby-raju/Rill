import SwiftUI

/// Callers own the query, Return action and any focus shortcut.
struct RillSearchField: View {
    @SwiftUI.Environment(\.rillControlAccent) private var accent
    private let title: String
    @Binding private var text: String
    private let focus: FocusState<Bool>.Binding?
    private let size: RillControlSize
    private let accessibilityName: String
    private let status: String?
    private let probe: String?
    @FocusState private var localFocus: Bool

    init(
        _ title: String, text: Binding<String>, focus: FocusState<Bool>.Binding? = nil,
        size: RillControlSize = .standard, accessibilityName: String? = nil,
        status: String? = nil, probe: String? = nil
    ) {
        self.title = title
        _text = text
        self.focus = focus
        self.size = size
        self.accessibilityName = accessibilityName ?? title
        self.status = status
        self.probe = probe
    }

    var body: some View {
        let fieldFocus = focus ?? $localFocus
        let compact = size == .compact
        let buttonSize = size.height - 6
        HStack(spacing: compact ? 4 : 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(fieldFocus.wrappedValue ? accent : Color.secondary)
                .accessibilityHidden(true)
                .onTapGesture { fieldFocus.wrappedValue = true }
            TextField(title, text: $text)
                .textFieldStyle(.plain)
                .focused(fieldFocus)
                .accessibilityLabel(accessibilityName)
                .background {
                    if let probe { Color.clear.rillControlProbe(probe) }
                }
                .frame(minWidth: 24, maxWidth: .infinity)
            if let status {
                Text(status).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if !text.isEmpty {
                Button {
                    text = ""
                    fieldFocus.wrappedValue = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: buttonSize, height: buttonSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(RillInlineButtonStyle(radius: buttonSize / 2))
                .accessibilityLabel("Clear search").help("Clear search")
                .rillControlProbe("find.clear")
            }
        }
        .font(.callout)
        .padding(.leading, size.inset)
        .padding(.trailing, text.isEmpty ? size.inset : 3)
        .frame(height: size.height)
        .modifier(RillFieldSurface(focused: fieldFocus.wrappedValue, radius: size.height / 2))
    }
}
