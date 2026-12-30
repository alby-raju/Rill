import RillProviders
import SwiftUI

struct ChatAPISetup: View {
    let api: ChatAPI
    @ObservedObject var settings: AgentSettings

    private var key: Binding<String> {
        Binding(get: { settings.enteredKey(for: api) }, set: { settings.setKey($0, for: api) })
    }

    var body: some View {
        let entered = settings.enteredKey(for: api)
        let environment = settings.usesEnvironmentKey(for: api)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(api.identity.displayName, systemImage: api.icon).font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text(api.modelName)
                    .font(.callout.weight(.medium))
                    .padding(.vertical, 3).padding(.horizontal, 8)
                    .background(RillPalette.accent.opacity(0.12), in: Capsule())
                    .accessibilityLabel("Automatic model · " + api.modelName)
                    .help("Rill automatically uses " + api.modelID + " for this provider.")
                Spacer()
                Text(api.service).font(.callout.monospaced()).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Text("API key")
                SecureField(
                    environment ? "Using " + api.keyVariable : "Session only",
                    text: key
                )
                .privacySensitive()
                .accessibilityLabel(api.identity.displayName + " API key")
                .rillControlProbe(api.identity.id + ".key")
                Button("Clear") { settings.setKey("", for: api) }
                    .disabled(entered.isEmpty)
                    .help("Clear the entered key and fall back to " + api.keyVariable + " if set.")
            }
            .rillControls(size: .compact)
            Group {
                if !entered.isEmpty && !api.acceptsKey(entered) {
                    Text("Check the API key for spaces or missing characters.")
                        .foregroundStyle(RillPalette.destructive)
                } else if environment {
                    Text(
                        "Using " + api.keyVariable
                            + ". Enter a key here to override it until you quit. API charges may apply."
                    )
                    .foregroundStyle(.secondary)
                } else {
                    Text(
                        "Keys entered here clear on quit. You can also set " + api.keyVariable
                            + " before launching Rill. API charges may apply."
                    )
                    .foregroundStyle(.secondary)
                }
            }.font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 12).rillToolPanel()
    }
}

struct ChatDiagnosticPanel: View {
    @ObservedObject var chat: AgentChat
    let provider: AgentPlanner.Provider
    @ViewState private var presented = false

    var body: some View {
        if let result = chat.diagnostic {
            Button("Last turn diagnostics", systemImage: "chart.bar.xaxis") {
                presented = true
            }
            .buttonStyle(RillButtonStyle())
            .fixedSize()
            .rillControlProbe("agent.diagnostics")
            .popover(isPresented: $presented) {
                VStack(alignment: .leading, spacing: 8) {
                    let outcome = result.cancelled ? "Stopped" : result.failure?.rawValue
                    HStack {
                        Label("Last response", systemImage: "chart.bar.xaxis")
                            .font(.headline).accessibilityAddTraits(.isHeader)
                        Spacer()
                        RillDialogCloseButton { presented = false }.keyboardShortcut(.cancelAction)
                    }
                    Text([provider.displayName, result.phase.rawValue].joined(separator: " · "))
                        .foregroundStyle(.secondary)
                    if let outcome {
                        Label(
                            outcome, systemImage: result.cancelled ? "stop.circle" : "info.circle"
                        )
                        .foregroundStyle(
                            result.cancelled ? Color.secondary : RillPalette.destructive
                        )
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    if let decision = result.decision {
                        Text("Interpreted as · " + decision.rawValue)
                    }
                    Divider()
                    VStack(spacing: 8) {
                        LabeledContent("Elapsed time", value: "\(result.elapsedMilliseconds) ms")
                        Divider()
                        LabeledContent("Model attempts", value: result.calls.formatted())
                        Divider()
                        LabeledContent("Local reads", value: result.reads.formatted())
                        Divider()
                        LabeledContent("Context", value: "\(result.inputBytes.formatted()) bytes")
                    }.padding(12).rillToolPanel()
                    Text("Local to this chat. Counts exclude provider instructions and framing.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .monospacedDigit()
                .textSelection(.enabled)
                .padding(16).frame(width: 354, alignment: .leading)
                .background(RillPalette.dialog)
            }
        }
    }
}
