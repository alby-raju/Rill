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
        var fields = GraphQLSelections()
        var subscription = false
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
    var laterFragments: [String: String] = [:]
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
            try completion(
                Set(schema?.roots.keys.map { $0 } ?? ["query", "mutation", "subscription"]).union([
                    "fragment"
                ]))
            let line = current.line
            if take("fragment") {
                let id = try name()
                if id == "on" || fragments[id] != nil {
                    issue("Invalid or repeated fragment name.", line)
                }
                try expect("on")
                let type = try condition()
                try directives("FRAGMENT_DEFINITION")
                scope.fields = try selectionSet(type, depth: 0)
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
                    try directives(op.uppercased())
                }
                if !operationNames.insert(id).inserted { issue("Repeated operation name.", line) }
                let root = schema?.roots[op] ?? ""
                if let schema, schema.types[root] == nil {
                    issue("Schema has no \(op) root.", line)
                }
                scope.subscription = op == "subscription"
                scope.fields = try selectionSet(root, depth: 0)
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
            let nonNullDefault = hasDefault && word != "null"
            if hasDefault {
                let before = scope.references.count
                try value(Input(type: type, hasDefault: false), depth: 0)
                if scope.references.count != before { issue("A default must be a literal.") }
            }
            if declared[id] != nil { issue("Repeated variable $\(id).") }
            declared[id] = Input(type: type, hasDefault: nonNullDefault)
            let before = scope.references.count
            try directives("VARIABLE_DEFINITION")
            if scope.references.count != before {
                issue("Variable directives require constant arguments.")
            }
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
    private func compatible(_ parent: String, _ type: String) -> Bool {
        guard parent != type, let a = schema?.types[parent], let b = schema?.types[type] else {
            return true
        }
        if a.kind != "OBJECT" && a.possible.isEmpty || b.kind != "OBJECT" && b.possible.isEmpty {
            return true
        }
        return !a.possible.isDisjoint(with: b.possible) || a.possible.contains(type)
            || b.possible.contains(parent)
    }
    private func condition(_ parent: String = "") throws -> String {
        try completion(
            Set(
                schema?.types.compactMap {
                    $0.value.composite && compatible(parent, $0.key) ? $0.key : nil
                } ?? []))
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
    private func selectionSet(_ type: String, depth: Int) throws -> GraphQLSelections {
        var result = GraphQLSelections()
        guard depth < 64 else { throw WorkflowError.limit }
        try expect("{")
        selections.insert(i - 1)
        let info = schema?.types[type]
        func fieldChoices() -> Set<String> {
            var choices = Set(info?.fields.keys.map { $0 } ?? [])
            if depth != 0 || !scope.subscription { choices.insert("__typename") }
            if type == schema?.roots["query"] { choices.formUnion(["__schema", "__type"]) }
            return choices
        }
        if word == "}" { throw expected("a selection") }
        while word != "}" {
            try spend()
            try completion(fieldChoices())
            lineStarts.insert(i)
            let line = current.line
            if take("...") {
                try completion(
                    Set(fragments.compactMap { compatible(type, $0.value.type) ? $0.key : nil })
                        .union(
                            laterFragments.compactMap { compatible(type, $0.value) ? $0.key : nil }
                        ).union(["on"]))
                if current.kind == .name && word != "on" {
                    let fragment = try name()
                    scope.spreads.append((fragment, type, line))
                    result.spreads.append(fragment)
                    if try directives("FRAGMENT_SPREAD") { result.conditional = true }
                } else {
                    let target = try take("on") ? condition(type) : type
                    try overlap(type, target, line: line)
                    if try directives("INLINE_FRAGMENT") { result.conditional = true }
                    result.include(try selectionSet(target, depth: depth + 1))
                }
                continue
            }
            let site = i
            let key = try name()
            var fieldName = key
            if take(":") {
                try completion(fieldChoices())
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
            let begin = i
            try arguments(field?.arguments, line: line)
            let signature = GraphQLSelections.signature(tokens[begin..<i])
            if try directives("FIELD") { result.conditional = true }
            var children = GraphQLSelections()
            let target = GraphQLSchema.base(field?.type ?? "")
            let composite = schema?.types[target]?.composite
            if word == "{" {
                if composite == false || Self.builtins.contains(target) {
                    issue("Field \(fieldName) cannot have a selection.", line)
                }
                children = try selectionSet(target, depth: depth + 1)
            } else if composite == true {
                issue("Field \(fieldName) requires a \(target) selection.", line)
            }
            result.fields.append(
                .init(
                    site: site, line: line, parent: type, name: fieldName, key: key,
                    arguments: signature, type: field?.type ?? "", children: children))
        }
        selections.insert(i)
        i += 1
        return result
    }
    @discardableResult private func directives(_ location: String) throws -> Bool {
        let rules = schema?.directives ?? GraphQLSchema.standardDirectives
        var seen = Set<String>()
        while take("@") {
            try completion(
                Set(
                    rules.compactMap { key, rule in
                        rule.locations.contains(location)
                            && (rule.repeatable || !seen.contains(key)) ? key : nil
                    }))
            let line = current.line
            let directive = try name()
            let rule = rules[directive]
            if let rule {
                if !rule.locations.contains(location) {
                    issue("Directive @\(directive) cannot apply to \(location).", line)
                }
                if !rule.repeatable && seen.contains(directive) {
                    issue("Repeated directive @\(directive).", line)
                }
            } else if schema != nil {
                issue("Unknown directive @\(directive).", line)
            }
            seen.insert(directive)
            try arguments(rule?.arguments, line: line)
        }
        return seen.contains("skip") || seen.contains("include")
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
    private func pairs(
        _ inputs: [String: Input]?, ending: String, depth: Int, line: Int, oneOf: Bool = false
    ) throws {
        var supplied = Set<String>()
        while !take(ending) {
            if !supplied.isEmpty { commas.insert(i) }
            try completion(
                oneOf && !supplied.isEmpty
                    ? [] : Set(inputs?.keys.map { $0 } ?? []).subtracting(supplied))
            let key = try name()
            if !supplied.insert(key).inserted { issue("Repeated input \(key).") }
            if inputs != nil && inputs?[key] == nil { issue("Unknown input \(key).") }
            try expect(":")
            var item = inputs?[key]
            if oneOf, let field = item {
                item = Input(
                    type: GraphQLSchema.nullable(field.type) + "!", hasDefault: false,
                    strictVariable: true)
            }
            try value(item, depth: depth + 1)
        }
        if oneOf && supplied.count != 1 {
            issue("A OneOf input requires exactly one non-null field.", line)
        }
        try required(inputs, supplied: supplied, line: line)
    }
    private func value(_ input: Input?, depth: Int) throws {
        guard depth < 64 else { throw WorkflowError.limit }
        let type = input?.type ?? ""
        let base = GraphQLSchema.base(type)
        let info = schema?.types[base]
        let scalar =
            info?.kind == "SCALAR" && !Self.builtins.contains(base) ? schema?.scalarRule(base) : nil
        try completion(
            base == "Boolean" || scalar == .boolean ? ["true", "false"] : info?.values ?? [])
        let line = current.line
        if take("$") {
            try completion(
                Set(declared.compactMap { Self.accepts($0.value, at: input) ? $0.key : nil }))
            scope.references.append((try name(), input, line))
        } else if take("null") {
            if type.hasSuffix("!") { issue("Null is invalid for \(type).", line) }
        } else if take("[") {
            let element = GraphQLSchema.element(type)
            if element == nil && !type.isEmpty && scalar != .server && scalar != .array {
                issue("A list is invalid for \(type).", line)
            }
            var first = true
            while !take("]") {
                if !first { commas.insert(i) }
                first = false
                try value(element.map { Input(type: $0, hasDefault: false) }, depth: depth + 1)
            }
        } else if take("{") {
            if !type.isEmpty && info?.kind != "INPUT_OBJECT" && scalar != .server
                && scalar != .object
            {
                issue("An object is invalid for \(type).", line)
            }
            try pairs(
                info?.kind == "INPUT_OBJECT" ? info?.inputs : nil, ending: "}", depth: depth,
                line: line, oneOf: info?.oneOf == true)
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
                if let scalar {
                    valid = scalar.accepts(token)
                } else {
                    valid =
                        info?.kind == "ENUM"
                        ? info?.values.contains(token.text) == true : info?.kind != "INPUT_OBJECT"
                }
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
            declaration.type, input.type,
            defaulted: !input.strictVariable && (declaration.hasDefault || input.hasDefault))
    }
    private func checkReferences() throws {
        var referenced = Set<String>()
        let fieldSets = fragments.mapValues { $0.scope.fields }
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
                    if (operation.name == selected || operations.count == 1)
                        && reference.input?.type.hasSuffix("!") == true
                        && variables[JSONKey(reference.name)] == .null
                    {
                        issue("A non-null input cannot receive a null variable.", reference.line)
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
            try root.fields.validate(
                self, fragments: fieldSets, subscription: root.subscription, line: operation.line)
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
            } else if let schema, schema.types[base]?.kind == "SCALAR" {
                valid = schema.scalarRule(base).accepts(value)
            } else if let info = schema?.types[base], info.kind == "ENUM" {
                valid = value.string.map(info.values.contains) ?? false
            } else if let info = schema?.types[base], info.kind == "INPUT_OBJECT" {
                guard case .object(let object) = value else {
                    issue("Variable $\(id) requires an input object.", line)
                    return
                }
                if info.oneOf && (object.count != 1 || object.values.first == .null) {
                    issue("A OneOf input requires exactly one non-null field.", line)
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
