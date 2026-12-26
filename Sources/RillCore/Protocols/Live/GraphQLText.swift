import Foundation

public struct GraphQLDiagnostic: LocalizedError, Equatable, Sendable {
    public let line: Int
    public let message: String
    public var errorDescription: String? { "Line \(line) · \(message)" }
}

struct GraphQLToken {
    enum Kind { case name, number, string, punctuation, comment, end }
    let text: String
    let kind: Kind
    let line: Int
    var offset: Int = 0

    static func read(_ source: String) throws -> [Self] {
        guard source.utf8.count <= 1024 * 1024 else { throw WorkflowError.limit }
        let bytes = Array(source.utf8)
        var tokens = [Self]()
        var i = 0
        var line = 1
        func at(_ offset: Int = 0) -> UInt8 { i + offset < bytes.count ? bytes[i + offset] : 0 }
        func quotes() -> Bool { at() == 34 && at(1) == 34 && at(2) == 34 }
        func digit() -> Bool { (48...57).contains(at()) }
        func letter() -> Bool {
            (65...90).contains(at()) || (97...122).contains(at()) || at() == 95
        }
        func skipLine() {
            if at() == 13 && at(1) == 10 { i += 1 }
            line += 1
            i += 1
        }
        while i < bytes.count {
            if i % 1024 == 0 { try Task.checkCancellation() }
            guard tokens.count < 32_768 else { throw WorkflowError.limit }
            let start = i
            let startLine = line
            let kind: Kind
            switch at() {
            case 9, 32, 44:
                i += 1
                continue
            case 10, 13:
                skipLine()
                continue
            case 239 where at(1) == 187 && at(2) == 191:
                i += 3
                continue
            case 35:
                kind = .comment
                while i < bytes.count && at() != 10 && at() != 13 { i += 1 }
            case 34:
                kind = .string
                let block = quotes()
                i += block ? 3 : 1
                var closed = false
                while i < bytes.count {
                    if block && quotes() {
                        i += 3
                        closed = true
                        break
                    }
                    if !block && at() == 34 {
                        i += 1
                        closed = true
                        break
                    }
                    if at() == 10 || at() == 13 {
                        if !block { break }
                        skipLine()
                    } else if at() == 92 && i + 1 < bytes.count {
                        i += 1
                        if block {
                            if quotes() { i += 3 }
                        } else {
                            i += 1
                        }
                    } else {
                        i += 1
                    }
                }
                guard closed,
                    block
                        || (try? JSONDecoder().decode(
                            String.self, from: Data(bytes[start..<i]))) != nil
                else {
                    throw GraphQLDiagnostic(
                        line: startLine, message: "Invalid or unfinished string.")
                }
            case 46 where at(1) == 46 && at(2) == 46:
                kind = .punctuation
                i += 3
            case 33, 36, 38, 40, 41, 58, 61, 64, 91, 93, 123, 124, 125:
                kind = .punctuation
                i += 1
            case 45, 48...57:
                kind = .number
                while digit() || [45, 43, 46, 69, 101].contains(at()) { i += 1 }
                guard !letter(), i - start <= 512,
                    let number = try? JSONValueParser(
                        Data(bytes[start..<i])
                    ).parse(), case .number = number
                else {
                    throw GraphQLDiagnostic(line: line, message: "Invalid number.")
                }
            default:
                guard letter() else {
                    throw GraphQLDiagnostic(line: line, message: "Unexpected character.")
                }
                kind = .name
                while letter() || digit() { i += 1 }
                guard i - start <= 256 else { throw WorkflowError.limit }
            }
            tokens.append(
                Self(
                    text: String(decoding: bytes[start..<i], as: UTF8.self),
                    kind: kind, line: startLine, offset: start))
        }
        return tokens
    }
}

extension GraphQL {
    /// Targets without operationName support need just one operation and its dependencies.
    public static func singleOperation(_ configuration: GraphQLConfiguration) throws -> String {
        try validate(configuration)
        let parser = try GraphQLDocument(
            tokens: GraphQLToken.read(configuration.query),
            selected: configuration.operationName)
        try parser.parse()
        return try parser.selection(in: configuration.query)
    }

    /// Validate executable documents locally. Never look up credentials or send a request.
    public static func check(_ configuration: GraphQLConfiguration, schema: GraphQLSchema? = nil)
        throws -> [GraphQLDiagnostic]
    {
        try validateStorage(configuration)
        let tokens = try GraphQLToken.read(configuration.query)
        let variables = try? JSONValueParser(
            Data(configuration.variables.utf8),
            preserveNumberSpelling: true
        ).parse()
        guard case .object(let object) = variables else {
            throw GraphQLDiagnostic(line: 1, message: "Variables must be a JSON object.")
        }
        let parser = GraphQLDocument(
            tokens: tokens, schema: schema, selected: configuration.operationName, variables: object
        )
        do { try parser.parse() } catch let issue as GraphQLDiagnostic {
            return parser.issues + [issue]
        }
        return parser.issues
    }

    /// Only selection sets break lines. Input objects, lists and default arguments are values.
    /// Reuse original literal tokens so that escapes, comments and block-string contents survive.
    public static func formatted(_ source: String) throws -> String {
        let tokens = try GraphQLToken.read(source)
        let parser = GraphQLDocument(tokens: tokens)
        try parser.parse()
        var lines: [String] = []
        var indent = 0
        var line = ""
        var index = 0
        var last = ""
        func flush() {
            if !line.isEmpty { lines.append(String(repeating: "  ", count: indent) + line) }
            line = ""
        }
        for token in tokens {
            try Task.checkCancellation()
            let word = token.text
            if token.kind == .comment {
                flush()
                line = word
                flush()
                continue
            }
            if parser.definitions.contains(index), !lines.isEmpty {
                flush()
                if last == "}" { lines.append("") }
            }
            if parser.lineStarts.contains(index) { flush() }
            if parser.selections.contains(index), word == "}" {
                flush()
                indent -= 1
            }
            if !line.isEmpty {
                if parser.commas.contains(index) {
                    line += ", "
                } else if !["$", "@", "(", "[", "{"].contains(last),
                    ![")", "]", "}", ":", "!", "("].contains(word)
                {
                    line += " "
                }
            }
            line += word
            if parser.selections.contains(index) {
                flush()
                if word == "{" { indent += 1 }
            }
            last = word
            index += 1
        }
        flush()
        let result = lines.joined(separator: "\n")
        guard result.utf8.count <= 1024 * 1024 else { throw WorkflowError.limit }
        return result
    }
}
