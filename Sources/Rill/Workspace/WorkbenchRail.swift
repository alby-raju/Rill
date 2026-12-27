import SwiftUI

/// App actions stay reachable when the resizable Collections sidebar is hidden.
struct WorkbenchRail: View {
    @EnvironmentObject private var store: WorkbenchStore

    var body: some View {
        VStack(spacing: 8) {
            action("Rill Home", "water.waves", active: store.selection == nil, logo: true) {
                store.selection = nil
                store.focusedCollectionID = nil
            }
            .padding(.bottom, 10)
            .rillControlProbe("rail.home")
            action("Workspace tools", "square.grid.2x2.fill", active: store.showToolBrowser) {
                store.showToolBrowser = true
            }.rillControlProbe("rail.tools")
            action("Response history", "clock.arrow.circlepath", active: store.showHistory) {
                store.showHistory = true
            }.rillControlProbe("rail.history")
            action("Collection runner", "play.circle", active: store.showRunner) {
                store.showRunner = true
            }.rillControlProbe("rail.runner")
            action("Cookie Manager", "tray.full", active: store.showCookies) {
                store.showCookies = true
            }.rillControlProbe("rail.cookies")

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
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: logo ? 23 : 17, weight: logo ? .bold : .medium))
                .foregroundStyle(active || logo ? RillPalette.accent : Color.primary.opacity(0.7))
                .frame(width: 38, height: 38)
                .background(
                    RillPalette.accent.opacity(active ? 0.14 : 0),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 11))
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(label)
    }
}
