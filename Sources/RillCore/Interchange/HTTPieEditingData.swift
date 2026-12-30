import CryptoKit
import Foundation

/// Optional top-level annotations. Projected HTTPie entries remain independently
/// usable. The digest only detects stale annotations, it does not authenticate them.
final class HTTPieEditingData {
    typealias Object = [String: Any]
    private(set) var records: Object = [:]
    private var consumed = Set<String>()
    private var environments: [UUID: String] = [:]
    private struct Scope {
        var id: String
        var parent: String?
        var isDefault: Bool
        var followsDefault: Bool?
        var names: [String]
        var disabled: [String: Field]
    }
    private var parents: [Scope] = []
    var object: Object { ["version": "1", "records": records] }
    init(environments: [Environment]) {
        for environment in environments { self.environments[environment.id] = UUID().uuidString }
    }
    init(_ object: Object) throws {
        guard object["version"] as? String == "1", let entries = object["records"] as? Object,
            entries.count <= 12000
        else { throw HTTPieDesktopImportError.unsupportedSettings }
        records = entries
    }
    private func digest(_ entry: Object) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys])
        return Data(SHA256.hash(data: data)).base64EncodedString()
    }
    func append(_ extra: Object, to entry: inout Object, environment: UUID? = nil) throws {
        let id = environment.flatMap { environments[$0] } ?? UUID().uuidString
        entry["id"] = id
        records[id] = ["digest": try digest(entry), "data": extra]
    }
    func record(_ entry: Object) throws -> Object? {
        guard let id = entry["id"] as? String, let raw = records[id] as? Object,
            let data = raw["data"] as? Object, raw["digest"] as? String == (try digest(entry)),
            consumed.insert(id).inserted
        else { return nil }
        return data
    }
    func appendEnvironment(_ source: Environment, disabled: [Object], to entry: inout Object) throws
    {
        var metadata: Object = ["names": source.variables.map(\.name)]
        if source.isDefault == true { metadata["isDefault"] = true }
        metadata["followsWorkspaceDefault"] = source.followsWorkspaceDefault
        if !disabled.isEmpty { metadata["disabled"] = disabled }
        if let parent = source.parentID {
            guard let id = environments[parent] else {
                throw HTTPieDesktopImportError.unsupportedEnvironment
            }
            metadata["parent"] = id
        }
        try append(metadata, to: &entry, environment: source.id)
    }
    func rememberEnvironment(_ source: Object, environment: Environment) throws -> Bool {
        guard let id = source["id"] as? String, let values = try record(source),
            let names = values["names"] as? [String], Set(names).count == names.count,
            names.count <= 10000
        else { return false }
        var disabled = [String: Field]()
        for row in values["disabled"] as? [Object] ?? [] {
            guard let name = row["name"] as? String, !name.isEmpty,
                let text = row["value"] as? String,
                let masked = row["isSecret"] as? Bool, !masked || text.isEmpty,
                disabled[name] == nil, disabled.count < names.count
            else {
                throw HTTPieDesktopImportError.unsupportedEnvironment
            }
            var field = Field(name: name, value: text)
            field.enabled = false
            if masked { field.isMasked = true }
            disabled[name] = field
        }
        guard Set(disabled.keys).isSubset(of: Set(names)) else {
            throw HTTPieDesktopImportError.invalid
        }
        environments[environment.id] = id
        parents.append(
            Scope(
                id: id, parent: values["parent"] as? String,
                isDefault: values["isDefault"] as? Bool == true,
                followsDefault: values["followsWorkspaceDefault"] as? Bool,
                names: names, disabled: disabled))
        return true
    }
    func restoreHierarchy(_ workspace: inout Workspace) throws {
        let index = Dictionary(uniqueKeysWithValues: environments.map { ($1, $0) })
        let settings = Dictionary(uniqueKeysWithValues: parents.map { ($0.id, $0) })
        var remaining = 100000
        for i in workspace.environments.indices {
            var scope = workspace.environments[i]
            guard let id = environments[scope.id], let data = settings[id] else { continue }
            if let parent = data.parent, index[parent] == nil { continue }
            let fields = Dictionary(uniqueKeysWithValues: scope.variables.map { ($0.name, $0) })
            let local = data.names.compactMap { data.disabled[$0] ?? fields[$0] }
            remaining -= local.count
            guard remaining >= 0, local.count == data.names.count,
                data.parent != nil || local.count == scope.variables.count + data.disabled.count
            else {
                throw HTTPieDesktopImportError.unsupportedEnvironment
            }
            scope.parentID = data.parent.flatMap { index[$0] }
            if data.isDefault {
                scope.isDefault = true
                workspace.selectedEnvironmentID = scope.id
            }
            scope.followsWorkspaceDefault = data.followsDefault
            scope.variables = local
            workspace.environments[i] = scope
        }
    }

    func restoreRequest(
        _ metadata: Object, into draft: inout RequestDraft,
        decode: (Object, inout RequestDraft) throws -> Void
    ) throws {
        if let timeout = metadata["timeout"] as? Double {
            guard (1...300).contains(timeout) else { throw HTTPieDesktopImportError.invalid }
            draft.timeout = timeout
        }
        if let form = metadata["otherForm"] as? Object {
            var alternate = RequestDraft()
            try decode(["type": "none", "form": form], &alternate)
            guard
                (draft.formFields != nil && alternate.multipartParts != nil)
                    || (draft.multipartParts != nil && alternate.formFields != nil)
            else { throw HTTPieDesktopImportError.unsupportedSettings }
            if let parts = alternate.multipartParts { draft.multipartParts = parts }
            if let fields = alternate.formFields { draft.formFields = fields }
        }
        if let raw = metadata["mode"] as? String, let mode = RequestBodyMode(rawValue: raw),
            draft.graphql != nil
        {
            draft.bodyMode = mode
        }
        if let type = metadata["binaryType"] as? String {
            guard Self.validMime(type) else { throw HTTPieDesktopImportError.invalid }
            draft.binaryContentType = type
        }
        if let types = metadata["partTypes"] as? [String], var parts = draft.multipartParts {
            guard parts.count == types.count, types.allSatisfy(Self.validMime) else {
                throw HTTPieDesktopImportError.invalid
            }
            for i in parts.indices { parts[i].contentType = types[i] }
            draft.multipartParts = parts
        }
        if let name = metadata["operation"] as? String, let query = metadata["query"] as? String,
            var gql = draft.graphql ?? draft.inactiveGraphQL
        {
            let selected = gql.query
            gql.operationName = name
            gql.query = query
            guard try GraphQL.singleOperation(gql) == selected else {
                throw HTTPieDesktopImportError.invalid
            }
            if draft.graphql != nil { draft.graphql = gql } else { draft.inactiveGraphQL = gql }
        }
    }
    private static func validMime(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 4096
            && value.utf8.allSatisfy { (32...126).contains($0) }
            && !value.contains("{{")
    }
}
