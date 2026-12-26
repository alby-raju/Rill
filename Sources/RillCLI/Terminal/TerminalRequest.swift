import Darwin
import Foundation
import RillCore

struct TerminalRequest {
    var method: String
    var url: URL
    var fields: [Field] = []
    var unset = Set<String>()
    var defaults = Set<String>()
    var body = TerminalBody()
    var credentials: String?
    var authType: String

    static func authority(_ url: URL) -> String {
        var host = url.host() ?? ""
        if !host.contains(":") { host = host.lowercased() }
        if host.contains(":"), !host.hasPrefix("[") { host = "[\(host)]" }
        return host + (url.port.map { ":\($0)" } ?? "")
    }

    func header(_ name: String) -> String? {
        fields.first { $0.name.lowercased() == name.lowercased() }?.value
    }
    mutating func put(_ name: String, _ value: String, defaultOnly: Bool = false) throws {
        let key = name.lowercased()
        if defaultOnly && (header(key) != nil || unset.contains(key)) { return }
        guard HTTPEncoding.isHeaderName(name),
            !value.utf8.contains(where: { ($0 < 32 && $0 != 9) || $0 == 127 }),
            value.utf8.count <= 64 * 1024,
            header(key) == nil || HTTPEncoding.canCombine(key)
        else { throw CLIError.usage("Invalid, ambiguous or repeated singleton header.") }
        fields.append(Field(name: name, value: value))
        if defaultOnly { defaults.insert(key) }
        unset.remove(key)
    }
    static func prompt(_ label: String) throws -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard readpassphrase(label, &buffer, buffer.count, RPP_REQUIRE_TTY) != nil else {
            throw CLIError.usage("A controlling terminal is required for password input.")
        }
        return String(
            decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self
        )
    }

    static func split(_ item: String) throws -> (String, String, String) {
        var slash = false
        for index in item.indices {
            if slash {
                slash = false
                continue
            }
            if item[index] == "\\" {
                slash = true
                continue
            }
            if let separator = [":=@", "==@", ":=", "==", "=@", ":@", "=", "@", ":"].first(where: {
                item[index...].hasPrefix($0)
            }) {
                return (
                    String(item[..<index]), separator,
                    String(item[index...].dropFirst(separator.count))
                )
            }
        }
        if item.hasSuffix(";") { return (String(item.dropLast()), ";", "") }
        throw CLIError.usage("Expected an HTTP request item.")
    }
    // A backslash quotes request-item separators only. Keep literal backslashes
    // in text, paths, typed JSON escapes and all file contents.
    static func unescape(_ input: String, jsonKey: Bool = false) -> String {
        var escaped = false
        var result = ""
        var bracket = false
        for c in input {
            if escaped {
                let separator = "=:@;".contains(c)
                if jsonKey {
                    // The JSON path parser consumes a second layer of escapes.
                    result.append("\\")
                    if c == "\\" {
                        result += "\\\\"
                    } else if !separator && !"[]".contains(c) && !(bracket && c.isNumber) {
                        result.append("\\")
                    }
                } else if !separator {
                    result.append("\\")
                }
                escaped = false
            } else if c == "\\" {
                escaped = true
                continue
            } else if c == "[" || c == "]" {
                bracket = c == "["
            }
            result.append(c)
        }
        if escaped { result += jsonKey ? "\\\\" : "\\" }
        return result
    }

    private static func normalizedPath(_ path: String) -> String {
        // Match libcurl's dot-segment removal without decoding %2F or
        // collapsing consecutive slashes.
        guard path.hasPrefix("/") else { return path }
        var parts: [Substring] = []
        for part in path.dropFirst().split(separator: "/", omittingEmptySubsequences: false) {
            if part == ".." { _ = parts.popLast() } else if part != "." { parts.append(part) }
        }
        if path.hasSuffix("/..") || path.hasSuffix("/.") { parts.append("") }
        return "/" + parts.joined(separator: "/")
    }

    init(_ options: TerminalOptions) async throws {
        var words = options.words[...]
        guard var target = words.popFirst() else {
            throw CLIError.usage("Expected [METHOD] URL [ITEM ...].")
        }
        var explicit: String?
        if let next = words.first, let verb = CommandImporter.httpieMethod(target, before: next) {
            explicit = verb.rawValue
            target = words.removeFirst()
        }
        let address = try RillCLI.expandRequestURL(
            target,
            defaultScheme: options.value("default-scheme")
                ?? (options.secureDefault ? "https" : "http"))
        guard var components = URLComponents(string: address),
            let scheme = components.scheme?.lowercased(),
            ["http", "https"].contains(scheme), components.host?.isEmpty == false,
            components.user == nil, components.password == nil,
            components.port.map({ (1...65535).contains($0) }) ?? true,
            let initial = components.url
        else { throw CLIError.usage("Expected an HTTP(S) URL without user information.") }
        components.scheme = scheme
        guard scheme == "https" || !options.has("cert") else {
            throw CLIError.usage("Client certificates require HTTPS.")
        }
        components.fragment = nil
        if !options.has("path-as-is") {
            components.percentEncodedPath = Self.normalizedPath(components.percentEncodedPath)
        }
        url = initial
        method = explicit ?? "GET"
        authType = options.value("auth-type") ?? "basic"
        var form: [TerminalBody.Part] = []
        var json: [String] = []
        var queryNames = [String]()
        var queryValues = [String: [String]]()
        let isForm = options.has("form") || options.has("multipart")
        let rawType =
            isForm ? "application/x-www-form-urlencoded; charset=utf-8" : "application/json"
        var bytes = 0
        if let raw = options.value("raw") {
            body.data = Data(raw.utf8)
            body.contentType = rawType
        }
        for item in words {
            try Task.checkCancellation()
            // Never treat the intended destination as a header after a malformed verb.
            guard !CommandImporter.hasURLScheme(item) else {
                throw CLIError.usage("Expected one destination URL. Check the method and URL.")
            }
            let (rawKey, separator, rawValue) = try Self.split(item)
            let key = Self.unescape(rawKey)
            var value = separator == "@" ? rawValue : Self.unescape(rawValue)
            if separator.hasSuffix("@") && separator != "@" {
                guard let text = String(data: try TerminalBody.file(value), encoding: .utf8)
                else {
                    throw CLIError.usage("A field file must contain UTF-8 text.")
                }
                value = CommandImporter.httpieFileValue(text, separator: separator)
            }
            bytes += key.utf8.count + value.utf8.count
            guard bytes <= 32 * 1024 * 1024 else { throw UploadError.tooLarge }
            switch separator {
            case ":", ":@", ";":
                value = value.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
                let lower = key.lowercased()
                guard HTTPEncoding.isHeaderName(key),
                    !["content-length", "transfer-encoding", "proxy-authorization"].contains(lower)
                else { throw CLIError.usage("Invalid or transport-owned request header.") }
                if separator == ":" && value.isEmpty {
                    fields.removeAll { $0.name.lowercased() == lower }
                    unset.insert(lower)
                } else {
                    try put(key, value)
                }
            case "==", "==@":
                let name = HTTPEncoding.formComponent(key)
                if queryValues[name] == nil { queryNames.append(name) }
                queryValues[name, default: []].append(HTTPEncoding.formComponent(value))
            case "@":
                let part = try TerminalBody.part(key, value)
                bytes += part.value.count
                guard bytes <= 32 * 1024 * 1024 else { throw UploadError.tooLarge }
                if key.isEmpty {
                    guard !body.exists else { throw CLIError.usage("Choose one body source.") }
                    body.data = part.value
                    body.contentType = part.mime
                } else {
                    form.append(part)
                }
            default:
                if isForm {
                    guard !separator.hasPrefix(":") else {
                        throw CLIError.usage("Forms require string fields.")
                    }
                    form.append(.init(name: key, value: Data(value.utf8)))
                } else {
                    json.append(
                        Self.unescape(rawKey, jsonKey: true)
                            + (separator.hasPrefix(":") ? ":=" : "=") + value)
                }
            }
        }
        if !queryNames.isEmpty {
            let fields = queryNames.flatMap { name in
                (queryValues[name] ?? []).map { name + "=" + $0 }
            }
            let original = components.percentEncodedQuery.flatMap { $0.isEmpty ? nil : $0 }
            components.percentEncodedQuery = ((original.map { [$0] } ?? []) + fields).joined(
                separator: "&")
        }
        guard let composed = components.url else { throw CLIError.usage("Invalid URL.") }
        url = composed
        if !options.has("ignore-stdin") && isatty(STDIN_FILENO) == 0 {
            var info = stat()
            let pipe = fstat(STDIN_FILENO, &info) == 0 && (info.st_mode & S_IFMT) == S_IFIFO
            if pipe && options.has("chunked") && !options.has("offline") && !options.has("compress")
                && !body.exists && form.isEmpty && json.isEmpty
            {
                body.streaming = true
                body.contentType = rawType
            } else {
                let stdin = try await TerminalBody.stdin(options)
                if !stdin.isEmpty {
                    guard !body.exists else {
                        throw CLIError.usage("Cannot combine stdin with another body.")
                    }
                    body.data = stdin
                    body.contentType = rawType
                }
            }
        }
        guard [body.exists, !json.isEmpty, !form.isEmpty].filter({ $0 }).count <= 1 else {
            throw CLIError.usage("Choose one body source. Use --form to mix text and files.")
        }
        if !json.isEmpty {
            body.data = Data(try JSONRequestFields.body(json, preserveOrder: true).utf8)
            body.contentType = "application/json"
        } else if !form.isEmpty {
            try body.setForm(form, options: options)
        }
        if explicit == nil && body.exists { method = "POST" }
        if body.exists && options.has("compress") {
            guard header("Content-Encoding") == nil else {
                throw CLIError.usage("Compression owns Content-Encoding.")
            }
            try body.compress(force: options.count("compress") > 1)
            if body.deflated { try put("Content-Encoding", "deflate") }
        }
        if let mime = body.contentType {
            try put("Content-Type", mime, defaultOnly: true)
            if options.has("chunked") {
                try put("Transfer-Encoding", "chunked")
            } else {
                try put("Content-Length", String(body.data.count))
            }
        }
        try put(
            "Accept",
            body.contentType == "application/json" || options.has("json")
                ? "application/json, */*;q=0.5" : "*/*", defaultOnly: true)
        try put("User-Agent", "Rill/" + RillVersion.number, defaultOnly: true)
        if options.has("offline") {
            try put("Accept-Encoding", "gzip, deflate", defaultOnly: true)
            try put("Connection", "keep-alive", defaultOnly: true)
        }
        try put("Host", Self.authority(url), defaultOnly: true)
        if let auth = options.value("auth") {
            guard !auth.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw TerminalFailure.invalidOption("Supply credentials with --auth.")
            }
            guard header("Authorization") == nil else {
                throw CLIError.usage("Choose one source for Authorization.")
            }
            if authType == "bearer" {
                try put("Authorization", "Bearer " + auth)
            } else {
                let pair = auth.contains(":") ? auth : auth + ":" + (try Self.prompt("Password: "))
                if authType == "digest" {
                    credentials = pair
                } else {
                    try put("Authorization", "Basic " + Data(pair.utf8).base64EncodedString())
                }
            }
        }
    }

    var startLine: String {
        let path = url.path(percentEncoded: true)
        return method + " " + (path.isEmpty ? "/" : path)
            + (url.query(percentEncoded: true).map { "?" + $0 } ?? "") + " HTTP/1.1"
    }
}
