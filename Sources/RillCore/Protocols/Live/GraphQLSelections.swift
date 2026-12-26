import Foundation

/// A response key can be repeated in separate fragments. Its response shape must still
/// agree, even across mutually exclusive branches. Compare the fields after expansion
/// without materializing a tree of every possible spread combination.
struct GraphQLSelections {
    struct Field {
        let site: Int
        let line: Int
        let parent: String
        let name: String
        let key: String
        let arguments: Data
        let type: String
        let children: GraphQLSelections
    }
    var fields: [Field] = []
    var spreads: [String] = []
    var conditional = false
    mutating func include(_ other: Self) {
        fields += other.fields
        spreads += other.spreads
        conditional = conditional || other.conditional
    }

    /// Token boundaries matter (e.g. [1 23] and [12 3]). Input objects and field
    /// arguments are unordered, but list elements must stay in their original order.
    static func signature(_ tokens: ArraySlice<GraphQLToken>) -> Data {
        var cursor = tokens.startIndex
        func item() -> Data {
            let token = tokens[cursor].text
            cursor += 1
            switch token {
            case "(", "{":
                let end = token == "(" ? ")" : "}"
                var entries: [(String, Data)] = []
                while tokens[cursor].text != end {
                    let name = tokens[cursor].text
                    cursor += 2
                    entries.append((name, item()))
                }
                cursor += 1
                var result = Data(token.utf8)
                for (key, value) in entries.sorted(by: { $0.0 < $1.0 }) {
                    result += Data(key.utf8)
                    result.append(58)
                    result += value
                }
                result += Data(end.utf8)
                return result
            case "[":
                var result = Data([91])
                while tokens[cursor].text != "]" { result += item() }
                cursor += 1
                result.append(93)
                return result
            case "$":
                return Data([36]) + item()
            default:
                let literal = token.hasPrefix("\"") ? GraphQLToken.stringValue(token) : nil
                let text = literal.map { "\"" + $0 } ?? token
                return Data("\(text.utf8.count):\(text)".utf8)
            }
        }
        return tokens.isEmpty ? Data() : item()
    }

    func validate(
        _ parser: GraphQLDocument, fragments: [String: Self], subscription: Bool, line: Int
    ) throws {
        func expanded(_ set: Self) throws -> Self {
            var merged = set
            var seen = Set<String>()
            var pending = set.spreads
            while let name = pending.popLast() {
                try parser.spend()
                if seen.insert(name).inserted, let fragment = fragments[name] {
                    try parser.spend(fragment.fields.count + fragment.spreads.count)
                    merged.include(fragment)
                    pending += fragment.spreads
                }
            }
            return merged
        }
        func sameShape(_ a: String, _ b: String) -> Bool {
            if a == b || a.isEmpty || b.isEmpty { return true }
            guard a.hasSuffix("!") == b.hasSuffix("!") else { return false }
            let left = GraphQLSchema.element(a)
            let right = GraphQLSchema.element(b)
            if let left, let right { return sameShape(left, right) }
            return left == nil && right == nil
                && parser.schema?.types[GraphQLSchema.base(a)]?.composite == true
                && parser.schema?.types[GraphQLSchema.base(b)]?.composite == true
        }
        struct Pair: Hashable {
            let first: Int
            let second: Int
            let exclusive: Bool
        }
        var compared = Set<Pair>()
        func compare(_ a: Field, _ b: Field, exclusive: Bool, depth: Int) throws {
            try parser.spend()
            guard a.site != b.site,
                compared.insert(
                    Pair(
                        first: min(a.site, b.site), second: max(a.site, b.site),
                        exclusive: exclusive)
                ).inserted
            else { return }
            guard depth < 64 else { throw WorkflowError.limit }
            let disjoint =
                exclusive
                || (a.parent != b.parent && parser.schema?.types[a.parent]?.kind == "OBJECT"
                    && parser.schema?.types[b.parent]?.kind == "OBJECT")
            guard sameShape(a.type, b.type),
                disjoint || (a.name == b.name && a.arguments == b.arguments)
            else {
                parser.issue(
                    "Conflicting fields for response key \(a.key) (also line \(a.line)). Use distinct aliases.",
                    b.line)
                return
            }
            let left = try expanded(a.children)
            let right = try expanded(b.children)
            try parser.spend(left.fields.count + right.fields.count)
            let grouped = Dictionary(grouping: right.fields, by: \.key)
            for field in left.fields {
                for other in grouped[field.key] ?? [] {
                    try compare(field, other, exclusive: disjoint, depth: depth + 1)
                }
            }
        }
        var checked = Set<Int>()
        func walk(_ set: Self, depth: Int) throws {
            guard depth < 64 else { throw WorkflowError.limit }
            let all = try expanded(set)
            try parser.spend(all.fields.count)
            let groups = Dictionary(grouping: all.fields, by: \.key)
            if depth == 0 && subscription {
                if groups.count != 1 || all.fields.contains(where: { $0.name.hasPrefix("__") })
                    || all.conditional
                {
                    parser.issue(
                        "A subscription requires exactly one non-introspection root field without @skip or @include.",
                        line)
                }
            }
            for fields in groups.values {
                for (index, field) in fields.enumerated() {
                    if checked.insert(field.site).inserted
                        && (!field.children.fields.isEmpty || !field.children.spreads.isEmpty)
                    {
                        try walk(field.children, depth: depth + 1)
                    }
                    for other in fields[..<index] {
                        try compare(other, field, exclusive: false, depth: depth + 1)
                    }
                }
            }
        }
        try walk(self, depth: 0)
    }
}
