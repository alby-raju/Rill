import Foundation

extension CommandImport {
    public var reviewText: String {
        var copy = request
        copy.credential = ""
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(copy) else { return "Could not preview request" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// The command is untrusted. A missing input must go through explicit user selection.
/// The supplied path is a display hint and is never used as a filesystem location.
public struct CommandFileInput: LocalizedError, Hashable, Sendable {
    public let argument: Int
    public let filename: String
    public let purpose: String
    public var errorDescription: String? {
        "Choose a local UTF-8 file for \(purpose) (\(filename)). Its contents will become saved request data."
    }
}

struct CommandFileInputs {
    let selections: [CommandFileInput: Data]
    var used = Set<CommandFileInput>()
    var available = 8 * 1024 * 1024

    mutating func text(_ path: String, at index: Int, for purpose: String) throws -> String {
        guard !path.isEmpty, path != "-", path.utf8.count <= 4096, used.count < 16 else {
            throw CommandError.unsupported("stdin or excessive text file inputs")
        }
        let name = path.split(separator: "/").last.map(String.init) ?? "file"
        let input = CommandFileInput(argument: index, filename: name, purpose: purpose)
        guard let data = selections[input] else { throw input }
        guard data.count <= 1024 * 1024, data.count <= available,
            let text = String(data: data, encoding: .utf8), !text.contains("\0")
        else { throw CommandError.unsupported("non-UTF-8, NUL or oversized file data") }
        used.insert(input)
        available -= data.count
        return text
    }

    // File contents are literal request data. Do not resolve a pasted secret
    // reference from a user-selected file through the template engine.
    static func literal(_ text: String) -> String {
        let regex = VariableExpansion.template
        var result = ""
        var start = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range(at: 1), in: text) else { continue }
            result += text[start..<range.lowerBound]
            result += String(repeating: "\\", count: 2 * match.range(at: 1).length + 1)
            start = range.upperBound
        }
        result += text[start...]
        return result
    }
}

extension CommandImporter {
    package static func hasURLScheme(_ word: String) -> Bool {
        word.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*://"#, options: .regularExpression) != nil
    }

    /// Recognize extension verbs in either case, without consuming a bare
    /// local hostname followed by a request item as a method and destination.
    package static func httpieMethod(_ word: String, before next: String) -> HTTPMethod? {
        guard !word.contains("."), word.contains(where: \.isLetter),
            HTTPMethod(rawValue: word) != nil
        else { return nil }
        let verb = word.uppercased()
        if !HTTPMethod.allCases.contains(where: { $0.rawValue == verb }),
            !hasURLScheme(next), !next.hasPrefix(":"), !next.hasPrefix("-")
        {
            let host = next.prefix { !"/?#".contains($0) }
            if host.contains("=") { return verb == "LOCALHOST" ? nil : HTTPMethod(rawValue: verb) }
            if host.contains("@") || host.hasSuffix(";") { return nil }
            // localhost X-Count:1 is a local request with a header. Otherwise
            // a malformed port must reach URL validation, never become a
            // header on a request sent to the verb as a host.
            if verb == "LOCALHOST", host.contains(":") { return nil }
        }
        return HTTPMethod(rawValue: verb)
    }

    package static func httpieFileValue(_ text: String, separator: String) -> String {
        switch separator {
        case ":@": return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case "==@":
            var bytes = text.utf8[...]
            while bytes.last == 10 { bytes.removeLast() }
            return String(decoding: bytes, as: UTF8.self)
        default: return text
        }
    }

    /// Resolve direct URL-bar shorthand before persisting or sending a draft.
    /// Preserve an explicit scheme and a leading template that can supply it.
    public static func desktopAddress(_ input: String, defaultScheme: String) throws -> String {
        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, !source.hasPrefix("{{"),
            source.hasPrefix("://") || !source.contains("://")
        else {
            return source
        }
        guard !source.hasPrefix("/"), !source.hasPrefix("?"), !source.hasPrefix("#"),
            !source.contains(where: { $0.isWhitespace })
        else { throw CommandError.invalidRequest }
        let result = try address(source, scheme: defaultScheme)
        guard let url = URLComponents(string: result), url.host?.isEmpty == false,
            url.user == nil, url.password == nil, url.port.map({ (1...65535).contains($0) }) ?? true
        else { throw CommandError.invalidRequest }
        return result
    }
    package static func address(_ source: String, scheme: String) throws -> String {
        guard !source.isEmpty, ["http", "https"].contains(scheme) else {
            throw CommandError.invalidRequest
        }
        if source.hasPrefix("://") {
            let target = source.dropFirst(3)
            guard !target.isEmpty, !target.hasPrefix("://") else {
                throw CommandError.invalidRequest
            }
            if target.hasPrefix(":") {
                return try address(String(target), scheme: scheme)
            }
            return scheme + source
        }
        if source.hasPrefix(":") {
            let suffix = source.dropFirst()
            let port = suffix.prefix { !"/?#".contains($0) }
            if !port.isEmpty {
                guard port.utf8.allSatisfy({ (48...57).contains($0) }),
                    let number = Int(port), (1...65535).contains(number)
                else {
                    throw CommandError.invalidRequest
                }
            }
            let path = suffix.dropFirst(port.count)
            let authority = port.isEmpty ? "localhost" : "localhost:\(port)"
            return "\(scheme)://\(authority)\(path.hasPrefix("/") ? "" : "/")\(path)"
        }
        if hasURLScheme(source) { return source }
        // A bare token followed by a field can be an omitted URL after
        // an extension method. Do not route that request to either token.
        guard !source.prefix(while: { !"/?#".contains($0) }).contains("=") else {
            throw CommandError.invalidRequest
        }
        if source.range(of: #"(?i)^https?:"#, options: .regularExpression) != nil {
            throw CommandError.invalidRequest
        }
        return "\(scheme)://\(source)"
    }

    static func requestItem(_ text: String) throws -> (String, String, String, String) {
        var escaped = false
        var name = ""
        for i in text.indices {
            let character = text[i]
            if escaped {
                escaped = false
                name.append(character)
            } else if character == "\\" {
                escaped = true
            } else if let separator = [":=@", "==@", ":=", "==", "=@", ":@", "=", "@", ":"].first(
                where: { text[i...].hasPrefix($0) })
            {
                return (
                    name, separator, String(text[i...].dropFirst(separator.count)),
                    String(text[..<i])
                )
            } else {
                name.append(character)
            }
        }
        throw CommandError.unsupported("HTTPie item")
    }
}
