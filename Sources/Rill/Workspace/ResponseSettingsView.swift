import RillCore
import SwiftUI

struct RillSettingsView: View {
    @Binding var section: String
    @Binding var appearance: String

    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillToolHeading(
                title: "Settings", subtitle: "Customize Rill on this Mac.", icon: "gearshape")
            RillSegments(
                title: "Settings section", selection: $section,
                options: ["General", "Response limits", "Snapshots"].map { ($0, $0) })
            RillScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if section == "General" {
                        RillSection(
                            title: "Appearance", subtitle: "Choose a theme or follow macOS.",
                            icon: "circle.lefthalf.filled"
                        ) {
                            RillSegments(
                                title: "Appearance", selection: $appearance,
                                options: [
                                    ("system", "System"), ("light", "Light"), ("dark", "Dark"),
                                ],
                                icons: [
                                    "system": "desktopcomputer", "light": "sun.max",
                                    "dark": "moon.stars",
                                ])
                        }
                        RillSection(title: "Local data", subtitle: "", icon: "lock") {
                            Text(
                                "Rill stores authentication tokens and passwords in macOS Keychain. It saves headers, bodies, URLs and environment values locally as entered. Enable snapshots to keep response history across sessions."
                            ).font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        ResponseSettingsView(snapshots: section == "Snapshots")
                    }
                }
            }.id(section)
        }
        .padding(RillSpacing.sheet).frame(width: 650, height: 550).rillToolControls()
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
                VStack(spacing: 10) {
                    setting(
                        "Record snapshots on this Mac",
                        isOn: $store.responseSettings.recordSnapshots)
                    setting(
                        "Keep response bodies in snapshots",
                        isOn: $store.responseSettings.retainSnapshotBodies)
                    Text(
                        "Snapshots include request names, URL paths and response metadata. Query and header values are masked. Bodies can contain credentials or private data and are omitted by default. Turning off recording keeps existing snapshots until you clear history."
                    ).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider()
                    RillStepper(
                        title: "Snapshots to keep", value: $store.responseSettings.snapshotCount,
                        range: 1...500)
                    RillStepper(
                        title: "Body per snapshot",
                        value: bytes(\.snapshotBodyBytes, perUnit: 1024),
                        range: 0...8192, step: 128, unit: "KiB")
                    RillStepper(
                        title: "Total body storage", value: bytes(\.snapshotTotalBodyBytes),
                        range: 1...16, unit: "MiB")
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
                setting(
                    "Follow same-origin redirects on send", isOn: $store.followSameOriginRedirects)
                Divider()
                RillStepper(
                    title: "Download", value: bytes(\.downloadBytes), range: 1...256, unit: "MiB")
                RillStepper(
                    title: "Preview", value: bytes(\.previewBytes, perUnit: 1024),
                    range: 1...8192, step: 128, unit: "KiB")
            }
            RillSection(title: "Session history", subtitle: "", icon: "clock") {
                RillStepper(
                    title: "Exchanges to keep", value: $store.responseSettings.sessionCount,
                    range: 0...500)
                RillStepper(
                    title: "Total body storage", value: bytes(\.sessionBytes), range: 1...256,
                    unit: "MiB")
            }
        }
    }

    private func setting(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch).controlSize(.small)
    }
}
