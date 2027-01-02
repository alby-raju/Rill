import SwiftUI

/// Shared native control surfaces; system appearance and keyboard behavior are retained.
enum RillPalette {
    static let accent = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(red: 0.34, green: 0.82, blue: 0.70, alpha: 1)
                : NSColor(red: 0.04, green: 0.40, blue: 0.33, alpha: 1)
        })
    // Keep secondary controls quiet so mint identifies actions and selections.
    static let info = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 0.68, green: 0.76, blue: 0.74, alpha: 1)
                : NSColor(srgbRed: 0.24, green: 0.35, blue: 0.33, alpha: 1)
        })
    static let destructive = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 1, green: 0.64, blue: 0.56, alpha: 1)
                : NSColor(srgbRed: 0.65, green: 0.20, blue: 0.14, alpha: 1)
        })
    static let dialog = Color(
        nsColor: RillSyntax.adaptive(
            dark: (0.157, 0.157, 0.169), light: (0.988, 0.988, 0.992)))
    static let canvas = Color(nsColor: .textBackgroundColor)
    static let surface = Color(nsColor: .controlBackgroundColor)
    static let line = Color.primary.opacity(0.10)
    // The full-screen title bar and both workbench columns use one opaque backing.
    static let chatDimming = 0.28
    static let settingsDimming = 0.35
    // Keep the original charcoal editor. The other surfaces differ only in luminosity.
    static let chrome = workbenchTone(dark: 0.098, light: 0.945)
    static let request = workbenchTone(dark: 0.12, light: 0.978)
    static let response = workbenchTone(dark: 0.145, light: 1)
    static let assistant = workbenchTone(dark: 0.185, light: 0.92)

    private static func workbenchTone(dark: CGFloat, light: CGFloat) -> Color {
        Color(nsColor: RillSyntax.adaptive(dark: (dark, dark, dark), light: (light, light, light)))
    }
}

/// Consistent colors for monospaced text in the address field and both editors.
enum RillSyntax {
    static let key = adaptive(dark: (0.60, 0.76, 0.98), light: (0.21, 0.35, 0.64))
    static let value = NSColor(RillPalette.accent)
    static let amber = adaptive(dark: (1, 0.71, 0.43), light: (0.59, 0.26, 0.02))
    static let sky = adaptive(dark: (0.56, 0.80, 0.89), light: (0.09, 0.37, 0.49))
    static let violet = adaptive(dark: (0.80, 0.69, 1), light: (0.43, 0.24, 0.69))
    static let rose = adaptive(dark: (1, 0.67, 0.86), light: (0.64, 0.15, 0.42))

    static func adaptive(
        dark: (CGFloat, CGFloat, CGFloat), light: (CGFloat, CGFloat, CGFloat)
    ) -> NSColor {
        NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        }
    }
}

/// Keep edges on the pixel grid without changing the control's hit area or layout.
struct RillOutline<Shape: InsettableShape>: View {
    let shape: Shape
    @SwiftUI.Environment(\.displayScale) private var scale
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let strong = contrast == .increased
        shape.strokeBorder(
            strong ? Color.primary.opacity(0.4) : RillPalette.line,
            lineWidth: strong ? 1 : 1 / max(1, scale)
        ).allowsHitTesting(false)
    }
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
                content.foregroundStyle(ink)
                    .background {
                        if appearsActive && enabled {
                            Color.clear.glassEffect(
                                .regular.tint(RillPalette.accent).interactive(interactive),
                                in: shape
                            )
                            .scaleEffect(pressed && interactive ? 0.985 : 1)
                        } else {
                            shape.fill(RillPalette.accent)
                        }
                    }
            } else if role == .control {
                content.background {
                    Color.clear.glassEffect(.regular.interactive(interactive), in: shape)
                        .opacity(0.65)
                        .overlay { RillOutline(shape: shape) }
                        .scaleEffect(pressed && interactive ? 0.98 : 1)
                }
            } else if role == .menu {
                // Keep the reflective rim, but isolate the labels from refracted editor
                // text even when macOS is set to its clearest glass appearance.
                content.background {
                    Color.clear.glassEffect(.regular, in: shape)
                        .overlay {
                            shape.inset(by: 1).fill(RillPalette.response.opacity(0.92))
                        }
                        .overlay { RillOutline(shape: shape) }
                }
            } else {
                content
                    .glassEffect(.regular.interactive(role == .selection && interactive), in: shape)
                    .overlay {
                        if role == .floating && scheme == .light { RillOutline(shape: shape) }
                    }
            }
        } else {
            content.background {
                shape.fill(.regularMaterial)
                    .overlay(shape.fill(fallbackTint))
                    .overlay { RillOutline(shape: shape) }
            }
        }
    }
}

/// Native sidebar tint and behind-window materials diverge in full screen.
/// Give the toolbar, window and navigation row the same appearance-aware color.
extension View {
    func rillWindowChrome(expanded: Bool, settings: Bool) -> some View {
        // macOS draws the toolbar above in-window overlays. Match the dimming of
        // the content underneath, including Settings over an expanded chat.
        let backdrop = RillPalette.chrome
            .mix(with: .black, by: expanded ? RillPalette.chatDimming : 0, in: .device)
            .mix(with: .black, by: settings ? RillPalette.settingsDimming : 0, in: .device)
        return background(RillPalette.chrome.ignoresSafeArea(edges: .top))
            .containerBackground(RillPalette.chrome, for: .window)
            .toolbarBackground(backdrop, for: .windowToolbar)
            .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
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
    // Only animate feedback. Navigation, focus and results change synchronously.
    static let feedbackDuration: TimeInterval = 0.12
    static let selectionDuration: TimeInterval = 0.17
    static let accentDuration: TimeInterval = 0.16

    static func enabled(_ reduceMotion: Bool) -> Bool {
        #if DEBUG
            if RillPreview.accessibleSelector { return false }
        #endif
        return !reduceMotion
    }
    static func press(_ down: Bool, reduceMotion: Bool) -> Animation? {
        guard enabled(reduceMotion) else { return nil }
        return down ? .smooth(duration: 0.08) : .spring(duration: 0.14, bounce: 0.12)
    }
    static func selection(_ reduceMotion: Bool) -> Animation? {
        enabled(reduceMotion) ? .spring(duration: selectionDuration, bounce: 0.10) : nil
    }
    static func transition(_ reduceMotion: Bool) -> Animation? {
        enabled(reduceMotion) ? .smooth(duration: feedbackDuration) : nil
    }
    static func panel(_ reduceMotion: Bool) -> Animation? {
        enabled(reduceMotion) ? .spring(duration: 0.19, bounce: 0.06) : nil
    }
    static func disclosure(_ reduceMotion: Bool) -> Animation? {
        enabled(reduceMotion) ? .smooth(duration: 0.20) : nil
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

/// Keep the action readable in either appearance and reserve the warning color for its symbol.
private struct DestructiveLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(RillPalette.destructive).accessibilityHidden(true)
            configuration.title.foregroundStyle(Color.primary)
        }
    }
}

extension View {
    @ViewBuilder func rillActionLabel(destructive: Bool) -> some View {
        if destructive {
            labelStyle(DestructiveLabelStyle())
        } else {
            self
        }
    }
}

struct RillButtonStyle: ButtonStyle {
    enum Emphasis { case primary, secondary, quiet }
    var emphasis: Emphasis = .secondary
    var size: RillControlSize = .standard
    var primaryFill: Color?
    @SwiftUI.Environment(\.isEnabled) private var enabled
    @SwiftUI.Environment(\.colorScheme) private var scheme
    @SwiftUI.Environment(\.rillDialogActions) private var dialogActions

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        if dialogActions && !size.isIcon {
            RillDialogButtonFace(
                primary: emphasis == .primary, destructive: configuration.role == .destructive,
                pressed: configuration.isPressed, enabled: enabled
            ) { configuration.label }
        } else {
            workbenchButton(configuration)
        }
    }

    private func workbenchButton(_ configuration: Configuration) -> some View {
        let radius: CGFloat = size == .row ? 12 : size.height / 2
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let destructive = configuration.role == .destructive
        return configuration.label
            .rillActionLabel(destructive: destructive && !size.isIcon)
            .font(
                size == .send
                    ? .headline : size.isIcon ? .body.weight(.medium) : .callout.weight(.semibold)
            )
            .fixedSize(horizontal: false, vertical: !size.isIcon && size != .row)
            .padding(.horizontal, size.inset)
            .padding(.vertical, size.isIcon ? 0 : 4)
            .frame(minWidth: size == .send ? 108 : nil, minHeight: size.height)
            .frame(width: size.isIcon ? size.height : nil)
            .modifier(
                RillButtonResponse(
                    pressed: configuration.isPressed, role: destructive ? .control : surfaceRole,
                    radius: radius, destructive: destructive, primaryFill: primaryFill)
            )
            .foregroundStyle(
                destructive
                    ? (size.isIcon ? RillPalette.destructive : Color.primary)
                    : emphasis == .primary
                        ? (scheme == .dark ? Color.black : .white) : Color.primary
            )
            .opacity(enabled ? 1 : 0.42)
            .contentShape(shape)
            #if DEBUG
                .background {
                    if RillPreview.checkingButtons && size != .row {
                        ControlProbe(name: "height.\(Int(size.height))")
                    }
                }
            #endif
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
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        if showsGlass {
            configuration.label.modifier(
                RillButtonResponse(pressed: configuration.isPressed, role: .quiet, radius: radius))
        } else {
            let down = configuration.isPressed
            configuration.label.background {
                // Press only the surface. Text and the clickable frame stay fixed.
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.primary.opacity(down ? 0.11 : 0))
                    .scaleEffect(down && RillMotion.enabled(reduceMotion) ? 0.97 : 1)
                    .animation(RillMotion.press(down, reduceMotion: reduceMotion), value: down)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct RillButtonResponse: ViewModifier {
    var pressed: Bool
    var role: RillGlassSurface.Role
    var radius: CGFloat
    var destructive = false
    var primaryFill: Color?
    @ViewState private var hovered = false
    @SwiftUI.Environment(\.isEnabled) private var enabled
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.Environment(\.rillExpanded) private var expanded

    @ViewBuilder private func surface(_ content: Content) -> some View {
        if role == .primary, let primaryFill {
            content.background(
                primaryFill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            content.modifier(RillGlassSurface(role: role, cornerRadius: radius, pressed: pressed))
        }
    }

    func body(content: Content) -> some View {
        let engaged = enabled && (hovered || pressed || expanded)
        let moves = enabled && RillMotion.enabled(reduceMotion)
        surface(content)
            .background {
                if destructive {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(
                            RillPalette.destructive.opacity(pressed ? 0.24 : engaged ? 0.16 : 0.07))
                } else if role == .quiet && engaged {
                    Color.clear.modifier(
                        RillGlassSurface(role: .control, cornerRadius: radius, pressed: pressed)
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                } else if role != .primary && engaged {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(RillPalette.info.opacity(pressed || expanded ? 0.22 : 0.12))
                }
            }
            .overlay {
                if engaged && role == .primary {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(.white.opacity(0.54), lineWidth: 1.4)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(moves && pressed && role != .quiet ? 0.98 : 1)
            .animation(RillMotion.press(pressed, reduceMotion: reduceMotion), value: pressed)
            .animation(RillMotion.transition(reduceMotion), value: engaged)
            .onHover { hovered = $0 }
    }
}

extension EnvironmentValues {
    @Entry var rillExpanded = false
    @Entry var rillDialog = false
    @Entry var rillDialogActions = false
    @Entry var rillFooterSpacing: CGFloat = 12
    @Entry var rillToolWindow = false
    /// The request pane supplies the HTTP method color. All other controls keep Rill's accent.
    @Entry var rillRequestAccent: Color? = nil
    var rillControlAccent: Color { rillRequestAccent ?? RillPalette.accent }
}

private struct RillControlTint: ViewModifier {
    @SwiftUI.Environment(\.rillControlAccent) private var accent
    func body(content: Content) -> some View { content.tint(accent) }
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
    @SwiftUI.Environment(\.rillControlAccent) private var accent
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(Color.primary.opacity(focused ? 0.075 : 0.05), in: shape)
            .overlay {
                if focused {
                    shape.strokeBorder(accent, lineWidth: 1.5).allowsHitTesting(false)
                } else {
                    RillOutline(shape: shape)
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
                    Text(title).font(.system(size: 15, weight: .semibold, design: .rounded))
                        .accessibilityAddTraits(.isHeader).rillExplain(title)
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
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func term(for title: String) -> String {
        guard titles.contains("Timeline") else { return title }
        switch title {
        case "Body": return "Response body"
        case "Preview": return "Request preview"
        case "Request": return "Sent request"
        default: return title
        }
    }

    @SwiftUI.Environment(\.rillRequestAccent) private var requestAccent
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
                        .onChange(of: selection, initial: true) { previous, value in
                            let motion =
                                previous == value ? nil : RillMotion.selection(reduceMotion)
                            withAnimation(motion) { proxy.scrollTo(value, anchor: .center) }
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
                let selectedAccent = selection == title ? requestAccent : nil
                Button {
                    selection = title
                } label: {
                    HStack(spacing: 4) {
                        Text(title)
                        if let count = badges[title], count > 0 {
                            Text("\(count)").font(.caption2.monospacedDigit().weight(.semibold))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(
                                    (selectedAccent ?? .secondary).opacity(0.12), in: Capsule())
                        }
                    }.font(
                        .body.weight(selection == title ? .semibold : .medium)
                    )
                    .padding(.horizontal, RillControlSize.compact.inset)
                    .frame(minHeight: RillControlSize.compact.height)
                    .foregroundStyle(
                        selection == title ? requestAccent ?? RillPalette.accent : .secondary
                    )
                    .rillSelection(selection == title)
                    // The gap and the outer inset belong to the adjoining tabs.
                    .padding(.horizontal, 2)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }.buttonStyle(RillInlineButtonStyle(showsGlass: false)).accessibilityAddTraits(
                    selection == title ? .isSelected : []
                ).rillExplain(term(for: title)).id(title)
                    #if DEBUG
                        .background {
                            if RillPreview.checkingControls || RillPreview.checkingTools {
                                ControlProbe(name: "tab." + title, selected: selection == title)
                            }
                        }
                    #endif
            }
        }.padding(.horizontal, 3)
            .modifier(GlassSelectionGroup(selection: selection))
    }
}

/// Animate the emblem once when a new tool appears, without moving its controls.
struct RillToolIcon: View {
    let icon: String
    var side: CGFloat = 44
    var tint = RillPalette.info
    var withWaves = false
    @ViewState private var appeared = false
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * 0.3, style: .continuous)
        let strong = contrast == .increased
        Image(systemName: icon)
            .font(.system(size: side * 0.42, weight: .medium))
            .foregroundStyle(tint)
            .scaleEffect(appeared || !RillMotion.enabled(reduceMotion) ? 1 : 0.52)
            .rotationEffect(.degrees(appeared || !RillMotion.enabled(reduceMotion) ? 0 : -18))
            .onAppear {
                withAnimation(RillMotion.selection(reduceMotion)) { appeared = true }
            }
            .frame(width: side, height: side)
            .background {
                if withWaves && !opaque && !strong {
                    RillWaveform(spectrum: false).frame(width: side * 4.5, height: side)
                }
                shape.fill(RillPalette.canvas)
                shape.fill(
                    LinearGradient(
                        colors: [tint.opacity(0.16), tint.opacity(0.055)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                shape.strokeBorder(tint.opacity(strong ? 0.65 : 0.24))
            }
            .accessibilityHidden(true)
    }
}

struct RillToolStart<Actions: View>: View {
    let title: String
    let detail: String
    let artwork: ToolArtwork
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: RillSpacing.section) {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.system(size: 21, weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Text(detail).foregroundStyle(.secondary).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: RillSpacing.controls, content: actions)
            }
            .layoutPriority(1)
            ToolIllustration(scene: artwork)
                .aspectRatio(1.52, contentMode: .fit).frame(minWidth: 115, maxWidth: 160)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One baseline for actions shared by a tool's sidebar and detail pane.
struct RillToolFooter<Actions: View>: View {
    @SwiftUI.Environment(\.rillFooterSpacing) private var spacing
    @SwiftUI.Environment(\.rillDialog) private var dialog
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: spacing) {
            Divider()
            HStack(spacing: RillSpacing.controls, content: actions)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .rillControls()
                .environment(\.rillDialogActions, dialog)
        }
    }
}

struct RillToolHeading: View {
    let title: String
    let subtitle: String
    let icon: String
    var artwork: ToolArtwork? = nil
    var guide: RillGuide? = nil
    @SwiftUI.Environment(\.rillDialog) private var dialog

    var body: some View {
        if dialog {
            RillDialogHeading(
                title: title, detail: subtitle, icon: icon, artwork: artwork, guide: guide)
        } else {
            toolHeading
        }
    }

    private var toolHeading: some View {
        HStack(spacing: 13) {
            if let artwork {
                ToolIllustration(scene: artwork).frame(width: 84, height: 56)
            } else {
                RillToolIcon(icon: icon, tint: RillPalette.accent)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(
                            .system(size: artwork == nil ? 17 : 22, weight: .bold, design: .rounded)
                        )
                        .accessibilityAddTraits(.isHeader)
                    if let guide { RillGuideButton(guide) }
                }
                Text(subtitle).font(artwork == nil ? .callout : .body).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct RillToolStatus: View {
    let title: String
    var active = false

    var body: some View {
        let tint = active ? RillPalette.accent : Color.secondary
        HStack(spacing: 7) {
            Circle().fill(tint).frame(width: 6, height: 6)
                .background { Circle().fill(tint.opacity(0.15)).padding(-3) }
                .accessibilityHidden(true)
            Text(title).font(.caption.weight(.semibold)).monospacedDigit()
        }
        .foregroundStyle(tint).padding(.horizontal, 10).padding(.vertical, 7)
        .background(tint.opacity(active ? 0.10 : 0.065), in: Capsule())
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

private struct ToolPanel: ViewModifier {
    @SwiftUI.Environment(\.rillToolWindow) private var isTool
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content.background {
            if isTool {
                shape.fill(RillPalette.response)
            } else {
                shape.fill(Color.primary.opacity(0.04))
            }
        }
        .overlay { RillOutline(shape: shape) }
    }
}

extension View {
    @ViewBuilder
    func rillControlProbe(_ name: String) -> some View {
        #if DEBUG
            background {
                if RillPreview.checkingControls || RillPreview.checkingLayout
                    || RillPreview.checkingClipboard || RillPreview.checkingTools
                    || RillPreview.checkingAgentNavigation || RillPreview.checkingDeviceChat
                {
                    ControlProbe(name: name)
                }
            }
        #else
            self
        #endif
    }

    func rillToolPanel() -> some View {
        modifier(ToolPanel())
    }

    func rillControls(size: RillControlSize = .standard) -> some View {
        controlSize(size == .compact ? .small : .regular)
            .rillMenu(size: size)
            .textFieldStyle(RillTextFieldStyle(size: size))
            .buttonStyle(RillButtonStyle(size: size))
            .toggleStyle(RillCheckboxStyle())
            .modifier(RillControlTint())
    }

    func rillToolControls() -> some View {
        rillControls().environment(\.rillToolWindow, true)
            .environment(\.rillRequestAccent, nil).background { RillToolBackdrop() }
    }

    /// Keep the same view identity when the first item opens the full editor.
    func rillToolSheet(empty: Bool, width: CGFloat, height: CGFloat) -> some View {
        padding(RillSpacing.sheet)
            .rillSheetFrame(width: width, height: height, empty: empty)
            .rillToolControls()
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
