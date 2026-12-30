import Foundation

/// The same credential rules apply to a desktop review and a hydrated external plan.
/// Callers that have not yet obtained consent must supply a placeholder for direct
/// Keychain credentials and a resolver that never opens the secret store.
package enum ReviewedInput {
    /// Ask Rill uses the single-write transport for reads with a body.
    /// Reviewed CLI and MCP runs use it for every GET and HEAD.
    enum Policy { case desktop, headless }

    static func credentials(_ value: String) throws {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AuthenticationError.missingSecret
        }
    }

    static func validate(_ request: URLRequest, policy: Policy) throws {
        guard ReviewedTraffic.allowsHeaders(request) else {
            throw ReviewedSessionError.unsupported
        }
        for (name, value) in request.allHTTPHeaderFields ?? [:] {
            if HTTPEncoding.isSensitiveField(name) { try credentials(value) }
            if name.caseInsensitiveCompare("Authorization") == .orderedSame,
                value.trimmingCharacters(in: .whitespacesAndNewlines)
                    .caseInsensitiveCompare("Bearer") == .orderedSame
            {
                throw AuthenticationError.missingSecret
            }
        }
        if policy == .headless || request.httpBody != nil {
            try PayloadReadTransport.validateReviewed(request)
        }
    }

    static func prepare(
        _ request: RequestDraft, environment: Environment?, profiles: [AuthenticationProfile],
        policy: Policy,
        resolveSecret: @escaping (String) throws -> String
    ) throws -> URLRequest {
        try ReviewedInputDescriptor.validatePath(request, environment: environment)
        return try RequestEngine.prepare(
            request, environment: environment, profiles: profiles,
            review: policy, resolveSecret: resolveSecret)
    }

    static func sensitive(_ name: String) -> Bool {
        HTTPEncoding.isSensitiveField(name)
            || ["auth", "key", "sig", "signature", "x-key"].contains(name.lowercased())
    }

    private static func sensitiveJSON(_ value: JSONValue) -> Bool {
        switch value {
        case .object(let fields):
            return fields.contains { sensitive($0.key.text) || sensitiveJSON($0.value) }
        case .array(let values): return values.contains(where: sensitiveJSON)
        default: return false
        }
    }

    /// Use the wire representation for both temporary requests and mock redirection.
    /// Parsing the form as plain text first could hide an encoded sensitive field.
    package static func validatePublicBody(_ data: Data, mediaType: String) throws {
        if mediaType == "application/x-www-form-urlencoded" {
            guard let text = String(data: data, encoding: .utf8),
                let parts = URLComponents(
                    string: "http://127.0.0.1/?" + text, encodingInvalidCharacters: false),
                parts.fragment == nil, let fields = parts.queryItems,
                fields.allSatisfy({ MissingReviewedInput.canRequest($0.name) })
            else { throw ReviewedSessionError.unsupported }
        } else {
            guard mediaType == "application/json" || mediaType.hasSuffix("+json"),
                let value = try? JSONValueParser(data).parse(),
                value.object != nil || value.array != nil, !sensitiveJSON(value)
            else { throw ReviewedSessionError.unsupported }
        }
    }

    static func hasCredentials(
        _ request: RequestDraft, prepared: URLRequest, environment: Environment?
    ) -> Bool {
        // Login credentials can also be literal JSON fields. Inspect keys only
        // using the same bounded parser and redaction rules as local diagnostics.
        if let body = prepared.httpBody, !body.isEmpty, request.bodyMode != .form,
            let json = try? JSONValueParser(body).parse(), sensitiveJSON(json)
        {
            return true
        }
        let supplied =
            request.headers + request.parameters + (request.formFields ?? [])
            + (request.pathParameters ?? []) + (environment?.variables ?? [])
        if request.auth != .none || request.authProfileID != nil
            || supplied.contains(where: {
                $0.enabled && ($0.isMasked == true || sensitive($0.name))
            })
            || (prepared.allHTTPHeaderFields ?? [:]).keys.contains(where: sensitive)
        {
            return true
        }
        return prepared.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
            .queryItems?.contains(where: { sensitive($0.name) }) ?? false
    }
}
