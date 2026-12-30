import Foundation

/// Validates JSON, but formats the original lexical tokens rather than a decoded
/// dictionary. Duplicate keys, number spellings and string escapes survive.
public enum JSONTextFormatter {
    public static func pretty(_ text: String) throws -> String {
        let data = Data(text.utf8)
        guard data.count <= 8 * 1024 * 1024 else { throw WorkspaceError.tooLarge }
        try WorkspaceFile.checkJSONBounds(data)
        _ = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        return try indent(data)
    }

    /// Terminal formatting displays decoded Unicode even with --unsorted.
    /// Re-encode each escaped token separately so key order, duplicate keys and
    /// large integer spellings survive. Editing/export retain the lexical form.
    package static func terminal(_ text: String, indentation: Int, sortKeys: Bool = false) throws
        -> String
    {
        guard (0...16).contains(indentation) else { throw WorkspaceError.tooLarge }
        let data = Data(text.utf8)
        guard data.count <= 8 * 1024 * 1024 else { throw WorkspaceError.tooLarge }
        try WorkspaceFile.checkJSONBounds(data)
        _ = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        return try indent(data, terminalIndent: indentation, sortKeys: sortKeys)
    }

    /// Only for a visibly truncated response. Never invent the missing suffix or
    /// feed this display string back into request formatting, export or validation.
    static func previewPrefix(_ data: Data) throws -> String {
        guard let first = data.first(where: { ![9, 10, 13, 32].contains($0) }),
            first == 123 || first == 91
        else { throw WorkspaceError.invalidStructure }
        return try indent(data)
    }

    private static func indent(_ data: Data, terminalIndent: Int? = nil, sortKeys: Bool = false)
        throws -> String
    {
        let input = Array(data)
        let whitespace: Set<UInt8> = [9, 10, 13, 32]
        var output = Data()
        var depth = 0
        var index = 0
        var previous: UInt8?
        var frames: [[(key: String, start: Int)]] = []
        var keyCount = 0
        let maximum = terminalIndent == nil ? ResourceLimits.workspaceBytes : 16 * 1024 * 1024
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        func append(_ bytes: [UInt8]) throws {
            guard output.count + bytes.count <= maximum else {
                throw WorkspaceError.tooLarge
            }
            output.append(contentsOf: bytes)
        }
        func newline() throws {
            try append([10] + Array(repeating: 32, count: depth * (terminalIndent ?? 2)))
        }
        func nextToken(_ start: Int) -> UInt8? {
            var next = start
            while next < input.count && whitespace.contains(input[next]) { next += 1 }
            return next < input.count ? input[next] : nil
        }
        // Reorder whole formatted members, including nested values. A dictionary
        // would collapse duplicates and could lose the original number spelling.
        func closeFrame() throws {
            let members = frames.removeLast()
            guard members.count > 1, let first = members.first else { return }
            let separator = Data(
                [44, 10] + Array(repeating: 32, count: depth * (terminalIndent ?? 2)))
            let indices = members.indices.sorted {
                members[$0].key.utf8.lexicographicallyPrecedes(members[$1].key.utf8)
            }
            var ordered = Data()
            for i in indices {
                if !ordered.isEmpty { ordered.append(separator) }
                let end =
                    i + 1 == members.count ? output.count : members[i + 1].start - separator.count
                guard members[i].start < end else { throw WorkspaceError.invalidStructure }
                ordered.append(output[members[i].start..<end])
            }
            guard ordered.count == output.count - first.start else {
                throw WorkspaceError.invalidStructure
            }
            output.replaceSubrange(first.start..., with: ordered)
        }
        while index < input.count {
            if index.isMultiple(of: 4096) { try Task.checkCancellation() }
            let byte = input[index]
            if whitespace.contains(byte) {
                index += 1
                continue
            }
            if byte == 34 {
                let start = index
                index += 1
                var escaped = false
                while index < input.count {
                    let current = input[index]
                    index += 1
                    if escaped {
                        escaped = false
                    } else if current == 92 {
                        escaped = true
                    } else if current == 34 {
                        break
                    }
                }
                let token = input[start..<index]
                if sortKeys && nextToken(index) == 58 {
                    keyCount += 1
                    guard keyCount <= 100_000, !frames.isEmpty else {
                        throw WorkspaceError.tooLarge
                    }
                    let key = try JSONDecoder().decode(String.self, from: Data(token))
                    frames[frames.count - 1].append((key, output.count))
                }
                if terminalIndent != nil && token.contains(92) {
                    let decoded = try JSONDecoder().decode(String.self, from: Data(token))
                    try append(Array(encoder.encode(decoded)))
                } else {
                    try append(Array(token))
                }
                previous = 34
                continue
            }
            switch byte {
            case 123, 91:
                if sortKeys { frames.append([]) }
                try append([byte])
                depth += 1
                guard depth <= ResourceLimits.jsonDepth else { throw WorkspaceError.tooDeep }
                if nextToken(index + 1) != (byte == 123 ? 125 : 93) { try newline() }
            case 125, 93:
                guard depth > 0 else { throw WorkspaceError.invalidStructure }
                if sortKeys { try closeFrame() }
                depth -= 1
                if previous != (byte == 125 ? 123 : 91) { try newline() }
                try append([byte])
            case 44:
                try append([byte])
                try newline()
            case 58: try append([58, 32])
            default: try append([byte])
            }
            previous = byte
            index += 1
        }
        return String(decoding: output, as: UTF8.self)
    }
}

public enum InputSuggestions {
    private static let headerNames = [
        "Accept", "Accept-Encoding", "Accept-Language", "Authorization", "Cache-Control",
        "Content-Disposition", "Content-Encoding", "Content-Language", "Content-Length",
        "Content-Type", "Cookie", "If-Match", "If-Modified-Since", "If-None-Match",
        "If-Range", "If-Unmodified-Since", "Idempotency-Key", "Origin", "Pragma", "Prefer",
        "Range", "Referer", "User-Agent", "X-API-Key", "X-CSRF-Token", "X-Correlation-ID",
        "X-Request-ID", "X-Requested-With",
    ]

    public static func keys(
        prefix: String, headers: Bool, workspace: Workspace, drafts: [RequestDraft] = [],
        excludingRequest: UUID? = nil
    ) -> [String] {
        var seen = Set<String>()
        var names: [String] = []
        func add(_ name: String) {
            guard !name.isEmpty, name.localizedCaseInsensitiveHasPrefix(prefix),
                seen.insert(headers ? name.lowercased() : name).inserted
            else { return }
            names.append(name)
        }
        if headers { headerNames.forEach(add) }
        for requests in [workspace.requests, drafts] {
            // The editor writes every keystroke into the active request. Including it
            // would make each partial key an exact match for itself.
            for request in requests where request.id != excludingRequest {
                for field in headers ? request.headers : request.parameters { add(field.name) }
            }
        }
        return names.sorted()
    }

    /// Suggest known literals only. Saved header values can contain private session data.
    public static func headerValues(for name: String, prefix: String) -> [String] {
        let media = ["application/json", "application/xml", "text/plain", "text/html"]
        let values: [String]
        switch name.lowercased() {
        case "accept": values = media + ["*/*", "text/event-stream", "application/problem+json"]
        case "content-type":
            values =
                media + [
                    "application/x-www-form-urlencoded", "application/octet-stream",
                    "application/json; charset=utf-8", "multipart/form-data",
                ]
        case "accept-encoding": values = ["gzip", "gzip, deflate", "identity"]
        case "accept-language": values = ["en", "en-US", "en-US,en;q=0.9"]
        case "authorization": values = ["Bearer ", "Basic "]
        case "cache-control": values = ["no-cache", "no-store", "max-age=0"]
        case "content-encoding": values = ["gzip", "deflate"]
        case "if-match", "if-none-match": values = ["*"]
        case "pragma": values = ["no-cache"]
        case "x-requested-with": values = ["XMLHttpRequest"]
        default: values = []
        }
        return values.filter { $0.localizedCaseInsensitiveHasPrefix(prefix) }
    }
    public static func variables(in environment: Environment?) -> [String] {
        environment?.variables.filter(\.enabled).map { "{{\($0.name)}}" }.sorted() ?? []
    }

    /// Finish a single field only when the user has started a name or literal.
    /// Exact matches win over longer variants, even when they sort later.
    public static func inlineCompletion(
        for prefix: String, choices: [String], ignoringCase: Bool = false
    ) -> String? {
        guard !prefix.isEmpty, prefix.utf8.count < 128 else { return nil }
        let match = ignoringCase ? prefix.lowercased() : prefix
        var first: String?
        for choice in choices where choice.utf8.count <= 128 {
            let candidate = ignoringCase ? choice.lowercased() : choice
            if candidate == match { return nil }
            guard first == nil, candidate.hasPrefix(match), choice.count > prefix.count,
                choice.rangeOfCharacter(from: .controlCharacters) == nil
            else { continue }
            first = choice
        }
        return first
    }
}
private extension String {
    func localizedCaseInsensitiveHasPrefix(_ other: String) -> Bool {
        other.isEmpty || lowercased().hasPrefix(other.lowercased())
    }
}
