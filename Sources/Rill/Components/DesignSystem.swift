import SwiftUI

/// Shared native control surfaces; system appearance and keyboard behavior are retained.
enum RillPalette {
    static let accent = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(red: 0.34, green: 0.82, blue: 0.70, alpha: 1)
                : NSColor(red: 0.04, green: 0.40, blue: 0.33, alpha: 1)
        })
    // Keep the stronger mint for primary actions, status and HTTP method colors.
    static let info = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.60, green: 0.73, blue: 0.98, alpha: 1)
                : NSColor(srgbRed: 0.21, green: 0.35, blue: 0.64, alpha: 1)
        })
    static let canvas = Color(nsColor: .textBackgroundColor)
    static let surface = Color(nsColor: .controlBackgroundColor)
    static let line = Color.primary.opacity(0.10)
    // Opaque across both columns, including when the system reveals the full-screen toolbar.
    static let chrome = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.12, green: 0.12, blue: 0.12, alpha: 1)
                : NSColor.white
        })
}

/// Keep the content canvas solid. Use glass for floating surfaces and actions.
struct RillGlassSurface: ViewModifier {
    enum Role { case floating, control, primary, selection }
    var role: Role = .floating
    var cornerRadius: CGFloat = 18
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.Environment(\.isEnabled) private var enabled
    @SwiftUI.Environment(\.colorScheme) private var scheme
    @SwiftUI.Environment(\.controlActiveState) private var activeState
    private var tint: Color? {
        switch role {
        case .primary: RillPalette.accent
        case .selection: RillPalette.info.opacity(scheme == .dark ? 0.14 : 0.12)
        case .floating, .control: nil
        }
    }
    private var needsOpaqueSurface: Bool {
        #if DEBUG
            if RillPreview.accessibleSelector { return true }
        #endif
        return reduceTransparency || contrast == .increased
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content.background {
            if needsOpaqueSurface {
                shape.fill(RillPalette.surface)
                    .overlay(shape.fill(tint ?? .clear))
                    .overlay(shape.strokeBorder(Color.primary.opacity(0.35)))
            } else if #available(macOS 26.0, *) {
                shape.fill(.clear)
                    .glassEffect(
                        .regular.tint(role == .selection ? nil : tint).interactive(
                            (role == .control || role == .primary) && enabled
                                && RillMotion.enabled(reduceMotion)),
                        in: shape
                    )
                    .overlay {
                        // System glass desaturates in inactive windows. Preserve the
                        // label contrast and the distinction between primary and quiet actions.
                        if role == .selection {
                            shape.fill(tint ?? .clear)
                        } else if role == .primary {
                            shape.fill(
                                (tint ?? .clear).opacity(activeState == .active ? 0.32 : 0.84))
                        }
                    }
            } else {
                shape.fill(.regularMaterial)
                    .overlay(shape.fill(tint ?? .clear))
                    .overlay(shape.strokeBorder(RillPalette.line))
            }
            if !needsOpaqueSurface {
                // The workbench canvas has little detail to refract. A restrained
                // highlight keeps the curved edge visible over a uniform background.
                shape.fill(
                    LinearGradient(
                        colors: [
                            .white.opacity(role == .primary ? 0.18 : 0.07), .clear,
                            (role == .primary ? RillPalette.accent : RillPalette.info)
                                .opacity(role == .floating ? 0.05 : 0.025),
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            .white.opacity(0.44), .white.opacity(0.04),
                            Color.primary.opacity(0.09), .white.opacity(0.25),
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 0.8
                )
                .opacity(role == .control ? 0.56 : 1)
            }
        }
    }
}

/// Restrict ambient color to entry surfaces so editor and results contrast is stable.
struct RillGlassBackdrop: View {
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var opaque
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            RillPalette.canvas
            if !opaque && contrast != .increased {
                RadialGradient(
                    colors: [RillPalette.accent.opacity(0.14), .clear],
                    center: .topLeading, startRadius: 0, endRadius: 430)
                RadialGradient(
                    colors: [.cyan.opacity(0.08), .clear],
                    center: .bottomTrailing, startRadius: 0, endRadius: 380)
            }
        }
        .allowsHitTesting(false)
    }
}

@MainActor enum RillMotion {
    static func enabled(_ reduceMotion: Bool) -> Bool {
        #if DEBUG
            if RillPreview.accessibleSelector { return false }
        #endif
        return !reduceMotion
    }
    static func transition(_ reduceMotion: Bool) -> Animation? {
        enabled(reduceMotion) ? .smooth(duration: 0.18) : nil
    }
}

enum RillControlSize {
    case standard, compact, icon, compactIcon, row, send

    var height: CGFloat {
        switch self {
        case .standard, .icon: 34
        case .compact, .compactIcon: 28
        case .row: 48
        case .send: 44
        }
    }

    var isIcon: Bool { self == .icon || self == .compactIcon }

    var inset: CGFloat {
        switch self {
        case .standard: 12
        case .send: 20
        case .compact, .row: 9
        case .icon, .compactIcon: 0
        }
    }
}

enum RillControlWidth {
    static let number: CGFloat = 88
    static let method: CGFloat = 100
    static let selector: CGFloat = 180
    static let search: CGFloat = 220
}

enum RillSpacing {
    static let controls: CGFloat = 8
    static let section: CGFloat = 16
    static let sheet: CGFloat = 24
}

struct RillButtonStyle: ButtonStyle {
    enum Emphasis { case primary, secondary, quiet }
    var emphasis: Emphasis = .secondary
    var size: RillControlSize = .standard
    @SwiftUI.Environment(\.isEnabled) private var enabled
    @SwiftUI.Environment(\.colorScheme) private var scheme
    @ViewState private var hovered = false
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        let radius: CGFloat = size == .row ? 12 : size.height / 2
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .font(
                size == .send
                    ? .headline : size.isIcon ? .body.weight(.medium) : .callout.weight(.semibold)
            )
            .padding(.horizontal, size.inset)
            .padding(.vertical, size.isIcon ? 0 : 4)
            .frame(minWidth: size == .send ? 108 : nil, minHeight: size.height)
            .frame(width: size.isIcon ? size.height : nil)
            .foregroundStyle(
                configuration.role == .destructive
                    ? Color.red
                    : emphasis == .primary
                        ? (scheme == .dark ? Color.black : .white) : Color.primary
            )
            .background {
                if emphasis != .quiet {
                    Color.clear.modifier(
                        RillGlassSurface(
                            role: emphasis == .primary ? .primary : .control, cornerRadius: radius))
                }
                shape.fill(background(pressed: configuration.isPressed))
            }
            .opacity(enabled ? 1 : 0.42)
            .contentShape(shape)
            .onHover { hovered = $0 }
            .animation(
                RillMotion.enabled(reduceMotion) ? .easeOut(duration: 0.12) : nil, value: hovered)
    }
    private func background(pressed: Bool) -> Color {
        if emphasis == .primary {
            return Color.white.opacity(pressed ? 0.15 : hovered ? 0.07 : 0)
        }
        return Color.primary.opacity(
            pressed ? 0.12 : hovered ? 0.07 : emphasis == .quiet ? 0 : 0.035)
    }
}

/// Shared inset well for editable text and the composite address field.
struct RillFieldSurface: ViewModifier {
    var focused: Bool
    var radius: CGFloat = 11
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(Color.primary.opacity(focused ? 0.075 : 0.05), in: shape)
            .overlay {
                if focused || contrast == .increased {
                    shape.strokeBorder(
                        focused ? RillPalette.accent : Color.primary.opacity(0.4),
                        lineWidth: focused ? 1.5 : 1
                    )
                    .allowsHitTesting(false)
                }
            }
            .animation(RillMotion.transition(reduceMotion), value: focused)
    }
}

struct RillTextFieldStyle: TextFieldStyle {
    var size: RillControlSize = .standard
    @FocusState private var focused: Bool
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain)
            .padding(.horizontal, size.inset)
            .frame(minHeight: size.height)
            .modifier(RillFieldSurface(focused: focused, radius: size == .compact ? 9 : 11))
            .focused($focused)
    }
}

struct RillSection<Content: View>: View {
    let title: String
    let subtitle: String
    var icon: String = "slider.horizontal.3"
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: icon).foregroundStyle(RillPalette.info).frame(width: 20)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            content()
        }.padding(RillSpacing.section).frame(maxWidth: .infinity, alignment: .leading)
            .rillToolPanel()
    }
}

struct RillNotice: View {
    let text: String
    var icon = "info.circle"
    var body: some View {
        Label(text, systemImage: icon).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true).frame(
                maxWidth: .infinity, alignment: .leading
            )
            .padding(12).background(
                RillPalette.info.opacity(0.065), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct RillTabs: View {
    @Namespace private var indicator
    @ViewState private var overflow: Edge.Set = []
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    let titles: [String]
    @Binding var selection: String
    var badges: [String: Int] = [:]
    var body: some View {
        ViewThatFits(in: .horizontal) {
            strip.fixedSize(horizontal: true, vertical: false)
            HStack(spacing: 2) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) { strip }
                        .onScrollGeometryChange(for: Edge.Set.self) { geometry in
                            var edges: Edge.Set = []
                            if geometry.visibleRect.minX > 1 { edges.insert(.leading) }
                            if geometry.visibleRect.maxX < geometry.contentSize.width - 1 {
                                edges.insert(.trailing)
                            }
                            return edges
                        } action: { _, edges in
                            overflow = edges
                        }
                        .mask {
                            HStack(spacing: 0) {
                                if overflow.contains(.leading) { fade }
                                Rectangle()
                                if overflow.contains(.trailing) {
                                    fade.rotationEffect(.degrees(180))
                                }
                            }
                        }
                        .onChange(of: selection, initial: true) { _, value in
                            proxy.scrollTo(value, anchor: .center)
                        }
                }
                Divider().frame(height: 18)
                RillChoiceButton(
                    title: "Section", selection: $selection, options: titles.map { ($0, $0) }
                ) {
                    Image(systemName: "ellipsis.circle").frame(width: 28, height: 28)
                }
                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon)).padding(
                    .trailing, 5
                )
                .help("Show all sections").accessibilityLabel("Choose section")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: RillControlSize.compact.height + 10)
            .background(Color.primary.opacity(0.045), in: Capsule())
    }
    private var fade: some View {
        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
            .frame(width: 20)
    }
    private var strip: some View {
        HStack(spacing: 0) {
            ForEach(titles, id: \.self) { title in
                Button {
                    selection = title
                } label: {
                    HStack(spacing: 4) {
                        Text(title)
                        if let count = badges[title], count > 0 {
                            Text("\(count)").font(.caption2.monospacedDigit().weight(.semibold))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(.secondary.opacity(0.12), in: Capsule())
                        }
                    }.font(
                        .body.weight(selection == title ? .semibold : .medium)
                    )
                    .padding(.horizontal, RillControlSize.compact.inset)
                    .frame(minHeight: RillControlSize.compact.height)
                    .foregroundStyle(selection == title ? Color.primary : .secondary)
                    .background {
                        if selection == title {
                            Color.clear.modifier(
                                RillGlassSurface(role: .selection, cornerRadius: 14)
                            )
                            .matchedGeometryEffect(id: "selection", in: indicator)
                        }
                    }
                    // The gap and the outer inset belong to the adjoining tabs.
                    .padding(.horizontal, 2)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(
                    selection == title ? .isSelected : []
                ).id(title)
                    #if DEBUG
                        .background {
                            if RillPreview.checkingControls {
                                ControlProbe(name: "tab." + title, selected: selection == title)
                            }
                        }
                    #endif
            }
        }.padding(.horizontal, 3)
            .animation(RillMotion.transition(reduceMotion), value: selection)
    }
}

struct RillToolHeading: View {
    let title: String
    let subtitle: String
    let icon: String

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(RillPalette.info)
                .frame(width: 44, height: 44)
                .background(
                    RillPalette.info.opacity(0.10), in: RoundedRectangle(cornerRadius: 12)
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct RillToolStatus: View {
    let title: String
    var active = false

    var body: some View {
        Label(title, systemImage: "circle.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(active ? RillPalette.accent : .secondary)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RillPalette.surface, in: Capsule())
    }
}

struct RillToolEmpty: View {
    let title: String
    let detail: String
    let icon: String

    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: icon).font(.title2).foregroundStyle(RillPalette.info)
                .accessibilityHidden(true)
            Text(title).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    @ViewBuilder
    func rillControlProbe(_ name: String) -> some View {
        #if DEBUG
            background {
                if RillPreview.checkingControls || RillPreview.checkingLayout
                    || RillPreview.checkingClipboard
                {
                    ControlProbe(name: name)
                }
            }
        #else
            self
        #endif
    }

    func rillToolPanel() -> some View {
        background(
            Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    func rillControls(size: RillControlSize = .standard) -> some View {
        controlSize(size == .compact ? .small : .regular)
            .textFieldStyle(RillTextFieldStyle(size: size))
            .buttonStyle(RillButtonStyle(size: size))
            .toggleStyle(RillCheckboxStyle())
            .tint(RillPalette.accent)
    }

    func rillToolControls() -> some View {
        rillControls().background(RillPalette.canvas)
    }
}

extension Binding {
    /// SwiftUI can read an outgoing row during focus teardown after its item was removed.
    func element<Item: Identifiable & Sendable>(_ item: Item) -> Binding<Item>
    where Value == [Item] {
        Binding<Item>(
            get: { wrappedValue.first { $0.id == item.id } ?? item },
            set: { updated in
                guard let index = wrappedValue.firstIndex(where: { $0.id == item.id }) else {
                    return
                }
                wrappedValue[index] = updated
            })
    }
}
