import Foundation

/// A query is evaluated against the original document. It never rewrites an
/// editor buffer or invokes the workflow engine, script evaluation or a shell.
public enum MessageJSONPath {
    public static func filter(_ text: String, path: String) throws -> String {
        guard path.utf8.count <= 2048, text.utf8.count <= 8 * 1024 * 1024 else {
            throw MessageToolError.limit
        }
        let root = try ResponseJSON.parse(Data(text.utf8), preserveNumberSpelling: true)
        var parser = Parser(input: path[...])
        let query = try parser.path(depth: 0)
        guard query.root, parser.peek == nil else { throw MessageToolError.invalidJSONPath }
        let evaluator = Evaluator(root: root)
        let values = try evaluator.run(query, at: root)
        if query.singular, let value = values.first {
            let encoded = try ResponseJSON.encoded(value)
            guard encoded.utf8.count <= 8 * 1024 * 1024 else { throw MessageToolError.limit }
            return encoded
        }
        // A union may select the same large subtree many times. Bound the
        // serialized result incrementally instead of joining an unbounded map.
        var output = "["
        var size = 2
        for value in values {
            try evaluator.consume()
            let encoded = try ResponseJSON.encoded(value)
            size += encoded.utf8.count + 2
            guard size <= 8 * 1024 * 1024 else { throw MessageToolError.limit }
            if output != "[" { output += ",\n" }
            output += encoded
        }
        return output + "]"
    }

    private struct Path {
        let root: Bool
        var steps: [Step] = []
        var singular: Bool {
            steps.allSatisfy {
                guard !$0.recursive, $0.selectors.count == 1 else { return false }
                switch $0.selectors[0] {
                case .key, .index: return true
                default: return false
                }
            }
        }
    }
    private struct Step {
        let recursive: Bool
        let selectors: [Selector]
    }
    private enum Selector {
        case key(JSONKey), index(Int), all, slice(Int?, Int?, Int), filter(Predicate)
    }
    private indirect enum Operand {
        case path(Path), literal(JSONValue), function(String, Operand)
    }
    private indirect enum Predicate {
        case exists(Operand), compare(Operand, String, Operand), matches(Operand, String)
        case and(Predicate, Predicate), or(Predicate, Predicate), not(Predicate)
    }

    private struct Parser {
        var input: Substring
        let invalid = MessageToolError.invalidJSONPath

        var peek: Character? {
            mutating get {
                input = input.drop(while: { $0.isWhitespace })
                return input.first
            }
        }
        mutating func take(_ token: String) -> Bool {
            guard peek != nil, input.hasPrefix(token) else { return false }
            input = input.dropFirst(token.count)
            return true
        }
        mutating func path(depth: Int) throws -> Path {
            let root = take("$")
            guard root || take("@") else { throw invalid }
            var path = Path(root: root)
            while peek == "." || peek == "[" {
                let recursive = take("..")
                var selectors: [Selector] = []
                if take("[") {
                    repeat {
                        selectors.append(try selector(depth: depth))
                    } while take(",")
                    guard take("]") else { throw invalid }
                } else {
                    guard recursive || take(".") else { throw invalid }
                    if take("*") {
                        selectors.append(.all)
                    } else {
                        let name = input.prefix {
                            !$0.isASCII || $0.isLetter || $0.isNumber || $0 == "_"
                        }
                        guard let first = name.first, !(first.isASCII && first.isNumber) else {
                            throw invalid
                        }
                        selectors.append(.key(JSONKey(String(name))))
                        input = input.dropFirst(name.count)
                    }
                }
                path.steps.append(Step(recursive: recursive, selectors: selectors))
                guard path.steps.count <= 128 else { throw MessageToolError.limit }
            }
            return path
        }
        mutating func selector(depth: Int) throws -> Selector {
            if take("*") { return .all }
            if take("?") { return .filter(try disjunction(depth: depth + 1)) }
            if peek == "'" || peek == "\"" { return .key(JSONKey(try quoted())) }
            let start = try integer()
            if take(":") {
                let end = try integer()
                let stride = take(":") ? try integer() ?? 1 : 1
                return .slice(start, end, stride)
            }
            guard let start else { throw invalid }
            return .index(start)
        }
        mutating func integer() throws -> Int? {
            let negative = take("-")
            let digits = input.prefix { $0.isASCII && $0.isNumber }
            if !negative && digits.isEmpty { return nil }
            guard let value = Int(digits), value <= 9_007_199_254_740_991,
                String(value) == digits, !(negative && value == 0)
            else { throw invalid }
            input = input.dropFirst(digits.count)
            return negative ? -value : value
        }
        mutating func quoted() throws -> String {
            guard let quote = peek, quote == "'" || quote == "\"" else { throw invalid }
            input.removeFirst()
            var string = "\""
            while let char = input.popFirst() {
                if char == quote {
                    guard
                        let decoded = try? JSONDecoder().decode(
                            String.self, from: Data((string + "\"").utf8))
                    else { throw invalid }
                    return decoded
                } else if char == "\\" {
                    guard let escaped = input.popFirst() else { throw invalid }
                    if !(escaped == "'" && quote == "'") { string.append("\\") }
                    string.append(escaped)
                } else {
                    if char == "\"" { string.append("\\") }
                    string.append(char)
                }
            }
            throw invalid
        }
        mutating func disjunction(depth: Int) throws -> Predicate {
            var result = try conjunction(depth: depth)
            while take("||") { result = .or(result, try conjunction(depth: depth)) }
            return result
        }
        mutating func conjunction(depth: Int) throws -> Predicate {
            var result = try condition(depth: depth)
            while take("&&") { result = .and(result, try condition(depth: depth)) }
            return result
        }
        mutating func condition(depth: Int) throws -> Predicate {
            guard depth <= 16 else { throw MessageToolError.limit }
            if take("!") { return .not(try condition(depth: depth + 1)) }
            if take("(") {
                let result = try disjunction(depth: depth + 1)
                guard take(")") else { throw invalid }
                return result
            }
            let full = take("match")
            if full || take("search") {
                guard take("(") else { throw invalid }
                let variable = try operand(depth: depth)
                guard take(",") else { throw invalid }
                let pattern = try quoted()
                guard take(")") else { throw invalid }
                return .matches(variable, full ? "\\A(?:\(pattern))\\z" : pattern)
            }
            let lhs = try operand(depth: depth)
            for op in ["==", "!=", "<=", ">=", "<", ">"] where take(op) {
                return .compare(lhs, op, try operand(depth: depth))
            }
            guard case .path = lhs else { throw invalid }
            return .exists(lhs)
        }
        mutating func operand(depth: Int) throws -> Operand {
            guard depth <= 16 else { throw MessageToolError.limit }
            if peek == "@" || peek == "$" { return .path(try path(depth: depth)) }
            if peek == "'" || peek == "\"" { return .literal(.string(Data(try quoted().utf8))) }
            for name in ["length", "count", "value"] where take(name) {
                guard take("(") else { throw invalid }
                let argument = try operand(depth: depth + 1)
                guard take(")") else { throw invalid }
                return .function(name, argument)
            }
            let token = input.prefix { $0.isLetter || $0.isNumber || "-.+".contains($0) }
            guard
                let literal = try? JSONValueParser(Data(token.utf8), preserveNumberSpelling: true)
                    .parse()
            else { throw invalid }
            input = input.dropFirst(token.count)
            return .literal(literal)
        }
    }

    private final class Evaluator {
        let root: JSONValue
        var remaining = 1_000_000
        let deadline = ContinuousClock.now + .seconds(3)
        init(root: JSONValue) { self.root = root }
        func consume(_ cost: Int = 1) throws {
            remaining -= cost
            try Task.checkCancellation()
            guard remaining >= 0, .now <= deadline else { throw MessageToolError.limit }
        }
        func run(_ path: Path, at current: JSONValue) throws -> [JSONValue] {
            var nodes = [path.root ? root : current]
            for step in path.steps {
                var next: [JSONValue] = []
                var stack = Array(nodes.reversed())
                while let node = stack.popLast() {
                    try consume()
                    for selector in step.selectors {
                        try consume()
                        switch selector {
                        case .all: next += try children(node)
                        case .key(let key):
                            if case .object(let dictionary) = node, let child = dictionary[key] {
                                next.append(child)
                            }
                        case .index(let index):
                            if case .array(let array) = node {
                                let position = index < 0 ? array.count + index : index
                                if array.indices.contains(position) { next.append(array[position]) }
                            }
                        case .slice(let start, let end, let step):
                            guard case .array(let array) = node, step != 0 else { continue }
                            let low = step > 0 ? 0 : -1
                            let high = step > 0 ? array.count : array.count - 1
                            func clamp(_ value: Int) -> Int {
                                min(high, max(low, value < 0 ? array.count + value : value))
                            }
                            let first = start.map(clamp) ?? (step > 0 ? low : high)
                            let last = end.map(clamp) ?? (step > 0 ? high : low)
                            for index in stride(from: first, to: last, by: step) {
                                try consume()
                                next.append(array[index])
                            }
                        case .filter(let predicate):
                            for child in try children(node) where try test(predicate, at: child) {
                                next.append(child)
                            }
                        }
                        guard next.count <= 100_000 else { throw MessageToolError.limit }
                    }
                    if step.recursive { stack += try children(node).reversed() }
                }
                nodes = next
            }
            return nodes
        }
        func children(_ value: JSONValue) throws -> [JSONValue] {
            switch value {
            case .array(let array):
                try consume(array.count)
                return array
            case .object(let object):
                try consume(object.count)
                return object.sorted { $0.key.bytes.lexicographicallyPrecedes($1.key.bytes) }.map(
                    \.value)
            default: return []
            }
        }
        func resolve(_ operand: Operand, at current: JSONValue) throws -> [JSONValue] {
            switch operand {
            case .literal(let value): return [value]
            case .path(let path): return try run(path, at: current)
            case .function(let name, let arg):
                let values = try resolve(arg, at: current)
                if name == "count" { return [.number(String(values.count))] }
                guard values.count == 1 else { return [] }
                if name == "value" { return values }
                switch values[0] {
                case .array(let array): return [.number(String(array.count))]
                case .object(let object): return [.number(String(object.count))]
                case .string(let bytes):
                    return [
                        .number(String(String(decoding: bytes, as: UTF8.self).unicodeScalars.count))
                    ]
                default: return []
                }
            }
        }
        func test(_ predicate: Predicate, at current: JSONValue) throws -> Bool {
            try consume()
            switch predicate {
            case .exists(let arg): return try !resolve(arg, at: current).isEmpty
            case .and(let a, let b): return try test(a, at: current) && test(b, at: current)
            case .or(let a, let b): return try test(a, at: current) || test(b, at: current)
            case .not(let arg): return try !test(arg, at: current)
            case .matches(let arg, let pattern):
                guard case .string(let bytes)? = try resolve(arg, at: current).first else {
                    return false
                }
                return try !MessageSearch(
                    String(decoding: bytes, as: UTF8.self), query: pattern, regex: true,
                    matchCase: true
                ).ranges.isEmpty
            case .compare(let a, let op, let b):
                let left = try resolve(a, at: current)
                let right = try resolve(b, at: current)
                guard left.count <= 1, right.count <= 1 else {
                    throw MessageToolError.invalidJSONPath
                }
                let lhs = left.first
                let rhs = right.first
                let equal: Bool
                let less: Bool?
                switch (lhs, rhs) {
                case (.number(let x), .number(let y)):
                    func number(_ spelling: String) throws -> ExactSchemaNumber {
                        try ExactSchemaNumber(JSONValueParser(Data(spelling.utf8)).parse())
                    }
                    let x = try number(x)
                    let y = try number(y)
                    equal = x == y
                    less = x < y
                case (.string(let x), .string(let y)):
                    equal = x == y
                    less = x.lexicographicallyPrecedes(y)
                default:
                    equal = lhs == rhs
                    less = nil
                }
                switch op {
                case "==": return equal
                case "!=": return !equal
                case "<": return less == true
                case "<=": return less == true || equal
                case ">": return less == false && !equal
                default: return less == false || equal
                }
            }
        }
    }
}
