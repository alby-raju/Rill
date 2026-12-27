import SwiftUI

extension EnvironmentValues {
    @Entry var menuOrigin: CopyFeedback?
}

private extension EnvironmentValues {
    @Entry var rillMenuSize = RillControlSize.standard
    @Entry var menuPages: Binding<[AnyView]>?
}

extension View {
    func rillMenu(size: RillControlSize = .standard) -> some View {
        environment(\.rillMenuSize, size)
    }
}

/// Share the same placement and row metrics for command menus and value pickers.
/// Menu bar and secondary-click actions retain the system's contextual menu.
struct RillMenu<Content: View, Label: View>: View {
    @ViewBuilder var content: () -> Content
    @ViewBuilder var label: () -> Label
    @SwiftUI.Environment(\.rillMenuSize) private var size
    @SwiftUI.Environment(\.menuPages) private var menuPages
    @ViewState private var showing = false

    var body: some View {
        if let menuPages {
            Button {
                menuPages.wrappedValue.append(AnyView(content()))
            } label: {
                HStack {
                    label()
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(
                        .secondary)
                }
            }.buttonStyle(MenuRowStyle(submenu: true))
        } else {
            Button {
                showing = true
            } label: {
                HStack(spacing: 6) {
                    label()
                    if !size.isIcon {
                        RillChevron().font(.caption.bold()).foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(RillButtonStyle(emphasis: size.isIcon ? .quiet : .secondary, size: size))
            .environment(\.rillExpanded, showing)
            .accessibilityHint("Show actions")
            .rillDropdown(isPresented: $showing) { limit, close in
                ActionList(limit: limit, close: close, content: content)
            }
        }
    }
}

extension RillMenu where Label == Text {
    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(content: content, label: { Text(title) })
    }
}

private struct ActionList<Content: View>: View {
    let limit: CGFloat
    let close: () -> Void
    @ViewBuilder var content: () -> Content
    @ViewState private var pages: [AnyView] = []
    @ViewState private var actions: [MenuAction] = []
    @ViewState private var cursor: Namespace.ID?
    @FocusState private var focused: Bool

    var body: some View {
        ScrollViewReader { reader in
            RillScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if let page = pages.last {
                        Button("Back", systemImage: "chevron.left") { pages.removeLast() }
                            .buttonStyle(MenuRowStyle())
                        Divider()
                        page
                    } else {
                        content()
                    }
                }
                .padding(.trailing, 6)
                .environment(\.menuPages, $pages)
                .buttonStyle(MenuRowStyle(close: close))
                .environment(\.menuCursor, cursor)
                .onPreferenceChange(MenuActionsKey.self) { actions = $0 }
                .id(pages.count)
            }
            .onChange(of: cursor) { _, next in if let next { reader.scrollTo(next) } }
            .onChange(of: pages.count) { _, _ in cursor = nil }
        }
        .padding(8)
        .frame(width: 296)
        .frame(maxHeight: limit)
        .fixedSize(horizontal: false, vertical: pages.isEmpty)
        .focusable().focusEffectDisabled().focused($focused)
        .onAppear { focused = true }
        .onKeyPress { press in
            if press.key == .leftArrow && !pages.isEmpty {
                pages.removeLast()
                return .handled
            }
            guard !actions.isEmpty else { return .ignored }
            let current = actions.firstIndex { $0.id == cursor }
            switch press.key {
            case .upArrow: cursor = actions[max(0, (current ?? actions.count) - 1)].id
            case .downArrow: cursor = actions[min(actions.count - 1, (current ?? -1) + 1)].id
            case .home: cursor = actions.first?.id
            case .end: cursor = actions.last?.id
            case .rightArrow:
                if let current, actions[current].submenu { actions[current].perform() }
            case .return, .space: if let current { actions[current].perform() }
            default: return .ignored
            }
            return .handled
        }
        #if DEBUG
            .background {
                if RillPreview.checkingControls { ControlProbe(name: "actions") }
            }
        #endif
    }
}

// Only enabled buttons participate in keyboard traversal. Separators, headings
// and disabled commands are skipped without tying indices to the menu's layout.
private struct MenuAction: Equatable {
    let id: Namespace.ID
    let submenu: Bool
    var perform: @MainActor () -> Void
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

private struct MenuActionsKey: PreferenceKey {
    static var defaultValue: [MenuAction] { [] }
    static func reduce(value: inout [MenuAction], nextValue: () -> [MenuAction]) {
        value.append(contentsOf: nextValue())
    }
}

private extension EnvironmentValues {
    @Entry var menuCursor: Namespace.ID?
}

private struct MenuRowStyle: PrimitiveButtonStyle {
    var close: (() -> Void)?
    var submenu = false
    @Namespace private var id
    @SwiftUI.Environment(\.isEnabled) private var enabled
    @SwiftUI.Environment(\.menuOrigin) private var origin
    @SwiftUI.Environment(\.menuCursor) private var cursor
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let action = MenuAction(id: id, submenu: submenu) {
            close?()
            CopyFeedback.$source.withValue(origin) { configuration.trigger() }
        }
        let highlighted = enabled && (hovered || cursor == id)
        return Button(action: action.perform) {
            configuration.label
                .font(.body.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                .foregroundStyle(configuration.role == .destructive ? Color.red : .primary)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .frame(
                    maxWidth: .infinity, minHeight: RillControlSize.standard.height,
                    alignment: .leading
                )
                .background {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(Color.primary.opacity(highlighted ? 0.12 : 0))
                        .scaleEffect(x: highlighted ? 1 : 0.96, y: highlighted ? 1 : 0.8)
                        .animation(RillMotion.transition(reduceMotion), value: highlighted)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(showsGlass: false))
        .onHover { hovered = $0 }
        .preference(key: MenuActionsKey.self, value: enabled ? [action] : [])
        .id(id)
    }
}
