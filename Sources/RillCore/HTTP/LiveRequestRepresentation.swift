import Foundation

public enum RequestRepresentation: Hashable, Sendable {
    case http, body, command(CommandTarget), client(ClientTarget)
}

/// Use the same prepared request as the summary. This path never opens uploads, hydrates
/// credentials or accesses a cookie jar. No full URLRequest escapes this scope.
public struct LiveRequestRepresentation: Sendable {
    public let snapshot: RequestPreview
    public let text: String
    public let hasTLSProfile: Bool
    public let placeholderBody: Bool

    public init(
        _ draft: RequestDraft, environment: Environment?,
        profiles: [AuthenticationProfile] = [], representation: RequestRepresentation,
        revealValues: Bool = false
    ) throws {
        let preview = try RequestEngine.readOnlyPreview(
            draft, environment: environment, profiles: profiles)
        snapshot = preview.snapshot
        hasTLSProfile = draft.tlsProfileID != nil
        var request = preview.prepared
        let summary = snapshot.summary
        guard
            var parts = URLComponents(
                string: revealValues && preview.apiKey != .query
                    ? request.url?.absoluteString ?? "" : summary.url),
            let host = parts.percentEncodedHost
        else { throw RillError.invalidURL }
        parts.fragment = nil
        guard let url = parts.url else { throw RillError.invalidURL }
        request.url = url
        let sensitive: Set<String> = [
            "authorization", "proxy-authorization", "cookie", "set-cookie", "x-api-key", "api-key",
            "x-auth-token",
        ]
        let headers = request.allHTTPHeaderFields ?? [:]
        request.allHTTPHeaderFields = [:]
        for field in summary.headers {
            let visible =
                revealValues && preview.apiKey != .header
                && !sensitive.contains(field.name.lowercased())
            request.setValue(
                visible ? headers[field.name] ?? field.value : field.value,
                forHTTPHeaderField: field.name)
        }
        var placeholder = false
        if snapshot.deferredUpload {
            placeholder = true
            if revealValues {
                let (data, type) = try UploadBody.illustrated(
                    preview.outcome.request,
                    environment: RequestPreparation.environment(
                        preview.outcome.variables, id: environment?.id))
                request.httpBody = data
                request.setValue(type, forHTTPHeaderField: "Content-Type")
            } else {
                request.httpBody = Data("[upload deferred]".utf8)
            }
        } else if !revealValues, let body = request.httpBody {
            placeholder = true
            request.httpBody = Data("[redacted · \(body.count) bytes]".utf8)
        }
        placeholderBody = placeholder
        let body = request.httpBody ?? Data()
        guard body.count <= 1024 * 1024, url.absoluteString.utf8.count <= 256 * 1024,
            let content = String(data: body, encoding: .utf8)
        else { throw CommandError.tooLarge }
        var fields = (request.allHTTPHeaderFields ?? [:]).mapValues { [$0] }
        let method = request.httpMethod ?? "GET"
        switch representation {
        case .http:
            let path = parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
            let target = path + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
            if !fields.keys.contains(where: { $0.lowercased() == "host" }) {
                fields["Host"] = [host + (parts.port.map { ":\($0)" } ?? "")]
            }
            if !placeholder && request.httpBody != nil
                && !fields.keys.contains(where: {
                    ["content-length", "transfer-encoding"].contains($0.lowercased())
                })
            {
                fields["Content-Length"] = [String(body.count)]
            }
            let lines = SnippetHeaders.ordered(fields).map { $0.key + ": " + $0.value }
            text =
                ([method + " " + target + " HTTP/1.1"] + lines).joined(separator: "\r\n")
                + "\r\n\r\n" + content
        case .body: text = content
        case .command(let target):
            text = try CommandGenerator.render(request, headers: fields, target: target)
        case .client(let target):
            fields = fields.filter { $0.key.lowercased() != "content-length" }
            let frozen = FrozenClientRequest(
                method: method, url: url.absoluteString,
                headerValues: fields, body: request.httpBody, timeout: request.timeoutInterval)
            text = try ClientSnippetGenerator.generate(frozen, target: target)
        }
        guard text.utf8.count <= 2 * 1024 * 1024 else { throw CommandError.tooLarge }
    }
}
