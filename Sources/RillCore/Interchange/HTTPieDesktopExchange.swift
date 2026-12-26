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
        public let isPrivate: Bool
        public init(
            _ id: String, _ group: String, _ name: String, requestID: UUID? = nil,
            environment: Bool = false, isPrivate: Bool = false
        ) {
            self.id = id
            self.group = String(group.prefix(250))
            self.name = String(name.prefix(250))
            self.requestID = requestID
            isEnvironment = environment
            self.isPrivate = isPrivate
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
        let nonempty = Set(workspace.requests.compactMap(\.collectionID))
        rows =
            workspace.requests.map {
                Row(
                    $0.id.uuidString, $0.collectionID.flatMap { groups[$0] } ?? "Unfiled",
                    $0.name, requestID: $0.id,
                    isPrivate: $0.collectionID == nil || overrides[$0.id] != nil)
            }
            + workspace.environments.map {
                Row(
                    "environment/" + $0.id.uuidString, "Environments", $0.name, environment: true,
                    isPrivate: $0.isLocalOnly ?? true)
            }
            + workspace.collections.filter { !nonempty.contains($0.id) }.map {
                Row("empty/" + $0.id.uuidString, "Empty collections", $0.name)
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
            if requests.isEmpty {
                guard (object["requests"] as? [Object])?.isEmpty == true,
                    try include(object, "empty/\(index)", "Empty collections")
                else { return nil }
            }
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
    public func export(
        _ ids: Set<String>, to url: URL, shape: Shape = .automatic,
        embedding variables: Environment? = nil
    ) throws {
        try WorkspaceFile.atomicWrite(encoded(ids, shape: shape, embedding: variables), to: url)
    }
    public enum Shape: String, CaseIterable, Sendable {
        case automatic = "Automatic", collection = "Collection", workspace = "Workspace"
    }
    public func encoded(
        _ ids: Set<String>, shape: Shape = .automatic, embedding variables: Environment? = nil
    ) throws -> Data {
        try check(ids)
        guard let native else { throw ForeignExportError.unsupported }
        let requests = native.requests.filter { ids.contains($0.id.uuidString) }
        let selected = native.environments.filter {
            ids.contains("environment/" + $0.id.uuidString)
        }
        let groups = Dictionary(grouping: requests, by: \.collectionID)
        let context = Encoder(
            workspace: native,
            variables: variables.map { environment in
                var visible = environment
                visible.variables.removeAll {
                    $0.isMasked == true || HTTPEncoding.isSensitiveField($0.name)
                        || $0.value.contains("secret:")
                }
                return WorkflowEngine.variables(in: visible)
            }, selected: Set(selected.map(\.id)))
        let entry: Object
        let kind: String
        let hasEmpty = ids.contains { $0.hasPrefix("empty/") }
        if shape == .automatic && requests.count == 1 && selected.isEmpty && !hasEmpty {
            kind = "request"
            entry = try context.request(requests[0])
        } else if shape == .automatic && selected.count == 1 && requests.isEmpty && !hasEmpty {
            kind = "environment"
            entry = try context.environment(selected[0], base: nil)
        } else {
            let collections: [Object] = try native.collections.compactMap { collection in
                let contents = groups[collection.id] ?? []
                guard !contents.isEmpty || ids.contains("empty/" + collection.id.uuidString) else {
                    return nil
                }
                var parent = RequestDraft()
                parent.authProfileID = collection.authProfileID
                var object: Object = [
                    "name": collection.name,
                    "auth": try context.authentication(context.effective(parent)),
                    "requests": try contents.map { try context.request($0, parent: collection) },
                ]
                if let icon = collection.icon {
                    object["icon"] = ["name": icon.name, "color": icon.color]
                }
                return object
            }
            let unfiled = try (groups[nil] ?? []).map { try context.request($0) }
            let groupIDs = Set(native.collections.map(\.id))
            guard requests.allSatisfy({ $0.collectionID.map(groupIDs.contains) ?? true }) else {
                throw ForeignExportError.unsupported
            }
            if shape != .workspace && collections.count == 1 && selected.isEmpty && unfiled.isEmpty
            {
                kind = "collection"
                entry = collections[0]
            } else {
                guard shape != .collection else { throw ForeignExportError.unsupported }
                kind = "workspace"
                let base = selected.first { $0.isDefault == true }?.id
                var object: Object = [
                    "name": native.name ?? "Rill", "collections": collections, "drafts": unfiled,
                    "environments": try selected.map { try context.environment($0, base: base) },
                ]
                if let icon = native.icon {
                    object["icon"] = ["name": icon.name, "color": icon.color]
                }
                entry = object
            }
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
        _ = try HTTPieDesktopImporter.parse(result)
        return result
    }

    private struct Encoder {
        let workspace: Workspace
        let variables: [String: String]?
        let selected: Set<UUID>

        func text(_ raw: String) throws -> String {
            guard let variables else { return raw }
            return try VariableExpansion.resolve(raw, values: variables)
        }
        func environment(_ source: Environment, base: UUID?) throws -> Object {
            guard source.variables.allSatisfy(\.enabled) else {
                throw HTTPieDesktopImportError.unsupportedEnvironment
            }
            var source = source
            if let parent = source.parentID, parent != base {
                var ancestor: UUID? = parent
                var visited = Set<UUID>()
                while let id = ancestor {
                    guard selected.contains(id), visited.insert(id).inserted,
                        let environment = workspace.environments.first(where: { $0.id == id })
                    else { throw HTTPieDesktopImportError.unsupportedEnvironment }
                    ancestor = environment.parentID
                }
                source = try EnvironmentResolver.resolve(source.id, in: workspace.environments)
            }
            let variables: [Object] = source.variables.map { field in
                let masked =
                    field.isMasked == true || field.value.contains("secret:")
                    || HTTPEncoding.isSensitiveField(field.name)
                return ["name": field.name, "value": masked ? "" : field.value, "isSecret": masked]
            }
            var object: Object = [
                "name": source.name, "variables": variables,
                "isLocalOnly": source.isLocalOnly ?? true,
                "isDefault": source.isDefault ?? false,
            ]
            object["color"] = source.color
            return object
        }
        func effective(_ draft: RequestDraft) throws -> RequestDraft {
            if let id = draft.tlsProfileID {
                guard let profile = workspace.tlsProfiles?.first(where: { $0.id == id }),
                    profile.mode == .system, profile.identityReference == nil,
                    !profile.requiresClientIdentity, profile.anchors.isEmpty
                else { throw ForeignExportError.unsupported }
            }
            if let id = draft.authProfileID {
                guard let profile = workspace.authProfiles?.first(where: { $0.id == id }),
                    profile.oauth == nil
                else { throw ForeignExportError.unsupported }
                var copy = draft
                copy.auth = profile.kind
                copy.username = profile.username
                copy.apiKeyName = profile.apiKeyName
                copy.apiKeyLocation = profile.apiKeyLocation
                copy.credential = profile.credentialVariable.map { "{{" + $0 + "}}" } ?? ""
                return copy
            }
            if draft.inheritsCollectionAuth == true {
                return try AuthenticationProfiles.applying(to: draft, profiles: [])
            }
            return draft
        }
        func authentication(_ draft: RequestDraft) throws -> Object {
            guard draft.auth != .none else { return ["type": "none"] }
            let apiKey = draft.auth == .apiKey
            let username =
                apiKey ? draft.apiKeyName ?? "" : draft.auth == .basic ? draft.username : ""
            // Keep symbolic environment references, never look up or include a password.
            let password =
                draft.credential.range(
                    of: #"^\{\{[a-zA-Z0-9_-]+\}\}$"#, options: .regularExpression) == nil
                ? "" : draft.credential
            var auth: Object = [
                "type": apiKey ? "apiKey" : draft.auth == .basic ? "basic" : "bearer",
                "credentials": ["username": try text(username), "password": password],
            ]
            if apiKey { auth["target"] = draft.apiKeyLocation == .query ? "params" : "headers" }
            return auth
        }
        func request(_ draft: RequestDraft, parent: RequestCollection? = nil) throws -> Object {
            try Task.checkCancellation()
            let r = try effective(draft)
            let keyName = r.auth == .apiKey ? try text(r.apiKeyName ?? "").lowercased() : nil
            let address = try text(r.url)
            if let url = URLComponents(string: address) {
                guard url.user == nil, url.password == nil,
                    keyName == nil
                        || !(url.queryItems ?? []).contains(where: {
                            $0.name.lowercased() == keyName
                        })
                else { throw ForeignExportError.unsupported }
            }
            func field(_ field: Field, form: Bool = false) throws -> Object {
                let name = try text(field.name)
                let masked =
                    field.isMasked == true || HTTPEncoding.isSensitiveField(name)
                    || field.value.contains("secret:") || name.lowercased() == keyName
                var result: Object = [
                    "enabled": field.enabled && !masked, "name": name,
                    "value": masked ? "" : try text(field.value),
                ]
                if form {
                    result["type"] = "text"
                    if let filename = field.fileTextName {
                        result["type"] = "filetext"
                        result["file"] = ["name": URL(fileURLWithPath: filename).lastPathComponent]
                        result["value"] = nil
                    }
                }
                return result
            }
            let mode = r.bodyMode ?? (r.body.isEmpty ? .none : .text)
            var body: Object = ["type": "none"]
            if let gql = r.graphql ?? r.inactiveGraphQL {
                let query = gql.operationName.isEmpty ? gql.query : try GraphQL.singleOperation(gql)
                body["graphql"] = ["query": try text(query), "variables": try text(gql.variables)]
            }
            if mode == .text || !r.body.isEmpty || r.hasTextAlternative == true {
                guard
                    ["text/plain", "application/json", "application/xml", "text/yaml"].contains(
                        r.contentType)
                else { throw ForeignExportError.unsupported }
                body["text"] = ["format": r.contentType, "value": try text(r.body)]
            }
            if let file = r.binaryFile {
                body["file"] = ["name": URL(fileURLWithPath: file.path).lastPathComponent]
            } else if mode == .binary {
                throw ForeignExportError.unsupported
            }
            let multipart = mode == .multipart || (mode != .form && r.multipartParts != nil)
            if multipart {
                let parts: [Object] = try (r.multipartParts ?? []).map { part in
                    try Task.checkCancellation()
                    if part.kind == .file {
                        guard let file = part.file else { throw ForeignExportError.unsupported }
                        let filename =
                            part.filename.isEmpty
                            ? URL(fileURLWithPath: file.path).lastPathComponent : part.filename
                        return [
                            "type": "file", "name": try text(part.name), "enabled": part.enabled,
                            "file": ["name": URL(fileURLWithPath: filename).lastPathComponent],
                        ]
                    }
                    guard part.kind == .text, part.contentType == "text/plain", part.file == nil,
                        part.filename.isEmpty
                    else { throw ForeignExportError.unsupported }
                    var item = Field(name: part.name, value: part.value)
                    item.enabled = part.enabled
                    item.fileTextName = part.fileTextName
                    return try field(item, form: true)
                }
                body["form"] = ["isMultipart": true, "fields": parts]
            } else if mode == .form || r.formFields != nil {
                body["form"] = [
                    "isMultipart": false,
                    "fields": try (r.formFields ?? []).map { try field($0, form: true) },
                ]
            }
            switch mode {
            case .none: break
            case .text: body["type"] = "text"
            case .form, .multipart: body["type"] = "form"
            case .binary: body["type"] = "file"
            }
            if r.graphql != nil { body["type"] = "graphql" }
            let auth: Object
            if let parent, draft.usesCollectionAuth, parent.authProfileID == draft.authProfileID {
                auth = ["type": "inherited"]
            } else {
                auth = try authentication(r)
            }
            return [
                "name": r.name, "method": r.method.rawValue, "url": address,
                "headers": try r.headers.map { try field($0) },
                "queryParams": try r.parameters.map { try field($0) },
                "pathParams": try (r.pathParameters ?? []).map { try field($0) },
                "auth": auth, "body": body,
            ]
        }
    }
}
