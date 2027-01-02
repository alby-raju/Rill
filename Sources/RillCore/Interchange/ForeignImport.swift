import Foundation
import Synchronization

/// Values exist only in memory until an explicitly reviewed Apply.
public struct ForeignWorkspaceImport: Sendable {
    public var workspace: Workspace
    public var drafts: [RequestDraft]
    public var warnings: [String]
    var requestFindings: [UUID: Set<RequestImportFinding>] = [:]
    public var secretValues: [UUID: String]
    public init(
        workspace: Workspace, warnings: [String], secretValues: [UUID: String] = [:],
        drafts: [RequestDraft] = []
    ) {
        self.drafts = drafts
        self.workspace = workspace
        self.warnings = warnings
        self.secretValues = secretValues
    }
}
public struct ForeignImportPlan: Sendable {
    private let native: WorkspaceImportPlan
    private let merged: Workspace
    public let preview: WorkspaceImportPreview
    public let drafts: [RequestDraft]
    let requestIDs: Set<UUID>
    let secretValues: [UUID: String]
    public init(
        _ incoming: ForeignWorkspaceImport, current: Workspace,
        metadata: WorkspaceMetadataSelection? = nil
    ) throws {
        // Apply the same identity, hook, credential and secret-reference rules to
        // both sets. Split the drafts off again before writing any workspace bytes.
        var source = incoming.workspace
        source.requests.append(contentsOf: incoming.drafts)
        guard source.requests.count <= 10_000, incoming.warnings.count <= 100,
            Set(incoming.secretValues.keys).isSubset(
                of: Set((source.namedSecrets ?? []).map(\.id))),
            incoming.warnings.reduce(0, { $0 + $1.utf8.count }) <= 128 * 1024,
            source.requests.allSatisfy({ $0.credential.utf8.count <= 1024 * 1024 }),
            source.requests.reduce(0, { $0 + $1.credential.utf8.count })
                <= ResourceLimits.workspaceBytes,
            incoming.secretValues.values.reduce(0, { $0 + $1.utf8.count })
                <= ResourceLimits.workspaceBytes,
            incoming.secretValues.values.allSatisfy({ $0.utf8.count <= 1024 * 1024 })
        else { throw WorkspaceError.invalidStructure }
        var sanitized = source
        for i in sanitized.requests.indices { sanitized.requests[i].credential = "" }
        native = try WorkspaceImportPlan(incoming: sanitized, current: current, metadata: metadata)
        var result = try native.applying(to: current)
        var values: [UUID: String] = [:]
        var names: [String: String] = [:]
        let offset = current.namedSecrets?.count ?? 0
        for (i, secret) in (source.namedSecrets ?? []).enumerated() {
            let destination = result.namedSecrets![offset + i]
            names[secret.name] = destination.name
            if let value = incoming.secretValues[secret.id] { values[destination.id] = value }
        }
        let pattern = try NSRegularExpression(pattern: #"\{\{\s*secret:([A-Za-z0-9_.-]+)\s*\}\}"#)
        for i in source.requests.indices {
            let original = source.requests[i].credential
            var credential = original
            for match in pattern.matches(
                in: original, range: NSRange(original.startIndex..., in: original)
            ).reversed() {
                guard let key = Range(match.range(at: 1), in: original),
                    let range = Range(match.range, in: credential),
                    let name = names[String(original[key])]
                else { continue }
                credential.replaceSubrange(range, with: "{{secret:" + name + "}}")
            }
            result.requests[current.requests.count + i].credential = credential
        }
        secretValues = values
        drafts = Array(result.requests.suffix(incoming.drafts.count))
        result.requests.removeLast(incoming.drafts.count)
        merged = result
        requestIDs = native.addedRequestIDs.subtracting(drafts.map(\.id))
        let p = native.preview
        preview = WorkspaceImportPreview(
            collections: p.collections, requests: incoming.workspace.requests.count,
            environments: p.environments,
            profiles: p.profiles, tlsProfiles: p.tlsProfiles,
            secretDescriptors: p.secretDescriptors,
            requestFindings: RequestImportFinding.groups(
                in: source, foreign: true, extra: incoming.requestFindings),
            requestNames: p.requestNames,
            warnings: incoming.warnings + [
                "Fresh identities are created. Recognized auth and marked secret values are staged in Keychain only on Apply; no traffic or referenced file reads occur.",
                "URLs, bodies, headers and unmarked variables remain plain text. Review before sharing.",
            ])
    }
    public func stagingDrafts(in editor: EditorSessionState) throws -> EditorSessionState {
        var state = editor
        for draft in drafts { try state.update(draft, savedIn: merged) }
        try state.validate(in: merged)
        return state
    }
    public func applying(to current: Workspace) throws -> Workspace {
        _ = try native.applying(to: current)
        var result = merged
        result.history = current.history
        return result
    }
}

/// The repository invokes synchronous callbacks under its file lock. Keep compensation
/// state independently synchronized rather than capturing mutable actor-local state.
final class ImportCredentialStaging: Sendable {
    private let entries = Mutex<[(any CredentialStore, UUID)]>([])
    func write(_ value: String, id: UUID, store: any CredentialStore) throws {
        try entries.withLock { staged in
            try store.write(value, id: id)
            staged.append((store, id))
        }
    }
    func rollback() throws {
        try entries.withLock { staged in
            var failed = false
            for (store, id) in staged.reversed() {
                do { try store.write("", id: id) } catch { failed = true }
            }
            staged = []
            if failed { throw WorkspaceError.companionRollback }
        }
    }
}

public enum ForeignImportFormat: String, Sendable {
    case postman = "Postman JSON", httpieDesktop = "HTTPie Desktop JSON", insomnia =
        "Insomnia JSON / YAML", bruno = "Bruno file / folder / ZIP"
    public func load(from url: URL) throws -> ForeignWorkspaceImport {
        if (self == .postman || self == .insomnia) && url.pathExtension.lowercased() == "zip" {
            let dump = try ForeignDump(
                BoundedFileInput.read(url, limit: ResourceLimits.workspaceBytes), format: self)
            return try dump.imported(Set(dump.members.map(\.id)))
        }
        return switch self {
        case .postman: try PostmanImporter.load(from: url)
        case .httpieDesktop: try HTTPieDesktopImporter.load(from: url)
        case .insomnia: try InsomniaImporter.load(from: url)
        case .bruno: try BrunoImporter.load(from: url)
        }
    }
}
