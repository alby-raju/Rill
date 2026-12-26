import Foundation

/// Keep the introspection type graph instead of flattening every field into one completion list.
public struct GraphQLSchema: Sendable {
    struct Input: Sendable {
        let type: String
        let hasDefault: Bool
        var strictVariable = false
        var required: Bool { type.hasSuffix("!") && !hasDefault }
    }
    struct Field: Sendable {
        var type: String
        var arguments: [String: Input] = [:]
    }
    struct Directive: Sendable {
        let locations: Set<String>
        let arguments: [String: Input]
        let repeatable: Bool
    }
    static let standardDirectives: [String: Directive] = {
        let rule = Directive(
            locations: ["FIELD", "FRAGMENT_SPREAD", "INLINE_FRAGMENT"],
            arguments: ["if": Input(type: "Boolean!", hasDefault: false)], repeatable: false)
        return ["skip": rule, "include": rule]
    }()
    var scalarOverrides: [String: GraphQLScalarRule] = [:]
    let directives: [String: Directive]
    struct TypeInfo: Sendable {
        var kind: String
        var fields: [String: Field] = [:]
        var inputs: [String: Input] = [:]
        var values: Set<String> = []
        var possible: Set<String> = []
        var specification: String?
        var oneOf = false
        var composite: Bool { ["OBJECT", "INTERFACE", "UNION"].contains(kind) }
    }
    let roots: [String: String]
    let types: [String: TypeInfo]
    public let names: [String]
    public var typeCount: Int { types.count }

    static func base(_ ref: String) -> String { ref.filter { !"[]!".contains($0) } }
    static func nullable(_ ref: String) -> String {
        ref.hasSuffix("!") ? String(ref.dropLast()) : ref
    }
    static func element(_ ref: String) -> String? {
        let name = nullable(ref)
        return name.hasPrefix("[") ? String(name.dropFirst().dropLast()) : nil
    }
    public init(_ data: Data) throws {
        let root = try JSONValueParser(data).parse()
        guard let schema = root["data"]?["__schema"] ?? root["__schema"],
            let entries = schema["types"]?.array, (1...10_000).contains(entries.count)
        else { throw GraphQLError.unavailableSchema }
        var names = Set<String>()
        var types = [String: TypeInfo]()
        func name(_ object: JSONValue) throws -> String {
            guard let key = object["name"]?.string, GraphQL.isName(key)
            else { throw GraphQLError.unavailableSchema }
            names.insert(key)
            guard names.count <= 20_000 else { throw WorkflowError.limit }
            return key
        }
        func reference(_ object: JSONValue?, depth: Int = 0) throws -> String {
            guard depth < 16 else { throw WorkflowError.limit }
            // Some older offline snapshots only supplied names. Keep those browsable.
            guard let object else { return "" }
            switch object["kind"]?.string {
            case "NON_NULL", "LIST":
                let nested = try reference(object["ofType"], depth: depth + 1)
                guard !nested.isEmpty else { return "" }
                return object["kind"]?.string == "NON_NULL" ? nested + "!" : "[\(nested)]"
            default: return try name(object)
            }
        }
        func inputs(_ objects: [JSONValue]?) throws -> [String: Input] {
            var result: [String: Input] = [:]
            for object in objects ?? [] {
                let key = try name(object)
                guard result[key] == nil else { throw GraphQLError.unavailableSchema }
                result[key] = try Input(
                    type: reference(object["type"]),
                    hasDefault: object["defaultValue"]?.string != nil)
            }
            return result
        }
        for type in entries {
            try Task.checkCancellation()
            let key = try name(type)
            guard types[key] == nil else { throw GraphQLError.unavailableSchema }
            var entry = TypeInfo(kind: type["kind"]?.string ?? "OBJECT")
            for field in type["fields"]?.array ?? [] {
                let fieldName = try name(field)
                guard entry.fields[fieldName] == nil else { throw GraphQLError.unavailableSchema }
                entry.fields[fieldName] = try Field(
                    type: reference(field["type"]), arguments: inputs(field["args"]?.array))
            }
            if let url = type["specifiedByURL"]?.string, url.utf8.count <= 8192 {
                entry.specification = url
            }
            entry.oneOf = type["isOneOf"]?.bool == true
            entry.inputs = try inputs(type["inputFields"]?.array)
            entry.values = try Set((type["enumValues"]?.array ?? []).map(name))
            entry.possible = try Set((type["possibleTypes"]?.array ?? []).map(name))
            types[key] = entry
        }
        var roots = [String: String]()
        for op in ["query", "mutation", "subscription"] {
            let conventional = op.capitalized
            if let key = schema[op + "Type"]?["name"]?.string {
                roots[op] = key
            } else if schema[op + "Type"] == nil, types[conventional] != nil {
                roots[op] = conventional
            }
        }
        var rules = Self.standardDirectives
        var seen = Set<String>()
        for directive in schema["directives"]?.array ?? [] {
            let key = try name(directive)
            guard seen.insert(key).inserted, let locations = directive["locations"]?.array else {
                throw GraphQLError.unavailableSchema
            }
            rules[key] = try Directive(
                locations: Set(locations.compactMap(\.string)),
                arguments: inputs(directive["args"]?.array),
                repeatable: directive["isRepeatable"]?.bool == true)
        }
        self.directives = rules
        self.names = names.sorted()
        self.roots = roots
        self.types = types
    }

    public func completions(prefix: String) -> [String] {
        Array(names.lazy.filter { $0.hasPrefix(prefix) }.prefix(100))
    }

    /// Input ends just before the partial word at the caret, even in an unfinished document.
    public func completions(before: String, prefix: String, after: String = "") -> [String] {
        guard before.utf8.count <= 128 * 1024, let tokens = try? GraphQLToken.read(before),
            tokens.last?.kind != .comment
                || before.utf8.dropFirst(tokens.last?.offset ?? 0).contains(where: {
                    $0 == 10 || $0 == 13
                })
        else { return [] }
        let parser = GraphQLDocument(tokens: tokens, schema: self, cursor: true)
        if before.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("..."),
            after.utf8.count <= 128 * 1024,
            let tail = try? GraphQLToken.read(after).filter({ $0.kind != .comment })
        {
            for i in tail.indices
            where i + 3 < tail.count && tail[i].text == "fragment"
                && tail[i + 1].kind == .name && tail[i + 2].text == "on"
                && tail[i + 3].kind == .name
            {
                parser.laterFragments[tail[i + 1].text] = tail[i + 3].text
            }
        }
        try? parser.parse()
        return parser.suggestions.filter { $0.hasPrefix(prefix) }.sorted().prefix(100).map { $0 }
    }
}
