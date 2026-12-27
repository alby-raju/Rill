import SwiftUI

private struct SelectionBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

extension View {
    func rillSelection(_ selected: Bool) -> some View {
        anchorPreference(key: SelectionBounds.self, value: .bounds) { selected ? $0 : nil }
    }
}

/// One continuous glass shape moves behind the labels, including across nonadjacent
/// tabs. Resolve the actual padded bounds so badges, truncation and RTL all fit.
struct GlassSelectionGroup<Value: Equatable>: ViewModifier {
    let selection: Value
    var radius: CGFloat = 14
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.backgroundPreferenceValue(SelectionBounds.self) { anchor in
            if let anchor {
                GeometryReader { geometry in
                    let rect = geometry[anchor]
                    let moves = RillMotion.enabled(reduceMotion)
                    Color.clear
                        .modifier(RillGlassSurface(role: .selection, cornerRadius: radius))
                        .frame(width: rect.width, height: rect.height)
                        .keyframeAnimator(initialValue: 0.0, trigger: selection) { glass, stretch in
                            glass.scaleEffect(
                                x: moves ? 1 + 0.19 * stretch : 1,
                                y: moves ? 1 - 0.08 * stretch : 1)
                        } keyframes: { _ in
                            CubicKeyframe(1, duration: 0.115)
                            CubicKeyframe(0, duration: 0.24)
                        }
                        .position(x: rect.midX, y: rect.midY)
                        .animation(RillMotion.selection(reduceMotion), value: selection)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

/// Tint the track underneath the glass. The system determines what shows through.
struct SelectionTrack: View {
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var opaque
    var body: some View {
        if opaque || contrast == .increased {
            Capsule().fill(RillPalette.surface).overlay(Capsule().strokeBorder(RillPalette.line))
        } else {
            Capsule().fill(
                LinearGradient(
                    colors: [RillPalette.info.opacity(0.115), Color.primary.opacity(0.04)],
                    startPoint: .leading, endPoint: .trailing))
        }
    }
}

/// Behind-window blending gives the navigation controls a backdrop while leaving
/// request data on the solid, high-contrast editor canvas.
struct NavigationBackdrop: View {
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        if #available(macOS 26.0, *), !opaque, contrast != .increased {
            Backdrop().allowsHitTesting(false).accessibilityHidden(true)
        } else {
            RillPalette.chrome
        }
    }

    private struct Backdrop: NSViewRepresentable {
        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.blendingMode = .behindWindow
            view.material = .sidebar
            view.state = .followsWindowActiveState
            return view
        }
        func updateNSView(_ view: NSVisualEffectView, context: Context) {}
    }
}
