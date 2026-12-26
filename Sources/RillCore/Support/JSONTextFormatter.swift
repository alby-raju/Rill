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

    /// Only for a visibly truncated response. Never invent the missing suffix or
    /// feed this display string back into request formatting, export or validation.
    static func previewPrefix(_ data: Data) throws -> String {
        guard let first = data.first(where: { ![9, 10, 13, 32].contains($0) }),
            first == 123 || first == 91
        else { throw WorkspaceError.invalidStructure }
        return try indent(data)
    }

    private static func indent(_ data: Data) throws -> String {
        let input = Array(data)
        let whitespace: Set<UInt8> = [9, 10, 13, 32]
        var output = Data()
        var depth = 0
        var index = 0
        var previous: UInt8?
        func append(_ bytes: [UInt8]) throws {
            guard output.count + bytes.count <= ResourceLimits.workspaceBytes else {
                throw WorkspaceError.tooLarge
            }
            output.append(contentsOf: bytes)
        }
        func newline() throws { try append([10] + Array(repeating: 32, count: depth * 2)) }
        func nextToken(_ start: Int) -> UInt8? {
            var next = start
            while next < input.count && whitespace.contains(input[next]) { next += 1 }
            return next < input.count ? input[next] : nil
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
                try append(Array(input[start..<index]))
                previous = 34
                continue
            }
            switch byte {
            case 123, 91:
                try append([byte])
                depth += 1
                guard depth <= ResourceLimits.jsonDepth else { throw WorkspaceError.tooDeep }
                if nextToken(index + 1) != (byte == 123 ? 125 : 93) { try newline() }
            case 125, 93:
                guard depth > 0 else { throw WorkspaceError.invalidStructure }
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
        prefix: String, headers: Bool, workspace: Workspace, drafts: [RequestDraft] = []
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
            for request in requests {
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
}
private extension String {
    func localizedCaseInsensitiveHasPrefix(_ other: String) -> Bool {
        other.isEmpty || lowercased().hasPrefix(other.lowercased())
    }
}
