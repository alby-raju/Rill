import RillCore
import SwiftUI

/// The same swatch is used for small method labels and solid button fills.
struct MethodSwatch: Equatable {
    let name: String
    let color: Color

    static let gray = adaptive("Gray", 0x606469, 0xB2B7BD)
    static let green = Self(name: "Green", color: RillPalette.accent)
    static let cyan = adaptive("Cyan", 0x006979, 0x4BD9F5)
    static let blue = adaptive("Blue", 0x155DB7, 0x6FB7FF)
    static let violet = adaptive("Violet", 0x7340B1, 0xC39AFF)
    static let pink = adaptive("Pink", 0xA12676, 0xF68BD5)
    static let red = adaptive("Red", 0xBE2635, 0xFF7779)
    static let orange = adaptive("Orange", 0xAC4C00, 0xFFAA54)
    static let gold = adaptive("Gold", 0x7A5800, 0xF5D66B)
    static let choices: [Self] = [
        .gray, .green, .cyan, .blue, .violet, .pink, .red, .orange, .gold,
    ]

    private static func adaptive(_ name: String, _ light: Int, _ dark: Int) -> Self {
        let color = NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat(rgb >> 16) / 255,
                green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        return Self(name: name, color: Color(nsColor: color))
    }
}

/// Observe color-only edits across windows without modifying requests or their wire format.
@Observable @MainActor final class MethodColors {
    static let shared = MethodColors(preferences: RillPreview.preferences)
    private static let key = "customHTTPMethodColors"
    private let preferences: UserDefaults
    private var custom: [String: String]

    init(preferences: UserDefaults) {
        self.preferences = preferences
        custom = preferences.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    func swatch(for method: HTTPMethod) -> MethodSwatch {
        switch method {
        case .GET: .green
        case .POST: .orange
        case .PUT: .blue
        case .PATCH: .violet
        case .DELETE: .red
        case .HEAD: .cyan
        case .OPTIONS: .gold
        default: MethodSwatch.choices.first { $0.name == custom[method.rawValue] } ?? .gray
        }
    }

    func set(_ swatch: MethodSwatch, for method: HTTPMethod) {
        guard !HTTPMethod.allCases.contains(method), swatch != self.swatch(for: method) else {
            return
        }
        custom[method.rawValue] = swatch == .gray ? nil : swatch.name
        preferences.set(custom, forKey: Self.key)
    }
}

@MainActor func methodColor(_ method: HTTPMethod) -> Color {
    MethodColors.shared.swatch(for: method).color
}
