import RillCore
import SwiftUI

extension RillCore.Environment {
    @MainActor var editorColor: Color { EnvironmentSwatch.tint(color) }
    var editorIcon: String {
        if isDefault == true { return "square.stack.3d.up" }
        switch name.lowercased() {
        case "production", "prod": return "globe"
        case "staging", "stage", "test", "qa": return "flask"
        case "development", "dev", "localhost", "local": return "terminal"
        default: return "cube"
        }
    }
}

struct EnvironmentSwatch: View {
    let color: String?
    static func tint(_ color: String?) -> Color {
        switch color {
        case "green": RillPalette.accent
        case "red": RillPalette.destructive
        case "purple":
            Color(nsColor: RillSyntax.adaptive(dark: (0.72, 0.61, 1), light: (0.44, 0.26, 0.77)))
        case "blue":
            Color(nsColor: RillSyntax.adaptive(dark: (0.52, 0.74, 1), light: (0.12, 0.39, 0.69)))
        case let value?: WorkspaceIcon(color: value).tint
        default: RillPalette.info
        }
    }
    var body: some View {
        Circle().fill(Self.tint(color)).overlay { RillOutline(shape: Circle()) }
            .frame(width: 9, height: 9).accessibilityHidden(true)
    }
}

struct EnvironmentColors: View {
    let selected: String?
    var compact = false
    let choose: (String) -> Void
    @SwiftUI.Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: compact ? 2 : 7) {
            ForEach(
                ["green", "purple", "red", "blue", "orange", "gray", "pink", "aqua", "yellow"],
                id: \.self
            ) { color in
                let tint = EnvironmentSwatch.tint(color)
                Button {
                    choose(color)
                } label: {
                    Circle().fill(tint).frame(width: compact ? 17 : 23, height: compact ? 17 : 23)
                        .overlay {
                            if selected == color {
                                Image(systemName: "checkmark").font(
                                    .system(size: compact ? 10 : 12, weight: .bold)
                                )
                                .foregroundStyle(
                                    scheme == .dark || color == "yellow" ? Color.black : .white)
                            }
                        }
                        .padding(3)
                        .overlay {
                            if selected == color { Circle().strokeBorder(tint, lineWidth: 1.5) }
                        }
                        .contentShape(Circle())
                }.buttonStyle(.plain).accessibilityLabel(color.capitalized)
                    .accessibilityAddTraits(selected == color ? .isSelected : [])
                    .help(color.capitalized)
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("Environment color")
    }
}

/// Draw the selected environment's layered mark in its own color in both appearances.
struct EnvironmentMark: View {
    let tint: Color
    var body: some View {
        ZStack {
            ForEach([2, 1, 0], id: \.self) { depth in
                let tile = RoundedRectangle(cornerRadius: 6, style: .continuous)
                tile.fill(RillPalette.request.opacity(0.84))
                    .overlay {
                        tile.fill(
                            LinearGradient(
                                colors: [tint.opacity(0.88), tint.opacity(0.28)],
                                startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                    .overlay { tile.strokeBorder(tint, lineWidth: 1.6) }
                    .overlay {
                        if depth == 0 {
                            Image(systemName: "water.waves").font(.system(size: 20, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 48, height: 48).rotationEffect(.degrees(45)).scaleEffect(
                        x: 1, y: 0.57
                    )
                    .opacity(1 - Double(depth) * 0.19)
                    .shadow(color: tint.opacity(0.38), radius: 2, y: 3)
                    .offset(y: CGFloat(depth - 1) * 14)
            }
        }.frame(width: 70, height: 70).accessibilityHidden(true)
    }
}

/// Keep the active segment legible even when glass effects are reduced or the window is inactive.
struct EnvironmentSegment: ViewModifier {
    let selected: Bool
    func body(content: Content) -> some View {
        content
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .background(Color.primary.opacity(selected ? 0.12 : 0), in: Capsule())
            .overlay { if selected { Capsule().strokeBorder(Color.primary.opacity(0.13)) } }
            .contentShape(Capsule())
    }
}

struct EnvironmentInheritanceControl: View {
    let sets: [RillCore.Environment]
    var editing: UUID?
    let selection: EnvironmentInheritance
    let select: (EnvironmentInheritance) -> Void
    @ViewState private var expanded = false
    private var root: RillCore.Environment? { sets.first { $0.isDefault == true } }
    private var linked: RillCore.Environment? {
        switch selection {
        case .standalone: nil
        case .workspaceDefault: root
        case .pinned(let id): sets.first { $0.id == id }
        }
    }
    private var available: [RillCore.Environment] {
        if let editing { return EnvironmentResolver.validParents(for: editing, in: sets) }
        return sets
    }
    var body: some View {
        HStack(spacing: 3) {
            Button {
                select(.standalone)
            } label: {
                Label("Standalone", systemImage: "cube")
                    .padding(.horizontal, 9).frame(height: 34).modifier(
                        EnvironmentSegment(selected: selection == .standalone))
            }.buttonStyle(RillInlineButtonStyle(showsGlass: false))
                .fixedSize().help("Use only variables defined here")
                .accessibilityAddTraits(selection == .standalone ? .isSelected : [])
                .rillControlProbe("environment.standalone")
                .rillExplain("Standalone")
            inheritancePicker
        }.font(.body.weight(.medium)).padding(3)
            .background { SelectionTrack() }
    }
    private var inheritancePicker: some View {
        Button {
            expanded = true
        } label: {
            HStack(spacing: 6) {
                Image(
                    systemName: selection == .standalone
                        ? "arrow.triangle.branch"
                        : selection == .workspaceDefault ? "star.fill" : "pin.fill")
                Text("Inherit from").fixedSize()
                    .rillExplain(
                        selection == .workspaceDefault
                            ? "Workspace default" : "Pin to an environment")
                if let linked {
                    EnvironmentSwatch(color: linked.color)
                    Text(verbatim: linked.name).fontWeight(.semibold).lineLimit(1)
                        .truncationMode(.middle)
                }
                Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(
                    .secondary)
            }.padding(.horizontal, 9).frame(height: 34)
                .modifier(EnvironmentSegment(selected: selection != .standalone))
        }.buttonStyle(RillInlineButtonStyle(showsGlass: false))
            .help(tooltip).accessibilityValue(tooltip)
            .rillControlProbe("environment.inherit")
            .rillDropdown(isPresented: $expanded) { height, close in
                let candidates = available
                ActionList(limit: height, width: editing == nil ? 250 : 268, close: close) {
                    Button {
                        select(.workspaceDefault)
                    } label: {
                        HStack(spacing: 8) {
                            RillToolIcon(icon: "star", side: 24, tint: .orange)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Workspace default")
                                Text(root.map { "Currently " + $0.name } ?? "No default set").font(
                                    .caption
                                )
                                .foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if selection == .workspaceDefault { check }
                        }
                    }.disabled(root == nil || !candidates.contains(where: { $0.id == root?.id }))
                        .rillControlProbe("environment.follow")
                    Divider().padding(.vertical, 3)
                    Text("Pin to an environment").font(.caption.weight(.semibold)).foregroundStyle(
                        .secondary
                    ).padding(.horizontal, 9).padding(.vertical, 3)
                    if candidates.isEmpty {
                        Text("No available parents").foregroundStyle(.secondary).padding(9)
                    }
                    ForEach(candidates) { item in
                        Button {
                            select(.pinned(item.id))
                        } label: {
                            HStack(spacing: 7) {
                                RillToolIcon(
                                    icon: item.editorIcon, side: 24, tint: item.editorColor)
                                Text(verbatim: item.name).lineLimit(2).truncationMode(.middle)
                                Spacer(minLength: 2)
                                let count = item.variables.count
                                Text(count == 1 ? "1 defined" : "\(count) defined").font(.caption)
                                    .foregroundStyle(.secondary)
                                if selection == .pinned(item.id) { check }
                            }
                        }.help(item.name).rillControlProbe("environment.pin." + item.id.uuidString)
                    }
                }
            }
    }
    private var check: some View {
        Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(RillPalette.accent)
    }
    private var tooltip: String {
        switch selection {
        case .standalone: "Choose a parent to inherit its variables."
        case .workspaceDefault:
            "Follows the workspace default, currently " + (root?.name ?? "unset")
        case .pinned: "Pinned to " + (linked?.name ?? "missing environment")
        }
    }
}
