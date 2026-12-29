import RillIntelligence
import RillProviders

extension AgentPlanner.Provider {
    /// Show only host-authored recovery advice. Provider errors can contain a
    /// private prompt, credentials or a link supplied by a remote service.
    func chatError(_ error: Error) -> String {
        guard id == GeminiModel.providerID, let failure = error as? ProposalFailure else {
            return error.localizedDescription
        }
        switch failure {
        case .timeout:
            return "Gemini timed out. Wait a moment and send your message again."
        case .authentication:
            return
                "Gemini rejected the API key. Check the key in Google AI Studio and update it in AI settings."
        case .permissionDenied:
            return
                "Gemini denied access (HTTP 403). Check the key’s permissions and project restrictions in Google AI Studio."
        case .projectSetup:
            return
                "Gemini can’t process requests for this project. Check eligibility and billing in Google AI Studio."
        case .rateLimited:
            return
                "Gemini reached a project limit (HTTP 429). Check usage and limits in Google AI Studio before retrying."
        case .dailyQuota:
            return
                "Gemini’s daily project quota is exhausted (HTTP 429). Check limits in Google AI Studio or wait for the daily reset."
        case .invalidRequest:
            return
                "Gemini rejected the request (HTTP 400). Check that you’re using the latest version of Rill."
        case .modelUnavailable:
            return
                "The selected Gemini model is unavailable. Check model access in Google AI Studio."
        case .serviceUnavailable:
            return "Gemini is temporarily unavailable (HTTP 503). Wait a moment and try again."
        case .serverError:
            return "Gemini returned a server error. Try again later."
        default: return failure.localizedDescription
        }
    }
}

/// Settings displays provider metadata. The adapter chooses the model and accepts
/// only its own credential, so the displayed model cannot become a user override.
struct ChatAPI: Sendable {
    let identity: AgentPlanner.Provider
    let icon: String
    let service: String
    let keyVariable: String
    let modelName: String
    let modelID: String
    let acceptsKey: @Sendable (String) -> Bool
    let make: @Sendable (String) -> any TaskProvider

    static let supported = [
        Self(
            identity: .init(id: OpenAIModel.providerID, name: "OpenAI", external: true),
            icon: "circle.hexagongrid", service: "api.openai.com", keyVariable: "OPENAI_API_KEY",
            modelName: "GPT-5.4 mini", modelID: OpenAIModel.modelID,
            acceptsKey: OpenAIModel.accepts(key:), make: OpenAIModel.init(key:)),
        Self(
            identity: .init(id: GeminiModel.providerID, name: "Google Gemini", external: true),
            icon: "sparkle", service: "generativelanguage.googleapis.com",
            keyVariable: "GEMINI_API_KEY", modelName: "Gemini 3.8 Flash",
            modelID: GeminiModel.modelID,
            acceptsKey: GeminiModel.accepts(key:), make: GeminiModel.init(key:)),
    ]
}
