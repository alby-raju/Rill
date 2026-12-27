import AppKit
import RillCore
import SwiftUI

struct AgentSettingsView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @ObservedObject private var settings = AgentSettings.shared
    @ViewState private var shown = AgentSettings.shared.provider
    @ViewState private var invalidProgram = false
    @FocusState private var keyFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ask Rill").font(.title2.weight(.semibold)).accessibilityAddTraits(
                        .isHeader)
                    Text("Choose where Ask Rill processes messages for all workspaces.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                AgentWave().frame(width: 194, height: 54)
            }
            HStack(spacing: 12) {
                choice(.device, "On this Mac · no model fees", "apple.logo")
                    .rillControlProbe("device.tab")
                choice(.bob, "IBM cloud via Bob Shell", "terminal")
                    .rillControlProbe("bob.tab")
            }
            switch shown {
            case .bob:
                bob
                privacy(
                    "network",
                    "IBM receives messages, recent chat and API summaries. Rill omits raw request URLs, bodies and attachments from automatic context. Keep secrets out of chat. IBM account terms apply."
                )
            case .device:
                device
                privacy(
                    "lock.shield",
                    "The Apple model processes messages on this Mac. Rill asks before applying edits or sending API requests. Approved requests can send data to the endpoint. Keep secrets out of chat."
                )
            }
        }
        .onAppear {
            shown = settings.provider
            invalidProgram = false
        }
    }

    private func choice(_ agent: AgentPlanner.Provider, _ detail: String, _ icon: String)
        -> some View
    {
        let active = settings.provider == agent
        return SelectionRow(
            title: agent.displayName, detail: detail, icon: icon, selected: active
        ) {
            shown = agent
            if agent == .device && !active { settings.provider = .device }
        }
        .accessibilityHint(agent == .bob ? "Show IBM Bob setup" : "Use Apple Intelligence")
        .overlay {
            let shape = RoundedRectangle(cornerRadius: 8)
            if shown == agent {
                shape.strokeBorder((active ? RillPalette.accent : RillPalette.info).opacity(0.58))
                    .allowsHitTesting(false)
            } else {
                RillOutline(shape: shape)
            }
        }
    }

    private func privacy(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: icon).foregroundStyle(RillPalette.info).accessibilityHidden(true)
            Text(text).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 4)
    }

    private var device: some View {
        DeviceContextPanel(chat: store.agentChat)
    }

    private var bob: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 18) {
                Label {
                    Text(settings.provider == .bob ? "IBM Bob" : "Set up IBM Bob")
                        .font(.headline).accessibilityAddTraits(.isHeader)
                } icon: {
                    Image(systemName: "terminal").foregroundStyle(RillPalette.info)
                }
                Spacer()
                guide("Install Bob Shell", "getting-started/install-and-setup")
                guide("Get an API key", "account/api-keys")
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Bob Shell").font(.callout.weight(.medium))
                    HStack(spacing: RillSpacing.controls) {
                        program.rillControlProbe("bob.program")
                        Button(action: chooseProgram) {
                            Text("Choose…").frame(minWidth: 60)
                        }
                        .fixedSize()
                        .accessibilityLabel("Choose Bob Shell executable")
                        .help("Choose the trusted bob executable")
                        .rillControlProbe("bob.choose")
                        Button {
                            settings.program = nil
                            invalidProgram = false
                        } label: {
                            Text("Clear").frame(minWidth: 60)
                        }
                        .fixedSize()
                        .disabled(settings.program == nil)
                        .accessibilityLabel("Clear Bob Shell path")
                        .help("Remove the selected path and keep the API key")
                        .rillControlProbe("bob.clear")
                    }
                }
                GridRow {
                    Text("API key").font(.callout.weight(.medium))
                    keyField.rillControlProbe("bob.key")
                }
                GridRow {
                    Text("Team ID").font(.callout.weight(.medium))
                    TextField(
                        settings.hasEnvironmentTeam
                            ? "Using BOB_TEAM_ID" : "Only required for a general API key",
                        text: $settings.team
                    )
                    .accessibilityLabel("IBM Bob team ID")
                    .rillControlProbe("bob.team")
                }
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if invalidProgram {
                        Text("Choose an executable file named bob.")
                            .foregroundStyle(RillPalette.destructive)
                    } else if settings.provider != .bob {
                        Text("Apple Intelligence stays selected until you activate Bob.")
                    }
                    Text("Rill clears the key you enter when you quit.")
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if settings.provider == .bob {
                    Label("In use", systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.semibold)).foregroundStyle(RillPalette.accent)
                        .fixedSize()
                } else {
                    Button("Use IBM Bob") {
                        guard settings.bobReady else { return }
                        settings.provider = .bob
                    }
                    .buttonStyle(RillButtonStyle(emphasis: .primary, size: .compact))
                    .fixedSize()
                    .disabled(!settings.bobReady)
                    .rillControlProbe("bob.activate")
                }
            }
        }
        .rillControls(size: .compact)
        .padding(14).rillToolPanel()
    }

    private var program: some View {
        Text(verbatim: settings.program?.path ?? "Choose the bob executable")
            .font(settings.program == nil ? .callout : .callout.monospaced())
            .foregroundStyle(settings.program == nil ? Color.secondary : .primary)
            .lineLimit(1).truncationMode(.middle)
            .frame(
                maxWidth: .infinity, minHeight: RillControlSize.compact.height,
                alignment: .leading
            )
            .padding(.horizontal, RillControlSize.compact.inset)
            .modifier(RillFieldSurface(focused: false, radius: 9))
            .help(settings.program?.path ?? "Select your trusted installation of Bob Shell")
    }

    private var keyField: some View {
        HStack(spacing: 4) {
            SecureField(
                settings.hasEnvironmentKey ? "Using BOB_API_KEY" : "IBM inference key",
                text: $settings.key
            )
            .textFieldStyle(.plain)
            .privacySensitive()
            .focused($keyFocused)
            .accessibilityLabel("IBM Bob API key")
            if !settings.key.isEmpty {
                Button {
                    settings.key = ""
                    keyFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(RillInlineButtonStyle(radius: 11))
                .accessibilityLabel("Clear the entered IBM Bob API key")
                .help(
                    settings.hasEnvironmentKey
                        ? "Clear the entered key and use BOB_API_KEY" : "Clear the entered API key"
                )
                .rillControlProbe("bob.clearKey")
            }
        }
        .padding(.leading, RillControlSize.compact.inset)
        .padding(.trailing, settings.key.isEmpty ? RillControlSize.compact.inset : 3)
        .frame(minHeight: RillControlSize.compact.height)
        .modifier(RillFieldSurface(focused: keyFocused, radius: 9))
    }

    @ViewBuilder private func guide(_ title: String, _ page: String) -> some View {
        if let link = URL(string: "https://bob.ibm.com/docs/shell/" + page) {
            Link(destination: link) {
                HStack(spacing: 4) {
                    Text(title)
                    Image(systemName: "arrow.up.right").font(.caption2).accessibilityHidden(true)
                }.font(.callout.weight(.medium)).foregroundStyle(RillPalette.info)
            }
            .buttonStyle(.plain)
        }
    }

    private func chooseProgram() {
        guard let window = NSApp.keyWindow else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose Bob Shell"
        panel.message = "Select the trusted bob executable that will receive your IBM API key."
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.beginSheetModal(for: window) { result in
            guard result == .OK, let url = panel.url else { return }
            guard AgentPlanner.isBobExecutable(url) else {
                invalidProgram = true
                return
            }
            invalidProgram = false
            settings.program = url
        }
    }
}
