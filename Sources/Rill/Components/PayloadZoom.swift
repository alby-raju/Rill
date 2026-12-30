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
        RillValueControl(
            title: target.capitalized + " zoom",
            value: Binding(get: { Self.clamp(percent) }, set: { percent = $0 }),
            range: Self.limits, step: 10, unit: "%", probe: target + ".zoom",
            reset: 100)
    }
}
