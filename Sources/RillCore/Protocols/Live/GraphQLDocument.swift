import Foundation

/// A bounded recursive-descent parser for executable GraphQL. Parsing the document up to
/// the cursor uses the very same parent types and value positions as diagnostics.
final class GraphQLDocument {
    typealias Input = GraphQLSchema.Input
    private let tokens: [GraphQLToken]
    let schema: GraphQLSchema?
    private let cursor: Bool
    private let selected: String
    private let variables: [JSONKey: JSONValue]
    private static let builtins = Set(["Int", "Float", "String", "Boolean", "ID"])
    private struct Operation {
        var name: String
        var variables: [String: Input]
        var line: Int
    }
    private struct Scope {
        var spreads: [(name: String, from: String, line: Int)] = []
        var references: [(name: String, input: Input?, line: Int)] = []
    }
    private var spans: [(name: String, fragment: Bool, start: Int)] = []
    private var operations: [(Operation, Scope)] = []
    private var fragments: [String: (type: String, scope: Scope)] = [:]
    private var scope = Scope()
    private var declared: [String: Input] = [:]
    var issues: [GraphQLDiagnostic] = []
    var suggestions = Set<String>()
    var selections = Set<Int>()
    var definitions = Set<Int>()
    var lineStarts = Set<Int>()
    var commas = Set<Int>()
    private var i = 0
    private var budget = 200_000
    var current: GraphQLToken { tokens[i] }
    private var word: String { current.text }

    init(
        tokens: [GraphQLToken], schema: GraphQLSchema? = nil, selected: String = "",
        variables: [JSONKey: JSONValue] = [:], cursor: Bool = false
    ) {
        self.tokens =
            tokens.filter { $0.kind != .comment }
            + [GraphQLToken(text: "", kind: .end, line: tokens.last?.line ?? 1)]
        self.schema = schema
        self.selected = selected
        self.variables = variables
        self.cursor = cursor
    }
    private func completion(_ choices: @autoclosure () -> Set<String>) throws {
        if cursor && current.kind == .end {
            suggestions = choices()
            throw GraphQLError.invalidInput
        }
    }
    func spend(_ amount: Int = 1) throws {
        budget -= amount
        guard budget >= 0 else { throw WorkflowError.limit }
        try Task.checkCancellation()
    }
    func issue(_ message: String, _ line: Int? = nil) {
        if issues.count < 30 && !cursor {
            issues.append(GraphQLDiagnostic(line: line ?? current.line, message: message))
        }
    }
    private func expected(_ text: String) -> GraphQLDiagnostic {
        GraphQLDiagnostic(line: current.line, message: "Expected \(text).")
    }
    private func take(_ text: String) -> Bool {
        guard word == text else { return false }
        i += 1
        return true
    }
    private func expect(_ text: String) throws {
        if !take(text) { throw expected("‘\(text)’") }
    }
    private func name() throws -> String {
        guard current.kind == .name else { throw expected("a name") }
        defer { i += 1 }
        return word
    }
    func parse() throws {
        var operationNames = Set<String>()
        repeat {
            try spend()
            scope = Scope()
            declared = [:]
            let start = i
            definitions.insert(i)
            try completion(["query", "mutation", "subscription", "fragment"])
            let line = current.line
            if take("fragment") {
                let id = try name()
                if id == "on" || fragments[id] != nil {
                    issue("Invalid or repeated fragment name.", line)
                }
                try expect("on")
                let type = try condition()
                try directives()
                try selectionSet(type, depth: 0)
                fragments[id] = (type, scope)
                spans.append((id, true, start))
            } else {
                var op = "query"
                var id = ""
                if word != "{" {
                    guard ["query", "mutation", "subscription"].contains(word) else {
                        throw expected("a query, mutation, subscription or fragment")
                    }
                    op = try name()
                    if current.kind == .name { id = try name() }
                    if take("(") { try declarations() }
                    try directives()
                }
                if !operationNames.insert(id).inserted { issue("Repeated operation name.", line) }
                let root = schema?.roots[op] ?? ""
                if let schema, schema.types[root] == nil {
                    issue("Schema has no \(op) root.", line)
                }
                try selectionSet(root, depth: 0)
                spans.append((id, false, start))
                operations.append((Operation(name: id, variables: declared, line: line), scope))
            }
        } while current.kind != .end
        if operations.isEmpty { issue("Add an operation.") }
        if operations.count > 1 && (selected.isEmpty || operationNames.contains("")) {
            issue("Multiple operations require distinct names and an operation selection.")
        }
        if !selected.isEmpty && !operationNames.contains(selected) {
            issue("Selected operation is missing.")
        }
        if !cursor { try checkReferences() }
    }
    func selection(in source: String) throws -> String {
        let candidates = operations.filter { selected.isEmpty || $0.0.name == selected }
        guard candidates.count == 1, let (operation, root) = candidates.first,
            Set(operations.map { $0.0.name }).count == operations.count,
            spans.count == operations.count + fragments.count
        else { throw GraphQLError.invalidInput }
        var needed = Set<String>()
        var pending = root.spreads.map(\.name)
        while let name = pending.popLast() {
            if needed.insert(name).inserted {
                guard let fragment = fragments[name] else { throw GraphQLError.invalidInput }
                pending += fragment.scope.spreads.map(\.name)
            }
        }
        if needed.count == fragments.count && operations.count == 1 { return source }
        let bytes = Array(source.utf8)
        var pieces: [String] = []
        for (index, span) in spans.enumerated() {
            guard span.fragment ? needed.contains(span.name) : span.name == operation.name else {
                continue
            }
            let start = tokens[span.start].offset
            let end = index + 1 < spans.count ? tokens[spans[index + 1].start].offset : bytes.count
            pieces.append(String(decoding: bytes[start..<end], as: UTF8.self))
        }
        return pieces.joined(separator: "\n")
    }
    private func declarations() throws {
        repeat {
            if !declared.isEmpty { commas.insert(i) }
            try expect("$")
            let id = try name()
            try expect(":")
            let type = try variableType(depth: 0)
            let hasDefault = take("=")
            if hasDefault {
                let before = scope.references.count
                try value(Input(type: type, hasDefault: false), depth: 0)
                if scope.references.count != before { issue("A default must be a literal.") }
            }
            if declared[id] != nil { issue("Repeated variable $\(id).") }
            declared[id] = Input(type: type, hasDefault: hasDefault)
            try directives()
        } while !take(")")
    }
    private func variableType(depth: Int) throws -> String {
        guard depth < 16 else { throw WorkflowError.limit }
        var type: String
        if take("[") {
            type = "[" + (try variableType(depth: depth + 1)) + "]"
            try expect("]")
        } else {
            try completion(
                Self.builtins.union(
                    schema?.types.compactMap {
                        ["SCALAR", "ENUM", "INPUT_OBJECT"].contains($0.value.kind) ? $0.key : nil
                    } ?? []))
            type = try name()
            if let schema, !Self.builtins.contains(type),
                !["SCALAR", "INPUT_OBJECT", "ENUM"].contains(schema.types[type]?.kind ?? "")
            {
                issue("Unknown or non-input variable type \(type).")
            }
        }
        if take("!") { type += "!" }
        return type
    }
    private func condition() throws -> String {
        try completion(Set(schema?.types.compactMap { $0.value.composite ? $0.key : nil } ?? []))
        let type = try name()
        if schema != nil && schema?.types[type]?.composite != true {
            issue("Invalid fragment type \(type).")
        }
        return type
    }
    private func overlap(_ parent: String, _ condition: String, line: Int) throws {
        guard let a = schema?.types[parent], let b = schema?.types[condition], parent != condition
        else { return }
        try spend(a.possible.count + b.possible.count)
        if a.kind != "OBJECT" && a.possible.isEmpty || b.kind != "OBJECT" && b.possible.isEmpty {
            return
        }
        if a.possible.isDisjoint(with: b.possible) && !a.possible.contains(condition)
            && !b.possible.contains(parent)
        {
            issue("Fragment on \(condition) cannot apply to \(parent).", line)
        }
    }
    private func selectionSet(_ type: String, depth: Int) throws {
        guard depth < 64 else { throw WorkflowError.limit }
        try expect("{")
        selections.insert(i - 1)
        let info = schema?.types[type]
        if word == "}" { throw expected("a selection") }
        while word != "}" {
            try spend()
            try completion(Set(info?.fields.keys.map { $0 } ?? []).union(["__typename"]))
            lineStarts.insert(i)
            let line = current.line
            if take("...") {
                try completion(Set(fragments.keys).union(["on"]))
                if current.kind == .name && word != "on" {
                    scope.spreads.append((try name(), type, line))
                    try directives()
                } else {
                    let target = try take("on") ? condition() : type
                    try overlap(type, target, line: line)
                    try directives()
                    try selectionSet(target, depth: depth + 1)
                }
                continue
            }
            var fieldName = try name()
            if take(":") {
                try completion(Set(info?.fields.keys.map { $0 } ?? []).union(["__typename"]))
                fieldName = try name()
            }
            var field = info?.fields[fieldName]
            if fieldName == "__typename" { field = GraphQLSchema.Field(type: "String!") }
            if type == schema?.roots["query"] {
                if fieldName == "__schema" { field = GraphQLSchema.Field(type: "__Schema!") }
                if fieldName == "__type" {
                    field = GraphQLSchema.Field(
                        type: "__Type",
                        arguments: ["name": Input(type: "String!", hasDefault: false)])
                }
            }
            if field == nil && info != nil { issue("Unknown field \(type).\(fieldName).", line) }
            try arguments(field?.arguments, line: line)
            try directives()
            let target = GraphQLSchema.base(field?.type ?? "")
            let composite = schema?.types[target]?.composite
            if word == "{" {
                if composite == false || Self.builtins.contains(target) {
                    issue("Field \(fieldName) cannot have a selection.", line)
                }
                try selectionSet(target, depth: depth + 1)
            } else if composite == true {
                issue("Field \(fieldName) requires a \(target) selection.", line)
            }
        }
        selections.insert(i)
        i += 1
    }
    private func directives() throws {
        while take("@") {
            try completion(["skip", "include"])
            let directive = try name()
            let inputs =
                ["skip", "include"].contains(directive)
                ? ["if": Input(type: "Boolean!", hasDefault: false)] : nil
            try arguments(inputs, line: current.line)
        }
    }
    private func arguments(_ inputs: [String: Input]?, line: Int) throws {
        if take("(") {
            if word == ")" { throw expected("an argument") }
            try pairs(inputs, ending: ")", depth: 0, line: line)
        } else {
            try required(inputs, supplied: [], line: line)
        }
    }
    func required(_ inputs: [String: Input]?, supplied: Set<String>, line: Int) throws {
        guard let inputs else { return }
        try spend(inputs.count)
        for (key, input) in inputs.sorted(by: { $0.key < $1.key })
        where input.required && !supplied.contains(key) {
            issue("Missing required input \(key) of type \(input.type).", line)
        }
    }
    private func pairs(_ inputs: [String: Input]?, ending: String, depth: Int, line: Int) throws {
        var supplied = Set<String>()
        while !take(ending) {
            if !supplied.isEmpty { commas.insert(i) }
            try completion(Set(inputs?.keys.map { $0 } ?? []).subtracting(supplied))
            let key = try name()
            if !supplied.insert(key).inserted { issue("Repeated input \(key).") }
            if inputs != nil && inputs?[key] == nil { issue("Unknown input \(key).") }
            try expect(":")
            try value(inputs?[key], depth: depth + 1)
        }
        try required(inputs, supplied: supplied, line: line)
    }
    private func value(_ input: Input?, depth: Int) throws {
        guard depth < 64 else { throw WorkflowError.limit }
        let type = input?.type ?? ""
        let base = GraphQLSchema.base(type)
        let info = schema?.types[base]
        try completion(info?.values ?? (base == "Boolean" ? ["true", "false"] : []))
        let line = current.line
        if take("$") {
            try completion(
                Set(declared.compactMap { Self.accepts($0.value, at: input) ? $0.key : nil }))
            scope.references.append((try name(), input, line))
        } else if take("null") {
            if type.hasSuffix("!") { issue("Null is invalid for \(type).", line) }
        } else if take("[") {
            let element = GraphQLSchema.element(type)
            if element == nil && !type.isEmpty { issue("A list is invalid for \(type).", line) }
            var first = true
            while !take("]") {
                if !first { commas.insert(i) }
                first = false
                try value(element.map { Input(type: $0, hasDefault: false) }, depth: depth + 1)
            }
        } else if take("{") {
            if !type.isEmpty && info?.kind != "INPUT_OBJECT" {
                issue("An object is invalid for \(type).", line)
            }
            try pairs(info?.inputs, ending: "}", depth: depth, line: line)
        } else {
            let token = current
            guard [.string, .number, .name].contains(token.kind) else {
                throw expected("an input value")
            }
            i += 1
            let valid: Bool
            switch base {
            case "Int": valid = Int32(token.text) != nil
            case "Float": valid = token.kind == .number && Double(token.text)?.isFinite == true
            case "String": valid = token.kind == .string
            case "ID":
                valid =
                    token.kind == .string
                    || (token.kind == .number
                        && !token.text.contains(where: { ".eE".contains($0) }))
            case "Boolean": valid = ["true", "false"].contains(token.text)
            default:
                valid =
                    info?.kind == "ENUM"
                    ? info?.values.contains(token.text) == true : info?.kind != "INPUT_OBJECT"
            }
            if !valid { issue("Expected a value of type \(type).", line) }
        }
    }
    private static func accepts(_ declaration: Input, at input: Input?) -> Bool {
        guard let input, !input.type.isEmpty else { return true }
        func matches(_ supplied: String, _ expected: String, defaulted: Bool) -> Bool {
            if !defaulted && expected.hasSuffix("!") && !supplied.hasSuffix("!") { return false }
            if let element = GraphQLSchema.element(expected) {
                guard let item = GraphQLSchema.element(supplied) else { return false }
                return matches(item, element, defaulted: false)
            }
            return GraphQLSchema.nullable(supplied) == GraphQLSchema.nullable(expected)
        }
        return matches(
            declaration.type, input.type, defaulted: declaration.hasDefault || input.hasDefault)
    }
    private func checkReferences() throws {
        var referenced = Set<String>()
        for (operation, root) in operations {
            var seen = Set<String>()
            var visiting = Set<String>()
            var used = Set<String>()
            func check(_ scope: Scope) throws {
                guard visiting.count <= 64 else { throw WorkflowError.limit }
                try spend(scope.references.count + scope.spreads.count)
                for reference in scope.references {
                    used.insert(reference.name)
                    guard let variable = operation.variables[reference.name] else {
                        issue("Undefined variable $\(reference.name).", reference.line)
                        continue
                    }
                    if !Self.accepts(variable, at: reference.input) {
                        issue("Incompatible type for $\(reference.name).", reference.line)
                    }
                }
                for spread in scope.spreads {
                    guard let fragment = fragments[spread.name] else {
                        issue("Undefined fragment \(spread.name).", spread.line)
                        continue
                    }
                    try overlap(spread.from, fragment.type, line: spread.line)
                    if visiting.contains(spread.name) {
                        issue("Cyclic fragment spread.", spread.line)
                    }
                    if seen.insert(spread.name).inserted {
                        visiting.insert(spread.name)
                        try check(fragment.scope)
                        visiting.remove(spread.name)
                    }
                }
            }
            try check(root)
            referenced.formUnion(seen)
            for (id, input) in operation.variables {
                if !used.contains(id) { issue("Unused variable $\(id).", operation.line) }
                if operation.name == selected || operations.count == 1 {
                    if let value = variables[JSONKey(id)] {
                        try validateJSON(
                            value, type: input.type, id: id, line: operation.line, depth: 0)
                    } else if input.required {
                        issue("Provide the required variable $\(id).", operation.line)
                    }
                }
            }
        }
        for key in fragments.keys where !referenced.contains(key) {
            issue("Unused fragment \(key).")
        }
    }
    private func validateJSON(_ value: JSONValue, type: String, id: String, line: Int, depth: Int)
        throws
    {
        guard depth < 64 else { throw WorkflowError.limit }
        try spend()
        if type.isEmpty { return }
        if value == .null {
            if type.hasSuffix("!") { issue("Variable $\(id) must be \(type).", line) }
            return
        }
        if let item = GraphQLSchema.element(type) {
            for child in value.array ?? [value] {
                try validateJSON(child, type: item, id: id, line: line, depth: depth + 1)
            }
            return
        }
        let base = GraphQLSchema.base(type)
        let valid: Bool
        switch (base, value) {
        case ("Int", .number(let n)): valid = Int32(n) != nil
        case ("Float", .number(let n)): valid = Double(n)?.isFinite == true
        case ("ID", .number(let n)): valid = !n.contains(where: { ".eE".contains($0) })
        case ("String", .string), ("ID", .string), ("Boolean", .bool): valid = true
        default:
            if Self.builtins.contains(base) {
                valid = false
            } else if let info = schema?.types[base], info.kind == "ENUM" {
                valid = value.string.map(info.values.contains) ?? false
            } else if let info = schema?.types[base], info.kind == "INPUT_OBJECT" {
                guard case .object(let object) = value else {
                    issue("Variable $\(id) requires an input object.", line)
                    return
                }
                try required(info.inputs, supplied: Set(object.keys.map(\.text)), line: line)
                for (key, child) in object {
                    guard let field = info.inputs[key.text] else {
                        issue("Unknown input field in $\(id).", line)
                        continue
                    }
                    try validateJSON(child, type: field.type, id: id, line: line, depth: depth + 1)
                }
                valid = true
            } else {
                valid = true
            }
        }
        if !valid { issue("Variable $\(id) must be \(type).", line) }
    }
}
