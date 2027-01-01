import Foundation

/// Explicit, sensitive, one-shot preparation. This type is deliberately separate from
/// live previews. No later rendering opens the source files, re-evaluates a variable,
/// changes the multipart boundary or consults the cookie store or Keychain again.
public struct CompleteRequestSnapshot: Sendable {
    public let url: String
    public let startLine: String
    public let headers: String
    public let body: Data?
    private let request: URLRequest
    private let fields: [String: [String]]
    private let usesProfile: Bool
    public var head: String { startLine + "\r\n" + headers + "\r\n\r\n" }
    public var message: Data { Data(head.utf8) + (body ?? Data()) }

    public init(
        _ draft: RequestDraft, environment: Environment?, profiles: [AuthenticationProfile] = [],
        secrets: NamedSecretResolver? = nil, cookies: CookieJar? = nil
    ) throws {
        try Task.checkCancellation()
        let prepared = try RequestPreparation.prepare(
            draft, variables: RequestPreparation.variables(in: environment))
        let frozen = try RequestEngine.freeze(
            prepared.request,
            environment: RequestPreparation.environment(prepared.variables, id: environment?.id),
            profiles: profiles,
            secrets: secrets)
        defer { frozen.removeTemporaryBody() }
        try Task.checkCancellation()
        var http = frozen.request
        guard let endpoint = http.url,
            var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
            let host = parts.percentEncodedHost
        else { throw RillError.invalidURL }
        parts.fragment = nil
        guard let target = parts.url else { throw RillError.invalidURL }
        http.url = target
        if http.value(forHTTPHeaderField: "Cookie") == nil { cookies?.applyCookies(to: &http) }
        if let upload = frozen.temporaryBody {
            // The private spool is unlinked immediately. Mapping keeps large bodies
            // available for paging and export without a second full resident copy.
            body = try Data(contentsOf: upload, options: .alwaysMapped)
            http.httpBodyStream = nil
        } else {
            body = http.httpBody
            http.httpBody = nil
        }
        let path = parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
        let query = parts.percentEncodedQuery.map { "?" + $0 } ?? ""
        startLine = (http.httpMethod ?? "GET") + " " + path + query + " HTTP/1.1"
        url = target.absoluteString
        request = http
        usesProfile = prepared.request.tlsProfileID != nil
        var fields = (http.allHTTPHeaderFields ?? [:]).mapValues { [$0] }
        self.fields = fields.filter { $0.key.lowercased() != "content-length" }
        if http.value(forHTTPHeaderField: "Host") == nil {
            fields["Host"] = [host + (parts.port.map { ":\($0)" } ?? "")]
        }
        if let body, http.value(forHTTPHeaderField: "Transfer-Encoding") == nil {
            if let length = http.value(forHTTPHeaderField: "Content-Length") {
                guard Int(length) == body.count else {
                    throw CommandError.unsupported("mismatched Content-Length")
                }
            } else {
                fields["Content-Length"] = [String(body.count)]
            }
        }
        headers = SnippetHeaders.ordered(fields).map { $0.key + ": " + $0.value }.joined(
            separator: "\r\n")
    }

    /// Preserve the exact bytes on copy and export. For large or binary bodies, use
    /// independent, reversible base64 pages in the viewer (no replacement characters).
    public struct Page: Sendable {
        public let text: String
        public let pages: Int
        public let encoded: Bool
    }
    public func page(_ representation: RequestRepresentation, index: Int = 0) throws -> Page {
        let data = body ?? Data()
        switch representation {
        case .http, .body:
            let prefix = representation == .http && index == 0 ? head : ""
            let limit = 3 * 256 * 1024
            if index == 0, data.count <= 2 * 1024 * 1024, !data.contains(0),
                let text = String(data: data, encoding: .utf8)
            {
                return Page(text: prefix + text, pages: 1, encoded: false)
            }
            let pages = max(1, (data.count + limit - 1) / limit)
            guard (0..<pages).contains(index) else { throw CommandError.invalidRequest }
            let slice = data[(index * limit)..<min(data.count, (index + 1) * limit)]
            return Page(
                text: prefix + slice.base64EncodedString(options: [.lineLength76Characters]),
                pages: pages, encoded: true)
        case .command, .client:
            guard index == 0, data.count <= FrozenClientRequest.bodyLimit else {
                throw CommandError.tooLarge
            }
            guard !usesProfile else {
                throw CommandError.unsupported("TLS profiles cannot be reproduced in snippets")
            }
            return try Page(text: snippet(representation), pages: 1, encoded: false)
        }
    }

    private func snippet(_ representation: RequestRepresentation) throws -> String {
        switch representation {
        case .command(let target):
            var http = request
            if let body, (body.contains(0) || String(data: body, encoding: .utf8) == nil) {
                var command = try CommandGenerator.render(
                    http, headers: fields, target: target,
                    binaryPath: target == .curl ? "-" : nil)
                if target == .httpie {
                    // HTTPie reads piped stdin by default. Remove only the generated
                    // option, never a matching substring in a URL or header.
                    guard let option = command.range(of: "--ignore-stdin") else {
                        throw CommandError.invalidRequest
                    }
                    command.removeSubrange(option)
                }
                return "printf '%s' '" + body.base64EncodedString() + "' | /usr/bin/base64 -D | "
                    + command
            }
            http.httpBody = body
            return try CommandGenerator.render(http, headers: fields, target: target)
        case .client(let target):
            let client = FrozenClientRequest(
                method: request.httpMethod ?? "GET", url: url,
                headerValues: fields, body: body, timeout: request.timeoutInterval)
            return try ClientSnippetGenerator.generate(client, target: target)
        default: throw CommandError.invalidRequest
        }
    }
}

/// The same private atomic writer used to save workspace data. Save dialogs handle
/// replacement confirmation. Never invoke this in response to an editor change.
public enum MessageExport {
    public static func write(_ data: Data, to url: URL) throws {
        try WorkspaceFile.atomicWrite(data, to: url)
    }
}
