import Foundation

/// Structural discovery only. Never open a workspace session or evaluate request data.
public enum ProjectAudit {
    public struct Location: Encodable, Sendable {
        public let pointer: String
        public let line: Int
        public let byteColumn: Int
    }
    public struct Finding: Encodable, Sendable {
        public let kind: String
        public let state: String
        public let before: Location?
        public let after: Location?
        public let fields: [String]
    }
    public struct Report: Encodable, Sendable {
        public let schemaVersion = 1
        public let format: String
        public let changed: Bool
        public let requests: Int
        public let findings: [Finding]
    }
    public struct Invalid: Error, Sendable {
        public let file: Int
        public let line: Int
        public let byteColumn: Int
    }
    private struct Entry {
        let id: String
        let kind: String
        let location: Location
        let fields: [JSONKey: JSONValue]
    }
    private struct Project {
        var format: String
        var entries: [Entry]
    }
    private static func parse(_ data: Data, file: Int) throws -> Project {
        var parser = try JSONValueParser(data)
        parser.sourceOffsets = [:]
        var starts = [0]
        for (index, byte) in parser.bytes.enumerated() where byte == 10 || byte == 13 {
            if byte == 13 && index + 1 < parser.bytes.count && parser.bytes[index + 1] == 10 {
                continue
            }
            guard starts.count < 1_000_000 else { throw ComparisonError.limit }
            starts.append(index + 1)
        }
        func location(_ pointer: String, _ offset: Int) -> Location {
            var low = 0
            var high = starts.count
            while low + 1 < high {
                let mid = (low + high) / 2
                if starts[mid] <= offset { low = mid } else { high = mid }
            }
            return Location(pointer: pointer, line: low + 1, byteColumn: offset - starts[low] + 1)
        }
        func invalid(_ pointer: String? = nil) -> Invalid {
            let point = location("", pointer.flatMap { parser.sourceOffsets?[$0] } ?? parser.index)
            return Invalid(file: file, line: point.line, byteColumn: point.byteColumn)
        }
        var root: [JSONKey: JSONValue]
        do {
            guard case .object(let object) = try parser.value(depth: 0, location: "") else {
                throw invalid("")
            }
            parser.whitespace()
            guard parser.index == data.count else { throw invalid() }
            root = object
        } catch is CancellationError { throw CancellationError() } catch let error as Invalid {
            throw error
        } catch { throw invalid() }
        let native = root[JSONKey("requests")] != nil
        if native {
            guard root[JSONKey("version")] == .number("1e0"), root[JSONKey("item")] == nil else {
                throw invalid("")
            }
        } else {
            guard case .object(let info) = root[JSONKey("info")],
                case .string(let schema) = info[JSONKey("schema")],
                String(decoding: schema, as: UTF8.self).contains(
                    "schema.getpostman.com/json/collection/v2.")
            else { throw invalid("") }
        }
        var project = Project(format: native ? "native" : "postman", entries: [])
        var identifiers = Set<String>()
        let childKey = native ? "requests" : "item"
        func visit(_ row: [JSONKey: JSONValue], _ path: String, depth: Int) throws {
            try Task.checkCancellation()
            guard depth <= 34, project.entries.count <= 11000,
                let offset = parser.sourceOffsets?[path]
            else { throw invalid(path) }
            var fields = row
            let children = fields.removeValue(forKey: JSONKey(childKey))
            let kind = path.isEmpty ? "project" : children != nil ? "folder" : "request"
            var id = path
            if kind == "request" {
                if native {
                    guard case .string(let raw) = fields[JSONKey("id")],
                        let uuid = UUID(uuidString: String(decoding: raw, as: UTF8.self)),
                        fields[JSONKey("url")] != nil
                    else { throw invalid(path) }
                    id = uuid.uuidString
                } else if case .object(let request) = fields.removeValue(forKey: JSONKey("request"))
                {
                    // Namespace request fields so an item field with the same name cannot hide a change.
                    for (key, value) in request {
                        let name = JSONKey("request." + key.text)
                        guard fields[name] == nil else { throw invalid(path) }
                        fields[name] = value
                    }
                } else {
                    throw invalid(path)
                }
            } else if fields[JSONKey("request")] != nil {
                throw invalid(path)
            }
            guard identifiers.insert(id).inserted else { throw invalid(path) }
            project.entries.append(
                Entry(id: id, kind: kind, location: location(path, offset), fields: fields))
            if let children {
                guard case .array(let entries) = children else { throw invalid(path) }
                for (i, element) in entries.enumerated() {
                    let child = path + "/\(childKey)/\(i)"
                    guard case .object(let object) = element else { throw invalid(path) }
                    try visit(object, child, depth: depth + 1)
                }
            } else if path.isEmpty {
                throw invalid("")
            }
        }
        try visit(root, "", depth: 0)
        return project
    }
    public static func inspect(_ data: Data, comparing candidate: Data? = nil) throws -> Report {
        let first = try parse(data, file: 1)
        let second = try candidate.map { try parse($0, file: 2) } ?? first
        guard first.format == second.format else { throw ComparisonError.unsupported }
        let old = Dictionary(uniqueKeysWithValues: first.entries.map { ($0.id, $0) })
        let current = Set(second.entries.map(\.id))
        var findings = [Finding]()
        let labels: Set<String> = [
            "name", "method", "url", "headers", "header", "parameters", "body", "bodyMode",
            "contentType", "formFields", "auth", "collectionID", "timeout", "graphql",
            "expectedStatus", "assertions", "event", "variable", "environments", "collections",
            "apiDefinitions", "mockProjects", "preHook", "postHook", "extractions",
        ]
        for entry in second.entries {
            try Task.checkCancellation()
            guard candidate != nil, let original = old[entry.id] else {
                findings.append(
                    Finding(
                        kind: entry.kind, state: candidate == nil ? "present" : "added",
                        before: nil, after: entry.location, fields: []))
                continue
            }
            var changes = Set<String>()
            if original.location.pointer != entry.location.pointer { changes.insert("position") }
            if original.kind != entry.kind { changes.insert("kind") }
            for field in Set(original.fields.keys).union(entry.fields.keys)
            where original.fields[field] != entry.fields[field] {
                let name =
                    field.text.hasPrefix("request.") ? String(field.text.dropFirst(8)) : field.text
                changes.insert(labels.contains(name) ? name : "other")
            }
            if !changes.isEmpty {
                findings.append(
                    Finding(
                        kind: entry.kind, state: "changed", before: original.location,
                        after: entry.location, fields: changes.sorted()))
            }
        }
        for entry in first.entries where !current.contains(entry.id) {
            findings.append(
                Finding(
                    kind: entry.kind, state: "removed", before: entry.location, after: nil,
                    fields: []))
        }
        return Report(
            format: first.format, changed: candidate != nil && !findings.isEmpty,
            requests: second.entries.filter { $0.kind == "request" }.count, findings: findings)
    }
}
