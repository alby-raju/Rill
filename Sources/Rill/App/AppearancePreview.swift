#if DEBUG
    import SwiftUI

    /// Read both the SwiftUI environment and the native view in each independent host.
    struct AppearanceProbe: View {
        enum Location { case workbench, pane, settings }
        let location: Location
        let selection: Binding<String>?

        init(_ location: Location, selection: Binding<String>? = nil) {
            self.location = location
            self.selection = selection
        }

        var body: some View {
            if RillPreview.checkingAppearance {
                Reader(location: location, selection: selection)
                    .frame(width: 1, height: 1).allowsHitTesting(false).accessibilityHidden(true)
            }
        }

        private struct Reader: NSViewRepresentable {
            let location: Location
            let selection: Binding<String>?

            func makeNSView(context: Context) -> AppearanceSample {
                let view = AppearanceSample()
                AppearanceSample.all.add(view)
                return view
            }

            func updateNSView(_ view: AppearanceSample, context: Context) {
                view.location = location
                view.scheme = context.environment.colorScheme
                view.selection = selection
                if location == .workbench { view.openSettings = context.environment.openSettings }
            }
        }
    }

    private final class AppearanceSample: NSView {
        static let all = NSHashTable<AppearanceSample>.weakObjects()
        var location = AppearanceProbe.Location.pane
        var scheme: ColorScheme?
        var openSettings: OpenSettingsAction?
        var selection: Binding<String>?
    }

    extension RillPreview {
        fileprivate static let checkingAppearance =
            isRendering && !InstallationCheck.enabled
            && scheme == nil && CommandLine.arguments.contains("appearance-switch")
            && preferences !== UserDefaults.standard

        static func verifyAppearance(in window: NSWindow) async throws {
            guard checkingAppearance, NSApp.appearance == nil,
                let open = AppearanceSample.all.allObjects.first(where: {
                    $0.window === window && $0.location == .workbench
                })?.openSettings
            else { throw CocoaError(.coderInvalidValue) }

            func wait(_ stage: String, until ready: () -> Bool) async throws {
                for _ in 0..<60 {
                    if ready() { return }
                    try await Task.sleep(for: .milliseconds(40))
                }
                fputs("Appearance did not settle during \(stage)\n", stderr)
                throw CocoaError(.coderInvalidValue)
            }
            func style(_ appearance: NSAppearance) -> ColorScheme {
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
            }
            let system = style(NSApp.effectiveAppearance)
            open()
            try await wait("opening Settings") {
                AppearanceSample.all.allObjects.contains {
                    $0.location == .settings && $0.window?.isVisible == true
                }
            }
            guard
                let settings = AppearanceSample.all.allObjects.first(where: {
                    $0.location == .settings
                }),
                let choice = settings.selection, let panel = settings.window, panel !== window
            else { throw CocoaError(.coderInvalidValue) }

            // Use the same binding as the appearance buttons. Keep General open throughout.
            for mode in ["light", "dark", "system", "light", "system"] {
                choice.wrappedValue = mode
                let target: ColorScheme =
                    mode == "system" ? system : mode == "dark" ? .dark : .light
                try await wait(mode) {
                    let samples = AppearanceSample.all.allObjects.filter { $0.window != nil }
                    return preferences.string(forKey: "appearance") == mode
                        && (NSApp.appearance == nil) == (mode == "system")
                        && style(NSApp.effectiveAppearance) == target
                        && style(window.effectiveAppearance) == target
                        && style(panel.effectiveAppearance) == target
                        && samples.contains { $0.location == .settings && $0.window === panel }
                        && samples.contains { $0.location == .workbench && $0.window === window }
                        && samples.filter { $0.location == .pane && $0.window === window }.count
                            == 2
                        && samples.allSatisfy {
                            $0.scheme == target && style($0.effectiveAppearance) == target
                        }
                }
            }
            print("RILL_APPEARANCE_OK steps=5 scenes=2 panes=2")
        }
    }
#endif
