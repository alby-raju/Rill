import Foundation
import FoundationModels

public enum SuggestionError: LocalizedError {
    case endpoint, prompt, provider, suggestion, model, unavailable
    public var errorDescription: String? {
        switch self {
        case .model: "Enter the name of an installed Ollama model."
        case .unavailable:
            "The on-device language model is unavailable. Check Apple Intelligence availability or configure a local provider."
        case .endpoint:
            "Enter a loopback HTTP(S) endpoint with a port, using 127.0.0.1 or [::1]. Omit credentials, query and fragment."
        case .prompt: "Enter a prompt up to 16 KiB."
        case .provider:
            "No usable response from the configured local provider. Check its address and response format."
        case .suggestion:
            "Use a JSON request with a method, HTTP(S) URL and optional name, string headers, contentType and text body. Credentials, templates, files and scripts are disabled."
        }
    }
}

/// The only user data sent to the provider is the entered prompt. Only the user can turn a reviewed
/// response into a standalone draft with no inherited credentials, hooks or file access.
public enum RequestSuggestion {
    public enum Provider: String, CaseIterable, Sendable {
        case custom = "Custom endpoint"
        case ollama = "Ollama"
        case device = "Apple Intelligence"
    }
    private static let instructions = """
        Return one JSON object for an HTTP request, without Markdown or commentary.
        Required string fields are method and url, an absolute HTTP or HTTPS URL.
        Choose a short descriptive name in the name field.
        Optional fields are contentType, body (a string even for JSON), and headers
        (an object with string values). Do not include credentials, templates, hooks or files.
        """
    private static let limit = 256 * 1024
    private static let fields: Set<String> = [
        "method", "url", "name", "headers", "contentType", "body",
    ]
    private static let forbidden: Set<String> = [
        "host", "content-length", "transfer-encoding", "connection", "upgrade", "expect", "te",
        "authorization", "proxy-authorization", "cookie", "set-cookie", "x-api-key", "api-key",
        "x-auth-token",
    ]
    /// A space after a plain word cannot be a valid bare host. URLs, templates,
    /// path values with spaces and command import retain their normal behavior.
    public static func inlinePrompt(_ text: String) -> String? {
        if text == "?" || text.hasPrefix("? ") {
            return String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        guard let separator = text.firstIndex(where: { $0.isWhitespace }),
            separator != text.startIndex,
            text[..<separator].allSatisfy({ $0.isLetter }),
            !["curl", "http", "https"].contains(text[..<separator].lowercased())
        else { return nil }
        return text
    }

    /// Reject stale modal edits. Only the tab identity and collection survive.
    /// Never transfer headers, inherited auth, uploads or hooks to a new origin.
    public static func replacement(_ text: String, original: RequestDraft, current: RequestDraft?)
        throws -> RequestDraft
    {
        guard original == current else { throw WorkspaceError.conflict }
        var request = try draft(text)
        request.id = original.id
        request.collectionID = original.collectionID
        return request
    }

    public static func endpoint(_ input: String) throws -> URL {
        guard input.utf8.count <= 2048, !input.contains("\\"),
            let parts = URLComponents(string: input),
            ["http", "https"].contains(parts.scheme),
            ["127.0.0.1", "[::1]"].contains(parts.percentEncodedHost),
            let port = parts.port, (1...65535).contains(port),
            parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
            let url = parts.url, url.absoluteString == input
        else { throw SuggestionError.endpoint }
        return url
    }

    private static func validate(_ prompt: String) throws {
        guard prompt.utf8.count <= 16 * 1024,
            !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !prompt.contains("\0")
        else { throw SuggestionError.prompt }
    }

    static func providerRequest(
        endpoint address: String, prompt: String, provider: Provider = .custom, model: String = ""
    ) throws -> URLRequest {
        try validate(prompt)
        guard provider != .device else { throw SuggestionError.endpoint }
        var request = try URLRequest(url: endpoint(address), timeoutInterval: 60)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if provider == .ollama {
            guard (1...256).contains(model.utf8.count),
                !model.unicodeScalars.contains(where: {
                    CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains($0)
                })
            else { throw SuggestionError.model }
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "model": model, "system": instructions, "prompt": prompt, "stream": false,
                "format": "json",
            ])
        } else {
            request.httpBody = try JSONEncoder().encode(["prompt": prompt])
        }
        return request
    }

    public static func generate(
        endpoint: String, prompt: String, provider: Provider = .custom, model: String = ""
    ) async throws -> String {
        try Task.checkCancellation()
        if provider == .device {
            try validate(prompt)
            guard #available(macOS 26.0, *),
                case .available = SystemLanguageModel.default.availability
            else { throw SuggestionError.unavailable }
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt)
            try Task.checkCancellation()
            return try editable(Data(response.content.utf8))
        }
        let request = try providerRequest(
            endpoint: endpoint, prompt: prompt, provider: provider, model: model)
        do {
            let data = try await IsolatedService.read(request, limit: limit, loopbackOnly: true)
            try Task.checkCancellation()
            return try editable(data)
        } catch is CancellationError { throw CancellationError() } catch is SuggestionError {
            throw SuggestionError.suggestion
        } catch { throw SuggestionError.provider }
    }

    /// Accept the object directly or as JSON text inside a local model's response envelope.
    static func editable(_ data: Data) throws -> String {
        guard data.count <= limit, let root = try? JSONValueParser(data).parse(),
            let text = root["response"]?.string ?? root["content"]?.string
                ?? String(data: data, encoding: .utf8)
        else { throw SuggestionError.suggestion }
        _ = try draft(text)
        return try JSONTextFormatter.pretty(text)
    }

    public static func draft(_ text: String) throws -> RequestDraft {
        guard text.utf8.count <= limit,
            let parsed = try? JSONValueParser(Data(text.utf8)).parse(),
            let values = parsed.object, Set(values.keys).isSubset(of: fields),
            values.allSatisfy({
                $0.key == "headers" ? $0.value.object != nil : $0.value.string != nil
            }),
            let method = values["method"]?.string.flatMap(HTTPMethod.init(rawValue:)),
            let address = values["url"]?.string, address.utf8.count <= 16 * 1024,
            let url = URLComponents(string: address),
            ["http", "https"].contains(url.scheme?.lowercased()),
            url.host?.isEmpty == false, url.user == nil, url.password == nil, url.fragment == nil,
            !(url.queryItems ?? []).contains(where: { HTTPEncoding.isSensitiveField($0.name) }),
            !address.contains("{{"), !address.contains("\\"), !address.contains("/:"),
            (values["headers"]?.object?.count ?? 0) <= 64
        else { throw SuggestionError.suggestion }
        var request = RequestDraft()
        request.method = method
        request.url = address
        request.name =
            values["name"]?.string
            ?? String("\(method.rawValue) \(url.host ?? "request")".prefix(60))
        request.inheritsCollectionAuth = false
        request.contentType = values["contentType"]?.string ?? "application/json"
        request.bodyMode = values["body"] == nil ? RequestBodyMode.none : .text
        request.body = values["body"]?.string ?? ""
        guard request.name.utf8.count <= 256, request.contentType.utf8.count <= 256,
            !request.name.isEmpty, !request.body.contains("{{"), !request.body.contains("\0"),
            !request.contentType.contains("{{"),
            [request.name, address, request.contentType].allSatisfy({ text in
                !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
            })
        else { throw SuggestionError.suggestion }
        for (key, value) in (values["headers"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard !HTTPEncoding.isSensitiveField(key), !forbidden.contains(key.lowercased()),
                HTTPEncoding.isHeaderName(key),
                key.utf8.count <= 128, let field = value.string, !field.contains("{{"),
                field.utf8.count <= 8192
            else { throw SuggestionError.suggestion }
            request.headers.append(Field(name: key, value: field))
        }
        guard (try? RequestEngine.prepare(request, environment: nil)) != nil else {
            throw SuggestionError.suggestion
        }
        return request
    }
}
