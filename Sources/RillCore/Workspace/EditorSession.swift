import Foundation

public enum RequestTabFilter: Hashable, Sendable {
    case all, unfiled, collection(UUID)

    public func includes(_ request: RequestDraft) -> Bool {
        switch self {
        case .all: true
        case .unfiled: request.collectionID == nil
        case .collection(let id): request.collectionID == id
        }
    }
}

public enum TabCloseScope: Sendable { case all, left, right }

public enum RequestBatchAction: Sendable {
    case duplicate
    case duplicateDraft
    case copy(to: UUID?)
    case move(to: UUID?, relativeTo: UUID? = nil, after: Bool = false)
    case delete
}

public struct EditorSessionState: Codable, Equatable, Sendable {
    public var version = 1
    public var checkpointID = UUID()
    public var baseRevision: WorkspaceRevision?
    public var openTabs: [UUID] = []
    public var pinnedTabs: Set<UUID> = []
    public var activeID: UUID?
    public var closedTabs: [UUID] = []
    public private(set) var spaceTabID: UUID?
    // Legacy documents only require IDs to be unique within each object type.
    private var collectionAliases: [UUID: UUID]?
    public var drafts: [RequestDraft] = []
    public init() {}
    public func request(_ id: UUID?, in workspace: Workspace) -> RequestDraft? {
        request(id) { key in workspace.requests.first { $0.id == key } }
    }
    /// Keep draft precedence identical for indexed desktop and linear workspace reads.
    package func request(_ id: UUID?, saved: (UUID) -> RequestDraft?) -> RequestDraft? {
        guard let id else { return nil }
        return drafts.first { $0.id == id } ?? saved(id)
    }
    public func isDirty(_ id: UUID, in workspace: Workspace) -> Bool {
        guard let draft = drafts.first(where: { $0.id == id }) else { return false }
        return draft != workspace.requests.first { $0.id == id }
    }
    @discardableResult public mutating func openSpace() throws -> UUID {
        let id = spaceTabID ?? UUID()
        try open(id)
        spaceTabID = id
        return id
    }

    @discardableResult public mutating func openCollection(_ id: UUID, in workspace: Workspace)
        throws -> UUID
    {
        guard workspace.collections.contains(where: { $0.id == id }) else {
            throw EditingError.missingItem
        }
        if collectionAliases?[id] != nil || id == spaceTabID || request(id, in: workspace) != nil {
            let alias = collectionAliases?[id] ?? UUID()
            try open(alias)
            if collectionAliases == nil { collectionAliases = [:] }
            collectionAliases?[id] = alias
            return alias
        }
        try open(id)
        return id
    }

    public func collectionTab(_ id: UUID?, in workspace: Workspace) -> RequestCollection? {
        guard let id, id != spaceTabID else { return nil }
        return workspace.collections.first { (collectionAliases?[$0.id] ?? $0.id) == id }
    }

    public mutating func removeCollectionTab(_ id: UUID, in workspace: Workspace) {
        if let alias = collectionAliases?.removeValue(forKey: id) {
            remove([alias])
        } else if request(id, in: workspace) == nil && spaceTabID != id {
            remove([id])
        }
    }

    public mutating func open(_ id: UUID) throws {
        if !openTabs.contains(id) {
            guard openTabs.count < 100 else { throw EditingError.invalidSession }
            openTabs.append(id)
            closedTabs.removeAll { $0 == id }
        }
        activeID = id
    }
    public mutating func update(_ request: RequestDraft, savedIn workspace: Workspace) throws {
        try open(request.id)
        drafts.removeAll { $0.id == request.id }
        if workspace.requests.first(where: { $0.id == request.id }) != request {
            drafts.append(request)
        }
    }
    public mutating func discard(_ id: UUID) { drafts.removeAll { $0.id == id } }
    public mutating func close(_ id: UUID, in workspace: Workspace, force: Bool = false) throws {
        guard !isDirty(id, in: workspace) else { throw EditingError.unsavedChanges }
        guard force || !pinnedTabs.contains(id) else { return }
        guard let index = openTabs.firstIndex(of: id) else { return }
        openTabs.remove(at: index)
        pinnedTabs.remove(id)
        closedTabs.removeAll { $0 == id }
        closedTabs.append(id)
        closedTabs = Array(closedTabs.suffix(20))
        if activeID == id {
            activeID = openTabs.isEmpty ? nil : openTabs[min(index, openTabs.count - 1)]
        }
    }
    public func visibleTabs(_ filter: RequestTabFilter, in workspace: Workspace) -> [UUID] {
        guard filter != .all else { return openTabs }
        return openTabs.filter { id in
            guard let request = request(id, in: workspace) else { return true }
            return filter.includes(request)
        }
    }

    public func tabsToClose(_ scope: TabCloseScope, relativeTo anchor: UUID? = nil) -> [UUID] {
        switch scope {
        case .all: return openTabs
        case .left:
            guard let anchor, let index = openTabs.firstIndex(of: anchor) else { return [] }
            return Array(openTabs[..<index])
        case .right:
            guard let anchor, let index = openTabs.firstIndex(of: anchor) else { return [] }
            return Array(openTabs.dropFirst(index + 1))
        }
    }
    /// Explicit bulk commands include pinned tabs. Validate all drafts before mutating any tab.
    public mutating func closeTabs(
        _ ids: [UUID], in workspace: Workspace, discardChanges: Bool = false
    ) throws {
        let targets = Set(ids).intersection(openTabs)
        if !discardChanges && targets.contains(where: { isDirty($0, in: workspace) }) {
            throw EditingError.unsavedChanges
        }
        if targets.count == openTabs.count && !targets.isEmpty {
            if discardChanges { drafts.removeAll { targets.contains($0.id) } }
            closedTabs = Array((closedTabs.filter { !targets.contains($0) } + openTabs).suffix(20))
            pinnedTabs.subtract(targets)
            openTabs.removeAll()
            activeID = nil
            return
        }
        var updated = self
        for id in openTabs where targets.contains(id) {
            if discardChanges { updated.discard(id) }
            try updated.close(id, in: workspace, force: true)
        }
        self = updated
    }
    public mutating func reopen(in workspace: Workspace) throws {
        var updated = self
        while let id = updated.closedTabs.popLast() {
            if request(id, in: workspace) != nil || id == spaceTabID
                || collectionTab(id, in: workspace) != nil
            {
                try updated.open(id)
                break
            }
        }
        self = updated
    }
    public mutating func remove(_ ids: Set<UUID>) {
        openTabs.removeAll { ids.contains($0) }
        closedTabs.removeAll { ids.contains($0) }
        pinnedTabs.subtract(ids)
        drafts.removeAll { ids.contains($0.id) }
        if activeID.map({ ids.contains($0) }) ?? false { activeID = openTabs.first }
    }
    /// Resolve a selection in sidebar order with one scan, including any unsaved edits.
    package func requests(_ ids: [UUID], in workspace: Workspace) throws -> [RequestDraft] {
        try resolveRequestBatch(ids, in: workspace).requests
    }

    private func resolveRequestBatch(_ ids: [UUID], in workspace: Workspace) throws -> (
        selected: Set<UUID>, saved: [UUID: RequestDraft], requests: [RequestDraft]
    ) {
        let selected = Set(ids)
        guard !ids.isEmpty, ids.count == selected.count else { throw EditingError.missingItem }
        let saved = Dictionary(
            uniqueKeysWithValues: workspace.requests.filter { selected.contains($0.id) }.map {
                ($0.id, $0)
            })
        let pending = Dictionary(
            uniqueKeysWithValues: drafts.filter { selected.contains($0.id) }.map { ($0.id, $0) })
        let requests = try ids.map { id in
            guard let request = pending[id] ?? saved[id] else { throw EditingError.missingItem }
            return request
        }
        return (selected, saved, requests)
    }

    /// Apply one selection as a transaction, including any unsaved editor state.
    @discardableResult public mutating func applyRequestBatch(
        _ ids: [UUID], action: RequestBatchAction, in workspace: inout Workspace
    ) throws -> [UUID] {
        let (selected, saved, requests) = try resolveRequestBatch(ids, in: workspace)
        var updated = self
        var document = workspace
        var copies: [UUID] = []
        switch action {
        case .duplicate:
            for request in requests {
                copies.append(
                    try WorkspaceOperations.copy(
                        request, to: request.collectionID, in: &document
                    ).id)
            }
        case .duplicateDraft:
            for request in requests {
                var draft = request
                draft.id = UUID()
                draft.name += " copy"
                draft.detachAsDraft()
                try updated.update(draft, savedIn: document)
                copies.append(draft.id)
            }
        case .copy(let destination):
            for request in requests {
                copies.append(
                    try WorkspaceOperations.copy(request, to: destination, in: &document).id)
            }
        case .move(let destination, let target, let after):
            let group = document.collections.first { $0.id == destination }
            guard destination == nil || group != nil else { throw EditingError.missingItem }
            // Insert one block in sidebar order. Drafts can have unsaved edits, so only
            // move the persisted version of each row in the workspace document.
            var block = ids.compactMap { saved[$0] }
            if target != nil || block.contains(where: { $0.collectionID != destination }) {
                document.requests.removeAll { selected.contains($0.id) }
                let insertion: Int
                if let target {
                    guard let index = document.requests.firstIndex(where: { $0.id == target }),
                        document.requests[index].collectionID == destination
                    else { throw EditingError.missingItem }
                    insertion = index + (after ? 1 : 0)
                } else {
                    let last = document.requests.lastIndex { $0.collectionID == destination }
                    insertion = last.map { $0 + 1 } ?? document.requests.endIndex
                }
                for index in block.indices {
                    block[index].collectionID = destination
                    block[index].updateInheritedProfile(group?.authProfileID)
                }
                document.requests.insert(contentsOf: block, at: insertion)
            }
            for index in updated.drafts.indices where selected.contains(updated.drafts[index].id) {
                updated.drafts[index].collectionID = destination
                updated.drafts[index].updateInheritedProfile(group?.authProfileID)
            }
        case .delete:
            document.requests.removeAll { selected.contains($0.id) }
            updated.remove(selected)
        }
        try WorkspaceFile.validate(document)
        try updated.validate(in: document)
        workspace = document
        self = updated
        return copies
    }

    /// Adopt a reviewed legacy checkpoint without replacing requests from a newer
    /// workspace. Preserve the selected tab and pin when an edit becomes a copy.
    public mutating func adoptDrafts(in workspace: inout Workspace, replacingExisting: Bool) throws
    {
        guard !drafts.isEmpty else { return }
        var session = self
        var document = workspace
        for var request in drafts {
            if let index = document.requests.firstIndex(where: { $0.id == request.id }) {
                if document.requests[index] == request { continue }
                if replacingExisting {
                    document.requests[index] = request
                    continue
                }
                let original = request.id
                request.id = UUID()
                request.name += " (recovered)"
                session.openTabs = session.openTabs.map { $0 == original ? request.id : $0 }
                if session.pinnedTabs.remove(original) != nil {
                    session.pinnedTabs.insert(request.id)
                }
                if session.activeID == original { session.activeID = request.id }
            }
            document.requests.append(request)
        }
        session.drafts.removeAll()
        try session.reconcile(with: document)
        workspace = document
        self = session
    }

    public mutating func reconcile(with workspace: Workspace) throws {
        let collections = Set(workspace.collections.map(\.id))
        let parents = Dictionary(
            workspace.collections.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for index in drafts.indices {
            if drafts[index].collectionID.map({ !collections.contains($0) }) ?? false {
                drafts[index].collectionID = nil
            }
            // A saved collection's auth can change while a draft checkpoint is
            // offline. Never revive a stale inherited credential on recovery.
            let group = drafts[index].collectionID.flatMap { parents[$0] }
            drafts[index].updateInheritedProfile(group?.authProfileID)
        }
        var known = Set(workspace.requests.map(\.id) + drafts.map(\.id))
        if let id = spaceTabID {
            guard !known.contains(id) else { throw EditingError.invalidSession }
            known.insert(id)
        }
        collectionAliases = collectionAliases?.filter { collections.contains($0.key) }
        for id in collections {
            known.insert(collectionAliases?[id] ?? id)
        }
        openTabs.removeAll { !known.contains($0) }
        closedTabs.removeAll { !known.contains($0) }
        pinnedTabs.formIntersection(openTabs)
        for draft in drafts where !openTabs.contains(draft.id) { try open(draft.id) }
        if activeID.map({ !openTabs.contains($0) }) ?? true { activeID = openTabs.first }
        try validate(in: workspace)
    }
    public func validate(in workspace: Workspace) throws {
        guard version == 1, openTabs.count <= 100, closedTabs.count <= 20, drafts.count <= 100,
            Set(openTabs).count == openTabs.count, Set(closedTabs).count == closedTabs.count,
            Set(drafts.map(\.id)).count == drafts.count, pinnedTabs.isSubset(of: Set(openTabs)),
            activeID.map({ openTabs.contains($0) }) ?? true
        else { throw EditingError.invalidSession }
        var combined = workspace
        for draft in drafts {
            if let index = combined.requests.firstIndex(where: { $0.id == draft.id }) {
                combined.requests[index] = draft
            } else {
                combined.requests.append(draft)
            }
        }
        try WorkspaceFile.validate(combined)
    }
}

public actor EditorSessionPersistence {
    private let url: URL
    private let credentials: any CredentialStore
    private var revision: WorkspaceRevision?
    private var credentialCache: [UUID: String] = [:]
    public init(
        url: URL,
        credentials: any CredentialStore = KeychainCredentialStore(service: "app.rill.drafts")
    ) {
        self.url = url
        self.credentials = credentials
    }
    public func open(in workspace: Workspace) throws -> EditorSessionState {
        try WorkspaceFileLock.withLock(at: url) {
            guard FileManager.default.fileExists(atPath: url.path) else {
                revision = .absent
                var fresh = EditorSessionState()
                if let id = workspace.requests.first?.id { try fresh.open(id) }
                return fresh
            }
            let data = try WorkspaceFile.readBounded(from: url)
            try WorkspaceFile.checkJSONBounds(data)
            var state = try JSONDecoder().decode(EditorSessionState.self, from: data)
            try state.reconcile(with: workspace)
            for index in state.drafts.indices {
                let id = state.drafts[index].id
                state.drafts[index].credential = try credentials.read(id)
                credentialCache[id] = state.drafts[index].credential
            }
            revision = WorkspaceRevision(data: data)
            return state
        }
    }
    public func checkpoint(
        _ state: EditorSessionState, workspace: Workspace, pruneCredentials: Bool = true
    ) throws {
        try Task.checkCancellation()
        try state.validate(in: workspace)
        guard let revision else { throw WorkspaceError.unavailable }
        try WorkspaceFileLock.withLock(at: url) {
            let previous =
                FileManager.default.fileExists(atPath: url.path)
                ? try WorkspaceFile.readBounded(from: url) : nil
            guard (previous.map(WorkspaceRevision.init(data:)) ?? .absent) == revision else {
                throw WorkspaceError.conflict
            }
            var disk = state
            disk.checkpointID = UUID()
            for index in disk.drafts.indices { disk.drafts[index].credential = "" }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(disk)
            guard data.count <= ResourceLimits.workspaceBytes else { throw WorkspaceError.tooLarge }
            try WorkspaceFile.atomicWrite(data, to: url)
            self.revision = WorkspaceRevision(data: data)
            for draft in state.drafts where credentialCache[draft.id] != draft.credential {
                try credentials.write(draft.credential, id: draft.id)
                credentialCache[draft.id] = draft.credential
            }
            let kept = Set(state.drafts.map(\.id))
            for id in Array(credentialCache.keys) where pruneCredentials && !kept.contains(id) {
                try credentials.write("", id: id)
                credentialCache.removeValue(forKey: id)
            }
        }
    }
    public func restore(_ state: EditorSessionState, workspace: Workspace) throws
        -> EditorSessionState
    {
        var restored = state
        try restored.reconcile(with: workspace)
        var retained: [UUID: String] = [:]
        for index in restored.drafts.indices {
            let id = restored.drafts[index].id
            restored.drafts[index].credential = try credentials.read(id)
            retained[id] = restored.drafts[index].credential
        }
        // Retire old entries from this session's cache without deleting them:
        // they may still be referenced by the pre-restore recovery backup.
        credentialCache = retained
        try checkpoint(restored, workspace: workspace, pruneCredentials: false)
        return restored
    }

    func importTarget(current editor: EditorSessionState) throws -> DraftImportTarget {
        guard let revision else { throw WorkspaceError.unavailable }
        guard editor.drafts.allSatisfy({ (credentialCache[$0.id] ?? "") == $0.credential })
        else { throw WorkspaceError.conflict }
        return DraftImportTarget(
            url: url, credentials: credentials, expected: revision, prior: editor.drafts)
    }

    func acceptDraftImport(_ receipt: DraftImportReceipt) {
        guard revision == receipt.previous else { return }
        revision = receipt.revision
        for draft in receipt.editor.drafts { credentialCache[draft.id] = draft.credential }
    }
}
