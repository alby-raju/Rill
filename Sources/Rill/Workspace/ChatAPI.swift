import Foundation
import RillIntelligence
import RillProviders

/// The host pins each adapter and its credential source. Values in this descriptor are
/// public metadata. A setup panel never receives the key of a different service.
struct ChatAPI: Sendable {
    let identity: AgentPlanner.Provider
    let icon: String
    let service: String
    let keyVariable: String
    let defaultModel: String
    let acceptsKey: @Sendable (String) -> Bool
    let acceptsModel: @Sendable (String) -> Bool
    let make: @Sendable (String, String) -> any TaskProvider

    static let supported = [
        Self(
            identity: .init(id: OpenAIModel.providerID, name: "OpenAI", external: true),
            icon: "circle.hexagongrid", service: "api.openai.com", keyVariable: "OPENAI_API_KEY",
            defaultModel: OpenAIModel.modelID, acceptsKey: OpenAIModel.accepts(key:),
            acceptsModel: OpenAIModel.accepts(model:), make: OpenAIModel.init(key:model:)),
        Self(
            identity: .init(id: GeminiModel.providerID, name: "Google Gemini", external: true),
            icon: "sparkle", service: "generativelanguage.googleapis.com",
            keyVariable: "GEMINI_API_KEY", defaultModel: GeminiModel.modelID,
            acceptsKey: GeminiModel.accepts(key:), acceptsModel: GeminiModel.accepts(model:),
            make: GeminiModel.init(key:model:)),
    ]
}

/// Credentials live only in memory. No workspace data, Keychain query or automatic
/// network test is needed to display Settings. Only the selected adapter sees its key.
struct ChatAPIConfiguration: Equatable {
    var key = ""
    var model = ""

    func modelID(for api: ChatAPI) -> String {
        model.isEmpty ? api.defaultModel : model
    }

    func resolvedKey(for api: ChatAPI, environment: [String: String]) -> String {
        key.isEmpty ? environment[api.keyVariable] ?? "" : key
    }
}
