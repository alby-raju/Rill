import Foundation

/// Introspection exposes a scalar's specification URL, never the server's coercion
/// function. No URL is fetched. Unrecognized types stay opaque unless explicitly bound.
public enum GraphQLScalarRule: String, CaseIterable, Sendable {
    case server = "Server-defined"
    case string = "String"
    case boolean = "Boolean"
    case number = "Finite number"
    case integer = "Integer"
    case uuid = "UUID"
    case dateTime = "RFC 3339 timestamp"
    case url = "Absolute URL"
    case object = "Object"
    case array = "Array"

    static func suggested(_ url: String?) -> Self {
        switch url?.lowercased() {
        case "https://www.rfc-editor.org/rfc/rfc4122", "https://www.rfc-editor.org/rfc/rfc9562",
            "https://tools.ietf.org/html/rfc4122", "https://datatracker.ietf.org/doc/html/rfc4122":
            .uuid
        case "https://www.rfc-editor.org/rfc/rfc3339",
            "https://datatracker.ietf.org/doc/html/rfc3339",
            "https://scalars.graphql.org/andimarek/date-time.html":
            .dateTime
        default: .server
        }
    }
    func accepts(_ value: JSONValue) -> Bool {
        switch self {
        case .server: return true
        case .string: return value.string != nil
        case .boolean: return value.bool != nil
        case .number:
            guard case .number(let n) = value else { return false }
            return Double(n)?.isFinite == true
        case .integer:
            guard case .number(let n) = value else { return false }
            return !n.contains(where: { ".eE".contains($0) })
        case .uuid:
            return value.string.flatMap { UUID(uuidString: $0) } != nil
        case .dateTime:
            guard let text = value.string, text.utf8.count <= 64,
                text.range(
                    of:
                        #"^[0-9]{4}-[0-9]{2}-[0-9]{2}[Tt][0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?([Zz]|[+-][0-9]{2}:[0-9]{2})$"#,
                    options: .regularExpression) != nil
            else { return false }
            let parser = ISO8601DateFormatter()
            if text.contains(".") { parser.formatOptions.insert(.withFractionalSeconds) }
            return parser.date(from: text.uppercased()) != nil
        case .url:
            guard let text = value.string,
                let url = URL(string: text, encodingInvalidCharacters: false)
            else { return false }
            return url.scheme != nil && url.host?.isEmpty == false
        case .object:
            if case .object = value { return true }
            return false
        case .array: return value.array != nil
        }
    }

    func accepts(_ token: GraphQLToken) -> Bool {
        if self == .server { return true }
        if token.kind == .string, let text = GraphQLToken.stringValue(token.text) {
            return accepts(.string(Data(text.utf8)))
        }
        guard
            let value = try? JSONValueParser(Data(token.text.utf8), preserveNumberSpelling: true)
                .parse()
        else { return false }
        return accepts(value)
    }
}

extension GraphQLSchema {
    public var customScalars: [String] {
        types.compactMap { key, type in
            type.kind == "SCALAR" && !["Boolean", "Int", "String", "Float", "ID"].contains(key)
                ? key : nil
        }.sorted()
    }
    public func scalarSpecification(_ name: String) -> String? { types[name]?.specification }
    public func scalarRule(_ name: String) -> GraphQLScalarRule {
        scalarOverrides[name] ?? GraphQLScalarRule.suggested(types[name]?.specification)
    }
    public mutating func setScalarRule(_ rule: GraphQLScalarRule, for name: String) {
        guard types[name]?.kind == "SCALAR" else { return }
        scalarOverrides[name] = rule
    }
}
