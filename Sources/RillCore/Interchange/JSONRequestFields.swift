import Foundation

/// A sparse tree keeps array holes distinct from explicit JSON nulls while building fields.
public enum JSONRequestFields {
    private enum Segment {
        case key(JSONKey)
        case index(Int?)
    }
    private final class Node {
        var value: JSONValue?
        var keys: [JSONKey: Node] = [:]
        var order: [JSONKey] = []
        var typedSource: String?
        var indices: [Int: Node] = [:]
        var length = 0

        func child(_ segment: Segment, budget: inout Int) throws -> Node {
            guard value == nil else { throw WorkflowError.invalidConfiguration }
            switch segment {
            case .key(let key):
                guard length == 0 else { throw WorkflowError.invalidConfiguration }
                if let existing = keys[key] { return existing }
                budget -= 1
                guard budget >= 0 else { throw WorkflowError.limit }
                let next = Node()
                keys[key] = next
                order.append(key)
                return next
            case .index(let requested):
                guard keys.isEmpty else { throw WorkflowError.invalidConfiguration }
                let index = requested ?? length
                guard index < 10000 else { throw WorkflowError.limit }
                if let existing = indices[index] { return existing }
                let newLength = max(length, index + 1)
                budget -= newLength - length
                guard budget >= 0 else { throw WorkflowError.limit }
                length = newLength
                let next = Node()
                indices[index] = next
                return next
            }
        }

        // Preserve input order for terminal output. Typed leaves were validated
        // when inserted, so nested objects retain their order and number spelling.
        func orderedJSON() throws -> String {
            if let typedSource { return typedSource }
            if let value { return try ResponseJSON.encoded(value) }
            if length > 0 {
                let values = try (0..<length).map { try indices[$0]?.orderedJSON() ?? "null" }
                return "[" + values.joined(separator: ",") + "]"
            }
            let items = try order.map { key in
                let quoted = try ResponseJSON.encoded(.string(key.bytes))
                return quoted + ":" + (try keys[key]!.orderedJSON())
            }
            return "{" + items.joined(separator: ",") + "}"
        }

        func materialize() -> JSONValue {
            if let value { return value }
            if length > 0 {
                return .array((0..<length).map { indices[$0]?.materialize() ?? .null })
            }
            return .object(keys.mapValues { $0.materialize() })
        }
    }

    package static func sortedJSON(_ text: String) throws -> String {
        let value = try JSONValueParser(Data(text.utf8), preserveNumberSpelling: true).parse()
        return try ResponseJSON.encoded(value)
    }

    public static func body(_ fields: [String], preserveOrder: Bool = false) throws -> String {
        let tree = Node()
        var remaining = 100000
        var bytes = 2 * 1024 * 1024
        for field in fields {
            try Task.checkCancellation()
            bytes -= field.utf8.count
            guard bytes >= 0 else { throw WorkflowError.limit }
            var escaped = false
            let equals = field.indices.first { i in
                if escaped {
                    escaped = false
                    return false
                }
                if field[i] == "\\" {
                    escaped = true
                    return false
                }
                return field[i] == "="
            }
            guard let equals else { throw WorkflowError.invalidConfiguration }
            let key = field[..<equals]
            let typed = key.last == ":" && !key.hasSuffix("\\:")
            let path = try pathSegments(typed ? key.dropLast() : key)
            var node = tree
            for segment in path { node = try node.child(segment, budget: &remaining) }
            guard node.keys.isEmpty, node.length == 0, node.value == nil else {
                throw WorkflowError.invalidConfiguration
            }
            let input = Data(field[field.index(after: equals)...].utf8)
            node.value =
                try typed
                ? JSONValueParser(input, preserveNumberSpelling: true).parse() : .string(input)
            if preserveOrder && typed { node.typedSource = String(decoding: input, as: UTF8.self) }
        }
        // Keep literal braces inside string tokens out of the request template engine.
        let encoded =
            try preserveOrder ? tree.orderedJSON() : ResponseJSON.encoded(tree.materialize())
        var literal = Data()
        var inString = false
        var escaped = false
        for byte in encoded.utf8 {
            if inString && (byte == 123 || byte == 125) {
                literal.append(contentsOf: (byte == 123 ? "\\u007b" : "\\u007d").utf8)
            } else {
                literal.append(byte)
            }
            if escaped {
                escaped = false
            } else if byte == 34 {
                inString.toggle()
            } else if byte == 92 {
                escaped = true
            }
        }
        guard literal.count <= 1024 * 1024 else { throw WorkflowError.limit }
        return String(decoding: literal, as: UTF8.self)
    }

    private static func pathSegments(_ path: Substring) throws -> [Segment] {
        var result: [Segment] = []
        var current = ""
        var bracket = false
        var escaped = false
        var literal = false
        for character in path {
            guard result.count < 32 else { throw WorkflowError.limit }
            if escaped {
                literal = true
                current.append(character)
                escaped = false
            } else if character == "\\" {
                guard bracket || result.isEmpty else { throw WorkflowError.invalidConfiguration }
                escaped = true
            } else if character == "[" {
                guard !bracket else { throw WorkflowError.invalidConfiguration }
                if !current.isEmpty { result.append(.key(JSONKey(current))) }
                current = ""
                literal = false
                bracket = true
            } else if character == "]" {
                guard bracket else { throw WorkflowError.invalidConfiguration }
                if current.isEmpty {
                    result.append(.index(nil))
                } else if !literal && current.utf8.allSatisfy({ (48...57).contains($0) }) {
                    guard let index = Int(current), index < 10000 else { throw WorkflowError.limit }
                    result.append(.index(index))
                } else {
                    result.append(.key(JSONKey(current)))
                }
                bracket = false
                current = ""
            } else {
                guard bracket || result.isEmpty else { throw WorkflowError.invalidConfiguration }
                current.append(character)
            }
        }
        guard !bracket, !escaped else { throw WorkflowError.invalidConfiguration }
        if !current.isEmpty { result.append(.key(JSONKey(current))) }
        guard !result.isEmpty else { throw WorkflowError.invalidConfiguration }
        return result
    }
}
