import Foundation

public enum SuggestionError: LocalizedError {
    case endpoint, prompt, provider, suggestion
    public var errorDescription: String? {
        switch self {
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

/// The provider sees exactly the entered prompt. Only the user can turn a reviewed
/// response into a standalone draft with no inherited credentials, hooks or file access.
public enum RequestSuggestion {
    private static let limit = 256 * 1024
    private static let fields: Set<String> = [
        "method", "url", "name", "headers", "contentType", "body",
    ]
    private static let forbidden: Set<String> = [
        "host", "content-length", "transfer-encoding", "connection", "upgrade", "expect", "te",
        "authorization", "proxy-authorization", "cookie", "set-cookie", "x-api-key", "api-key",
        "x-auth-token",
    ]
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

    static func providerRequest(endpoint address: String, prompt: String) throws -> URLRequest {
        guard prompt.utf8.count <= 16 * 1024,
            !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !prompt.contains("\0")
        else { throw SuggestionError.prompt }
        var request = try URLRequest(url: endpoint(address), timeoutInterval: 60)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(["prompt": prompt])
        return request
    }

    public static func generate(endpoint: String, prompt: String) async throws -> String {
        let request = try providerRequest(endpoint: endpoint, prompt: prompt)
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
            !address.contains("{{"), !address.contains("\\"), !address.contains("/:"),
            (values["headers"]?.object?.count ?? 0) <= 64
        else { throw SuggestionError.suggestion }
        var request = RequestDraft()
        request.method = method
        request.url = address
        request.name = values["name"]?.string ?? "Suggested request"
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
            guard !forbidden.contains(key.lowercased()), HTTPEncoding.isHeaderName(key),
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
