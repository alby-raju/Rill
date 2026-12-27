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
    // Match both columns when the pre-Liquid Glass full-screen toolbar appears.
    static let chrome = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.12, green: 0.12, blue: 0.12, alpha: 1)
                : NSColor.white
        })
}

/// Keep the content canvas solid. Use glass for floating surfaces and actions.
struct RillGlassSurface: ViewModifier {
    enum Role { case floating, menu, control, primary, selection, quiet }
    var role: Role = .floating
    var cornerRadius: CGFloat = 18
    var pressed = false
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.Environment(\.isEnabled) private var enabled
    @SwiftUI.Environment(\.appearsActive) private var appearsActive
    @SwiftUI.Environment(\.colorScheme) private var scheme
    private var fallbackTint: Color {
        switch role {
        case .primary: RillPalette.accent
        case .selection: RillPalette.info.opacity(0.14)
        case .floating, .menu, .control, .quiet: .clear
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
        if role == .quiet {
            content
        } else if needsOpaqueSurface {
            content.background {
                shape.fill(RillPalette.surface)
                    .overlay(shape.fill(fallbackTint))
                    .overlay(shape.strokeBorder(Color.primary.opacity(0.35)))
            }
        } else if #available(macOS 26.0, *) {
            // The system adjusts refraction, highlights and opacity as Appearance changes.
            // Tint only the main action.
            let interactive = enabled && RillMotion.enabled(reduceMotion)
            if role == .primary {
                // Keep the text above the tinted glass. Its automatic white foreground
                // loses contrast on mint, and inactive windows lose the tint entirely.
                let ink: Color = scheme == .dark ? .black : .white
                content.foregroundStyle(appearsActive ? ink : Color.primary)
                    .background {
                        Color.clear.glassEffect(
                            .regular.tint(RillPalette.accent).interactive(interactive), in: shape
                        )
                        .scaleEffect(pressed && interactive ? 0.95 : 1)
                    }
            } else if role == .control {
                content.background {
                    Color.clear.glassEffect(.clear.interactive(interactive), in: shape)
                        .scaleEffect(pressed && interactive ? 0.95 : 1)
                }
            } else {
                content.background {
                    if role == .menu {
                        // Soften the text behind a menu even at the clearest system setting.
                        // Keep the labels and selection above this backing at full contrast.
                        shape.fill(RillPalette.surface.opacity(0.20))
                    }
                }
                .glassEffect(
                    role == .selection ? .regular.interactive(interactive) : .clear, in: shape
                )
                .overlay {
                    if (role == .floating || role == .menu) && scheme == .light {
                        shape.strokeBorder(RillPalette.line).allowsHitTesting(false)
                    }
                }
            }
        } else {
            content.background {
                shape.fill(.regularMaterial)
                    .overlay(shape.fill(fallbackTint))
                    .overlay(shape.strokeBorder(RillPalette.line))
            }
        }
    }
}

/// Let NavigationSplitView and the toolbar use the system backdrop on macOS 26 and up.
extension View {
    @ViewBuilder
    func rillWindowChrome() -> some View {
        if #available(macOS 26.0, *) {
            toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            background(RillPalette.chrome.ignoresSafeArea(edges: .top))
                .containerBackground(RillPalette.chrome, for: .window)
                .toolbarBackground(RillPalette.chrome, for: .windowToolbar)
                .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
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
    static func selection(_ reduceMotion: Bool) -> Animation? {
        enabled(reduceMotion) ? .spring(duration: 0.38, bounce: 0.16) : nil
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
            .modifier(
                RillButtonResponse(
                    pressed: configuration.isPressed, role: surfaceRole, radius: radius)
            )
            .foregroundStyle(
                configuration.role == .destructive
                    ? Color.red
                    : emphasis == .primary
                        ? (scheme == .dark ? Color.black : .white) : Color.primary
            )
            .opacity(enabled ? 1 : 0.42)
            .contentShape(shape)
    }
    private var surfaceRole: RillGlassSurface.Role {
        switch emphasis {
        case .primary: .primary
        case .secondary: .control
        case .quiet: .quiet
        }
    }
}

/// Inline actions retain their existing label size, typography and hit area.
struct RillInlineButtonStyle: ButtonStyle {
    var radius: CGFloat = 10
    var showsGlass = true
    func makeBody(configuration: Configuration) -> some View {
        if showsGlass {
            configuration.label.modifier(
                RillButtonResponse(pressed: configuration.isPressed, role: .quiet, radius: radius))
        } else {
            configuration.label
                .background {
                    if configuration.isPressed {
                        RoundedRectangle(cornerRadius: radius).fill(Color.primary.opacity(0.1))
                    }
                }
        }
    }
}

private struct RillButtonResponse: ViewModifier {
    var pressed: Bool
    var role: RillGlassSurface.Role
    var radius: CGFloat
    @ViewState private var hovered = false
    @SwiftUI.Environment(\.isEnabled) private var enabled
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.Environment(\.rillExpanded) private var expanded

    func body(content: Content) -> some View {
        let engaged = enabled && (hovered || pressed || expanded)
        let moves = enabled && RillMotion.enabled(reduceMotion)
        content
            .modifier(RillGlassSurface(role: role, cornerRadius: radius, pressed: pressed))
            .background {
                if role == .quiet && engaged {
                    Color.clear.modifier(
                        RillGlassSurface(role: .control, cornerRadius: radius, pressed: pressed)
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.86)))
                } else if role != .primary && engaged {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(RillPalette.info.opacity(pressed || expanded ? 0.22 : 0.12))
                }
            }
            .animation(moves ? .spring(duration: 0.24, bounce: 0.19) : nil, value: pressed)
            .animation(RillMotion.transition(reduceMotion), value: engaged)
            .onHover { hovered = $0 }
    }
}

extension EnvironmentValues {
    @Entry var rillExpanded = false
}

/// Dropdown arrows track the open state without changing the trigger's measured bounds.
struct RillChevron: View {
    @SwiftUI.Environment(\.rillExpanded) private var expanded
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Image(systemName: "chevron.down")
            .rotationEffect(.degrees(expanded ? 180 : 0))
            .animation(RillMotion.transition(reduceMotion), value: expanded)
            .accessibilityHidden(true)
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
    @ViewState private var overflow: Edge.Set = []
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
            .background { SelectionTrack() }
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
                    .foregroundStyle(selection == title ? RillPalette.info : .secondary)
                    .rillSelection(selection == title)
                    // The gap and the outer inset belong to the adjoining tabs.
                    .padding(.horizontal, 2)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }.buttonStyle(RillInlineButtonStyle(showsGlass: false)).accessibilityAddTraits(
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
            .modifier(GlassSelectionGroup(selection: selection))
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
