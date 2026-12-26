import Foundation

public struct FolderSelection: Codable, Equatable, Sendable {
    public var collections: Set<UUID> = []
    public var environments: Set<UUID> = []
    public init() {}
    public init(_ document: Workspace) {
        collections = Set(document.collections.map(\.id))
        environments = Set(document.environments.filter { $0.isLocalOnly == false }.map(\.id))
    }
    public func available(in workspace: Workspace) -> Self {
        let allowed = Self(workspace)
        var result = self
        result.collections.formIntersection(allowed.collections)
        result.environments.formIntersection(allowed.environments)
        return result
    }
    public var isEmpty: Bool { collections.isEmpty && environments.isEmpty }
    fileprivate func selected(in workspace: Workspace) -> Workspace {
        var document = Workspace()
        document.collections = workspace.collections.filter { collections.contains($0.id) }
        document.requests = workspace.requests.filter {
            guard let id = $0.collectionID else { return false }
            return collections.contains(id)
        }
        document.environments = workspace.environments.filter {
            environments.contains($0.id) && $0.isLocalOnly == false
        }
        return document
    }
}

public enum FolderSyncError: LocalizedError {
    case invalid, conflict, disallowed
    public var errorDescription: String? {
        switch self {
        case .invalid:
            "Choose a dedicated local folder containing a Rill sync file or no sync file yet."
        case .conflict: "The workspace or folder changed during review. Refresh before continuing."
        case .disallowed:
            "The selection contains private environments, unsafe attachments, embedded URL credentials or an unsupported secret reference. Choose portable collections or environments."
        }
    }
}

/// A receive assigns fresh local IDs. Reuse the reviewed server IDs when sending
/// edits back, so an unrelated collection can never silently join automatic sync.
private struct RemoteIdentities: Codable, Sendable {
    let collections: [UUID: UUID]
    let environments: [UUID: UUID]

    init(local: Workspace, remote: Workspace) {
        collections = Dictionary(
            uniqueKeysWithValues: zip(local.collections.map(\.id), remote.collections.map(\.id)))
        environments = Dictionary(
            uniqueKeysWithValues: zip(local.environments.map(\.id), remote.environments.map(\.id)))
    }

    func projected(_ local: Workspace) throws -> Workspace {
        var copy = local
        for i in copy.collections.indices {
            let id = copy.collections[i].id
            copy.collections[i].id = collections[id] ?? id
        }
        for i in copy.requests.indices {
            if let id = copy.requests[i].collectionID {
                copy.requests[i].collectionID = collections[id] ?? id
            }
        }
        for i in copy.environments.indices {
            let id = copy.environments[i].id
            copy.environments[i].id = environments[id] ?? id
            if let parent = copy.environments[i].parentID {
                copy.environments[i].parentID = environments[parent] ?? parent
            }
        }
        try WorkspaceFile.validate(copy)
        return copy
    }
}

public struct FolderSyncLink: Codable, Sendable {
    public let folder: URL
    public let selection: FolderSelection
    public let date: Date
    fileprivate let local: WorkspaceRevision
    fileprivate let remote: WorkspaceRevision
    fileprivate var identities: RemoteIdentities? = nil
}

public enum FolderSyncStatus: String, Sendable {
    case empty = "Choose collections or environments to publish"
    case publish = "Ready for first publish"
    case receive = "Folder ready to import"
    case current = "Up to date"
    case local = "Local changes"
    case remote = "Folder changes"
    case conflict = "Both copies changed"
    case missing = "Linked file missing"
    public var canPublish: Bool { self == .publish || self == .local }
    public var canImport: Bool { self == .receive || self == .remote || self == .conflict }
}

/// A revisioned transfer plan shared by manual folder exchange and optional account sync.
public struct WorkspaceFolderSync: Sendable {
    private static let filename = "Rill Sync.json"
    public let folder: URL
    public let selection: FolderSelection
    public let status: FolderSyncStatus
    public let incoming: WorkspaceImportPreview?
    public let keepsBoth: Bool
    public let allowsAutomaticTransfer: Bool
    private let projected: Workspace
    public var outboundCount: Int { outgoing.requests.count }
    private let local: WorkspaceRevision
    private let remote: WorkspaceRevision
    private let baseline: Workspace
    private let outgoing: Workspace
    private let source: Workspace?
    private let receiving: WorkspaceImportPlan?
    private let retained: Workspace
    private var location: URL { folder.appendingPathComponent(Self.filename) }

    public init(
        workspace: Workspace, folder: URL, selection: FolderSelection, link: FolderSyncLink?
    ) throws {
        guard folder.isFileURL,
            try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        else {
            throw FolderSyncError.invalid
        }
        let folder = folder.standardizedFileURL.resolvingSymlinksInPath()
        if let runtime = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask
        ).first?.appendingPathComponent("Rill").resolvingSymlinksInPath() {
            let path = folder.path.lowercased() + "/"
            let reserved = runtime.path.lowercased() + "/"
            guard folder.path != "/", !path.hasPrefix(reserved), !reserved.hasPrefix(path) else {
                throw FolderSyncError.invalid
            }
        }
        let url = folder.appendingPathComponent(Self.filename)
        let data =
            FileManager.default.fileExists(atPath: url.path)
            ? try BoundedFileInput.read(url, limit: ResourceLimits.workspaceBytes) : nil
        try self.init(
            workspace: workspace, location: folder, selection: selection, link: link, snapshot: data
        )
    }

    init(
        workspace: Workspace, location folder: URL, selection: FolderSelection,
        link: FolderSyncLink?, snapshot: Data?
    ) throws {
        try WorkspaceFile.validate(workspace)
        self.folder = folder
        self.selection = selection
        baseline = workspace
        let link = link?.folder == folder ? link : nil
        let raw = selection.selected(in: workspace)
        let outgoing = try Self.portable(raw, profiles: workspace.authProfiles ?? [])
        self.outgoing = outgoing
        let projected = try link?.identities?.projected(outgoing) ?? outgoing
        self.projected = projected
        let local = try Self.fingerprint(outgoing)
        self.local = local
        let prior: Workspace?
        let revision: WorkspaceRevision
        if let bytes = snapshot {
            var saved = try WorkspaceFile.decode(bytes)
            guard try WorkspaceFile.encode(saved) == bytes, !FolderSelection(saved).isEmpty else {
                throw FolderSyncError.invalid
            }
            saved.storageRevision = nil
            let verified = try Self.portable(FolderSelection(saved).selected(in: saved))
            guard verified == saved else { throw FolderSyncError.disallowed }
            revision = WorkspaceRevision(data: bytes)
            prior = saved
        } else {
            prior = nil
            revision = .absent
        }
        remote = revision
        source = prior
        let status: FolderSyncStatus
        if let link {
            let localEdit = link.local != local || link.selection != selection
            let remoteEdit = link.remote != revision
            if prior == nil {
                status = .missing
            } else if localEdit && remoteEdit {
                status = .conflict
            } else if localEdit {
                status = .local
            } else if remoteEdit {
                status = .remote
            } else {
                status = .current
            }
        } else if prior != nil {
            status = .receive
        } else {
            status = FolderSelection(outgoing).isEmpty ? .empty : .publish
        }
        self.status = status
        var base = workspace
        let externalChild = workspace.environments.contains {
            !selection.environments.contains($0.id)
                && $0.parentID.map(selection.environments.contains) == true
        }
        // Never discard omitted local data, an active credential, an edited
        // collection or an environment that is still needed by another child.
        let replace = status == .remote && raw == outgoing && !externalChild
        keepsBoth = !replace
        let sameScope = prior.map { FolderSelection($0) == FolderSelection(projected) } ?? false
        allowsAutomaticTransfer =
            !folder.isFileURL && link?.selection == selection && !selection.isEmpty
            && selection.available(in: workspace) == selection && sameScope
            && (status == .local || replace)
        if replace {
            base.requests.removeAll { $0.collectionID.map(selection.collections.contains) == true }
            base.collections.removeAll { selection.collections.contains($0.id) }
            base.environments.removeAll { selection.environments.contains($0.id) }
            if let id = base.selectedEnvironmentID, selection.environments.contains(id) {
                base.selectedEnvironmentID = nil
            }
        }
        retained = base
        if status.canImport, let prior {
            let plan = try WorkspaceImportPlan(incoming: prior, current: base)
            receiving = plan
            incoming = plan.preview
        } else {
            receiving = nil
            incoming = nil
        }
    }

    private static func fingerprint(_ source: Workspace) throws -> WorkspaceRevision {
        WorkspaceRevision(data: try WorkspaceFile.encode(source))
    }
    public func review() throws -> String {
        let document = status.canImport ? source ?? projected : projected
        return String(decoding: try WorkspaceFile.encode(document), as: UTF8.self)
    }
    private static func portable(_ source: Workspace, profiles: [AuthenticationProfile] = []) throws
        -> Workspace
    {
        var result = source
        var custom = Set(profiles.filter { $0.kind == .apiKey }.map { $0.apiKeyName.lowercased() })
        custom.formUnion(profiles.compactMap { $0.credentialVariable?.lowercased() })
        custom.formUnion(source.requests.compactMap { $0.apiKeyName?.lowercased() })
        custom.remove("")
        func protected(_ name: String) -> Bool {
            HTTPEncoding.isSensitiveField(name) || custom.contains(name.lowercased())
        }
        func scrub(_ fields: [Field]) -> [Field] {
            fields.map { field in
                var row = field
                if row.isMasked == true || protected(row.name) || row.value.contains("secret:") {
                    row.enabled = false
                    row.value = ""
                }
                row.fileTextName = nil
                return row
            }
        }
        for i in result.collections.indices { result.collections[i].authProfileID = nil }
        let ids = Set(result.environments.map(\.id))
        for i in result.environments.indices {
            if let parent = result.environments[i].parentID, !ids.contains(parent) {
                result.environments[i].parentID = nil
            }
            result.environments[i].variables = scrub(result.environments[i].variables)
        }
        for i in result.requests.indices {
            try Task.checkCancellation()
            var item = result.requests[i]
            let url = URLComponents(string: item.url)
            guard url?.user == nil, url?.password == nil, item.bodyMode != .binary,
                item.bodyMode != .multipart,
                !(item.formFields ?? []).contains(where: { $0.fileTextName != nil }),
                !(url?.queryItems ?? []).contains(where: { protected($0.name) })
            else { throw FolderSyncError.disallowed }
            item.credential = ""
            item.auth = .none
            item.username = ""
            item.authProfileID = nil
            item.inheritsCollectionAuth = nil
            item.apiKeyName = nil
            item.apiKeyLocation = nil
            item.tlsProfileID = nil
            item.headers = scrub(item.headers)
            item.parameters = scrub(item.parameters)
            item.pathParameters = item.pathParameters.map(scrub)
            item.formFields = item.formFields.map(scrub)
            item.binaryFile = nil
            item.binaryContentType = nil
            item.multipartParts = nil
            item.apiLink = nil
            item.preHook = nil
            item.postHook = nil
            item.foreignScripts = nil
            item.graphql?.schemaSnapshot = nil
            item.graphql?.schemaEndpoint = nil
            item.graphql?.introspectOnEndpointChange = false
            item.inactiveGraphQL?.schemaSnapshot = nil
            item.inactiveGraphQL?.schemaEndpoint = nil
            item.inactiveGraphQL?.introspectOnEndpointChange = false
            result.requests[i] = item
        }
        let data = try WorkspaceFile.encode(result)
        guard data.range(of: Data("secret:".utf8)) == nil else { throw FolderSyncError.disallowed }
        return result
    }

    func publication(current: Workspace, recovery: URL) throws -> (Data, FolderSyncLink) {
        guard status.canPublish, !selection.isEmpty, !current.needsSave(comparedTo: baseline),
            FolderSelection(outgoing) == selection
        else { throw FolderSyncError.conflict }
        try validateRecovery(recovery)
        let data = try WorkspaceFile.encode(projected)
        if let source {
            try requireReview()
            try Self.recover(source, to: recovery)
        }
        let receipt = FolderSyncLink(
            folder: folder, selection: selection, date: Date(), local: local,
            remote: WorkspaceRevision(data: data),
            identities: folder.isFileURL
                ? nil : RemoteIdentities(local: outgoing, remote: projected))
        return (data, receipt)
    }

    public func publish(current: Workspace, recovery: URL) throws -> FolderSyncLink {
        try checkLocation()
        let (data, receipt) = try publication(current: current, recovery: recovery)
        try WorkspaceFileLock.withLock(at: location) {
            if source != nil {
                try requireReview()
                try WorkspaceFile.atomicWrite(data, to: location)
            } else {
                try WorkspaceFile.writeNew(data, to: location)
            }
        }
        return receipt
    }

    private func checkLocation() throws {
        guard folder.isFileURL, folder.resolvingSymlinksInPath() == folder,
            try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        else { throw FolderSyncError.invalid }
    }
    private func requireReview() throws {
        guard folder.isFileURL else { return }
        try checkLocation()
        let bytes = try BoundedFileInput.read(location, limit: ResourceLimits.workspaceBytes)
        guard WorkspaceRevision(data: bytes) == remote else { throw FolderSyncError.conflict }
    }
    func validateRecovery(_ url: URL) throws {
        guard url.isFileURL else { throw FolderSyncError.invalid }
        guard folder.isFileURL else { return }
        let location = url.standardizedFileURL.resolvingSymlinksInPath()
        guard
            !location.path.lowercased().hasPrefix(folder.path.lowercased() + "/")
                && location != folder
        else {
            throw FolderSyncError.invalid
        }
    }

    static func recover(_ workspace: Workspace, to recovery: URL) throws {
        try WorkspaceFile.writeNew(
            WorkspaceBackup.encode(workspace: workspace, editor: nil), to: recovery)
    }
    func importing(current: Workspace) throws -> (Workspace, FolderSyncLink) {
        guard let receiving, let source, !current.needsSave(comparedTo: baseline) else {
            throw FolderSyncError.conflict
        }
        try requireReview()
        var merged = try receiving.applying(to: retained)
        merged.history = current.history
        var linked = FolderSelection()
        linked.collections = Set(merged.collections.dropFirst(retained.collections.count).map(\.id))
        linked.environments = Set(
            merged.environments.dropFirst(retained.environments.count).map(\.id))
        let local = try Self.fingerprint(
            Self.portable(linked.selected(in: merged), profiles: merged.authProfiles ?? []))
        return (
            merged,
            FolderSyncLink(
                folder: folder, selection: linked, date: Date(), local: local, remote: remote,
                identities: folder.isFileURL
                    ? nil : RemoteIdentities(local: linked.selected(in: merged), remote: source))
        )
    }
}
