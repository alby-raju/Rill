import SwiftUI

/// App actions stay reachable when the resizable Collections sidebar is hidden.
struct WorkbenchRail: View {
    @EnvironmentObject private var store: WorkbenchStore

    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovered: String?

    var body: some View {
        VStack(spacing: 8) {
            action("Rill Home", "water.waves", active: store.selection == nil, logo: true) {
                store.selection = nil
                store.focusedCollectionID = nil
            }
            .padding(.bottom, 10)
            .rillControlProbe("rail.home")
            action("Search Rill (⌘K)", "magnifyingglass", active: store.showPalette) {
                store.showPalette = true
            }
            // The Workspace menu can be populated lazily. Keep ⌘K on the
            // window's Search button even before the first navigation.
            .keyboardShortcut("k")
            .rillControlProbe("rail.search")
            action("Workspace tools", "square.grid.2x2.fill", active: store.showToolBrowser) {
                store.showToolBrowser = true
            }.rillControlProbe("rail.tools")
            Divider().frame(width: 26).padding(.vertical, 3)
            action("Cookie Manager", "tray.full", active: store.showCookies) {
                store.showCookies = true
            }.rillControlProbe("rail.cookies")
            action("Collection runner", "play.circle", active: store.showRunner) {
                store.showRunner = true
            }.rillControlProbe("rail.runner")

            Spacer(minLength: 16)

            action("Help", "questionmark.circle", active: store.showHelp) {
                store.showHelp = true
            }.rillControlProbe("rail.help")
            action("Settings", "gearshape", active: store.settingsSection != nil) {
                store.settingsSection = .general
            }.rillControlProbe("rail.settings")
        }
        .padding(.top, 10).padding(.bottom, 12)
        .frame(width: 56)
        .background { RillPalette.chrome.ignoresSafeArea(edges: .top) }
    }

    private func action(
        _ label: String, _ symbol: String, active: Bool, logo: Bool = false,
        perform: @escaping () -> Void
    ) -> some View {
        let over = hovered == symbol
        let moves = RillMotion.enabled(reduceMotion)
        return Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: logo ? 23 : 17, weight: logo ? .bold : .medium))
                .foregroundStyle(
                    symbol == "magnifyingglass"
                        ? AnyShapeStyle(RillSearchInk())
                        : AnyShapeStyle(
                            active || logo || over ? RillPalette.accent : Color.primary.opacity(0.7)
                        )
                )
                .rotationEffect(.degrees(moves && over && symbol == "gearshape" ? 24 : 0))
                .scaleEffect(moves && over ? 1.10 : 1)
                .offset(y: moves && over ? -1 : 0)
                .animation(RillMotion.selection(reduceMotion), value: over)
                .frame(width: 38, height: 38)
                .background(
                    RillPalette.accent.opacity(active ? 0.14 : 0),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
                .animation(RillMotion.transition(reduceMotion), value: active)
                .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 11))
        .onHover { inside in
            if inside { hovered = symbol } else if over { hovered = nil }
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(label)
        .rillExplain(symbol == "magnifyingglass" ? "Search Rill" : label)
    }
}
