import Foundation

public enum HTTPieDesktopImportError: LocalizedError {
    case invalid, unsupported, postmanCollection, unsupportedEnvironment, unsupportedSettings
    public var errorDescription: String? {
        switch self {
        case .unsupportedSettings:
            "This HTTPie selection contains unknown settings or profiles. Remove them or select a portable request. No data was applied."
        case .unsupportedEnvironment:
            "Include the parent environment when exporting. To preserve disabled variables, select Include Rill editing data for round trips."
        case .invalid:
            "Expected a bounded HTTPie Desktop 1.0.0 JSON workspace, collection, request or environment export."
        case .postmanCollection:
            "This file is a Postman collection. Choose Import Postman JSON… to import it; it is not an HTTPie Desktop export."
        case .unsupported:
            "The HTTPie export contains a mismatched path parameter, unsupported auth or malformed body. No data was applied."
        }
    }
}
/// No local path, Keychain or network access occurs while reading a document.
public enum HTTPieDesktopImporter {
    public static func load(from url: URL) throws -> ForeignWorkspaceImport {
        try parse(BoundedFileInput.read(url, limit: ResourceLimits.workspaceBytes))
    }
    public static func parse(_ input: Data, restoreEditingData: Bool = false) throws
        -> ForeignWorkspaceImport
    {
        try WorkspaceFile.checkJSONBounds(input)
        let data = input.starts(with: [0xef, 0xbb, 0xbf]) ? Data(input.dropFirst(3)) : input
        guard String(data: data, encoding: .utf8) != nil,
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw HTTPieDesktopImportError.invalid }
        if let info = root["info"] as? [String: Any], let schema = info["schema"] as? String,
            URL(string: schema)?.host == "schema.getpostman.com"
        {
            throw HTTPieDesktopImportError.postmanCollection
        }
        guard let meta = root["meta"] as? [String: Any], meta["format"] as? String == "httpie",
            meta["version"] as? String == "1.0.0",
            let kind = meta["contentType"] as? String, let entry = root["entry"] as? [String: Any]
        else { throw HTTPieDesktopImportError.invalid }
        let adapter = Adapter()
        if let extra = root["rillEditing"] as? Object {
            if restoreEditingData {
                adapter.extras = try HTTPieEditingData(extra)
                adapter.warnings.insert(
                    "Restoring Rill editing data for matching entries, including alternate form fields and environment parents."
                )
            } else {
                adapter.warnings.insert(
                    "Rill editing data was skipped. Only HTTPie entries will be imported.")
            }
        }
        return try adapter.decode(entry, kind: kind)
    }
    private typealias Object = [String: Any]
    private final class Adapter {
        var workspace = Workspace()
        var draftIDs = Set<UUID>()
        var extras: HTTPieEditingData?
        var secrets: [UUID: String] = [:]
        var warnings: Set<String> = []
        func rows(_ value: Any?) throws -> [[String: Any]] {
            guard let rows = value as? [[String: Any]], rows.count <= 10_000 else {
                throw HTTPieDesktopImportError.invalid
            }
            return rows
        }
        func checkSettings(_ object: [String: Any], allowed: Set<String>) throws {
            guard object.keys.allSatisfy(allowed.contains) else {
                throw HTTPieDesktopImportError.unsupportedSettings
            }
        }
        func flag(_ value: Any?) throws -> Bool {
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID()
            else { throw HTTPieDesktopImportError.invalid }
            return number.boolValue
        }
        func fields(_ value: Any?) throws -> [Field] {
            try rows(value).map { row in
                try checkSettings(row, allowed: ["name", "value", "enabled"])
                guard let name = row["name"] as? String, let value = row["value"] as? String
                else { throw HTTPieDesktopImportError.invalid }
                var field = Field(name: name, value: value)
                field.enabled = try flag(row["enabled"])
                return field
            }
        }
        func icon(_ value: Any?) throws -> WorkspaceIcon? {
            guard let value else { return nil }
            guard let icon = value as? Object, let name = icon["name"] as? String,
                let color = icon["color"] as? String
            else { throw HTTPieDesktopImportError.invalid }
            let result = WorkspaceIcon(name: name, color: color)
            try checkSettings(icon, allowed: ["name", "color"])
            guard result.valid else { throw HTTPieDesktopImportError.invalid }
            return result
        }
        func secret(_ value: String) throws -> String {
            guard value.utf8.count <= 1024 * 1024 else { throw HTTPieDesktopImportError.invalid }
            let secret = NamedSecret(name: "httpie-" + UUID().uuidString)
            if workspace.namedSecrets == nil { workspace.namedSecrets = [] }
            workspace.namedSecrets?.append(secret)
            secrets[secret.id] = value
            return secret.name
        }
        func auth(_ value: Any?, into request: inout RequestDraft) throws {
            guard let source = value as? Object, let type = source["type"] as? String else {
                throw HTTPieDesktopImportError.invalid
            }
            try checkSettings(source, allowed: ["type", "credentials", "target"])
            request.inheritsCollectionAuth = type == "inherited"
            if type == "inherited" {
                guard request.collectionID != nil else {
                    throw HTTPieDesktopImportError.unsupported
                }
                return
            }
            if type == "none" { return }
            guard let credentials = source["credentials"] as? Object,
                let username = credentials["username"] as? String,
                let password = credentials["password"] as? String,
                password.utf8.count <= 1024 * 1024
            else { throw HTTPieDesktopImportError.invalid }
            try checkSettings(credentials, allowed: ["username", "password"])
            request.credential = password
            switch type {
            case "basic":
                request.auth = .basic
                request.username = username
            case "bearer":
                guard username.isEmpty else { throw HTTPieDesktopImportError.unsupported }
                request.auth = .bearer
            case "apiKey":
                guard !username.isEmpty, let target = source["target"] as? String,
                    ["headers", "params"].contains(target)
                else { throw HTTPieDesktopImportError.unsupported }
                request.auth = .apiKey
                request.apiKeyName = username
                request.apiKeyLocation = target == "params" ? .query : .header
            default: throw HTTPieDesktopImportError.unsupported
            }
        }
        func body(_ object: Object, into request: inout RequestDraft) throws {
            try checkSettings(object, allowed: ["type", "text", "form", "graphql", "file"])
            guard let type = object["type"] as? String else {
                throw HTTPieDesktopImportError.invalid
            }
            let active = type == "none" ? nil : object[type] as? Object
            guard type == "none" || active != nil else { throw HTTPieDesktopImportError.invalid }
            var formMode = RequestBodyMode.form
            if let value = object["text"] {
                guard let text = value as? Object, let raw = text["value"] as? String,
                    let mime = text["format"] as? String,
                    ["text/plain", "application/json", "application/xml", "text/yaml"].contains(
                        mime)
                else { throw HTTPieDesktopImportError.unsupported }
                try checkSettings(text, allowed: ["format", "value"])
                request.body = raw
                request.contentType = mime
                request.hasTextAlternative = true
            }
            if let value = object["graphql"] {
                guard let gql = value as? Object, let query = gql["query"] as? String,
                    let variables = gql["variables"] as? String, gql["operationName"] == nil
                else { throw HTTPieDesktopImportError.unsupported }
                try checkSettings(gql, allowed: ["query", "variables"])
                var configuration = GraphQLConfiguration()
                configuration.query = query
                configuration.variables = variables
                if type == "graphql" {
                    guard request.method == .POST else {
                        throw HTTPieDesktopImportError.unsupported
                    }
                    request.graphql = configuration
                } else {
                    request.inactiveGraphQL = configuration
                }
            }
            func fileName(_ object: Any?) throws -> String {
                guard let info = object as? Object, let name = info["name"] as? String,
                    !name.isEmpty, name.utf8.count <= 4096, !name.contains("\0")
                else {
                    throw HTTPieDesktopImportError.invalid
                }
                try checkSettings(info, allowed: ["name"])
                warnings.insert(
                    "Upload filenames are placeholders. Select local files again before sending.")
                return name
            }
            if let value = object["file"] {
                request.binaryFile = try CommandImporter.reference(fileName(value))
                request.binaryContentType = "application/octet-stream"
            }
            if let value = object["form"] {
                guard let form = value as? Object else { throw HTTPieDesktopImportError.invalid }
                try checkSettings(form, allowed: ["fields", "isMultipart"])
                let multipart = try flag(form["isMultipart"])
                formMode = multipart ? .multipart : .form
                var parts: [MultipartPart] = []
                var fields: [Field] = []
                for row in try rows(form["fields"]) {
                    try checkSettings(row, allowed: ["name", "type", "file", "enabled", "value"])
                    guard let name = row["name"] as? String, let kind = row["type"] as? String
                    else {
                        throw HTTPieDesktopImportError.invalid
                    }
                    var field = Field(name: name)
                    field.enabled = try flag(row["enabled"])
                    var part = MultipartPart()
                    part.name = name
                    part.enabled = field.enabled
                    switch kind {
                    case "text":
                        guard let value = row["value"] as? String else {
                            throw HTTPieDesktopImportError.invalid
                        }
                        field.value = value
                        part.value = value
                    case "file" where multipart:
                        let file = try fileName(row["file"])
                        part.kind = .file
                        part.file = try CommandImporter.reference(file)
                        part.filename = URL(fileURLWithPath: file).lastPathComponent
                        part.contentType = "application/octet-stream"
                    case "filetext":
                        let file = try fileName(row["file"])
                        field.fileTextName = file
                        part.fileTextName = file
                    default: throw HTTPieDesktopImportError.unsupported
                    }
                    if multipart { parts.append(part) } else { fields.append(field) }
                }
                if multipart { request.multipartParts = parts } else { request.formFields = fields }
            }
            switch type {
            case "none", "graphql": request.bodyMode = RequestBodyMode.none
            case "text": request.bodyMode = .text
            case "file": request.bodyMode = .binary
            case "form": request.bodyMode = formMode
            default: throw HTTPieDesktopImportError.unsupported
            }
        }
        func request(
            _ source: Object, collection: RequestCollection? = nil, isDraft: Bool = false
        ) throws {
            try Task.checkCancellation()
            try checkSettings(
                source,
                allowed: [
                    "id", "name", "method", "url", "headers", "queryParams", "pathParams", "auth",
                    "body",
                ])
            guard workspace.requests.count < 10000, let url = source["url"] as? String,
                let method = source["method"] as? String, let verb = HTTPMethod(rawValue: method),
                let payload = source["body"] as? Object
            else { throw HTTPieDesktopImportError.unsupported }
            var item = RequestDraft(collectionID: collection?.id)
            item.method = verb
            item.url = url
            item.parameters = try fields(source["queryParams"])
            let paths = try fields(source["pathParams"])
            item.pathParameters = paths.isEmpty ? nil : paths
            do { try RequestPathParameters.validate(item) } catch is RequestPathError {
                throw HTTPieDesktopImportError.unsupported
            }
            try auth(source["auth"], into: &item)
            let allHeaders = try fields(source["headers"])
            var seenHeaders = Set<String>()
            let key =
                item.apiKeyName
                ?? workspace.authProfiles?.first { $0.id == collection?.authProfileID }?.apiKeyName
            for field in allHeaders {
                var scratch = RequestDraft()
                try CommandImporter.header(field.name + ": " + field.value, into: &scratch)
                if field.enabled {
                    let name = field.name.lowercased()
                    guard
                        seenHeaders.insert(name).inserted
                            || (HTTPEncoding.canCombine(name) && name != key?.lowercased())
                    else {
                        throw HTTPieDesktopImportError.unsupported
                    }
                    item.headers.append(field)
                }
            }
            try body(payload, into: &item)
            var unsaved = isDraft
            if let extras {
                if let metadata = try extras.record(source) {
                    try extras.restoreRequest(metadata, into: &item, decode: body)
                    if let state = metadata["state"] {
                        switch state as? String {
                        case "draft": unsaved = true
                        case "unfiled" where collection == nil: unsaved = false
                        default: throw HTTPieDesktopImportError.unsupportedSettings
                        }
                    }
                } else {
                    warnings.insert("Changed or missing entries use the HTTPie data alone.")
                }
            }
            let deferred = url.isEmpty || url.contains("{{")
            if deferred
                && url.range(of: #"^(?:[^:/?#]+://)?[^/?#]*@"#, options: .regularExpression) != nil
            {
                throw HTTPieDesktopImportError.unsupported
            }
            if deferred { item.url = "https://template.invalid/" }
            let parsed = try CommandImporter.finalize(item, warnings: [])
            item = parsed.request
            if deferred { item.url = url }
            let retained = Set(item.headers.map(\.id))
            item.headers = allHeaders.filter { !$0.enabled || retained.contains($0.id) }
            if item.inheritsCollectionAuth == true {
                guard item.auth == .none else { throw HTTPieDesktopImportError.unsupported }
                item.updateInheritedProfile(collection?.authProfileID)
            }
            item.name = source["name"] as? String ?? "Imported request"
            guard item.name.utf8.count <= 4096 else { throw HTTPieDesktopImportError.invalid }
            if unsaved { draftIDs.insert(item.id) }
            workspace.requests.append(item)
            warnings.formUnion(parsed.warnings.filter { !$0.hasPrefix("Unspecified defaults") })
        }
        func collection(_ source: Object) throws {
            try checkSettings(source, allowed: ["id", "icon", "name", "auth", "requests"])
            var group = RequestCollection(name: source["name"] as? String ?? "Imported collection")
            group.icon = try icon(source["icon"])
            var draft = RequestDraft()
            try auth(source["auth"], into: &draft)
            if draft.auth != .none {
                var profile = AuthenticationProfile()
                profile.name = group.name + " authentication"
                profile.kind = draft.auth
                profile.username = draft.username
                profile.apiKeyName = draft.apiKeyName ?? ""
                profile.apiKeyLocation = draft.apiKeyLocation ?? .header
                if draft.credential.range(
                    of: #"^\{\{[a-zA-Z0-9_.-]{1,128}\}\}$"#, options: .regularExpression) != nil
                {
                    profile.credentialVariable = String(draft.credential.dropFirst(2).dropLast(2))
                } else {
                    profile.secretName = try secret(draft.credential)
                }
                group.authProfileID = profile.id
                if workspace.authProfiles == nil { workspace.authProfiles = [] }
                workspace.authProfiles?.append(profile)
            }
            workspace.collections.append(group)
            for row in try rows(source["requests"]) { try request(row, collection: group) }
        }
        func environment(_ source: Object) throws {
            try checkSettings(
                source, allowed: ["id", "color", "name", "isDefault", "isLocalOnly", "variables"])
            var environment = Environment(name: source["name"] as? String ?? "Default")
            environment.isDefault = try flag(source["isDefault"])
            environment.isLocalOnly = try flag(source["isLocalOnly"])
            if let value = source["color"] {
                guard let color = value as? String, WorkspaceIcon.colors.contains(color) else {
                    throw HTTPieDesktopImportError.invalid
                }
                environment.color = color
            }
            var seen = Set<String>()
            for row in try rows(source["variables"]) {
                try checkSettings(row, allowed: ["id", "name", "value", "isSecret"])
                guard let name = row["name"] as? String, !name.isEmpty, seen.insert(name).inserted,
                    let value = row["value"] as? String
                else { throw HTTPieDesktopImportError.invalid }
                let masked = try flag(row["isSecret"])
                var field = Field(
                    name: name, value: masked ? "{{secret:" + (try secret(value)) + "}}" : value)
                if masked { field.isMasked = true }
                environment.variables.append(field)
            }
            if let extras, try !extras.rememberEnvironment(source, environment: environment) {
                warnings.insert("Changed or missing entries use the HTTPie data alone.")
            }
            workspace.environments.append(environment)
        }
        func decode(_ entry: Object, kind: String) throws -> ForeignWorkspaceImport {
            switch kind {
            case "workspace":
                try checkSettings(
                    entry, allowed: ["id", "name", "icon", "collections", "drafts", "environments"])
                if let raw = entry["name"] {
                    guard let name = raw as? String,
                        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        !name.contains("\0"), name.utf8.count <= 256
                    else { throw HTTPieDesktopImportError.invalid }
                    workspace.name = name
                }
                workspace.icon = try icon(entry["icon"])
                let groups = try rows(entry["collections"])
                let environments = try rows(entry["environments"])
                guard groups.count <= 1000, environments.count <= 1000 else {
                    throw HTTPieDesktopImportError.invalid
                }
                for item in groups { try collection(item) }
                for item in try rows(entry["drafts"]) { try request(item, isDraft: true) }
                for item in environments { try environment(item) }
                let defaults = workspace.environments.filter { $0.isDefault == true }
                guard defaults.count <= 1 else { throw HTTPieDesktopImportError.invalid }
                if let base = defaults.first {
                    for i in workspace.environments.indices
                    where workspace.environments[i].id != base.id {
                        workspace.environments[i].parentID = base.id
                    }
                    workspace.selectedEnvironmentID = base.id
                }
            case "collection": try collection(entry)
            case "request": try request(entry)
            case "environment": try environment(entry)
            default: throw HTTPieDesktopImportError.invalid
            }
            try extras?.restoreHierarchy(&workspace)
            try WorkspaceFile.validate(workspace)
            let drafts = workspace.requests.filter { draftIDs.contains($0.id) }
            workspace.requests.removeAll { draftIDs.contains($0.id) }
            warnings.insert(
                "Collection authentication stays linked. Select the intended environment before Send. Local-only flags govern HTTPie export selection."
            )
            return ForeignWorkspaceImport(
                workspace: workspace, warnings: warnings.sorted(), secretValues: secrets,
                drafts: drafts)
        }
    }
}
