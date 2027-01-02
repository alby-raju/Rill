import RillCore
import SwiftUI

enum RillSettingsSection: String, CaseIterable {
    case general = "General"
    case agents = "AI agents"
    case limits = "Response limits"
    case snapshots = "Snapshots"
    var guide: RillGuide {
        switch self {
        case .general: .settings
        case .agents: .agents
        case .limits: .limits
        case .snapshots: .snapshots
        }
    }

}

struct RillSettingsView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var appearance: String
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        ZStack {
            Color.black.opacity(RillPalette.settingsDimming)
                .ignoresSafeArea().onTapGesture { store.closeSettings() }
            panel
                .background(RillPalette.chrome, in: shape)
                .clipShape(shape)
                .overlay { RillOutline(shape: shape) }
                .shadow(color: .black.opacity(0.22), radius: 24, y: 12)
                .modifier(RillArrival(panel: true, anchor: .center))
                .accessibilityAddTraits(.isModal)
                .rillOverlayEscape { store.closeSettings() }
                .onAppear { focused = true }
                .rillControlProbe("settings.panel")
                #if DEBUG
                    .background(AppearanceProbe(.settings, selection: $appearance))
                #endif
        }
    }

    private var panel: some View {
        let section = store.settingsSection ?? .general
        let selection = Binding(
            get: { store.settingsSection ?? .general }, set: { store.settingsSection = $0 })
        return VStack(alignment: .leading, spacing: RillSpacing.section) {
            HStack {
                RillToolHeading(
                    title: "Settings", subtitle: "Changes apply automatically on this Mac.",
                    icon: "gearshape", guide: section.guide)
                Spacer()
                RillDialogCloseButton { store.closeSettings() }
                    .keyboardShortcut(.cancelAction)
                    .focused($focused)
                    .rillControlProbe("settings.done")
            }
            RillSegments(
                title: "Settings section", selection: selection,
                options: RillSettingsSection.allCases.map { ($0, $0.rawValue) },
                icons: [
                    .general: "slider.horizontal.3", .agents: "sparkles",
                    .limits: "gauge.with.dots.needle.50percent",
                    .snapshots: "clock.arrow.circlepath",
                ])
            if section == .agents {
                AgentSettingsView().modifier(RillArrival())
            } else {
                RillScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if section == .general {
                            RillSection(
                                title: "Appearance", subtitle: "Choose a theme or follow macOS.",
                                icon: "circle.lefthalf.filled"
                            ) {
                                AppearanceChoices(appearance: $appearance)
                            }
                            RillSection(title: "Local data", subtitle: "", icon: "lock.shield") {
                                Grid(
                                    alignment: .leading, horizontalSpacing: 18, verticalSpacing: 11
                                ) {
                                    dataRow(
                                        "key", "Named secrets",
                                        "Values you enter are saved in macOS Keychain.")
                                    dataRow(
                                        "terminal", "AI provider keys",
                                        "Keys entered in AI agents clear when you quit.")
                                    dataRow(
                                        "doc.text", "Request data",
                                        "URLs, headers, bodies and environment values are saved as entered."
                                    )
                                    dataRow(
                                        "clock.arrow.circlepath", "Response history",
                                        store.responseSettings.recordSnapshots
                                            ? "Snapshots are on. Review retention in Snapshots."
                                            : "Turn on Snapshots to keep new responses between sessions."
                                    )
                                }
                            }
                        } else {
                            ResponseSettingsView(snapshots: section == .snapshots)
                        }
                    }
                }.modifier(RillArrival()).id(section)
            }
        }
        .padding(RillSpacing.sheet).frame(width: 650, height: 550).rillToolControls()
    }

    private func dataRow(_ icon: String, _ title: String, _ detail: String) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            SettingsLabel(icon: icon, title: title).fixedSize()
            Text(detail).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
}

private struct SettingsLabel: View {
    let icon: String
    let title: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(RillPalette.info)
                .frame(width: 20).accessibilityHidden(true)
            Text(title).font(.callout.weight(.medium))
        }
    }
}

private struct AppearanceChoices: View {
    @Binding var appearance: String
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: String?
    @SwiftUI.Environment(\.layoutDirection) private var direction
    private let modes = ["system", "light", "dark"]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(modes, id: \.self) { mode in
                let selected = appearance == mode
                Button {
                    appearance = mode
                } label: {
                    VStack(spacing: 7) {
                        thumbnail(mode: mode)
                        HStack(spacing: 6) {
                            Text(mode.capitalized).font(.callout.weight(.semibold))
                            Spacer()
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected ? RillPalette.accent : Color.secondary)
                        }.padding(.horizontal, 4)
                    }
                    .padding(7)
                    .background(
                        selected ? RillPalette.accent.opacity(0.09) : .clear,
                        in: RoundedRectangle(cornerRadius: 12)
                    )
                    .overlay {
                        let shape = RoundedRectangle(cornerRadius: 12)
                        if selected {
                            shape.strokeBorder(RillPalette.accent, lineWidth: 1.5)
                        } else {
                            RillOutline(shape: shape)
                        }
                    }
                    .animation(RillMotion.selection(reduceMotion), value: selected)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RillInlineButtonStyle(radius: 12, showsGlass: false))
                .focused($focused, equals: mode)
                .onMoveCommand { move in
                    guard move == .left || move == .right,
                        let index = modes.firstIndex(of: mode)
                    else { return }
                    let next = index + ((move == .right) == (direction == .leftToRight) ? 1 : -1)
                    guard modes.indices.contains(next) else { return }
                    appearance = modes[next]
                    focused = appearance
                }
            }
        }
        .accessibilityRepresentation {
            Picker("Appearance", selection: $appearance) {
                ForEach(modes, id: \.self) { Text($0.capitalized).tag($0) }
            }.pickerStyle(.segmented)
        }
    }

    // Both themes stay visible even when the app follows the system appearance.
    private func thumbnail(mode: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        return miniature(dark: mode == "dark")
            .overlay {
                if mode == "system" {
                    miniature(dark: true).mask {
                        GeometryReader { bounds in
                            Rectangle().frame(width: bounds.size.width / 2)
                                .offset(x: bounds.size.width / 2)
                        }
                    }
                }
            }
            .frame(height: 52)
            .clipShape(shape).overlay { RillOutline(shape: shape) }
            .accessibilityHidden(true)
    }

    private func miniature(dark: Bool) -> some View {
        let ink = dark ? Color.white : Color.black
        let mint = dark ? Color.mint : Color.teal
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: "water.waves").font(.caption).foregroundStyle(mint)
                Capsule().frame(width: 26, height: 4)
                Capsule().frame(width: 18, height: 4)
            }.padding(.horizontal, 7).frame(maxHeight: .infinity)
                .background(ink.opacity(0.05))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Capsule().frame(height: 7)
                    Capsule().fill(mint).frame(width: 17, height: 7)
                }
                HStack(spacing: 5) {
                    Capsule().fill(mint.opacity(0.8)).frame(width: 19, height: 4)
                    Capsule().frame(width: 28, height: 4)
                }
                Capsule().frame(width: 54, height: 4)
            }.padding(.trailing, 8)
        }
        .foregroundStyle(ink.opacity(dark ? 0.25 : 0.14))
        .background(Color(white: dark ? 0.13 : 0.985))
    }
}

private struct ResponseSettingsView: View {
    @EnvironmentObject private var store: WorkbenchStore
    let snapshots: Bool

    private func bytes(_ key: WritableKeyPath<ResponseSettings, Int>, perUnit: Int = 1024 * 1024)
        -> Binding<Int>
    {
        Binding(
            get: { store.responseSettings[keyPath: key] / perUnit },
            set: { store.responseSettings[keyPath: key] = $0 * perUnit })
    }

    var body: some View {
        if snapshots {
            RillSection(
                title: "Response snapshots",
                subtitle: "Choose what Rill keeps on this Mac between sessions.",
                icon: "clock.arrow.circlepath"
            ) {
                VStack(spacing: 9) {
                    setting(
                        "Record snapshots on this Mac", icon: "internaldrive",
                        isOn: $store.responseSettings.recordSnapshots)
                    setting(
                        "Keep response bodies in snapshots", icon: "doc.text",
                        isOn: $store.responseSettings.retainSnapshotBodies
                    )
                    .disabled(!store.responseSettings.recordSnapshots)
                    RillNotice(
                        text:
                            "Snapshots keep request names, URL paths and response metadata. Rill masks query and header values. Bodies can contain secrets and are off by default. Turning off recording keeps existing snapshots until you clear history.",
                        icon: store.responseSettings.recordSnapshots
                            && store.responseSettings.retainSnapshotBodies
                            ? "exclamationmark.shield" : "lock.shield"
                    )
                    Divider()
                    limit(
                        "square.stack", "Snapshots to keep", $store.responseSettings.snapshotCount,
                        1...500)
                    limit(
                        "doc", "Body per snapshot", bytes(\.snapshotBodyBytes, perUnit: 1024),
                        0...8192, step: 128, unit: "KiB"
                    )
                    .disabled(
                        !store.responseSettings.recordSnapshots
                            || !store.responseSettings.retainSnapshotBodies)
                    limit(
                        "externaldrive", "Total body storage", bytes(\.snapshotTotalBodyBytes),
                        1...16, unit: "MiB")
                    Divider()
                    HStack {
                        Text(store.historyStatus).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        ClearHistoryButton().id(ObjectIdentifier(store))
                            .buttonStyle(RillButtonStyle(size: .compact)).fixedSize()
                    }
                }
            }
        } else {
            RillSection(
                title: "Response limits", subtitle: "These limits apply from the next send.",
                icon: "gauge.with.dots.needle.50percent"
            ) {
                VStack(spacing: 10) {
                    setting(
                        "Follow same-origin redirects on send", icon: "arrow.turn.up.right",
                        isOn: $store.followSameOriginRedirects)
                    Divider()
                    limit(
                        "arrow.down.circle", "Download", bytes(\.downloadBytes), 1...256,
                        unit: "MiB")
                    limit(
                        "eye", "Preview", bytes(\.previewBytes, perUnit: 1024), 1...8192, step: 128,
                        unit: "KiB")
                    if store.responseSettings.previewBytes > store.responseSettings.downloadBytes {
                        RillNotice(
                            text: "The preview can only show bytes within your download limit.")
                    }
                }
            }
            RillSection(
                title: "Session history",
                subtitle:
                    "These limits apply to responses held in memory. Manage saved responses in Snapshots.",
                icon: "clock"
            ) {
                VStack(spacing: 10) {
                    limit(
                        "arrow.left.arrow.right", "Exchanges to keep",
                        $store.responseSettings.sessionCount, 0...500)
                    limit(
                        "memorychip", "Total body storage", bytes(\.sessionBytes), 1...256,
                        unit: "MiB"
                    )
                    .disabled(store.responseSettings.sessionCount == 0)
                    if store.responseSettings.sessionCount == 0 {
                        RillNotice(
                            text:
                                "Session history is off. Increase Exchanges to keep to compare new responses."
                        )
                    }
                }
            }
        }
    }

    private func limit(
        _ icon: String, _ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>,
        step: Int = 1, unit: String = ""
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(RillPalette.info)
                .frame(width: 20).accessibilityHidden(true)
            RillStepper(title: title, value: value, range: range, step: step, unit: unit)
                .font(.callout.weight(.medium))
        }
    }

    private func setting(_ title: String, icon: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            SettingsLabel(icon: icon, title: title).frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(RillSwitchStyle()).rillExplain(title).controlSize(.small)
    }
}
