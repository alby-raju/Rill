import Foundation

/// Inspect the central directory and checksum every member before showing any rows.
/// Payloads stay in memory. No member paths are ever opened on the host filesystem.
public struct ForeignDump: Sendable {
    public struct Member: Identifiable, Sendable {
        public let id: String
        public let path: String
        fileprivate let data: Data
    }
    public let members: [Member]
    public let skipped: Int
    let format: ForeignImportFormat
    public init(url: URL, format: ForeignImportFormat) throws {
        try self.init(
            BoundedFileInput.read(url, limit: ResourceLimits.workspaceBytes), format: format)
    }

    public init(_ input: Data, format: ForeignImportFormat) throws {
        guard format == .postman || format == .insomnia else {
            throw ArchiveImportError.unsupported
        }
        self.format = format
        let files = try BoundedArchive.readZIP(input)
        var members: [Member] = []
        for (i, file) in files.enumerated() {
            let path = file.path.lowercased()
            let leaf = path.split(separator: "/").last
            if path.hasPrefix("__macosx/") || leaf == "archive.json" || leaf == "manifest.json" {
                continue
            }
            let isYAML = path.hasSuffix(".yml") || path.hasSuffix(".yaml")
            if path.hasSuffix(".json") || (format == .insomnia && isYAML) {
                members.append(Member(id: String(i), path: file.path, data: file.data))
            }
        }
        guard !members.isEmpty else { throw ArchiveImportError.unsupported }
        self.members = members
        skipped = files.count - members.count
    }

    public func imported(_ selected: Set<String>) throws -> ForeignWorkspaceImport {
        guard !selected.isEmpty, selected.isSubset(of: Set(members.map(\.id))) else {
            throw ArchiveImportError.invalid
        }
        var result = ForeignWorkspaceImport(workspace: Workspace(), warnings: [])
        var warnings = Set<String>()
        for member in members where selected.contains(member.id) {
            try Task.checkCancellation()
            let part: ForeignWorkspaceImport
            if format == .postman {
                try WorkspaceFile.checkJSONBounds(member.data)
                let root = try JSONSerialization.jsonObject(with: member.data) as? [String: Any]
                if root?["_postman_variable_scope"] as? String == "globals" {
                    part = try PostmanImporter.parseGlobals(member.data)
                } else {
                    part = try PostmanImporter.parse(member.data)
                }
            } else {
                part = try InsomniaImporter.parse(member.data)
            }
            result.workspace.collections.append(contentsOf: part.workspace.collections)
            result.workspace.requests.append(contentsOf: part.workspace.requests)
            result.workspace.environments.append(contentsOf: part.workspace.environments)
            if let secrets = part.workspace.namedSecrets {
                if result.workspace.namedSecrets == nil { result.workspace.namedSecrets = [] }
                result.workspace.namedSecrets?.append(contentsOf: secrets)
            }
            result.secretValues.merge(part.secretValues) { _, new in new }
            result.requestFindings.merge(part.requestFindings) { $0.union($1) }
            warnings.formUnion(part.warnings)
            guard result.workspace.requests.count <= 10000,
                result.workspace.collections.count <= 1000,
                result.workspace.environments.count <= 1000
            else { throw ArchiveImportError.limit }
        }
        warnings.insert(
            "ZIP preview includes \(selected.count) document(s). Excluded \(members.count - selected.count) document(s) and \(skipped) metadata or other file(s). No attachments were read from disk."
        )
        try WorkspaceFile.validate(result.workspace)
        _ = try WorkspaceFile.encode(result.workspace)
        result.warnings = warnings.sorted()
        return result
    }
}
