import SwiftUI

/// Payload editors share a magnification without changing the user's base font or response zoom.
@propertyWrapper
struct PayloadTextSize: DynamicProperty {
    @AppStorage("editorFontSize") private var base = 12.0
    @AppStorage private var percent: Int

    init(_ scope: PayloadZoom.Scope = .payload) {
        _percent = AppStorage(wrappedValue: 100, scope.key)
    }

    var wrappedValue: Double { base * PayloadZoom.scale(percent) }
}

/// Keep a constant footprint as the percentage changes, even in the compact split toolbar.
struct PayloadZoom: View {
    enum Scope: String {
        case payload, response

        var key: String { rawValue + "ZoomPercent" }
    }

    let scope: Scope
    @SwiftUI.Environment(\.rillControlAccent) private var accent
    @AppStorage private var percent: Int

    init(_ scope: Scope = .payload) {
        self.scope = scope
        _percent = AppStorage(wrappedValue: 100, scope.key)
    }

    nonisolated static func scale(_ percent: Int) -> Double {
        Double(clamp(percent)) / 100
    }

    nonisolated private static let limits = 70...200
    nonisolated private static func clamp(_ value: Int) -> Int {
        min(limits.upperBound, max(limits.lowerBound, value))
    }

    var body: some View {
        let target = scope.rawValue
        let value = Self.clamp(percent)
        let size = RillControlSize.compactIcon.height
        HStack(spacing: 0) {
            Button {
                percent = Self.clamp(value - 10)
            } label: {
                Image(systemName: "minus").frame(width: size, height: size).contentShape(
                    Rectangle())
            }
            .disabled(value == Self.limits.lowerBound)
            .opacity(value == Self.limits.lowerBound ? 0.35 : 1)
            .help("Zoom out").accessibilityLabel("Zoom out of \(target)")
            .rillControlProbe("\(target).zoom.out")

            Button {
                percent = 100
            } label: {
                Text("\(value)%").monospacedDigit()
                    .foregroundStyle(value == 100 ? Color.primary : accent)
                    .frame(width: 44, height: size).contentShape(Rectangle())
            }
            .help("Reset \(target) zoom to 100%")
            .accessibilityLabel("Reset \(target) zoom").accessibilityValue("\(value)%")
            .rillControlProbe("\(target).zoom.reset")

            Button {
                percent = Self.clamp(value + 10)
            } label: {
                Image(systemName: "plus").frame(width: size, height: size).contentShape(Rectangle())
            }
            .disabled(value == Self.limits.upperBound)
            .opacity(value == Self.limits.upperBound ? 0.35 : 1)
            .help("Zoom in").accessibilityLabel("Zoom in on \(target)")
            .rillControlProbe("\(target).zoom.in")
        }
        .fixedSize()
        .font(.callout.weight(.semibold))
        .buttonStyle(RillInlineButtonStyle(radius: size / 2))
        .background(Color.primary.opacity(0.045), in: Capsule())
        .overlay(RillOutline(shape: Capsule()))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(target.capitalized) zoom")
    }
}
