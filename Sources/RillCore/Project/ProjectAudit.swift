import Foundation

/// Structural discovery only. Never open a workspace session or evaluate request data.
public enum ProjectAudit {
    public static let maximumBytes = JSONValueParser.maximumBytes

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
    private typealias Object = [JSONKey: JSONValue]

    /// Only schema-defined names and numeric indices reach a pointer. Arbitrary keys,
    /// resource identities and variable names stay inside the parser.
    private struct Index {
        let file: Int
        let starts: [Int]
        let offsets: [String: Int]
        var entries = [Entry]()
        var identifiers = Set<String>()

        func location(_ pointer: String, offset: Int) -> Location {
            var low = 0
            var high = starts.count
            while low + 1 < high {
                let mid = (low + high) / 2
                if starts[mid] <= offset { low = mid } else { high = mid }
            }
            return Location(pointer: pointer, line: low + 1, byteColumn: offset - starts[low] + 1)
        }

        func invalid(_ pointer: String, fallback: Int = 0) -> Invalid {
            let point = location("", offset: offsets[pointer] ?? fallback)
            return Invalid(file: file, line: point.line, byteColumn: point.byteColumn)
        }

        func children(_ object: Object, _ key: String, at path: String, limit: Int = 10_000)
            throws -> [(String, Object)]
        {
            let prefix = path + "/" + key
            guard case .array(let rows) = object[JSONKey(key)], rows.count <= limit else {
                throw invalid(object[JSONKey(key)] == nil ? path : prefix)
            }
            return try rows.enumerated().map { index, row in
                try Task.checkCancellation()
                let child = prefix + "/\(index)"
                guard case .object(let fields) = row else { throw invalid(child) }
                return (child, fields)
            }
        }

        mutating func add(
            _ kind: String, _ path: String, _ object: Object, id: String? = nil,
            excluding: [String] = []
        ) throws {
            try Task.checkCancellation()
            let identity = id ?? path
            guard let offset = offsets[path], entries.count < 12_002,
                identifiers.insert(identity).inserted
            else { throw invalid(path) }
            var fields = object
            for key in excluding { fields.removeValue(forKey: JSONKey(key)) }
            entries.append(
                Entry(
                    id: identity, kind: kind, location: location(path, offset: offset),
                    fields: fields))
        }

        /// Postman items and HAR entries wrap requests. Keep envelope and request
        /// fields distinct, even when both have a field such as "name".
        mutating func wrappedRequest(_ row: Object, at path: String, har: Bool) throws {
            guard !row.keys.contains(where: { $0.bytes.starts(with: "request.".utf8) }) else {
                throw invalid(path)
            }
            var fields = row
            let request = fields.removeValue(forKey: JSONKey("request"))
            if case .object(let request) = request {
                if har {
                    guard case .string = request[JSONKey("method")],
                        case .string = request[JSONKey("url")]
                    else { throw invalid(path) }
                }
                for (key, value) in request {
                    let name = JSONKey("request." + key.text)
                    fields[name] = value
                }
            } else if !har, case .string = request {
                fields[JSONKey("request")] = request
            } else {
                throw invalid(path)
            }
            try add("request", path, fields)
        }

        mutating func postman(_ object: Object, at path: String, depth: Int) throws {
            guard depth <= 34, object[JSONKey("request")] == nil else { throw invalid(path) }
            try add(path.isEmpty ? "project" : "folder", path, object, excluding: ["item"])
            for (child, row) in try children(object, "item", at: path) {
                if row[JSONKey("item")] != nil {
                    try postman(row, at: child, depth: depth + 1)
                } else {
                    try wrappedRequest(row, at: child, har: false)
                }
            }
        }

        mutating func httpie(_ object: Object, kind: String, at path: String) throws {
            switch kind {
            case "workspace":
                try add(
                    "workspace", path, object, excluding: ["collections", "drafts", "environments"])
                for (group, row) in try children(object, "collections", at: path, limit: 1_000) {
                    try httpie(row, kind: "collection", at: group)
                }
                for (draft, row) in try children(object, "drafts", at: path) {
                    try httpie(row, kind: "request", at: draft)
                }
                for (environment, row) in try children(
                    object, "environments", at: path, limit: 1_000)
                {
                    try httpie(row, kind: "environment", at: environment)
                }
            case "collection":
                try add("collection", path, object, excluding: ["requests"])
                for (request, row) in try children(object, "requests", at: path) {
                    try httpie(row, kind: "request", at: request)
                }
            case "request":
                guard case .string = object[JSONKey("method")],
                    case .string = object[JSONKey("url")]
                else { throw invalid(path) }
                try add("request", path, object)
            case "environment":
                try add("environment", path, object, excluding: ["variables"])
                for (variable, row) in try children(object, "variables", at: path) {
                    guard case .string = row[JSONKey("name")] else { throw invalid(variable) }
                    try add("variable", variable, row)
                }
            default: throw invalid(path)
            }
        }

        mutating func insomnia(_ root: Object) throws {
            guard root[JSONKey("__export_format")] == .number("4e0") else { throw invalid("") }
            try add("project", "", root, excluding: ["resources"])
            var workspaces = 0
            for (path, row) in try children(root, "resources", at: "") {
                guard case .string(let raw) = row[JSONKey("_id")], !raw.isEmpty,
                    case .string(let type) = row[JSONKey("_type")]
                else { throw invalid(path) }
                let kind: String
                switch String(decoding: type, as: UTF8.self) {
                case "workspace":
                    workspaces += 1
                    kind = "workspace"
                case "request_group", "folder": kind = "folder"
                case "environment": kind = "environment"
                case "request":
                    guard case .string = row[JSONKey("method")],
                        case .string = row[JSONKey("url")]
                    else { throw invalid(path) }
                    kind = "request"
                default: kind = "resource"
                }
                try add(kind, path, row, id: "resource:" + raw.base64EncodedString())
            }
            guard workspaces == 1 else { throw invalid("/resources") }
        }

        mutating func discover(_ root: Object) throws -> String {
            let identifiers = [
                "requests", "item", "_postman_variable_scope", "entry", "log", "__export_format",
            ].filter {
                root[JSONKey($0)] != nil
            }
            guard identifiers.count == 1, let key = identifiers.first else { throw invalid("") }
            switch key {
            case "requests":
                guard root[JSONKey("version")] == .number("1e0") else { throw invalid("") }
                try add("project", "", root, excluding: ["requests"])
                for (path, row) in try children(root, "requests", at: "") {
                    guard case .string(let raw) = row[JSONKey("id")],
                        let uuid = UUID(uuidString: String(decoding: raw, as: UTF8.self)),
                        case .string = row[JSONKey("url")], row[JSONKey("requests")] == nil
                    else { throw invalid(path) }
                    try add("request", path, row, id: uuid.uuidString)
                }
                return "native"
            case "item":
                guard case .object(let info) = root[JSONKey("info")],
                    case .string(let schema) = info[JSONKey("schema")],
                    let url = URL(string: String(decoding: schema, as: UTF8.self)),
                    url.host == "schema.getpostman.com",
                    [
                        "/json/collection/v2.0.0/collection.json",
                        "/json/collection/v2.1.0/collection.json",
                    ].contains(url.path)
                else { throw invalid("") }
                try postman(root, at: "", depth: 0)
                return "postman"
            case "_postman_variable_scope":
                guard case .string(let bytes) = root[JSONKey(key)] else { throw invalid("") }
                let scope = String(decoding: bytes, as: UTF8.self)
                guard ["environment", "globals"].contains(scope) else { throw invalid("") }
                try add("project", "", root, excluding: ["values"])
                for (path, row) in try children(root, "values", at: "") {
                    guard case .string(let name) = row[JSONKey("key")], !name.isEmpty
                    else { throw invalid(path) }
                    try add("variable", path, row)
                }
                return "postman." + scope
            case "entry":
                guard case .object(let meta) = root[JSONKey("meta")],
                    meta[JSONKey("format")] == .string(Data("httpie".utf8)),
                    meta[JSONKey("version")] == .string(Data("1.0.0".utf8)),
                    case .string(let bytes) = meta[JSONKey("contentType")],
                    case .object(let entry) = root[JSONKey(key)]
                else { throw invalid("") }
                let kind = String(decoding: bytes, as: UTF8.self)
                try add("project", "", root, excluding: ["entry"])
                try httpie(entry, kind: kind, at: "/entry")
                return "httpie." + kind
            case "log":
                guard case .object(let log) = root[JSONKey(key)],
                    log[JSONKey("version")] == .string(Data("1.2".utf8))
                else { throw invalid("/log") }
                try add("project", "", root, excluding: ["log"])
                try add("log", "/log", log, excluding: ["entries"])
                let rows = try children(log, "entries", at: "/log", limit: 1_000)
                guard !rows.isEmpty else { throw invalid("/log/entries") }
                for (path, row) in rows { try wrappedRequest(row, at: path, har: true) }
                return "har"
            case "__export_format":
                try insomnia(root)
                return "insomnia"
            default: throw invalid("")
            }
        }
    }

    private static func parse(_ data: Data, file: Int) throws -> Project {
        var parser = try JSONValueParser(data)
        parser.sourceOffsets = [:]
        if parser.bytes.starts(with: [0xef, 0xbb, 0xbf]) { parser.index = 3 }
        var starts = [0]
        for (index, byte) in parser.bytes.enumerated() where byte == 10 || byte == 13 {
            if byte == 13 && index + 1 < parser.bytes.count && parser.bytes[index + 1] == 10 {
                continue
            }
            guard starts.count < 1_000_000 else { throw ComparisonError.limit }
            starts.append(index + 1)
        }
        let root: Object
        do {
            guard case .object(let object) = try parser.value(depth: 0, location: "") else {
                throw ComparisonError.unsupported
            }
            parser.whitespace()
            guard parser.index == data.count else { throw ComparisonError.unsupported }
            root = object
        } catch is CancellationError { throw CancellationError() } catch {
            throw Index(file: file, starts: starts, offsets: [:]).invalid(
                "", fallback: parser.index)
        }
        var index = Index(file: file, starts: starts, offsets: parser.sourceOffsets ?? [:])
        let format = try index.discover(root)
        return Project(format: format, entries: index.entries)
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
            "request", "response", "postData", "queryString", "cookies", "timings",
            "key", "value", "type", "enabled", "disabled", "variables", "isSecret", "isDefault",
            "isLocalOnly", "isMasked", "queryParams", "pathParams", "authentication", "parentId",
            "data", "metaSortKey", "preRequestScript", "afterResponseScript", "scripts",
            "authProfileID", "tlsProfileID", "apiKeyName", "apiKeyLocation", "multipartParts",
            "binaryFile", "binaryContentType", "foreignScripts", "apiLink", "bodyContains",
            "tlsProfiles",
            "authProfiles", "pathParameters", "inheritsCollectionAuth", "inactiveGraphQL",
            "hasTextAlternative", "icon", "color",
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

extension ProjectAudit {
    /// Explicit local discovery includes untrusted display names. Keep this separate from
    /// the shareable structural report. IDs and pointers are selectors, never permission.
    public struct TargetInventory: Encodable, Sendable {
        public struct Group: Encodable, Sendable {
            public let name: String
            public let id: UUID?
            public let pointer: String?
        }

        public struct Request: Encodable, Sendable {
            public let name: String
            public let method: String?
            public let id: UUID?
            public let collectionID: UUID?
            public let pointer: String?
            public let folderPointer: String?
        }

        static let resultKind = "rill.project-targets"
        public let kind = Self.resultKind
        public let schemaVersion = 1
        public let sendsRequests = false
        public let format: String
        public let collections: [Group]
        public let requests: [Request]
        public let environments: [Group]
        public let selectedEnvironmentID: UUID?

        package func scoped(to ids: Set<UUID>, filter: Bool) -> Self {
            guard filter else { return self }
            let selected = requests.filter { $0.id.map(ids.contains) == true }
            let groups = Set(selected.compactMap(\.collectionID))
            return Self(
                format: format,
                collections: collections.filter { $0.id.map(groups.contains) == true },
                requests: selected, environments: environments,
                selectedEnvironmentID: selectedEnvironmentID)
        }
    }

    public static func targets(_ data: Data) throws -> TargetInventory {
        let project = try parse(data, file: 1)
        let native = project.format == "native"
        guard native || project.format == "postman", let root = project.entries.first?.fields
        else { throw ComparisonError.unsupported }

        func name(_ row: Object) throws -> String {
            if !native && row[JSONKey("name")] == nil { return "" }
            guard case .string(let bytes) = row[JSONKey("name")], bytes.count <= 4096
            else { throw ComparisonError.unsupported }
            return String(decoding: bytes, as: UTF8.self)
        }
        func id(_ value: JSONValue?) throws -> UUID? {
            guard let value, value != .null else { return nil }
            guard case .string(let bytes) = value, bytes.count == 36,
                let uuid = UUID(uuidString: String(decoding: bytes, as: UTF8.self))
            else { throw ComparisonError.unsupported }
            return uuid
        }
        func groups(_ key: String) throws -> [TargetInventory.Group] {
            guard native else { return [] }
            guard case .array(let rows) = root[JSONKey(key)], rows.count <= 10_000
            else { throw ComparisonError.unsupported }
            var seen = Set<UUID>()
            return try rows.map { row in
                try Task.checkCancellation()
                guard case .object(let fields) = row, let uuid = try id(fields[JSONKey("id")]),
                    seen.insert(uuid).inserted
                else { throw ComparisonError.unsupported }
                return TargetInventory.Group(name: try name(fields), id: uuid, pointer: nil)
            }
        }
        func method(_ fields: Object) -> String? {
            let value = fields[JSONKey(native ? "method" : "request.method")]
            if !native && value == nil { return "GET" }
            guard case .string(let bytes) = value, bytes.count <= 7 else { return nil }
            let verb = String(decoding: bytes, as: UTF8.self)
            return ["GET", "HEAD", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"].contains(verb)
                ? verb : nil
        }

        var collections = try groups("collections")
        let collectionIDs = Set(collections.compactMap(\.id))
        let environments = try groups("environments")
        let selected = native ? try id(root[JSONKey("selectedEnvironmentID")]) : nil
        if let selected, !environments.contains(where: { $0.id == selected }) {
            throw ComparisonError.unsupported
        }
        var requests = [TargetInventory.Request]()
        for entry in project.entries.dropFirst() {
            try Task.checkCancellation()
            let fields = entry.fields
            let pointer = entry.location.pointer
            if entry.kind == "folder" {
                // The file runner accepts 32 nested folders and one final request.
                guard pointer.components(separatedBy: "/item/").count <= 33 else {
                    throw ComparisonError.limit
                }
                collections.append(.init(name: try name(fields), id: nil, pointer: pointer))
                continue
            }
            let collection = native ? try id(fields[JSONKey("collectionID")]) : nil
            if let collection, !collectionIDs.contains(collection) {
                throw ComparisonError.unsupported
            }
            let folder = pointer.range(of: "/item/", options: .backwards).map {
                String(pointer[..<$0.lowerBound])
            }
            requests.append(
                .init(
                    name: try name(fields), method: method(fields),
                    id: native ? UUID(uuidString: entry.id) : nil, collectionID: collection,
                    pointer: native ? nil : pointer, folderPointer: folder == "" ? nil : folder))
        }
        return TargetInventory(
            format: project.format, collections: collections, requests: requests,
            environments: environments, selectedEnvironmentID: selected)
    }
}
