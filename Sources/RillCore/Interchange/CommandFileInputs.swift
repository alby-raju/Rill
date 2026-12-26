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
    /// Resolve direct URL-bar shorthand before persisting or sending a draft.
    /// Preserve an explicit scheme and a leading template that can supply it.
    public static func desktopAddress(_ input: String, defaultScheme: String) throws -> String {
        let source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, !source.hasPrefix("{{"), !source.contains("://") else {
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
    static func address(_ source: String, scheme: String) throws -> String {
        guard !source.isEmpty, ["http", "https"].contains(scheme) else {
            throw CommandError.invalidRequest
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
        if source.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*://"#, options: .regularExpression) != nil {
            return source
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
