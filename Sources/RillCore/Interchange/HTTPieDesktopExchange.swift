import Foundation

/// Positions, not display names, identify rows. Filter the source before translating
/// inherited auth or creating secret descriptors for imported environments.
public struct HTTPieDesktopDocument: Sendable {
    static let exportSource = "Rill"
    public struct Row: Identifiable, Sendable {
        public let id: String
        public let group: String
        public let name: String
        public let requestID: UUID?
        public let isEnvironment: Bool
        init(
            _ id: String, _ group: String, _ name: String, requestID: UUID? = nil,
            environment: Bool = false
        ) {
            self.id = id
            self.group = String(group.prefix(250))
            self.name = String(name.prefix(250))
            self.requestID = requestID
            isEnvironment = environment
        }
    }
    public let rows: [Row]
    private let source: Data?
    private let native: Workspace?
    private typealias Object = [String: Any]

    public init(workspace: Workspace, drafts: [RequestDraft] = []) {
        var workspace = workspace
        workspace.history = []
        let overrides = Dictionary(
            drafts.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let saved = Set(workspace.requests.map(\.id))
        workspace.requests =
            workspace.requests.map { overrides[$0.id] ?? $0 }
            + drafts.filter { !saved.contains($0.id) }
        let groups = Dictionary(
            workspace.collections.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        rows =
            workspace.requests.map {
                Row(
                    $0.id.uuidString, $0.collectionID.flatMap { groups[$0] } ?? "Unfiled",
                    $0.name, requestID: $0.id)
            }
            + workspace.environments.map {
                Row("environment/" + $0.id.uuidString, "Environments", $0.name, environment: true)
            }
        source = nil
        native = workspace
    }

    public init(url: URL) throws { try self.init(data: WorkspaceFile.readBounded(from: url)) }
    public init(data: Data) throws {
        source = data
        native = nil
        var items: [Row] = []
        _ = try Self.filtered(data, selected: nil) { items.append($0) }
        rows = items
    }

    private static func filtered(_ data: Data, selected: Set<String>?, collect: (Row) -> Void)
        throws -> Data
    {
        try WorkspaceFile.checkJSONBounds(data)
        guard var root = try JSONSerialization.jsonObject(with: data) as? Object,
            let meta = root["meta"] as? Object, meta["format"] as? String == "httpie",
            meta["version"] as? String == "1.0.0", let kind = meta["contentType"] as? String,
            var entry = root["entry"] as? Object
        else {
            _ = try HTTPieDesktopImporter.parse(data)
            throw HTTPieDesktopImportError.invalid
        }
        var count = 0
        func include(_ item: Object, _ id: String, _ group: String, _ environment: Bool = false)
            throws -> Bool
        {
            try Task.checkCancellation()
            count += 1
            guard count <= 12000 else { throw HTTPieDesktopImportError.invalid }
            collect(Row(id, group, item["name"] as? String ?? "Untitled", environment: environment))
            return selected?.contains(id) ?? true
        }
        func list(_ value: Any?, _ prefix: String, _ group: String, _ environment: Bool = false)
            throws -> [Object]
        {
            guard let objects = value as? [Object], objects.count <= 10000 else {
                throw HTTPieDesktopImportError.invalid
            }
            return try objects.enumerated().compactMap { index, object in
                try include(object, "\(prefix)/\(index)", group, environment) ? object : nil
            }
        }
        func collection(_ object: Object, _ index: Int) throws -> Object? {
            var result = object
            let requests = try list(
                object["requests"], "c\(index)", object["name"] as? String ?? "Collection")
            if requests.isEmpty { return nil }
            result["requests"] = requests
            return result
        }
        switch kind {
        case "workspace":
            guard let groups = entry["collections"] as? [Object], groups.count <= 1000 else {
                throw HTTPieDesktopImportError.invalid
            }
            entry["collections"] = try groups.enumerated().compactMap { try collection($1, $0) }
            entry["drafts"] = try list(entry["drafts"], "d", "Drafts")
            entry["environments"] = try list(entry["environments"], "e", "Environments", true)
        case "collection":
            guard let group = try collection(entry, 0) else {
                throw HTTPieDesktopImportError.invalid
            }
            entry = group
        case "request", "environment":
            guard try include(entry, "single", kind.capitalized, kind == "environment") else {
                throw HTTPieDesktopImportError.invalid
            }
        default: throw HTTPieDesktopImportError.invalid
        }
        guard selected != nil else { return data }
        root["entry"] = entry
        return try JSONSerialization.data(withJSONObject: root)
    }

    private func check(_ ids: Set<String>) throws {
        guard !ids.isEmpty, ids.isSubset(of: Set(rows.map(\.id))) else {
            throw HTTPieDesktopImportError.invalid
        }
    }
    public func imported(_ ids: Set<String>) throws -> ForeignWorkspaceImport {
        try check(ids)
        guard let source else { throw HTTPieDesktopImportError.invalid }
        return try HTTPieDesktopImporter.parse(Self.filtered(source, selected: ids) { _ in })
    }
    public func export(_ ids: Set<String>, to url: URL) throws {
        try WorkspaceFile.atomicWrite(encoded(ids), to: url)
    }
    public func encoded(_ ids: Set<String>) throws -> Data {
        try check(ids)
        guard let native else { throw ForeignExportError.unsupported }
        let requests = native.requests.filter { ids.contains($0.id.uuidString) }
        let groups = Dictionary(grouping: requests, by: \.collectionID)
        let collections: [Object] = try native.collections.compactMap { collection in
            guard let contents = groups[collection.id] else { return nil }
            return [
                "name": collection.name, "auth": ["type": "none"],
                "requests": try contents.map(Self.request),
            ]
        }
        let environments: [Object] = try native.environments.filter {
            ids.contains("environment/" + $0.id.uuidString)
        }.map { environment in
            guard environment.parentID == nil, environment.variables.allSatisfy(\.enabled) else {
                throw HTTPieDesktopImportError.unsupportedEnvironment
            }
            let variables: [Object] = environment.variables.map { field in
                let masked =
                    field.value.contains("secret:") || HTTPEncoding.isSensitiveField(field.name)
                return ["name": field.name, "value": masked ? "" : field.value, "isSecret": masked]
            }
            return [
                "name": environment.name, "variables": variables, "isLocalOnly": true,
                "isDefault": false,
            ]
        }
        let unfiled = try (groups[nil] ?? []).map(Self.request)
        let groupIDs = Set(native.collections.map(\.id))
        guard
            requests.allSatisfy({ r in
                r.collectionID.map(groupIDs.contains) ?? true
            })
        else { throw ForeignExportError.unsupported }
        let entry: Object
        let kind: String
        if requests.count == 1 && environments.isEmpty {
            kind = "request"
            entry = try Self.request(requests[0])
        } else if environments.count == 1 && requests.isEmpty {
            kind = "environment"
            entry = environments[0]
        } else if collections.count == 1 && environments.isEmpty && unfiled.isEmpty {
            kind = "collection"
            entry = collections[0]
        } else {
            kind = "workspace"
            entry = [
                "name": "Rill", "collections": collections, "drafts": unfiled,
                "environments": environments,
            ]
        }
        let result = try JSONSerialization.data(
            withJSONObject: [
                "entry": entry,
                "meta": [
                    "format": "httpie", "version": "1.0.0", "contentType": kind,
                    "source": Self.exportSource,
                ],
            ], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        guard result.count <= ResourceLimits.workspaceBytes else {
            throw ForeignExportError.tooLarge
        }
        // Fail before writing an export that Rill cannot read back.
        _ = try HTTPieDesktopImporter.parse(result)
        return result
    }
    private static func request(_ r: RequestDraft) throws -> Object {
        try Task.checkCancellation()
        guard r.authProfileID == nil, r.tlsProfileID == nil else {
            throw ForeignExportError.unsupported
        }
        let keyName = r.auth == .apiKey ? r.apiKeyName?.lowercased() : nil
        if let url = URLComponents(string: r.url) {
            guard url.user == nil, url.password == nil,
                keyName == nil
                    || !((url.queryItems ?? []).contains { $0.name.lowercased() == keyName })
            else { throw ForeignExportError.unsupported }
        }
        func fields(_ source: [Field], form: Bool = false) -> [Object] {
            source.map {
                let masked =
                    HTTPEncoding.isSensitiveField($0.name) || $0.value.contains("secret:")
                    || $0.name.lowercased() == keyName
                var field: Object = [
                    "enabled": $0.enabled && !masked, "name": $0.name,
                    "value": masked ? "" : $0.value,
                ]
                if form { field["type"] = "text" }
                return field
            }
        }
        var body: Object = ["type": "none"]
        if let gql = r.graphql {
            guard gql.operationName.isEmpty else { throw ForeignExportError.unsupported }
            body = [
                "type": "graphql", "graphql": ["query": gql.query, "variables": gql.variables],
            ]
        } else {
            switch r.bodyMode ?? (r.body.isEmpty ? .none : .text) {
            case .none: break
            case .text:
                guard
                    ["text/plain", "application/json", "application/xml", "text/yaml"].contains(
                        r.contentType)
                else {
                    throw ForeignExportError.unsupported
                }
                body = ["type": "text", "text": ["format": r.contentType, "value": r.body]]
            case .form:
                body = [
                    "type": "form",
                    "form": [
                        "isMultipart": false, "fields": fields(r.formFields ?? [], form: true),
                    ],
                ]
            case .multipart:
                let parts = try (r.multipartParts ?? []).map { part in
                    try Task.checkCancellation()
                    guard part.kind == .text, part.contentType == "text/plain", part.file == nil,
                        part.filename.isEmpty
                    else { throw ForeignExportError.unsupported }
                    var field = Field(name: part.name, value: part.value)
                    field.enabled = part.enabled
                    return field
                }
                body = [
                    "type": "form",
                    "form": ["isMultipart": true, "fields": fields(parts, form: true)],
                ]
            case .binary: throw ForeignExportError.unsupported
            }
        }
        var auth: Object = ["type": "none"]
        if r.auth != .none {
            auth["type"] = r.auth == .apiKey ? "apiKey" : r.auth == .basic ? "basic" : "bearer"
            auth["credentials"] = [
                "username": r.auth == .apiKey
                    ? r.apiKeyName ?? "" : r.auth == .basic ? r.username : "", "password": "",
            ]
            if r.auth == .apiKey {
                auth["target"] = r.apiKeyLocation == .query ? "params" : "headers"
            }
        }
        return [
            "name": r.name, "method": r.method.rawValue, "url": r.url,
            "headers": fields(r.headers), "queryParams": fields(r.parameters), "pathParams": [],
            "auth": auth, "body": body,
        ]
    }
}
