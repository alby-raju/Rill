import RillCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class WorkbenchStore: ObservableObject {
    weak var localSpaces: LocalSpaces?
    @Published var workspace = Workspace.starter {
        didSet {
            if workspace.requests != oldValue.requests { sidebarCache = nil }
            let removedMocks = Set((oldValue.mockProjects ?? []).map(\.id))
                .subtracting((workspace.mockProjects ?? []).map(\.id))
            if !removedMocks.isEmpty {
                Task { for id in removedMocks { await mockSessions.stop(id) } }
            }
            guard !loading, !installationFixture, workspace.needsSave(comparedTo: oldValue) else {
                return
            }
            syncGeneration = UUID()
            let changedContext =
                (try? resolvedEnvironment(in: oldValue)) != environment
                || workspace.selectedEnvironmentID != oldValue.selectedEnvironmentID
                || workspace.authProfiles != oldValue.authProfiles
                || workspace.collections != oldValue.collections
                || workspace.namedSecrets != oldValue.namedSecrets
                || workspace.tlsProfiles != oldValue.tlsProfiles
                || workspace.apiDefinitions != oldValue.apiDefinitions
            if changedContext {
                responseIDs.removeAll()
            } else if oldValue.requests != workspace.requests {
                responseIDs = responseIDs.filter { id, _ in
                    editor.request(id, in: oldValue) == editor.request(id, in: workspace)
                }
            }
            if changedContext || editor.request(selection, in: oldValue) != selected {
                response = nil
                cancel()
            }
            guard !applyingWorkspace else { return }
            hasUnsavedChanges = true
            persist()
        }
    }
    @Published var editor = EditorSessionState() {
        didSet {
            if editor.openTabs != oldValue.openTabs {
                let open = Set(editor.openTabs)
                responseIDs = responseIDs.filter { open.contains($0.key) }
            }
            if !loading && !installationFixture && !visualPreview {
                checkpointNeeded = true
                checkpointGeneration = UUID()
            }
            if var failure = failedSave, !failure.draftIDs.isEmpty {
                failure.draftIDs.formIntersection(editor.drafts.map(\.id))
                if failure.draftIDs.isEmpty && !hasUnsavedChanges {
                    failedSave = nil
                    if persistenceHealth == .failed { persistenceHealth = .saved }
                } else if failure.draftIDs != failedSave?.draftIDs {
                    failedSave = failure
                }
            }
        }
    }
    @Published var selection: UUID? {
        didSet {
            guard oldValue != selection else { return }
            composingDescription = nil
            cancel()
            response = selection.flatMap { id in
                guard let exchangeID = responseIDs[id] else { return nil }
                return workspace.history.first { $0.id == exchangeID && $0.requestID == id }
            }
            if !loading {
                if let selection {
                    do {
                        try editor.open(selection)
                        if selection == editor.spaceTabID {
                            focusedCollectionID = nil
                        } else if let selected {
                            focusedCollectionID = selected.collectionID
                        } else if let group = editor.collectionTab(selection, in: workspace) {
                            focusedCollectionID = group.id
                        }
                    } catch {
                        self.selection = oldValue
                        self.error = error.localizedDescription
                    }
                } else {
                    editor.activeID = nil
                }
            }
        }
    }
    // The bounded session history owns the bodies. Never restore a persisted snapshot
    // or a previous draft's response just because its request ID matches.
    private var responseIDs: [UUID: UUID] = [:]
    @Published var response: Exchange?
    @Published var error: String?
    @Published var running = false
    struct CertificateRetry: Identifiable {
        let context: ExecutionContext
        let target: TLSRetryTarget
        var id: UUID { context.id }
    }
    @Published var certificateRetry: CertificateRetry?
    @Published var search = "" {
        didSet { if oldValue != search { sidebarCache = nil } }
    }
    private var sidebarCache: [UUID?: [RequestDraft]]?
    var sidebarGroups: [UUID?: [RequestDraft]] {
        if let sidebarCache { return sidebarCache }
        let visible =
            search.isEmpty
            ? workspace.requests
            : workspace.requests.filter {
                $0.name.localizedCaseInsensitiveContains(search)
                    || $0.url.localizedCaseInsensitiveContains(search)
            }
        let result = Dictionary(grouping: visible, by: \.collectionID)
        sidebarCache = result
        return result
    }
    @Published var focusedCollectionID: UUID?
    @Published var newRequestDestination: NewRequestSheet.Destination?
    @Published var collectionEdit: CollectionEdit?
    @Published var composingDescription: UUID?
    @Published var inspectedHistoryID: UUID?
    @Published private(set) var secretRevision = UUID()
    @Published var followSameOriginRedirects = true {
        didSet { preferences.set(followSameOriginRedirects, forKey: "followSameOriginRedirects") }
    }
    @Published var responseSettings = ResponseSettings() {
        didSet {
            do { try responseSettings.validate() } catch {
                responseSettings = oldValue
                self.error = error.localizedDescription
                return
            }
            if let data = try? JSONEncoder().encode(responseSettings) {
                preferences.set(data, forKey: "responseSettings")
            }
            trimSessionHistory()
            if responseSettings.recordSnapshots && !oldValue.recordSnapshots {
                Task { await loadDurableHistory() }
            }
            if historyAvailable && (responseSettings.recordSnapshots || oldValue.recordSnapshots) {
                let settings = responseSettings
                Task {
                    do { try await historyArchive.apply(settings: settings) } catch {
                        historyAvailable = false
                        historyStatus = "Snapshot retention update failed; archive preserved"
                        self.error = error.localizedDescription
                    }
                }
            }
            if !responseSettings.recordSnapshots {
                historyStatus = "Durable snapshots disabled; existing archive retained"
            }
        }
    }
    @Published var historyStatus = "Durable snapshots disabled"
    private var historyAvailable = true
    @Published var oauthRunning = false
    @Published var oauthStatus = ""
    private var oauthTask: Task<Void, Never>?
    private var oauthGeneration: UUID?
    @Published var showForeignScripts = false
    @Published var showCommandImport = false
    var commandImportText = ""
    @Published var defaultRequestScheme = "https" {
        didSet { preferences.set(defaultRequestScheme, forKey: "defaultRequestScheme") }
    }
    @Published var showCommandExport = false
    @Published var showAgentChat = false
    @Published var showRunner = false
    @Published var showAPITools = false
    @Published var showMocks = false
    let mockSessions = MockSessions()
    @Published var showLiveStreams = false
    @Published var showBrokers = false
    @Published var showGRPC = false
    @Published var showWorkspaceTools = false
    @Published var showToolBrowser = false
    @Published var showHelp = false
    @Published var showTLS = false
    @Published var showAuthentication = false
    @Published var showEnvironments = false
    @Published var variableTarget: (environment: UUID, field: UUID)?
    func revealVariable(_ name: String) {
        var id = workspace.selectedEnvironmentID
        var visited = Set<UUID>()
        while let current = id, visited.insert(current).inserted,
            let environment = workspace.environments.first(where: { $0.id == current })
        {
            if let field = environment.variables.last(where: { $0.enabled && $0.name == name }) {
                variableTarget = (current, field.id)
                break
            }
            id = environment.parentID
        }
        showEnvironments = true
    }
    @Published var showHistory = false
    @Published var showCookies = false
    let cookieJar = CookieJar()
    @Published var showPalette = false
    @Published var persistenceAvailable = true
    @Published var persistenceHealth: PersistenceHealth = .loading
    struct SaveFailure {
        let message: String
        var draftIDs: Set<UUID>
    }
    @Published var showSaveFailure = false
    @Published private(set) var failedSave: SaveFailure? {
        didSet {
            if failedSave == nil { showSaveFailure = false }
        }
    }
    @Published var startupStatus = "Opening your workspace…"
    @Published var loading = true
    @Published var importing = false
    @Published var closing = false
    @Published private(set) var hasUnsavedChanges = false
    @Published private(set) var checkpointFailed = false
    private(set) var quitCancelled = false
    private var task: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var saveGeneration = UUID()
    private var activeContext: UUID?
    private var lastFailure: DiagnosticFailure?
    private var applyingWorkspace = false
    private var checkpointNeeded = false
    private var checkpointGeneration = UUID()
    private var checkpointAvailable = true
    private let historyArchive: ExchangeHistory
    private let secretVault = NamedSecretVault()
    private let persistence: WorkspaceSession
    private let editorPersistence: EditorSessionPersistence
    private let directory: URL
    private let preferences: UserDefaults
    private let visualPreview: Bool
    private var installationFixture = false

    private(set) var syncGeneration = UUID()
    lazy var accountSync = AccountController(preferences: preferences, path: directory.path)
    private var folderSyncKey: String { "FolderSync/" + directory.path }
    var linkedFolder: FolderSyncLink? {
        guard allowsLocalSpaces, let data = preferences.data(forKey: folderSyncKey) else {
            return nil
        }
        return try? JSONDecoder().decode(FolderSyncLink.self, from: data)
    }
    var syncRecovery: URL { directory.appendingPathComponent("Sync Recovery", isDirectory: true) }
    func forgetSyncFolder() {
        guard canEdit, allowsLocalSpaces else { return }
        preferences.removeObject(forKey: folderSyncKey)
    }
    func publish(_ item: SyncAccount.Review, using account: SyncAccount) async throws
        -> FolderSyncLink
    {
        guard allowsLocalSpaces, canEdit, !running, persistenceAvailable, dirtyCount == 0,
            !hasUnsavedChanges
        else { throw EditingError.unsavedChanges }
        importing = true
        defer { importing = false }
        try await persistence.requireCurrentRevision()
        try Task.checkCancellation()
        guard !hasUnsavedChanges, dirtyCount == 0 else { throw EditingError.unsavedChanges }
        let recovery = syncRecovery.appendingPathComponent(UUID().uuidString + ".rillbackup")
        return try await account.publish(item, current: workspace, recovery: recovery)
    }

    func transfer(_ plan: WorkspaceFolderSync) async throws -> FolderSyncLink {
        guard allowsLocalSpaces, canEdit, !running, persistenceAvailable,
            dirtyCount == 0
        else { throw EditingError.unsavedChanges }
        importing = true
        defer { importing = false }
        guard await saveWorkspaceNow(), await checkpoint() else { throw WorkspaceError.unavailable }
        let recovery = syncRecovery.appendingPathComponent(UUID().uuidString + ".rillbackup")
        let current = workspace
        let link: FolderSyncLink
        if plan.status.canPublish {
            link = try await Task.detached {
                try plan.publish(current: current, recovery: recovery)
            }.value
        } else {
            let (updated, received) = try await persistence.applyFolderSync(
                plan, current: current, recovery: recovery)
            link = received
            applyingWorkspace = true
            workspace = updated
            applyingWorkspace = false
            var fresh = editor
            fresh.drafts.removeAll()
            try fresh.reconcile(with: updated)
            editor = fresh
            selection = fresh.activeID
            workspaceSaved()
            _ = await checkpoint()
        }
        if plan.folder.isFileURL {
            preferences.set(try JSONEncoder().encode(link), forKey: folderSyncKey)
        }
        return link
    }

    /// The last phase of the isolated installation check is in memory only.
    /// Never enqueue workspace saves, credential updates or draft checkpoints
    /// for the generated requests, even when the periodic timer fires.
    func beginInstallationFixture(_ fixture: Workspace) throws {
        guard InstallationCheck.enabled, InstallationCheck.store === self,
            directory == InstallationCheck.directory, !loading, !hasUnsavedChanges,
            !checkpointNeeded, editor.drafts.isEmpty
        else { throw CocoaError(.coderInvalidValue) }
        installationFixture = true
        persistenceAvailable = false
        workspace = fixture
        selection = nil
        editor = EditorSessionState()
    }

    init(
        preview: String? = nil, storageDirectory: URL? = nil, preferences: UserDefaults = .standard,
        importedCheckpoint: UUID? = nil
    ) {
        visualPreview = preview != nil
        self.preferences = preferences
        directory =
            storageDirectory
            ?? (preview != nil
                ? FileManager.default.temporaryDirectory.appendingPathComponent(
                    "Rill-Preview-" + UUID().uuidString)
                : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[
                    0
                ]
                .appendingPathComponent("Rill"))
        historyArchive = ExchangeHistory(
            url: directory.appendingPathComponent("exchange-history.json"))
        followSameOriginRedirects =
            preferences.object(forKey: "followSameOriginRedirects") as? Bool ?? true
        if let data = preferences.data(forKey: "responseSettings"),
            let settings = try? JSONDecoder().decode(ResponseSettings.self, from: data),
            (try? settings.validate()) != nil
        {
            responseSettings = settings
        }
        persistence = WorkspaceSession(url: directory.appendingPathComponent("workspace.json"))
        editorPersistence = EditorSessionPersistence(
            url: directory.appendingPathComponent("editor-session.json"))
        if preferences.string(forKey: "defaultRequestScheme") == "http" {
            defaultRequestScheme = "http"
        }
        #if DEBUG
            if let preview {
                workspace = Workspace()
                if preview != "empty" && preview != "loading" {
                    var request = RequestDraft()
                    request.name = "Create a customer"
                    request.method = .POST
                    request.url = "https://api.example.test/v1/customers"
                    request.bodyMode = .text
                    request.body = #"{"name":"Alex Morgan","email":"alex@example.test"}"#
                    request.auth = preview == "auth" ? .bearer : .none
                    if preview.hasPrefix("response-") {
                        request.name =
                            preview == "response-failed"
                            ? "Intentional assertion failure" : "Inspect a response"
                        request.method = .GET
                        request.bodyMode = RequestBodyMode.none
                        request.body = ""
                        request.expectedStatus =
                            preview == "response-failed"
                            ? "201" : preview == "response-passed" ? "200" : ""
                    }
                    workspace.requests = [request]
                    try? editor.open(request.id)
                    selection = request.id
                    if preview.hasPrefix("response-") {
                        response = RillPreview.response(for: request, state: preview)
                    }
                }
                if ["tabs-close", "tabs-menu-close"].contains(preview) {
                    workspace = Workspace()
                    editor = EditorSessionState()
                    for index in 1...100 {
                        var request = RequestDraft()
                        request.name = "Request \(index)"
                        request.url = "http://127.0.0.1:18990/json"
                        request.bodyMode = RequestBodyMode.none
                        workspace.requests.append(request)
                        try! editor.open(request.id)
                    }
                    selection = editor.activeID
                }
                persistenceHealth = .saved
                loading = preview == "loading"
                return
            }
        #endif
        Task {
            defer { loading = false }
            do {
                if directory.deletingLastPathComponent().lastPathComponent == "Spaces",
                    let id = UUID(uuidString: directory.lastPathComponent)
                {
                    let target = LocalSpaceStorage(
                        root: directory.deletingLastPathComponent().deletingLastPathComponent(),
                        id: id)
                    try await Task.detached { try target.verify() }.value
                }
                workspace = try await persistence.open()
                startupStatus = "Restoring your workspace…"
                persistenceHealth = .saved
                if responseSettings.recordSnapshots { await loadDurableHistory() }
                do {
                    startupStatus = "Restoring tabs and draft recovery…"
                    editor = try await editorPersistence.open(in: workspace)
                    if editor.checkpointID != importedCheckpoint,
                        editor.drafts.contains(where: { editor.isDirty($0.id, in: workspace) })
                    {
                        let alert = NSAlert()
                        alert.messageText = "Recover unsaved requests?"
                        alert.informativeText =
                            "Draft checkpoints are separate from saved requests. Review recovered edits before saving, especially if another instance changed the workspace."
                        alert.addButton(withTitle: "Recover Drafts")
                        alert.addButton(withTitle: "Discard Recovered Drafts")
                        if alert.runModal() == .alertSecondButtonReturn {
                            editor.drafts.removeAll()
                            try editor.reconcile(with: workspace)
                            try await editorPersistence.checkpoint(editor, workspace: workspace)
                        }
                    }
                    selection = editor.activeID
                } catch {
                    checkpointAvailable = false
                    checkpointFailed = true
                    editor = EditorSessionState()
                    if let id = workspace.requests.first?.id {
                        try editor.open(id)
                        selection = id
                    }
                    self.error =
                        "The saved workspace opened, but draft recovery is unavailable. The original checkpoint is preserved. \(error.localizedDescription)"
                }
            } catch {
                persistenceAvailable = false
                persistenceHealth = .failed
                lastFailure = DiagnosticFailure.classify(error)
                self.error =
                    "Could not open the workspace. Saving is paused and the original file is preserved. \(error.localizedDescription)"
            }
        }
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                if !self.importing && !self.closing { _ = await self.checkpoint() }
            }
        }
    }
    var selected: RequestDraft? { editor.request(selection, in: workspace) }

    var editorLinkBase: String? {
        selected.flatMap {
            MessageLink.editorBase(
                for: $0, environment: environment, defaultScheme: defaultRequestScheme)
        }
    }
    var environment: RillCore.Environment? { try? resolvedEnvironment(in: workspace) }
    var dirtyCount: Int { editor.drafts.filter { editor.isDirty($0.id, in: workspace) }.count }
    var canEdit: Bool { !loading && !importing && !closing && !oauthRunning }
    var allowsLocalSpaces: Bool { !visualPreview && !InstallationCheck.enabled }
    func prepareForSpaceSwitch() async -> Bool {
        guard canEdit, !running, allowsLocalSpaces else { return false }
        importing = true
        cancel()
        guard await saveWorkspaceNow(), await checkpoint() else {
            importing = false
            return false
        }
        await mockSessions.stopAll()
        return true
    }
    var saveStatus: String {
        #if DEBUG
            if visualPreview {
                let status = dirtyCount == 0 ? "Saved for this session" : "Unsaved changes"
                return "Sample workspace · \(status) · Resets on quit"
            }
        #endif
        if !persistenceAvailable {
            return persistenceHealth == .conflict
                ? "Workspace conflict · saving paused" : "Workspace unavailable · saving paused"
        }
        if checkpointFailed { return "Draft checkpoint failed · edits retained in memory" }
        if dirtyCount > 0 {
            return
                "\(dirtyCount) unsaved draft\(dirtyCount == 1 ? "" : "s") · recovery checkpoints every 2s"
        }
        switch persistenceHealth {
        case .loading: return "Opening workspace…"
        case .saved: return "All changes saved"
        case .pending: return "Unsaved workspace changes"
        case .saving: return "Saving…"
        case .failed: return "Save failed · edits retained in memory"
        case .conflict: return "Workspace conflict · saving paused"
        }
    }
    private func resolvedEnvironment(in workspace: Workspace) throws -> RillCore.Environment? {
        guard let id = workspace.selectedEnvironmentID else { return nil }
        return try EnvironmentResolver.resolve(id, in: workspace.environments)
    }
    func attempt(_ operation: () throws -> Void) {
        do { try operation() } catch { self.error = error.localizedDescription }
    }
    func update(_ request: RequestDraft) {
        var request = request
        let profile = workspace.collections.first { $0.id == request.collectionID }?.authProfileID
        request.updateInheritedProfile(profile)
        // A field may commit an unchanged value as focus moves to the response.
        guard canEdit, request.id == selection, request != selected else { return }
        attempt {
            try editor.update(request, savedIn: workspace)
            cancel()
            responseIDs[request.id] = nil
            response = nil
        }
    }
    func persist() {
        #if DEBUG
            if visualPreview {
                workspaceSaved()
                return
            }
        #endif
        guard !loading, persistenceAvailable, hasUnsavedChanges else { return }
        saveTask?.cancel()
        let generation = UUID()
        saveGeneration = generation
        let snapshot = workspace
        persistenceHealth = .pending
        saveTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(250))
                persistenceHealth = .saving
                try await persistence.save(snapshot)
                if saveGeneration == generation {
                    workspaceSaved()
                }
            } catch is CancellationError {} catch {
                guard saveGeneration == generation else { return }
                persistenceFailure(error)
            }
        }
    }
    private func workspaceSaved() {
        hasUnsavedChanges = false
        if failedSave?.draftIDs.isEmpty == true { failedSave = nil }
        persistenceHealth = failedSave == nil ? .saved : .failed
    }

    private func persistenceFailure(_ failure: Error, drafts: Set<UUID> = []) {
        lastFailure = DiagnosticFailure.classify(failure)
        if (failure as? WorkspaceError) == .conflict {
            persistenceAvailable = false
            persistenceHealth = .conflict
            failedSave = nil
            error = failure.localizedDescription
        } else {
            persistenceHealth = .failed
            failedSave = SaveFailure(
                message: failure.localizedDescription,
                draftIDs: (failedSave?.draftIDs ?? []).union(drafts))
            showSaveFailure = !closing
        }
    }

    func retrySaving() {
        guard let failedSave, canEdit, persistenceAvailable, persistenceHealth == .failed else {
            return
        }
        if failedSave.draftIDs.isEmpty {
            persist()
        } else {
            Task { _ = await saveDrafts(failedSave.draftIDs) }
        }
    }
    private func saveWorkspaceNow() async -> Bool {
        if loading || !hasUnsavedChanges { return true }
        guard persistenceAvailable else { return false }
        saveTask?.cancel()
        saveGeneration = UUID()
        persistenceHealth = .saving
        do {
            try await persistence.save(workspace)
            workspaceSaved()
            return true
        } catch {
            persistenceFailure(error)
            return false
        }
    }
    @discardableResult func checkpoint() async -> Bool {
        guard !loading, checkpointNeeded else { return true }
        guard checkpointAvailable else { return false }
        let generation = checkpointGeneration
        var snapshot = editor
        snapshot.baseRevision = await persistence.currentRevision()
        let workspace = workspace
        do {
            try await editorPersistence.checkpoint(snapshot, workspace: workspace)
            if generation == checkpointGeneration { checkpointNeeded = false }
            checkpointFailed = false
            return true
        } catch {
            if !checkpointFailed {
                self.error =
                    "Could not checkpoint drafts. In-memory edits are retained. \(error.localizedDescription)"
            }
            checkpointFailed = true
            if (error as? WorkspaceError) == .conflict { checkpointAvailable = false }
            return false
        }
    }
    private var defaultCollectionID: UUID? {
        if let focusedCollectionID,
            workspace.collections.contains(where: { $0.id == focusedCollectionID })
        {
            return focusedCollectionID
        }
        return selected?.collectionID ?? workspace.collections.first?.id
    }
    func chooseNewRequest(in collection: UUID? = nil) {
        guard canEdit else { return }
        newRequestDestination = .init(collectionID: collection ?? defaultCollectionID)
    }
    func newRequest() { newRequest(in: defaultCollectionID) }
    func newRequest(in id: UUID?, template: RequestTemplate? = nil) {
        guard canEdit else { return }
        let group = workspace.collections.first { $0.id == id }
        guard id == nil || group != nil else {
            error = EditingError.missingItem.localizedDescription
            return
        }
        var request = template?.make(in: id) ?? RequestDraft(collectionID: id)
        if template == nil { request.bodyMode = RequestBodyMode.none }
        request.updateInheritedProfile(group?.authProfileID)
        attempt {
            // A full tab bar must not leave a saved request the user couldn't open.
            try editor.open(request.id)
            workspace.requests.append(request)
            selection = request.id
        }
    }
    var reviewTestID: UUID?
    func makeResponseTest() {
        guard canEdit, let selected, let response, !running else { return }
        attempt {
            let test = try selected.testCopy(from: response)
            try editor.update(test, savedIn: workspace)
            reviewTestID = test.id
            selection = test.id
        }
    }
    func newCollection() {
        guard canEdit else { return }
        collectionEdit = CollectionEdit(creating: true, collection: RequestCollection(name: ""))
    }
    func renameCollection(_ collection: RequestCollection) {
        guard canEdit else { return }
        collectionEdit = CollectionEdit(creating: false, collection: collection)
    }
    struct Deletion: Identifiable {
        let id = UUID()
        let collectionID: UUID?
        let requestIDs: [UUID]
        let drafts: [RequestDraft]
        let title: String
        var actionTitle: String {
            if collectionID != nil { return "Delete collection" }
            return requestIDs.count == 1 ? "Delete request" : "Delete requests"
        }
        var message: String {
            var detail: String
            if collectionID != nil {
                let count = requestIDs.count
                switch count {
                case 0: detail = "This empty collection will be removed."
                case 1:
                    detail = "This will remove the collection and its request, closing both tabs."
                default:
                    detail =
                        "This will remove all \(count) requests in the collection and close their tabs."
                }
            } else {
                detail =
                    requestIDs.count == 1
                    ? "This will remove the request and close its tab."
                    : "This will remove the selected requests and close their tabs."
            }
            if drafts.isEmpty { return detail }
            return detail
                + (drafts.count == 1
                    ? " One unsaved draft will be lost."
                    : " \(drafts.count) unsaved drafts will be lost.")
        }
    }
    @Published var deletion: Deletion?

    private func dirtyDrafts(_ ids: Set<UUID>) -> [RequestDraft] {
        editor.drafts.filter { ids.contains($0.id) && editor.isDirty($0.id, in: workspace) }
    }

    private func associatedRequests(_ collectionID: UUID) -> Set<UUID> {
        Set(
            (workspace.requests + editor.drafts).filter { $0.collectionID == collectionID }.map(
                \.id))
    }

    func deleteCollection(_ collection: RequestCollection) {
        guard canEdit, let current = workspace.collections.first(where: { $0.id == collection.id })
        else { return }
        let ids = associatedRequests(current.id)
        deletion = Deletion(
            collectionID: current.id, requestIDs: Array(ids),
            drafts: dirtyDrafts(ids),
            title: "Delete “\(current.name)”?")
    }

    func confirmDeletion(_ item: Deletion) {
        guard canEdit else { return }
        // A different window may have added requests or edited a draft during confirmation.
        let ids = Set(item.requestIDs)
        guard dirtyDrafts(ids) == item.drafts,
            item.collectionID.map({ associatedRequests($0) == ids }) ?? true
        else {
            error = "The selection changed. Review it before deleting."
            return
        }
        attempt {
            if let collectionID = item.collectionID {
                let removed = try WorkspaceOperations.deleteCollection(collectionID, in: &workspace)
                editor.remove(removed.union(ids))
                editor.removeCollectionTab(collectionID, in: workspace)
                if focusedCollectionID == collectionID { focusedCollectionID = nil }
                selection = editor.activeID
            } else {
                try applyRequestBatch(item.requestIDs, action: .delete)
            }
        }
    }

    func transferRequest(_ id: UUID, to collectionID: UUID?, copy: Bool) throws {
        try transferRequests([id], to: collectionID, copy: copy)
    }

    func transferRequests(_ ids: [UUID], to collectionID: UUID?, copy: Bool) throws {
        try applyRequestBatch(ids, action: copy ? .copy(to: collectionID) : .move(to: collectionID))
        focusedCollectionID = collectionID
    }

    func openSpaceTab() {
        guard canEdit else { return }
        attempt {
            selection = try editor.openSpace()
            focusedCollectionID = nil
        }
    }

    func openCollectionTab(_ id: UUID) {
        guard canEdit else { return }
        attempt {
            selection = try editor.openCollection(id, in: workspace)
            focusedCollectionID = id
        }
    }

    func duplicateDrafts(_ ids: [UUID]) {
        attempt { try applyRequestBatch(ids, action: .duplicateDraft) }
    }

    func duplicateRequests(_ ids: [UUID]) {
        attempt { try applyRequestBatch(ids, action: .duplicate) }
    }

    func deleteRequests(_ ids: [UUID]) {
        guard canEdit, !ids.isEmpty else { return }
        let requests = ids.compactMap { editor.request($0, in: workspace) }
        guard requests.count == ids.count else {
            error = EditingError.missingItem.localizedDescription
            return
        }
        deletion = Deletion(
            collectionID: nil, requestIDs: ids,
            drafts: dirtyDrafts(Set(ids)),
            title: requests.count == 1
                ? "Delete “\(requests[0].name)”?" : "Delete \(requests.count) requests?")
    }

    private func applyRequestBatch(_ ids: [UUID], action: RequestBatchAction) throws {
        guard canEdit else { throw EditingError.missingItem }
        var document = workspace
        var session = editor
        let copies = try session.applyRequestBatch(ids, action: action, in: &document)
        if ids.count == 1, let copy = copies.first {
            try session.open(copy)
        }
        if editor != session { editor = session }
        if workspace != document { workspace = document }
        if selection != session.activeID { selection = session.activeID }
        persist()
    }

    func reorder(_ id: UUID, target: UUID, after: Bool) {
        guard canEdit else { return }
        attempt {
            try WorkspaceOperations.place(id, before: target, after: after, in: &workspace)
            if let index = editor.drafts.firstIndex(where: { $0.id == id }) {
                editor.drafts[index].collectionID =
                    workspace.requests.first(where: { $0.id == id })?.collectionID
                let collection = editor.drafts[index].collectionID
                editor.drafts[index].updateInheritedProfile(
                    workspace.collections.first { $0.id == collection }?.authProfileID)
            }
        }
    }
    func reorderSelected(_ offset: Int) {
        if let selection {
            attempt { try WorkspaceOperations.move(selection, offset: offset, in: &workspace) }
        }
    }
    func togglePin(_ id: UUID) {
        if editor.pinnedTabs.contains(id) {
            editor.pinnedTabs.remove(id)
        } else {
            editor.pinnedTabs.insert(id)
        }
    }
    func cycleTab(_ offset: Int) {
        guard let selection, let index = editor.openTabs.firstIndex(of: selection),
            [-1, 1].contains(offset)
        else { return }
        let count = editor.openTabs.count
        self.selection = editor.openTabs[(index + count + offset) % count]
    }
    func lastStatus(_ id: UUID) -> Int? {
        guard let responseID = responseIDs[id] else { return nil }
        return workspace.history.first(where: { $0.id == responseID })?.status
    }
    struct TabClosure: Identifiable {
        let id = UUID()
        let targets: [UUID]
        let dirty: [RequestDraft]
    }
    @Published var pendingClose: TabClosure?

    func closeTab(_ id: UUID, force: Bool = false) {
        guard force || !editor.pinnedTabs.contains(id) else { return }
        requestClose([id])
    }

    func closeTabs(_ scope: TabCloseScope, relativeTo anchor: UUID? = nil) {
        requestClose(editor.tabsToClose(scope, relativeTo: anchor))
    }

    private func requestClose(_ targets: [UUID]) {
        guard canEdit, !targets.isEmpty else { return }
        let dirty = dirtyDrafts(Set(targets))
        if !dirty.isEmpty {
            pendingClose = TabClosure(targets: targets, dirty: dirty)
        } else {
            finishClose(targets)
        }
    }

    func resolveClose(_ item: TabClosure, save: Bool) {
        pendingClose = nil
        guard canEdit else { return }
        guard item.dirty == dirtyDrafts(Set(item.targets)) else {
            requestClose(item.targets)
            return
        }
        if save {
            Task {
                if await saveDrafts(Set(item.dirty.map(\.id))) { finishClose(item.targets) }
            }
        } else {
            finishClose(item.targets, discard: true)
        }
    }

    private func finishClose(_ targets: [UUID], discard: Bool = false) {
        attempt {
            try editor.closeTabs(targets, in: workspace, discardChanges: discard)
            selection = editor.activeID
        }
    }

    func reopenTab() {
        attempt {
            try editor.reopen(in: workspace)
            selection = editor.activeID
        }
    }
    var canSaveSelected: Bool {
        guard canEdit, persistenceAvailable, let selection else { return false }
        return editor.isDirty(selection, in: workspace)
    }

    func saveSelected() {
        guard canSaveSelected, let selection else { return }
        Task { _ = await saveDrafts([selection]) }
    }
    #if DEBUG
        /// Sample sessions never open a workspace revision or a Keychain-backed checkpoint.
        var failNextSampleSave = false
        private func validateSample(_ updated: Workspace) async throws {
            if failNextSampleSave {
                failNextSampleSave = false
                throw WorkspaceError.unavailable
            }
            try await Task.detached {
                var sample = updated
                sample.history = []
                for index in sample.requests.indices { sample.requests[index].credential = "" }
                _ = try WorkspaceFile.encode(sample)
            }.value
        }
    #endif
    private func saveDrafts(_ ids: Set<UUID>) async -> Bool {
        guard persistenceAvailable, !importing else { return false }
        let drafts = editor.drafts.filter { ids.contains($0.id) }
        if drafts.isEmpty { return true }
        importing = true
        cancel()
        saveTask?.cancel()
        saveGeneration = UUID()
        defer { importing = false }
        var updated = workspace
        for var draft in drafts {
            // Keep unfinished URLs editable. Expand valid shorthand once so
            // saved runs share the same address as desktop Send.
            if let address = try? CommandImporter.desktopAddress(
                draft.url, defaultScheme: defaultRequestScheme)
            {
                draft.url = address
            }
            if let index = updated.requests.firstIndex(where: { $0.id == draft.id }) {
                updated.requests[index] = draft
            } else {
                updated.requests.append(draft)
            }
        }
        do {
            #if DEBUG
                if visualPreview {
                    try await validateSample(updated)
                } else {
                    try await persistence.save(updated)
                }
            #else
                try await persistence.save(updated)
            #endif
            applyingWorkspace = true
            workspace = updated
            applyingWorkspace = false
            workspaceSaved()
            for id in ids { editor.discard(id) }
            _ = await checkpoint()
            return true
        } catch {
            persistenceFailure(error, drafts: Set(drafts.map(\.id)))
            return false
        }
    }
    func flushPendingChanges() async -> Bool {
        quitCancelled = false
        if loading { return true }
        if visualPreview && dirtyCount > 0 {
            let alert = NSAlert()
            alert.messageText = "Quit the sample workspace?"
            alert.informativeText =
                "All sample requests, including saved changes, reset when you quit."
            alert.addButton(withTitle: "Keep Editing")
            alert.addButton(withTitle: "Quit Preview")
            guard alert.runModal() == .alertSecondButtonReturn else {
                quitCancelled = true
                return false
            }
        } else if dirtyCount > 0 {
            let alert = NSAlert()
            alert.messageText = "Save unsaved request drafts?"
            alert.informativeText =
                "Recovery checkpoints do not replace explicitly saving requests."
            alert.addButton(withTitle: "Cancel Quit")
            alert.addButton(withTitle: "Discard Drafts")
            alert.addButton(withTitle: "Save All")
            switch alert.runModal() {
            case .alertSecondButtonReturn: editor.drafts.removeAll()
            case .alertThirdButtonReturn:
                if !(await saveDrafts(Set(editor.drafts.map(\.id)))) { return false }
            default:
                quitCancelled = true
                return false
            }
        }
        guard await saveWorkspaceNow() else { return false }
        guard await checkpoint() else { return false }
        await mockSessions.stopAll()
        return true
    }
    func send() {
        send(retry: nil)
    }

    func sendOnce(_ retry: CertificateRetry) {
        guard retry.id == certificateRetry?.id else { return }
        certificateRetry = nil
        guard retry.context.matches(request: selected, environment: environment) else { return }
        send(retry: retry.target)
    }

    private func send(retry: TLSRetryTarget?) {
        guard !showAgentChat, canEdit, !running, composingDescription == nil, var draft = selected
        else { return }
        certificateRetry = nil
        do {
            let address = try CommandImporter.desktopAddress(
                draft.url, defaultScheme: defaultRequestScheme)
            if address != draft.url {
                draft.url = address
                update(draft)
                guard selected == draft else { return }
            }
        } catch {
            self.error = error.localizedDescription
            return
        }
        let environment: RillCore.Environment?
        do { environment = try resolvedEnvironment(in: workspace) } catch {
            self.error = error.localizedDescription
            return
        }
        let tlsProfiles = workspace.tlsProfiles ?? []
        do {
            if let profile = try TLSProfiles.selected(draft.tlsProfileID, from: tlsProfiles),
                profile.mode == .insecure
            {
                let alert = NSAlert()
                alert.messageText = "Send with insecure TLS?"
                alert.informativeText =
                    "Profile \(profile.name) disables certificate and hostname verification for this request."
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Send with Insecure TLS")
                guard alert.runModal() == .alertSecondButtonReturn else { return }
            }
        } catch {
            self.error = error.localizedDescription
            return
        }
        let settings = responseSettings
        let profiles = workspace.authProfiles ?? []
        let definitions = workspace.apiDefinitions ?? []
        let secrets = NamedSecretResolver(catalog: workspace.namedSecrets ?? [])
        let context = ExecutionContext(request: draft, environment: environment)
        activeContext = context.id
        running = true
        responseIDs[draft.id] = nil
        response = nil
        task = Task {
            defer {
                if activeContext == context.id {
                    running = false
                    task = nil
                    activeContext = nil
                }
            }
            do {
                let result = try await WorkflowEngine.execute(
                    draft, variables: WorkflowEngine.variables(in: environment),
                    budget: try ResponseBudget(
                        downloadBytes: settings.downloadBytes, previewBytes: settings.previewBytes),
                    profiles: profiles, secrets: secrets, tlsProfiles: tlsProfiles,
                    definitions: definitions, fileTLS: try retry?.configuration(),
                    cookieJar: cookieJar, followRedirects: followSameOriginRedirects)
                let exchange = result.exchange
                try Task.checkCancellation()
                guard activeContext == context.id else { return }
                recordResponse(exchange, context: context)
                if responseSettings.recordSnapshots && historyAvailable {
                    do {
                        try await historyArchive.record(exchange, settings: responseSettings)
                        historyStatus = "Durable snapshots enabled"
                    } catch {
                        historyAvailable = false
                        historyStatus = "Snapshot save failed; archive preserved"
                        self.error =
                            "Could not save response snapshot. \(error.localizedDescription)"
                    }
                }
            } catch is CancellationError {} catch let failure as URLError
                where failure.code == .cancelled
            {} catch {
                guard activeContext == context.id else { return }
                lastFailure = DiagnosticFailure.classify(error)
                if context.matches(request: selected, environment: self.environment) {
                    if retry == nil, draft.tlsProfileID == nil,
                        let target = TLSRetryTarget(error: error)
                    {
                        certificateRetry = CertificateRetry(context: context, target: target)
                    } else if retry != nil, case FileTLSError.invalidOrigin = error {
                        self.error =
                            "The destination changed. Send the request again to verify the new server."
                    } else {
                        self.error = error.localizedDescription
                    }
                }
            }
        }
    }
    func cancel() {
        certificateRetry = nil
        let wasRunning = running
        task?.cancel()
        task = nil
        activeContext = nil
        running = false
        if wasRunning { lastFailure = .cancelled }
    }
    func recordResponse(_ exchange: Exchange, context: ExecutionContext) {
        if exchange.requestID == selection,
            context.matches(request: selected, environment: environment)
        {
            response = exchange
            responseIDs[exchange.requestID] = exchange.id
        }
        workspace.history.insert(exchange, at: 0)
        trimSessionHistory()
    }
    private func trimSessionHistory() {
        var bytes = workspace.history.reduce(0) { $0 + $1.body.count }
        while workspace.history.count > responseSettings.sessionCount
            || bytes > responseSettings.sessionBytes
        {
            let removed = workspace.history.removeLast()
            bytes -= removed.body.count
            if responseIDs[removed.requestID] == removed.id {
                responseIDs[removed.requestID] = nil
            }
        }
    }
    private func loadDurableHistory() async {
        guard historyAvailable else { return }
        do {
            let saved = try await historyArchive.open()
            guard responseSettings.recordSnapshots else { return }
            let existing = Set(workspace.history.map(\.id))
            workspace.history += saved.filter { !existing.contains($0.id) }
            workspace.history.sort { $0.date > $1.date }
            trimSessionHistory()
            historyStatus = "Durable snapshots enabled"
        } catch {
            historyAvailable = false
            historyStatus = "Snapshot archive unavailable; original preserved"
            self.error = "Could not open response snapshots. \(error.localizedDescription)"
        }
    }
    func clearHistory() {
        Task {
            do {
                try await historyArchive.clear()
                responseIDs.removeAll()
                workspace.history = []
                inspectedHistoryID = nil
                historyStatus =
                    responseSettings.recordSnapshots
                    ? "Durable snapshots enabled" : "Durable snapshots disabled"
            } catch {
                self.error =
                    "Could not clear snapshots; the original archive is preserved. \(error.localizedDescription)"
            }
        }
    }
    func cancelOAuth() {
        oauthTask?.cancel()
        oauthTask = nil
        oauthGeneration = nil
        oauthRunning = false
        oauthStatus = "Authorization cancelled"
    }
    func acquireOAuth(profileID: UUID, browser: Bool) {
        guard canEdit, persistenceAvailable,
            let profile = workspace.authProfiles?.first(where: { $0.id == profileID }),
            let configuration = profile.oauth
        else { return }
        do {
            let tokenKey = try NamedSecretResolver.environmentKey(for: profile.secretName)
            guard
                !(workspace.namedSecrets ?? []).contains(where: {
                    $0.name != profile.secretName
                        && (try? NamedSecretResolver.environmentKey(for: $0.name)) == tokenKey
                })
            else { throw OAuthError.invalidConfiguration }
            if configuration.clientAuthentication != .none,
                try NamedSecretResolver.environmentKey(for: configuration.clientSecretName)
                    == tokenKey
            {
                throw OAuthError.invalidConfiguration
            }
        } catch {
            self.error = error.localizedDescription
            return
        }
        let secrets = NamedSecretResolver(catalog: workspace.namedSecrets ?? [])
        let generation = UUID()
        oauthGeneration = generation
        oauthRunning = true
        cancel()
        oauthStatus =
            browser
            ? "Waiting for browser authorization (3 minute limit)…" : "Requesting access token…"
        oauthTask = Task {
            do {
                let token: OAuthToken
                if browser {
                    let pkce = try PKCEChallenge()
                    let callback = OAuthCallbackReceiver(expectedState: pkce.state)
                    do {
                        let redirect = try await callback.start()
                        let address = try OAuthClient.authorizationURL(
                            configuration: configuration, redirect: redirect, pkce: pkce)
                        try Task.checkCancellation()
                        guard NSWorkspace.shared.open(address) else {
                            throw OAuthError.invalidConfiguration
                        }
                        let code = try await callback.waitForCode()
                        token = try await OAuthClient.acquire(
                            configuration: configuration, secrets: secrets, code: code,
                            redirect: redirect, verifier: pkce.verifier)
                        await callback.stop()
                    } catch {
                        await callback.stop()
                        throw error
                    }
                } else {
                    token = try await OAuthClient.acquire(
                        configuration: configuration, secrets: secrets)
                }
                try Task.checkCancellation()
                guard oauthGeneration == generation,
                    let index = workspace.authProfiles?.firstIndex(where: { $0.id == profileID }),
                    workspace.authProfiles?[index] == profile
                else { throw OAuthError.invalidConfiguration }
                let secret =
                    (workspace.namedSecrets ?? []).first { $0.name == profile.secretName }
                    ?? NamedSecret(name: profile.secretName)
                // Persist the token only to Keychain; metadata below contains no token bytes.
                try await secretVault.set(token.accessToken, for: secret)
                secretRevision = UUID()
                try Task.checkCancellation()
                if !(workspace.namedSecrets ?? []).contains(where: { $0.id == secret.id }) {
                    if workspace.namedSecrets == nil { workspace.namedSecrets = [] }
                    workspace.namedSecrets?.append(secret)
                }
                workspace.authProfiles?[index].kind = .bearer
                workspace.authProfiles?[index].tokenExpiresAt = token.expiresAt
                oauthStatus =
                    "Token stored in native Keychain"
                    + (token.expiresAt == nil
                        ? " (provider supplied no expiry)" : " with provider expiry")
            } catch is CancellationError {
                if oauthGeneration == generation { oauthStatus = "Authorization cancelled" }
            } catch let error as URLError where error.code == .cancelled {
                if oauthGeneration == generation { oauthStatus = "Authorization cancelled" }
            } catch {
                if oauthGeneration == generation {
                    self.error = "OAuth did not complete. \(error.localizedDescription)"
                    oauthStatus = "Authorization failed"
                }
            }
            if oauthGeneration == generation {
                oauthRunning = false
                oauthTask = nil
                oauthGeneration = nil
            }
        }
    }
    func setNamedSecret(name: String, value: String, replacing id: UUID? = nil) {
        guard canEdit, persistenceAvailable else { return }
        let secret = (workspace.namedSecrets ?? []).first { $0.id == id } ?? NamedSecret(name: name)
        do {
            let key = try NamedSecretResolver.environmentKey(for: secret.name)
            guard
                !(workspace.namedSecrets ?? []).contains(where: {
                    $0.id != secret.id
                        && (try? NamedSecretResolver.environmentKey(for: $0.name)) == key
                })
            else { throw WorkspaceError.invalidStructure }
        } catch {
            self.error = error.localizedDescription
            return
        }
        importing = true
        cancel()
        Task {
            defer { importing = false }
            do {
                try await secretVault.set(value, for: secret)
                secretRevision = UUID()
                if !(workspace.namedSecrets ?? []).contains(where: { $0.id == secret.id }) {
                    if workspace.namedSecrets == nil { workspace.namedSecrets = [] }
                    workspace.namedSecrets?.append(secret)
                }
            } catch { self.error = error.localizedDescription }
        }
    }
    func deleteNamedSecret(_ secret: NamedSecret) {
        guard canEdit, persistenceAvailable else { return }
        importing = true
        cancel()
        Task {
            defer { importing = false }
            do {
                try await secretVault.delete(secret)
                secretRevision = UUID()
                workspace.namedSecrets?.removeAll { $0.id == secret.id }
            } catch { self.error = error.localizedDescription }
        }
    }
    func searchResults(_ query: String) -> [WorkspaceSearchResult] {
        var effective = workspace
        for draft in editor.drafts {
            if let index = effective.requests.firstIndex(where: { $0.id == draft.id }) {
                effective.requests[index] = draft
            } else {
                effective.requests.append(draft)
            }
        }
        return WorkspaceSearch.results(query, in: effective)
    }
    func activateSearch(_ result: WorkspaceSearchResult) {
        switch result.kind {
        case .request: selection = result.targetID
        case .collection:
            search = ""
            openCollectionTab(result.targetID)
        case .environment:
            workspace.selectedEnvironmentID = result.targetID
            showEnvironments = true
        case .history:
            inspectedHistoryID = result.targetID
            showHistory = true
        }
    }
    func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Rill-diagnostics.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let diagnostics = SupportDiagnostics(
            workspace: workspace, persistence: persistenceHealth, lastFailure: lastFailure)
        Task {
            do { try await Task.detached { try diagnostics.write(to: url) }.value } catch {
                self.error = "Could not export diagnostics."
            }
        }
    }
    func exportWorkspace() {
        guard canEdit else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Rill-workspace.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var snapshot = workspace
        snapshot.history = []
        WorkspaceOperations.excludeMaskedValues(from: &snapshot)
        for index in snapshot.requests.indices { snapshot.requests[index].credential = "" }
        let exported = snapshot
        Task {
            do { try await Task.detached { try WorkspaceFile.save(exported, to: url) }.value } catch
            { self.error = error.localizedDescription }
        }
    }
    func importWorkspace() {
        guard canEdit, persistenceAvailable else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importing = true
        cancel()
        saveTask?.cancel()
        saveGeneration = UUID()
        Task {
            defer { importing = false }
            do {
                guard await saveWorkspaceNow() else { return }
                let current = workspace
                let plan = try await Task.detached {
                    try WorkspaceImportPlan(
                        incoming: WorkspaceFile.load(from: url), current: current)
                }.value
                let preview = plan.preview
                let alert = NSAlert()
                alert.messageText = "Import Rill workspace?"
                alert.informativeText =
                    "Add \(preview.collections) collection(s), \(preview.requests) request(s), \(preview.environments) environment(s), \(preview.profiles) auth profile(s), \(preview.tlsProfiles) TLS profile(s) and \(preview.secretDescriptors) secret descriptor(s).\n\n"
                    + preview.warnings.joined(separator: "\n\n")
                if !preview.requestNames.isEmpty {
                    let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 430, height: 120))
                    text.isEditable = false
                    text.string =
                        preview.requestNames.joined(separator: "\n")
                        + (preview.requests > preview.requestNames.count ? "\n…" : "")
                    let scroll = NSScrollView(frame: text.frame)
                    scroll.documentView = text
                    scroll.hasVerticalScroller = true
                    alert.accessoryView = scroll
                }
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Apply Import")
                guard alert.runModal() == .alertSecondButtonReturn else { return }
                let merged = try await persistence.applyImport(plan, current: workspace)
                applyingWorkspace = true
                workspace = merged
                applyingWorkspace = false
                workspaceSaved()
            } catch {
                self.error =
                    "Import failed without applying incoming changes. \(error.localizedDescription)"
                if (error as? WorkspaceError) == .conflict {
                    persistenceAvailable = false
                    persistenceHealth = .conflict
                }
            }
        }
    }
    func exportInterchange(_ target: String) {
        guard canEdit else { return }
        let alert = NSAlert()
        alert.messageText = "Export " + target + "?"
        alert.informativeText =
            "URLs, bodies, file paths and unmarked variables may contain secrets. Postman and Insomnia export saved requests; Insomnia includes the selected environment. Foreign scripts are omitted to avoid enabling them in another app; Bruno exports a ZIP bundle with plain environments and omits scripts; form/file-body exports fail explicitly. Native secret references need local configuration. HAR exports the current draft without sending it, with an explicitly unexecuted response placeholder. Masked HAR also redacts query values and nonessential headers. File references are exported as metadata only; unsupported profiles or bodies fail before writing."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Export Masked")
        alert.addButton(withTitle: "Include Auth and Resolved Masked Values")
        let choice = alert.runModal()
        guard choice != .alertFirstButtonReturn else { return }
        let include = choice == .alertThirdButtonReturn
        let panel = NSSavePanel()
        panel.nameFieldStringValue =
            "Rill-" + target
            + (target == "HAR"
                ? ".har"
                : (target == "Insomnia collection"
                    ? ".yaml" : (target == "Bruno bundle" ? ".zip" : ".json")))
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snapshot = workspace
        let request = selected
        let environment = environment
        let resolver = NamedSecretResolver(catalog: snapshot.namedSecrets ?? [])
        Task {
            do {
                try await Task.detached {
                    let data: Data
                    switch target {
                    case "Bruno bundle":
                        data = try BrunoExporter.bundle(snapshot, includeCredentials: include)
                    case "Insomnia collection":
                        data = try InsomniaExporter.collection(
                            snapshot, environment: environment, includeCredentials: include)
                    case "Postman collection":
                        data = try PostmanExporter.collection(snapshot, includeCredentials: include)
                    case "Postman environment":
                        guard let environment else { throw ForeignExportError.unsupported }
                        data = try PostmanExporter.environment(environment)
                    default:
                        guard let request else { throw ForeignExportError.unsupported }
                        data = try HARExporter.request(
                            request, environment: environment, includeCredentials: include,
                            profiles: snapshot.authProfiles ?? [], secrets: resolver)
                    }
                    if target == "Bruno bundle" {
                        try BrunoExportFile.write(data, to: url)
                    } else if target == "Insomnia collection" {
                        try InsomniaExportFile.write(data, to: url)
                    } else {
                        try ForeignExportFile.write(data, to: url)
                    }
                }.value
            } catch { self.error = "Export did not complete. " + error.localizedDescription }
        }
    }
    func applyAPIDefinition(_ definition: APIDefinition, refreshing id: UUID?) async -> Bool {
        guard canEdit, persistenceAvailable else { return false }
        importing = true
        cancel()
        saveTask?.cancel()
        saveGeneration = UUID()
        defer { importing = false }
        guard await saveWorkspaceNow() else { return false }
        do {
            let current = workspace
            let plan = try await Task.detached {
                try APIImportPlan(definition, current: current, refreshing: id)
            }.value
            let alert = NSAlert()
            alert.messageText = id == nil ? "Import API definition?" : "Apply definition refresh?"
            let counts = Dictionary(grouping: plan.changes, by: \.state).map {
                "\($0.key.rawValue): \($0.value.count)"
            }.sorted().joined(separator: " · ")
            alert.informativeText =
                counts
                + "\n\nLocally edited requests are preserved. Removed locally edited requests are retained unlinked. Source snapshots/examples stay plain text."
            let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 570, height: 280))
            text.isEditable = false
            let changeLines: [String] = plan.changes.prefix(300).map { change in
                "\(change.state.rawValue) · \(String(change.key.prefix(300)))"
            }
            let warningLines = plan.warnings.prefix(30).map { String($0.prefix(500)) }
            text.string =
                changeLines.joined(separator: "\n") + "\n\n" + warningLines.joined(separator: "\n")
            let scroll = NSScrollView(frame: text.frame)
            scroll.documentView = text
            scroll.hasVerticalScroller = true
            alert.accessoryView = scroll
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Apply")
            guard alert.runModal() == .alertSecondButtonReturn else { return false }
            let updated = try await persistence.applyAPIPlan(plan, current: workspace)
            applyingWorkspace = true
            workspace = updated
            applyingWorkspace = false
            workspaceSaved()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
    func importForeign(_ format: ForeignImportFormat) {
        guard canEdit, persistenceAvailable else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = format == .bruno
        panel.allowedContentTypes =
            format == .bruno
            ? [UTType(filenameExtension: "bru") ?? .plainText, .zip, .json]
            : (format == .insomnia
                ? [.json, .yaml, .zip] : format == .postman ? [.json, .zip] : [.json])
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importForeign(format, file: url)
    }
    func pasteForeign(_ format: ForeignImportFormat) {
        guard canEdit, persistenceAvailable else { return }
        guard let text = NSPasteboard.general.string(forType: .string),
            text.utf8.count <= ResourceLimits.workspaceBytes
        else {
            error = "Paste a text document up to 32 MiB."
            return
        }
        importForeign(format, data: Data(text.utf8))
    }
    private func importForeign(_ format: ForeignImportFormat, file: URL? = nil, data: Data? = nil) {
        importing = true
        cancel()
        saveTask?.cancel()
        saveGeneration = UUID()
        Task {
            defer { importing = false }
            do {
                guard await saveWorkspaceNow() else { return }
                let incoming: ForeignWorkspaceImport
                if format == .httpieDesktop {
                    let document = try await Task.detached {
                        if let file { return try HTTPieDesktopDocument(url: file) }
                        return try HTTPieDesktopDocument(data: data ?? Data())
                    }
                    .value
                    guard let (selected, restore) = try selectHTTPie(document) else {
                        return
                    }
                    incoming = try await Task.detached {
                        try document.imported(selected, restoreEditingData: restore)
                    }.value
                } else if let file, format != .bruno, file.pathExtension.lowercased() == "zip" {
                    let dump = try await Task.detached {
                        try ForeignDump(url: file, format: format)
                    }.value
                    guard let selected = selectDump(dump) else { return }
                    incoming = try await Task.detached {
                        try dump.imported(selected)
                    }.value
                } else if let data {
                    incoming = try await Task.detached {
                        try format == .postman
                            ? PostmanImporter.parse(data) : InsomniaImporter.parse(data)
                    }.value
                } else if let url = file {
                    incoming = try await Task.detached {
                        try format.load(from: url)
                    }.value
                } else {
                    throw WorkspaceError.invalidStructure
                }
                guard let destination = try chooseDestination(incoming) else { return }
                let baseline = destination.baseline(workspace)
                let previous = destination.create == nil ? editor : EditorSessionState()
                let plan = try await Task.detached {
                    let plan = try ForeignImportPlan(
                        incoming, current: baseline, metadata: destination.metadata)
                    if !plan.drafts.isEmpty { _ = try plan.stagingDrafts(in: previous) }
                    return plan
                }.value
                let preview = plan.preview
                let alert = NSAlert()
                alert.messageText = "Import " + format.rawValue + "?"
                alert.informativeText =
                    destination.summary + "\n"
                    + "Add \(preview.collections) collection(s), \(preview.requests) saved request(s), \(plan.drafts.count) unsaved draft(s), \(preview.environments) environment(s) and \(preview.secretDescriptors) secret descriptor(s).\n\n"
                    + preview.warnings.joined(separator: "\n\n")
                let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 460, height: 160))
                text.isEditable = false
                text.string = preview.requestNames.joined(separator: "\n")
                let scroll = NSScrollView(frame: text.frame)
                scroll.documentView = text
                scroll.hasVerticalScroller = true
                alert.accessoryView = scroll
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Apply Import")
                guard alert.runModal() == .alertSecondButtonReturn else { return }
                if let name = destination.create {
                    guard let localSpaces, await checkpoint() else { return }
                    try await localSpaces.applyImportInNewSpace(plan, name: name)
                    return
                }
                if !plan.drafts.isEmpty {
                    guard checkpointAvailable, await checkpoint() else {
                        throw WorkspaceError.unavailable
                    }
                }
                let updated = try await persistence.applyForeignImport(
                    plan, current: workspace, editor: editor, checkpoint: editorPersistence)
                applyingWorkspace = true
                workspace = updated.workspace
                applyingWorkspace = false
                if destination.metadata.contains(.name) {
                    localSpaces?.refreshImportedName(workspace.name)
                }
                if !plan.drafts.isEmpty {
                    editor = updated.editor
                    selection = editor.activeID
                    checkpointNeeded = false
                    checkpointFailed = false
                }
                workspaceSaved()
            } catch {
                self.error = "Foreign import did not complete. \(error.localizedDescription)"
                if (error as? WorkspaceError) == .conflict {
                    persistenceAvailable = false
                    persistenceHealth = .conflict
                }
            }
        }
    }
    func importCommand(_ result: CommandImport) async -> Bool {
        guard canEdit, persistenceAvailable else { return false }
        importing = true
        cancel()
        saveTask?.cancel()
        saveGeneration = UUID()
        defer { importing = false }
        guard await saveWorkspaceNow() else { return false }
        do {
            var request = result.request
            request.collectionID = focusedCollectionID ?? workspace.collections.first?.id
            request.inheritsCollectionAuth = false
            let imported = try await persistence.importRequest(request, current: workspace)
            applyingWorkspace = true
            workspace = imported.workspace
            applyingWorkspace = false
            workspaceSaved()
            selection = imported.requestID
            return true
        } catch {
            self.error = "Request import did not complete. \(error.localizedDescription)"
            if (error as? WorkspaceError) == .conflict {
                persistenceAvailable = false
                persistenceHealth = .conflict
            }
            return false
        }
    }
    func createBackup() {
        guard canEdit else { return }
        let alert = NSAlert()
        alert.messageText = "Create workspace backup"
        alert.informativeText =
            "Auth passwords and tokens are omitted. URLs, headers, bodies, environment values and foreign script text remain as entered and may contain sensitive data."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Workspace Only")
        alert.addButton(withTitle: "Include Drafts")
        let choice = alert.runModal()
        guard choice != .alertFirstButtonReturn else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Rill-workspace.rillbackup"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snapshot = workspace
        let session = choice == .alertThirdButtonReturn ? editor : nil
        Task {
            do {
                try await Task.detached {
                    try WorkspaceBackup.write(workspace: snapshot, editor: session, to: url)
                }.value
            } catch { self.error = error.localizedDescription }
        }
    }
    func restoreBackup() {
        guard canEdit else { return }
        let panel = NSOpenPanel()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importing = true
        cancel()
        saveTask?.cancel()
        saveGeneration = UUID()
        Task {
            defer { importing = false }
            var restoreAttempted = false
            do {
                let contents = try await Task.detached { try WorkspaceBackup.load(from: url) }.value
                let alert = NSAlert()
                alert.messageText = "Replace this workspace?"
                alert.informativeText =
                    "Restore \(contents.workspace.collections.count) collection(s), \(contents.workspace.requests.count) request(s) and \(contents.editor?.drafts.count ?? 0) draft(s). Current editors will be replaced. A pre-restore backup will be retained locally. Auth secrets are not in this backup; matching local Keychain entries are retained."
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Restore Backup")
                guard alert.runModal() == .alertSecondButtonReturn else {
                    persist()
                    return
                }
                guard await saveWorkspaceNow() else { return }
                let previous = directory.appendingPathComponent(
                    "backups/before-restore-\(UUID().uuidString).rillbackup")
                restoreAttempted = true
                let restored = try await persistence.restore(
                    contents, retainingPreviousAt: previous, editor: editor)
                responseIDs.removeAll()
                response = nil
                applyingWorkspace = true
                workspace = restored
                applyingWorkspace = false
                workspaceSaved()
                var fresh = contents.editor ?? EditorSessionState()
                try fresh.reconcile(with: restored)
                editor = fresh
                selection = fresh.activeID
                do {
                    editor = try await editorPersistence.restore(fresh, workspace: restored)
                    checkpointNeeded = false
                } catch {
                    persistenceAvailable = false
                    checkpointAvailable = false
                    checkpointFailed = true
                    self.error =
                        "Workspace restored, but session recovery could not be updated. The prior checkpoint and pre-restore backup are preserved."
                }
            } catch {
                if restoreAttempted {
                    persistenceAvailable = false
                    checkpointAvailable = false
                    persistenceHealth = .failed
                }
                self.error =
                    "Restore did not complete. Original or pre-restore data is retained. Reopen Rill before retrying if saving is paused. \(error.localizedDescription)"
            }
        }
    }
}
