import RillIntelligence
import RillProviders
import SwiftUI

struct ChatAPISetup: View {
    let api: ChatAPI
    @ObservedObject var settings: AgentSettings

    private func binding(_ field: WritableKeyPath<ChatAPIConfiguration, String>) -> Binding<String>
    {
        Binding(get: { settings.configuration(for: api)[keyPath: field] }) { text in
            var configuration = settings.configuration(for: api)
            configuration[keyPath: field] = text
            settings.update(configuration, for: api)
        }
    }

    var body: some View {
        let configuration = settings.configuration(for: api)
        let environment = settings.usesEnvironmentKey(for: api)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(api.identity.displayName, systemImage: api.icon).font(.headline)
                Spacer()
                Text(api.service).font(.callout.monospaced()).foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow {
                    Text("API key")
                    HStack {
                        SecureField(
                            environment ? "Using " + api.keyVariable : "Session only",
                            text: binding(\.key)
                        )
                        .privacySensitive()
                        .accessibilityLabel(api.identity.displayName + " API key")
                        .rillControlProbe(api.identity.id + ".key")
                        Button("Clear") {
                            settings.update(.init(model: configuration.model), for: api)
                        }
                        .disabled(configuration.key.isEmpty)
                        .help("Clear the entered key. An environment key remains available.")
                    }
                }
                GridRow {
                    Text("Model ID")
                    TextField(api.defaultModel, text: binding(\.model))
                        .accessibilityLabel(api.identity.displayName + " model ID")
                        .rillControlProbe(api.identity.id + ".model")
                }
            }
            .rillControls(size: .compact)
            Group {
                if !api.acceptsModel(configuration.modelID(for: api)) {
                    Text("Check the model ID or clear the field for the default model.")
                        .foregroundStyle(RillPalette.destructive)
                } else if !configuration.key.isEmpty && !api.acceptsKey(configuration.key) {
                    Text("Check the API key for spaces or missing characters.")
                        .foregroundStyle(RillPalette.destructive)
                } else {
                    Text(
                        "Keys entered here clear on quit. You can also set " + api.keyVariable
                            + " before launching Rill. API charges may apply."
                    )
                    .foregroundStyle(.secondary)
                }
            }.font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).rillToolPanel()
    }
}

struct ChatDiagnosticPanel: View {
    @ObservedObject var chat: AgentChat
    let provider: AgentPlanner.Provider

    var body: some View {
        if let result = chat.diagnostic {
            DisclosureGroup("Last turn diagnostics") {
                VStack(alignment: .leading, spacing: 6) {
                    let outcome = result.cancelled ? "Stopped" : result.failure?.rawValue
                    Text(
                        [provider.displayName, result.phase.rawValue, outcome].compactMap { $0 }
                            .joined(separator: " · ")
                    )
                    .font(.callout.weight(.medium))
                    if let decision = result.decision {
                        Text("Interpreted as · " + decision.rawValue)
                    }
                    Text(
                        "\(result.elapsedMilliseconds) ms · Model attempts \(result.calls) · Local reads \(result.reads) · \(result.inputBytes) bytes of context"
                    )
                    .monospacedDigit()
                    Text("Local to this chat. Counts exclude provider instructions and framing.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, 5)
        }
    }
}
