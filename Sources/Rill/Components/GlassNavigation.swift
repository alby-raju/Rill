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
                    let pill = Color.clear
                        .modifier(RillGlassSurface(role: .selection, cornerRadius: radius))
                        .frame(width: rect.width, height: rect.height)
                    if let motion = RillMotion.selection(reduceMotion) {
                        pill.keyframeAnimator(initialValue: 0.0, trigger: selection) {
                            glass, stretch in
                            glass.scaleEffect(x: 1 + 0.10 * stretch, y: 1 - 0.05 * stretch)
                        } keyframes: { _ in
                            CubicKeyframe(1, duration: RillMotion.selectionDuration / 3)
                            CubicKeyframe(0, duration: RillMotion.selectionDuration * 2 / 3)
                        }
                        .position(x: rect.midX, y: rect.midY)
                        .animation(motion, value: selection)
                    } else {
                        pill.position(x: rect.midX, y: rect.midY)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

/// Keep the track neutral so the active section carries the accent.
struct SelectionTrack: View {
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var opaque
    var body: some View {
        if opaque || contrast == .increased {
            Capsule().fill(RillPalette.surface).overlay { RillOutline(shape: Capsule()) }
        } else {
            Capsule().fill(Color.primary.opacity(0.05))
        }
    }
}
