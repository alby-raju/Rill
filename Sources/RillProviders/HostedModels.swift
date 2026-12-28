import Foundation
import RillCore
import RillIntelligence

/// A Responses API key is supplied by the selected configuration only. A ChatGPT
/// session, the process environment and other providers are never consulted.
public struct OpenAIModel: TaskProvider {
    public static let providerID = "openai.responses"
    public static let modelID = "gpt-5.4-mini"
    private let client: HostedClient
    public var profile: ModelProfile { client.profile }

    public init(key: String, model: String = Self.modelID) {
        self.init(key: key, model: model, transport: ProviderTransport())
    }

    #if DEBUG
        package init(key: String, model: String, interceptor: URLProtocol.Type) {
            self.init(
                key: key, model: model, transport: ProviderTransport(interceptor: interceptor))
        }
    #endif

    init(key: String, model: String, transport: ProviderTransport) {
        client = HostedClient(.openAI, key: key, model: model, transport: transport)
    }

    public static func accepts(key: String) -> Bool { HostedClient.accepts(key: key) }
    public static func accepts(model: String) -> Bool { HostedClient.accepts(model: model) }
    public func infer(_ input: ModelInput) async throws -> ModelOutput {
        try await client.infer(input)
    }
}

/// Gemini Interactions keeps the model identifier in the body, outside the URL.
public struct GeminiModel: TaskProvider {
    public static let providerID = "google.gemini"
    public static let modelID = "gemini-3.8-flash"
    private let client: HostedClient
    public var profile: ModelProfile { client.profile }

    public init(key: String, model: String = Self.modelID) {
        self.init(key: key, model: model, transport: ProviderTransport())
    }

    #if DEBUG
        package init(key: String, model: String, interceptor: URLProtocol.Type) {
            self.init(
                key: key, model: model, transport: ProviderTransport(interceptor: interceptor))
        }
    #endif

    init(key: String, model: String, transport: ProviderTransport) {
        client = HostedClient(.gemini, key: key, model: model, transport: transport)
    }

    public static func accepts(key: String) -> Bool { HostedClient.accepts(key: key) }
    public static func accepts(model: String) -> Bool { HostedClient.accepts(model: model) }
    public func infer(_ input: ModelInput) async throws -> ModelOutput {
        try await client.infer(input)
    }
}

struct HostedClient: TaskProvider, CustomStringConvertible {
    enum API: Sendable {
        case openAI, gemini

        var endpoint: URL {
            switch self {
            case .openAI: URL(string: "https://api.openai.com/v1/responses")!
            case .gemini:
                URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!
            }
        }
    }

    private let api: API
    private let key: String
    private let model: String
    private let transport: ProviderTransport
    let profile: ModelProfile
    var description: String { profile.id }

    init(_ api: API, key: String, model: String, transport: ProviderTransport = .init()) {
        self.api = api
        self.key = key
        self.model = model
        self.transport = transport
        profile = ModelProfile(
            id: api == .openAI ? OpenAIModel.providerID : GeminiModel.providerID,
            schema: 1, locales: ["en"], inputBytes: 16 * 1024, locality: .external,
            supportsCancellation: true, features: Set(ModelProfile.Feature.allCases))
    }

    static func accepts(key: String) -> Bool {
        (1...4096).contains(key.utf8.count)
            && key.wholeMatch(of: #/[A-Za-z0-9._~+\/-]+=*/#) != nil
    }

    static func accepts(model: String) -> Bool {
        (1...128).contains(model.utf8.count) && !model.contains("..")
            && model.wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9._:-]*/#) != nil
    }

    func request(_ input: ModelInput) throws -> URLRequest {
        guard Self.accepts(key: key) else { throw ProposalFailure.authentication }
        guard Self.accepts(model: model) else { throw ProposalFailure.modelUnavailable }
        guard input.schema == profile.schema else { throw ProposalFailure.disabled }
        guard
            input.data.utf8.count + input.catalog.utf8.count + input.details.utf8.count
                <= profile.inputBytes
        else { throw ProposalFailure.prompt }

        var request = URLRequest(
            url: api.endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // Both providers receive the identical, already scoped projection. No tools,
        // previous conversation IDs, background processing or provider-side history.
        var body: [String: Any] = ["model": model, "input": input.prompt, "store": false]
        switch api {
        case .openAI:
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            body["instructions"] = AgentPlanner.instructions
            body["max_output_tokens"] = 2048
            body["text"] = ["format": ["type": "json_object"]]
        case .gemini:
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            request.setValue("2026-05-20", forHTTPHeaderField: "Api-Revision")
            body["system_instruction"] = AgentPlanner.instructions
            body["generation_config"] = ["max_output_tokens": 2048]
            body["response_format"] = ["type": "text", "mime_type": "application/json"]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    func infer(_ input: ModelInput) async throws -> ModelOutput {
        try Task.checkCancellation()
        let result = try await transport.send(request(input))
        try Task.checkCancellation()
        let output = try decode(result)
        try Task.checkCancellation()
        return output
    }

    /// Only one finished text message is eligible for the host's proposal validator.
    /// Neither reasoning items nor a tool call can masquerade as an assistant message.
    func decode(_ data: Data) throws -> ModelOutput {
        let invalid = ProposalFailure.response
        guard data.count <= ProviderTransport.maximumBytes,
            let root = try? JSONValueParser(data).parse(),
            root["object"]?.string == (api == .openAI ? "response" : "interaction"),
            root["error"] == nil || root["error"] == .null,
            let status = root["status"]?.string
        else { throw invalid }
        if status == "incomplete" { return .incomplete }
        guard status == "completed",
            root["incomplete_details"] == nil || root["incomplete_details"] == .null,
            let actualModel = root["model"]?.string,
            matchesModel(actualModel),
            let items = root[api == .openAI ? "output" : "steps"]?.array,
            let message = items.last,
            items.dropLast().allSatisfy({
                $0["type"]?.string == (api == .openAI ? "reasoning" : "thought")
            }),
            let contents = message["content"]?.array, contents.count == 1,
            let part = contents.first
        else { throw invalid }
        switch api {
        case .openAI:
            guard message["type"]?.string == "message", message["role"]?.string == "assistant",
                message["status"]?.string == "completed"
            else { throw invalid }
            if part["type"]?.string == "refusal" { return .refused }
            guard part["type"]?.string == "output_text" else { throw invalid }
        case .gemini:
            guard message["type"]?.string == "model_output", part["type"]?.string == "text"
            else { throw invalid }
        }
        guard let text = part["text"]?.string, (1...32 * 1024).contains(text.utf8.count)
        else { throw invalid }
        return .complete(text)
    }

    private func matchesModel(_ actual: String) -> Bool {
        if actual == model { return true }
        // The Responses API may return the dated snapshot behind a selected model alias.
        guard api == .openAI, actual.hasPrefix(model) else { return false }
        return actual.dropFirst(model.count).wholeMatch(of: #/-[0-9]{4}-[0-9]{2}-[0-9]{2}/#) != nil
    }
}
