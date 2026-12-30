import AppKit
import RillCore
import RillProviders
import SwiftUI

struct AgentSettingsView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast
    @ObservedObject private var settings = AgentSettings.shared
    @ViewState private var shown = AgentSettings.shared.provider
    @ViewState private var invalidProgram = false
    @FocusState private var keyFocused: Bool

    var body: some View {
        // Reserve scrolling for unusually large text. Keep the selected tab and key
        // bindings above both layouts so a longer warning cannot reset the form.
        ViewThatFits(in: .vertical) {
            controls.fixedSize(horizontal: false, vertical: true)
                .rillControlProbe("agent.content")
            RillScrollView { controls.padding(.trailing, 12) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .rillControlProbe("agent.viewport")
        .onAppear {
            shown = settings.provider
            invalidProgram = false
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ask Rill").font(.title2.weight(.semibold)).accessibilityAddTraits(
                        .isHeader)
                    Text(
                        settings.evaluationEnabled
                            ? "Chat preview · \(settings.provider.displayName) enabled"
                            : "Chat preview · Choose a provider to enable Ask Rill."
                    )
                    .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                AgentWave().frame(width: 138, height: 44)
            }
            HStack(spacing: 8) {
                ForEach(settings.registrations, id: \.identity.id) { entry in
                    let provider = entry.identity
                    let api = ChatAPI.supported.first { $0.identity == provider }
                    if provider == .device {
                        choice(provider, title: "Apple", icon: "apple.logo").rillExplain(
                            "Apple Intelligence"
                        )
                        .rillControlProbe("device.tab")
                    } else if provider == .bob {
                        choice(provider, title: "IBM Bob", icon: "terminal").rillExplain("IBM Bob")
                            .rillControlProbe("bob.tab")
                    } else {
                        choice(provider, title: provider.displayName, icon: api?.icon ?? "network")
                            .rillControlProbe(provider.id + ".tab")
                    }
                }
            }
            if shown == .bob {
                bob
            } else if shown == .device {
                DeviceContextPanel(chat: store.agentChat)
            } else if let api = ChatAPI.supported.first(where: { $0.identity == shown }) {
                ChatAPISetup(api: api, settings: settings).id(api.identity.id)
            }
            footer
        }
    }

    private var footer: some View {
        // The selected Bob tab has three setup fields and the history option.
        let compact = shown == .bob && settings.provider == shown
        return VStack(alignment: .leading, spacing: 6) {
            if shown.external {
                if settings.provider == shown {
                    Toggle(
                        "Include up to four recent conversation turns when sharing",
                        isOn: $settings.includeExternalHistory
                    )
                    .toggleStyle(RillCheckboxStyle()).font(.callout)
                    .rillExplain("Include up to four recent conversation turns when sharing")
                    .rillControlProbe("agent.includeHistory")
                }
                privacy(
                    "network",
                    "Share once or for this chat. The provider gets your text and limited request and result summaries. Its data policies apply. Keep secrets out of chat."
                )
                .rillControlProbe("agent.sharingNote")
            } else {
                privacy(
                    "lock.shield",
                    "Apple Intelligence works on this Mac. Approved API requests still go to the server you review."
                )
            }
            activation.padding(.vertical, compact ? 6 : 10)
        }
        .padding(.horizontal, RillSpacing.section)
    }

    private var activation: some View {
        let selected = settings.provider == shown
        let ready = settings.ready(shown)
        let active = selected && settings.evaluationEnabled
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(active ? "AI chat enabled" : ready ? "Ready to enable" : "Setup needed")
                    .font(.headline)
                Text(
                    active
                        ? "Until you quit or change provider settings."
                        : settings.language != "en"
                            ? "Chat requires English as the app language."
                            : ready
                                ? settings.evaluationEnabled
                                    ? "Switch providers in all windows."
                                    : "English · All windows until you quit."
                                : "Finish setup to enable this provider."
                )
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .rillControlProbe("agent.status")
            if selected {
                ChatDiagnosticPanel(chat: store.agentChat, provider: shown)
            }
            Group {
                if active {
                    Button("Turn off", action: settings.disableEvaluation)
                        .buttonStyle(RillButtonStyle(emphasis: .quiet))
                } else {
                    Button("Enable " + shown.displayName, systemImage: "sparkles") {
                        guard ready else { return }
                        settings.provider = shown
                        settings.enableEvaluation()
                    }
                    .buttonStyle(AskRillActionStyle.activation)
                    .disabled(!ready)
                }
            }
            .fixedSize()
            .rillControlProbe("agent.enable")
        }
    }

    private func choice(_ agent: AgentPlanner.Provider, title: String, icon: String) -> some View {
        let active = settings.provider == agent && settings.evaluationEnabled
        return Button {
            shown = agent
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(
                    shown == agent ? RillPalette.accent : RillPalette.info)
                Text(title).font(.callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.85)
                if active {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(RillPalette.accent)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(
                shown == agent ? RillPalette.accent.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 9)
            )
            .overlay {
                let shape = RoundedRectangle(cornerRadius: 9)
                if shown == agent {
                    shape.strokeBorder(
                        contrast == .increased ? Color.primary : RillPalette.accent.opacity(0.7),
                        lineWidth: contrast == .increased ? 2 : 1)
                } else {
                    RillOutline(shape: shape)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle())
        .accessibilityLabel(agent.displayName)
        .accessibilityValue(active ? "Enabled for all windows" : "Show setup")
        .help(
            active
                ? "This provider is enabled." : "Review setup without changing the active provider."
        )
        .accessibilityAddTraits(shown == agent ? .isSelected : [])
    }

    private func privacy(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: icon).foregroundStyle(RillPalette.info).accessibilityHidden(true)
            Text(text).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var bob: some View {
        VStack(alignment: .leading, spacing: 8) {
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
            if invalidProgram {
                Text("Choose an executable file named bob.")
                    .foregroundStyle(RillPalette.destructive)
            } else {
                Text(
                    settings.hasEnvironmentKey && settings.key.isEmpty
                        ? "Using BOB_API_KEY. Enter a key here to override it until you quit."
                        : "Rill clears the key you enter when you quit."
                )
                .font(.callout).foregroundStyle(.secondary)
            }
        }
        .rillControls(size: .compact)
        .padding(.horizontal, 14).padding(.vertical, 12).rillToolPanel()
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
