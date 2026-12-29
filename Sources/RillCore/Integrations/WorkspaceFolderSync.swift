import Foundation

public struct FolderSelection: Codable, Equatable, Sendable {
    public var unfiledIDs: Set<UUID>?
    public var collections: Set<UUID> = []
    public var environments: Set<UUID> = []
    public init() {}
    public init(_ document: Workspace) {
        collections = Set(document.collections.map(\.id))
        environments = Set(document.environments.filter { $0.isLocalOnly == false }.map(\.id))
    }
    static func scope(_ document: Workspace) -> Self {
        var result = Self(document)
        let ids = Set(document.requests.filter { $0.collectionID == nil }.map(\.id))
        result.unfiledIDs = ids.isEmpty ? nil : ids
        return result
    }
    public func available(in workspace: Workspace) -> Self {
        let allowed = Self.scope(workspace)
        var result = self
        result.collections.formIntersection(allowed.collections)
        result.environments.formIntersection(allowed.environments)
        result.unfiledIDs?.formIntersection(allowed.unfiledIDs ?? [])
        if result.unfiledIDs?.isEmpty == true { result.unfiledIDs = nil }
        return result
    }
    public var isEmpty: Bool {
        collections.isEmpty && environments.isEmpty && (unfiledIDs ?? []).isEmpty
    }
    fileprivate func selected(in workspace: Workspace) -> Workspace {
        var document = Workspace()
        document.collections = workspace.collections.filter { collections.contains($0.id) }
        document.requests = workspace.requests.filter {
            guard let id = $0.collectionID else { return unfiledIDs?.contains($0.id) == true }
            return collections.contains(id)
        }
        document.environments = workspace.environments.filter {
            environments.contains($0.id) && $0.isLocalOnly == false
        }
        let masked = SharedVariables.maskedNames(in: workspace.environments)
        for i in document.environments.indices {
            for j in document.environments[i].variables.indices
            where masked.contains(document.environments[i].variables[j].name) {
                document.environments[i].variables[j].isMasked = true
            }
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
    let requests: [UUID: UUID]?
    let collections: [UUID: UUID]
    let environments: [UUID: UUID]

    init(local: Workspace, remote: Workspace) {
        requests = Dictionary(
            uniqueKeysWithValues: zip(local.requests.map(\.id), remote.requests.map(\.id)))
        collections = Dictionary(
            uniqueKeysWithValues: zip(local.collections.map(\.id), remote.collections.map(\.id)))
        environments = Dictionary(
            uniqueKeysWithValues: zip(local.environments.map(\.id), remote.environments.map(\.id)))
    }

    /// WorkspaceImport always assigns fresh IDs. A clean replacement can
    /// restore an existing local ID only if that exact entity was part of the
    /// previous selection and the receipt links it to the incoming server ID.
    /// New entities, conflicts and legacy receipts without a map keep fresh IDs.
    func restore(
        _ merged: inout Workspace, remote: Workspace, replacing: Workspace,
        selected: UUID?
    ) throws {
        func reverse(_ links: [UUID: UUID], _ existing: [UUID]) throws -> [UUID: UUID] {
            var result = [UUID: UUID]()
            for id in existing {
                guard let server = links[id] else { continue }
                guard result.updateValue(id, forKey: server) == nil else {
                    throw FolderSyncError.conflict
                }
            }
            return result
        }

        let localCollections = try reverse(collections, replacing.collections.map(\.id))
        let localRequests = try reverse(requests ?? [:], replacing.requests.map(\.id))
        let localEnvironments = try reverse(environments, replacing.environments.map(\.id))
        // Import appends in source order. Compare by the incoming identity so
        // a reorder, deletion or move cannot bind a different item to an open tab.
        var groups = [UUID: UUID]()
        for (i, incoming) in zip(
            merged.collections.indices.suffix(remote.collections.count), remote.collections)
        {
            if let local = localCollections[incoming.id] {
                groups[merged.collections[i].id] = local
                merged.collections[i].id = local
            }
        }
        for (i, incoming) in zip(
            merged.requests.indices.suffix(remote.requests.count), remote.requests)
        {
            if let local = localRequests[incoming.id] { merged.requests[i].id = local }
            if let group = merged.requests[i].collectionID, let local = groups[group] {
                merged.requests[i].collectionID = local
            }
        }
        var parents = [UUID: UUID]()
        let indices = merged.environments.indices.suffix(remote.environments.count)
        for (i, incoming) in zip(indices, remote.environments) {
            if let local = localEnvironments[incoming.id] {
                parents[merged.environments[i].id] = local
                merged.environments[i].id = local
                if local == selected { merged.selectedEnvironmentID = local }
            }
        }
        for i in indices {
            if let parent = merged.environments[i].parentID, let local = parents[parent] {
                merged.environments[i].parentID = local
            }
        }
        try WorkspaceFile.validate(merged)
    }

    func projected(_ local: Workspace) throws -> Workspace {
        var copy = local
        for i in copy.collections.indices {
            let id = copy.collections[i].id
            copy.collections[i].id = collections[id] ?? id
        }
        for i in copy.requests.indices {
            let original = copy.requests[i].id
            copy.requests[i].id = requests?[original] ?? original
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
    public var invalidatesReview: Bool { self == .conflict || self == .missing }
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
    /// Background checks may see the same unresolved conflict every second.
    /// Compare revisions without keeping the whole plan, drafts or response history.
    public struct ReviewConflict: Equatable, Sendable {
        fileprivate let local: WorkspaceRevision
        fileprivate let remote: WorkspaceRevision
    }
    public var reviewConflict: ReviewConflict? {
        status.invalidatesReview ? ReviewConflict(local: local, remote: remote) : nil
    }
    private let projected: Workspace
    public var outboundCount: Int { outgoing.requests.count }
    /// Counts from the reviewed selection. Never include titles, endpoints or values.
    public var linkImpact: String {
        guard let incoming else { return status.rawValue }
        let incomingCounts =
            "\(incoming.collections) collections, \(incoming.requests) requests and \(incoming.environments) environments"
        let local =
            "\(outgoing.collections.count) collections, \(outgoing.requests.count) requests and \(outgoing.environments.count) environments"
        if keepsBoth {
            return
                "Keep local items (\(local)). Link a separate copy of \(incomingCounts) with new IDs. Existing requests remain separate."
        }
        return
            "Back up and replace the linked selection (\(local)) with \(incomingCounts). Recheck request and environment links before running."
    }
    private let local: WorkspaceRevision
    private let remote: WorkspaceRevision
    private let baseline: Workspace
    private let outgoing: Workspace
    private let source: Workspace?
    private let receiving: WorkspaceImportPlan?
    private let retained: Workspace
    private let replacedIdentities: RemoteIdentities?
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
            let canonical = try WorkspaceFile.encode(saved)
            // Browsers use compact JSON. Reject unknown or stripped fields even when
            // whitespace, key order or slash escaping differ from Foundation's encoding.
            let compatible = !folder.isFileURL && (try? Self.equivalent(bytes, canonical)) == true
            guard (canonical == bytes || compatible), !FolderSelection.scope(saved).isEmpty else {
                throw FolderSyncError.invalid
            }
            saved.storageRevision = nil
            let verified = try Self.portable(FolderSelection.scope(saved).selected(in: saved))
            guard verified == saved else { throw FolderSyncError.disallowed }
            revision = WorkspaceRevision(data: canonical)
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
            status = FolderSelection.scope(outgoing).isEmpty ? .empty : .publish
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
        replacedIdentities = replace && !folder.isFileURL ? link?.identities : nil
        let sameScope =
            prior.map { FolderSelection.scope($0) == FolderSelection.scope(projected) } ?? false
        allowsAutomaticTransfer =
            !folder.isFileURL && link?.selection == selection && !selection.isEmpty
            && selection.available(in: workspace) == selection && sameScope
            && (status == .local || replace)
        if replace {
            base.requests.removeAll {
                $0.collectionID.map(selection.collections.contains) == true
                    || selection.unfiledIDs?.contains($0.id) == true
            }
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

    private static func equivalent(_ input: Data, _ canonical: Data) throws -> Bool {
        let first = try JSONSerialization.jsonObject(with: input) as? NSDictionary
        let second = try JSONSerialization.jsonObject(with: canonical) as? NSDictionary
        return first != nil && first == second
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
                if row.fileTextName != nil {
                    row.value = ""
                    row.fileTextName = "Reselect file"
                }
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
            guard url?.user == nil, url?.password == nil,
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
            let marked = Set((item.formFields ?? []).filter { $0.isMasked == true }.map(\.id))
            item.multipartParts = item.multipartParts?.map { part in
                var copy = part
                copy.file = nil
                if copy.fileTextName != nil { copy.fileTextName = "Reselect file" }
                if marked.contains(copy.id) || protected(copy.name)
                    || copy.value.contains("secret:")
                {
                    copy.enabled = false
                    copy.value = ""
                }
                if copy.kind == .file || copy.fileTextName != nil {
                    copy.value = ""
                    copy.filename = ""
                }
                return copy
            }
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
            FolderSelection.scope(outgoing) == selection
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
        try replacedIdentities?.restore(
            &merged, remote: source, replacing: outgoing, selected: current.selectedEnvironmentID)
        merged.history = current.history
        var linked = FolderSelection()
        let unfiled = Set(
            merged.requests.dropFirst(retained.requests.count).filter { $0.collectionID == nil }
                .map(\.id))
        if !unfiled.isEmpty { linked.unfiledIDs = unfiled }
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
