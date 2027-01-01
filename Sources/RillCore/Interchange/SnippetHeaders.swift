import Foundation

/// Preserve the order of repeated list members through generation. URLRequest only
/// stores one value per name. Never infer field boundaries by splitting on commas.
enum SnippetHeaders {
    private static let listFields: Set<String> = [
        "accept", "accept-charset", "accept-encoding", "accept-language", "cache-control",
        "pragma", "prefer",
    ]
    private static let masked: Set<String> = [
        "authorization", "proxy-authorization", "cookie", "set-cookie", "x-api-key", "api-key",
        "x-auth-token",
    ]

    static func validateListMember(_ value: String, for key: String) throws {
        guard listFields.contains(key), !value.isEmpty,
            value.utf8.allSatisfy({ (32...126).contains($0) }),
            !value.hasPrefix(" "), !value.hasSuffix(" ")
        else {
            throw CommandError.unsupported(
                "repeated header outside the supported nonempty ASCII list fields")
        }
    }

    /// Native requests have one value per name. A single ordered list represents
    /// these command arguments without interpreting quoted commas or parameters.
    static func combined(_ fields: [Field]) throws -> [Field] {
        var indices: [String: Int] = [:]
        var validated = Set<String>()
        var result: [Field] = []
        for field in fields {
            let key = field.name.lowercased()
            if let index = indices[key] {
                if validated.insert(key).inserted {
                    try validateListMember(result[index].value, for: key)
                }
                try validateListMember(field.value, for: key)
                result[index].value += ", " + field.value
            } else {
                indices[key] = result.count
                result.append(field)
            }
        }
        return result
    }

    static func freeze(
        _ prepared: HookOutcome, environmentID: UUID?, profiles: [AuthenticationProfile],
        secrets: NamedSecretResolver?,
        includeCredentials: Bool, forClient: Bool = false
    ) throws -> (http: PreparedHTTPRequest, headers: [String: [String]]) {
        try prepared.request.importedAccess?.check(
            URL(string: prepared.request.url), collection: prepared.request.collectionID,
            environment: environmentID)
        var draft = try AuthenticationProfiles.applying(to: prepared.request, profiles: profiles)
        if !includeCredentials, draft.importedAccess != nil {
            if draft.auth != .none { draft.credential = "[REDACTED]" }
            let references = Set(draft.importedAccess?.extraHeaders.map(\.value) ?? [])
            for i in draft.headers.indices where references.contains(draft.headers[i].value) {
                draft.headers[i].value = "[REDACTED]"
            }
        }
        func resolve(_ value: String) throws -> String {
            try VariableExpansion.resolve(value, values: prepared.variables) { name in
                guard let secrets else { throw AuthenticationError.missingSecret }
                return try secrets.resolve(name)
            }
        }
        // Bind a dynamic auth name once. Its redaction key must match the actual request.
        var customKey: String?
        if draft.auth == .apiKey, draft.apiKeyLocation != .query {
            let name = try resolve(draft.apiKeyName ?? "").trimmingCharacters(
                in: .whitespacesAndNewlines)
            guard HTTPEncoding.isHeaderName(name) else { throw RillError.invalidAPIKey }
            draft.apiKeyName = name
            customKey = name.lowercased()
        }

        var seen = Set<String>()
        var extra: [String: [String]] = [:]
        var fields: [Field] = []
        var remaining = 256 * 1024
        var count = 0
        for var field in draft.headers where field.enabled && !field.name.isEmpty {
            count += 1
            field.name = try resolve(field.name)
            remaining -= field.name.utf8.count
            guard count <= 1000, remaining >= 0 else { throw CommandError.tooLarge }
            guard HTTPEncoding.isHeaderName(field.name) else { throw CommandError.invalidRequest }
            let key = field.name.lowercased()
            if seen.insert(key).inserted {
                fields.append(field)
            } else {
                guard key != customKey else { throw CommandError.unsupported("repeated API key") }
                let value = try resolve(field.value)
                remaining -= value.utf8.count
                guard remaining >= 0 else { throw CommandError.tooLarge }
                try validateListMember(value, for: key)
                extra[key, default: []].append(value)
            }
        }
        draft.headers = fields
        let http = try RequestEngine.freeze(
            draft, environment: WorkflowEngine.environment(prepared.variables, id: environmentID),
            secrets: secrets)
        var headers: [String: [String]] = [:]
        var bytes = 0
        count = 0
        for (name, value) in http.request.allHTTPHeaderFields ?? [:] {
            let key = name.lowercased()
            if forClient {
                guard
                    !["host", "connection", "transfer-encoding", "expect", "upgrade", "trailer"]
                        .contains(key), value.utf8.allSatisfy({ (32...126).contains($0) }),
                    value == value.trimmingCharacters(in: .whitespacesAndNewlines)
                else {
                    throw CommandError.unsupported("transport-owned or non-ASCII client header")
                }
            }
            var values = [value]
            if let more = extra.removeValue(forKey: key) {
                try validateListMember(value, for: key)
                values += more
            }
            count += values.count
            bytes += values.reduce(0) { $0 + name.utf8.count + $1.utf8.count }
            guard count <= 1000, bytes <= 256 * 1024 else { throw CommandError.tooLarge }
            headers[name] =
                !includeCredentials
                    && (masked.contains(key) || key == customKey
                        || draft.importedAccess?.extraHeaders.contains(where: {
                            $0.name.lowercased() == key
                        }) == true
                        || fields.contains(where: {
                            $0.isMasked == true && $0.name.lowercased() == key
                        }))
                ? ["[REDACTED]"] : values
        }
        guard extra.isEmpty else { throw CommandError.invalidRequest }
        return (http, headers)
    }

    static func ordered(_ headers: [String: [String]]) -> [(key: String, value: String)] {
        headers.sorted { $0.key.lowercased() < $1.key.lowercased() }.flatMap { key, values in
            values.map { (key, $0) }
        }
    }
}
