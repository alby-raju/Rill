import Foundation
import RillCore

/// A single bounded in-memory conversion for the optional browser service. This
/// dispatch never runs an imported command or opens a caller-supplied local path.
enum WebTools {
    private struct Input: Decodable {
        let op: String
        let text: String?
        let format: String?
        let path: String?
        let selected: [String]?
        let graphql: GraphQLConfiguration?
        let schema: String?
        let before: String?
        let after: String?
        let workspace: Workspace?
        let drafts: [RequestDraft]?
        let request: RequestDraft?
        let authDefaults: [String: CollectionAuth]?
        let editingData: Bool?
        let shape: String?
    }

    private struct CollectionAuth: Decodable {
        let auth: AuthKind
        let username: String?
        let apiKeyName: String?
        let apiKeyLocation: APIKeyLocation?
    }

    static func run() throws {
        let handle = FileHandle.standardInput
        var bytes = Data()
        while let part = try handle.read(upToCount: 65536), !part.isEmpty {
            guard bytes.count + part.count <= 16 * 1024 * 1024 else { throw CLIError.runtime }
            bytes.append(part)
        }
        try WorkspaceFile.checkJSONBounds(bytes)
        let input = try JSONDecoder().decode(Input.self, from: bytes)
        let output = try JSONSerialization.data(withJSONObject: convert(input))
        guard output.count <= ResourceLimits.workspaceBytes else { throw CLIError.runtime }
        try FileHandle.standardOutput.write(contentsOf: output)
    }

    private static func convert(_ input: Input) throws -> [String: Any] {
        let text = input.text ?? ""
        let format = input.format ?? ""
        let path = input.path ?? ""
        switch input.op {
        case "filter":
            if format == "json" { return ["text": try MessageJSONPath.filter(text, path: path)] }
            return ["text": try MessageMarkup.filter(text, xpath: path, html: format == "html")]
        case "query": return ["text": GraphQL.introspectionQuery]
        case "format": return ["text": try GraphQL.formatted(text)]
        case "graphql":
            guard let configuration = input.graphql else { throw CLIError.runtime }
            let schema = try input.schema.map { try GraphQLSchema(Data($0.utf8)) }
            let issues = try GraphQL.check(configuration, schema: schema)
            let options =
                schema?.completions(
                    before: input.before ?? "", prefix: text, after: input.after ?? "") ?? []
            return [
                "issues": issues.map { $0.localizedDescription },
                "options": Array(options.prefix(200)),
            ]
        case "snippet":
            guard let request = input.request, let target = ClientTarget(rawValue: format),
                request.binaryFile == nil, request.preHook == nil, request.postHook == nil,
                request.authProfileID == nil, request.credential.isEmpty,
                (request.multipartParts ?? []).allSatisfy({
                    $0.file == nil && $0.fileTextName == nil
                }),
                (request.formFields ?? []).allSatisfy({ $0.fileTextName == nil })
            else { throw CLIError.runtime }
            let snapshot = try FrozenClientRequest.capture(request, environment: nil)
            return ["text": try ClientSnippetGenerator.generate(snapshot, target: target)]
        case "export":
            guard var workspace = input.workspace else { throw CLIError.runtime }
            var drafts = input.drafts ?? []
            try WorkspaceFile.validate(workspace)
            try attach(input.authDefaults ?? [:], to: &workspace, drafts: &drafts)
            guard Set(drafts.map(\.id)).count == drafts.count else { throw CLIError.runtime }
            try sanitize(&workspace, drafts: &drafts, selected: Set(input.selected ?? []))
            let doc = HTTPieDesktopDocument(workspace: workspace, drafts: drafts)
            guard let chosen = input.selected else { return choices(doc) }
            guard let shape = HTTPieDesktopDocument.Shape(rawValue: input.shape ?? "Workspace")
            else {
                throw CLIError.runtime
            }
            let data = try doc.encoded(
                Set(chosen), shape: shape, includeEditingData: input.editingData ?? true)
            return ["text": String(decoding: data, as: UTF8.self)]
        case "import":
            let source = Data(text.utf8)
            let incoming: ForeignWorkspaceImport
            switch format {
            case "command":
                let value = try CommandImporter.parse(text)
                incoming = ForeignWorkspaceImport(
                    workspace: Workspace(), warnings: value.warnings, drafts: [value.request])
            case "httpie":
                let doc = try HTTPieDesktopDocument(data: source)
                guard let chosen = input.selected else { return choices(doc) }
                incoming = try doc.imported(
                    Set(chosen), restoreEditingData: input.editingData ?? true)
            case "postman": incoming = try PostmanImporter.parse(source)
            case "insomnia": incoming = try InsomniaImporter.parse(source)
            case "postman-zip", "insomnia-zip":
                guard let data = Data(base64Encoded: text) else { throw CLIError.runtime }
                let doc = try ForeignDump(
                    data, format: format == "postman-zip" ? .postman : .insomnia)
                guard let chosen = input.selected else {
                    return ["choices": doc.members.map { ["id": $0.id, "name": $0.path] }]
                }
                incoming = try doc.imported(Set(chosen))
            default: throw CLIError.runtime
            }
            let plan = try ForeignImportPlan(incoming, current: Workspace())
            var result = try plan.applying(to: Workspace())
            var drafts = plan.drafts
            try sanitize(&result, drafts: &drafts)
            let defaults = try detach(from: &result, drafts: &drafts)
            let warnings =
                incoming.warnings.filter {
                    !$0.contains("Keychain") && !$0.contains("Authorization remains")
                } + [
                    "Enter credentials for this browser session and reselect uploads before sending. Recognized credentials, marked values and scripts have been removed.",
                    "URLs, bodies and ordinary fields may contain private text. Review all items before saving or sharing.",
                ]
            return [
                "workspace": try JSONSerialization.jsonObject(with: WorkspaceFile.encode(result)),
                "drafts": try JSONSerialization.jsonObject(with: JSONEncoder().encode(drafts)),
                "authDefaults": defaults,
                "warnings": warnings,
            ]
        default: throw CLIError.runtime
        }
    }
    private static func choices(_ document: HTTPieDesktopDocument) -> [String: Any] {
        var response: [String: Any] = [
            "choices": document.rows.map {
                ["id": $0.id, "name": $0.group + " · " + $0.name, "isPrivate": $0.isPrivate]
                    as [String: Any]
            },
            "hasEditingData": document.hasEditingData,
        ]
        response["workspaceName"] = document.workspaceName
        if let icon = document.workspaceIcon {
            response["workspaceIcon"] = ["name": icon.name, "color": icon.color]
        }
        return response
    }

    /// Browser credentials live in a session map. Only public auth settings
    /// travel between browser collections and portable desktop profiles.
    private static func detach(from workspace: inout Workspace, drafts: inout [RequestDraft]) throws
        -> [String: Any]
    {
        let profiles = Dictionary(
            uniqueKeysWithValues: (workspace.authProfiles ?? []).map { ($0.id, $0) })
        var values = [String: Any]()
        for index in workspace.collections.indices {
            let collection = workspace.collections[index]
            guard let id = collection.authProfileID else { continue }
            guard let profile = profiles[id] else { throw CLIError.runtime }
            let key = collection.id.uuidString
            values[key] = [
                "id": key, "auth": profile.kind.rawValue, "username": profile.username,
                "apiKeyName": profile.apiKeyName, "apiKeyLocation": profile.apiKeyLocation.rawValue,
                "credential": "",
            ]
            workspace.collections[index].authProfileID = nil
        }
        for i in workspace.requests.indices { workspace.requests[i].authProfileID = nil }
        for i in drafts.indices { drafts[i].authProfileID = nil }
        workspace.authProfiles = nil
        workspace.namedSecrets = nil
        return values
    }

    private static func attach(
        _ defaults: [String: CollectionAuth], to workspace: inout Workspace,
        drafts: inout [RequestDraft]
    ) throws {
        let positions = Dictionary(
            uniqueKeysWithValues: workspace.collections.enumerated().map { ($1.id, $0) })
        var ids = [UUID: UUID]()
        for (key, settings) in defaults where settings.auth != .none {
            guard let id = UUID(uuidString: key), let index = positions[id], ids[id] == nil else {
                throw CLIError.runtime
            }
            var profile = AuthenticationProfile()
            profile.kind = settings.auth
            profile.username = settings.username ?? ""
            profile.apiKeyName = settings.apiKeyName ?? ""
            profile.apiKeyLocation = settings.apiKeyLocation ?? .header
            if workspace.authProfiles == nil { workspace.authProfiles = [] }
            workspace.authProfiles?.append(profile)
            ids[id] = profile.id
            workspace.collections[index].authProfileID = profile.id
        }
        func link(_ draft: inout RequestDraft) {
            guard let group = draft.collectionID, let id = ids[group],
                draft.inheritsCollectionAuth != false
            else { return }
            draft.inheritsCollectionAuth = true
            draft.updateInheritedProfile(id)
        }
        for i in workspace.requests.indices { link(&workspace.requests[i]) }
        for i in drafts.indices { link(&drafts[i]) }
    }

    private static func sanitize(
        _ workspace: inout Workspace, drafts: inout [RequestDraft], selected: Set<String>? = nil
    ) throws {
        var protected = Set((workspace.authProfiles ?? []).compactMap(\.credentialVariable))
        protected.formUnion(SharedVariables.maskedNames(in: workspace.environments))
        let profiles = Dictionary(
            uniqueKeysWithValues: (workspace.authProfiles ?? []).map { ($0.id, $0) })
        func clean(_ request: inout RequestDraft) throws {
            if request.auth != .none, request.credential.hasPrefix("{{"),
                request.credential.hasSuffix("}}")
            {
                protected.insert(
                    String(request.credential.dropFirst(2).dropLast(2)).trimmingCharacters(
                        in: .whitespaces))
            }
            request.credential = ""
            if let selected, !selected.contains(request.id.uuidString) { return }
            if request.inheritsCollectionAuth == nil && request.auth != .none {
                request.inheritsCollectionAuth = false
            }
            request.foreignScripts = nil
            request.preHook = nil
            request.postHook = nil
            let key =
                (request.authProfileID.flatMap { profiles[$0]?.apiKeyName } ?? request.apiKeyName
                ?? "").lowercased()
            func sensitive(_ name: String) -> Bool {
                HTTPEncoding.isSensitiveField(name) || (!key.isEmpty && key == name.lowercased())
            }
            // Reject embedded credentials. URL reconstruction could change
            // query order, signed spelling, escapes or a variable template.
            let components = URLComponents(string: request.url)
            guard components?.user == nil, components?.password == nil,
                !(components?.queryItems ?? []).contains(where: { sensitive($0.name) })
            else { throw CLIError.runtime }
            func fields(_ fields: [Field]) -> [Field] {
                fields.map { original in
                    var field = original
                    if field.isMasked == true || sensitive(field.name)
                        || field.value.contains("secret:")
                    {
                        field.value = ""
                        field.enabled = false
                        field.isMasked = true
                        field.fileTextName = nil
                    } else if field.fileTextName != nil {
                        field.fileTextName = "text.txt"
                    }
                    return field
                }
            }
            request.headers = fields(request.headers)
            request.parameters = fields(request.parameters)
            request.formFields = request.formFields.map(fields)
            request.pathParameters = request.pathParameters.map(fields)
            if request.binaryFile != nil || request.bodyMode == .binary {
                request.binaryFile = .portablePlaceholder
            }
            let marked = Set((request.formFields ?? []).filter { $0.isMasked == true }.map(\.id))
            request.multipartParts = request.multipartParts?.map { original in
                var part = original
                if marked.contains(part.id) || sensitive(part.name)
                    || part.value.contains("secret:")
                {
                    part.enabled = false
                    part.value = ""
                    part.fileTextName = nil
                } else if part.fileTextName != nil {
                    part.fileTextName = "text.txt"
                }
                if part.kind == .file {
                    part.filename = ""
                    part.file = .portablePlaceholder
                    part.value = ""
                }
                return part
            }
        }
        for i in workspace.requests.indices { try clean(&workspace.requests[i]) }
        for i in drafts.indices { try clean(&drafts[i]) }
        for i in workspace.environments.indices {
            workspace.environments[i].variables = workspace.environments[i].variables.map {
                original in
                var field = original
                if field.isMasked == true || protected.contains(field.name)
                    || field.value.contains("secret:") || HTTPEncoding.isSensitiveField(field.name)
                {
                    field.isMasked = true
                    field.value = ""
                }
                return field
            }
        }
    }
}
