import RillCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class WorkbenchStore: ObservableObject {
    weak var localSpaces: LocalSpaces?
    // Set only around the single subscript write in update(_:). Consume it
    // before publishing any derived state or notifying another window.
    private var editedRequestIndex: Int?
    @Published var workspace = Workspace() {
        didSet {
            let edit = editedRequestIndex
            editedRequestIndex = nil
            let requestsChanged = edit != nil || workspace.requests != oldValue.requests
            if requestsChanged {
                if let edit, libraryCache?.replace(workspace.requests[edit], at: edit) == true {
                    if !search.isEmpty { sidebarOrderCache = nil }
                } else {
                    libraryCache = nil
                    sidebarOrderCache = nil
                }
                sidebarCache = nil
            }
            if case .collection(let id) = tabFilter,
                !workspace.collections.contains(where: { $0.id == id })
            {
                tabFilter = .all
            }
            let removedMocks = Set((oldValue.mockProjects ?? []).map(\.id))
                .subtracting((workspace.mockProjects ?? []).map(\.id))
            if !removedMocks.isEmpty {
                if let welcomeDemo, removedMocks.contains(welcomeDemo.project.id) {
                    welcomeDemoListening = false
                }
                Task { for id in removedMocks { await mockSessions.stop(id) } }
            }
            guard !leftWorkspace, !loading, !installationFixture,
                edit != nil || workspace.needsSave(comparedTo: oldValue)
            else {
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
            } else if let edit {
                let id = workspace.requests[edit].id
                if !editor.drafts.contains(where: { $0.id == id }) { responseIDs[id] = nil }
            } else if requestsChanged {
                responseIDs = responseIDs.filter { id, _ in
                    editor.request(id, in: oldValue) == editor.request(id, in: workspace)
                }
            }
            let prior = editor.request(selection) { id in
                if let edit, oldValue.requests[edit].id == id { return oldValue.requests[edit] }
                return oldValue.requests.first { $0.id == id }
            }
            if changedContext || prior != selected {
                response = nil
                cancel()
            }
            guard !receivingWorkspace else { return }
            if !applyingWorkspace {
                hasUnsavedChanges = true
                persist()
            }
            for peer in windows.peers(of: self) {
                peer.receiveDocument(from: self)
            }
        }
    }
    private(set) var draftRevision = UUID()
    @Published var editor = EditorSessionState() {
        didSet {
            if editor.drafts != oldValue.drafts {
                draftRevision = UUID()
                if !leftWorkspace, !loading, !receivingWorkspace { windows.changed(in: self) }
            }
            if editor.openTabs != oldValue.openTabs {
                let open = Set(editor.openTabs)
                responseIDs = responseIDs.filter { open.contains($0.key) }
            }
            if !loading && !installationFixture && !visualPreview {
                checkpointNeeded = true
                checkpointGeneration = UUID()
                scheduleCheckpoint()
                if editor.drafts.isEmpty && !oldValue.drafts.isEmpty {
                    for peer in windows.peers(of: self) { peer.scheduleCheckpoint() }
                }
            }
        }
    }
    @Published var selection: UUID? {
        didSet {
            guard oldValue != selection else { return }
            if let selected, !tabFilter.includes(selected) { tabFilter = .all }
            if composingDescription != nil { composingDescription = nil }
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
            // Publish native selection with the tab, avoiding another view pass after layout.
            if let id = selected?.id {
                if !selectedRequestRows.contains(id) { selectedRequestRows = [id] }
            } else if !selectedRequestRows.isEmpty {
                selectedRequestRows.removeAll()
            }
        }
    }
    // The bounded session history owns the bodies. Never restore a persisted snapshot
    // or a previous draft's response just because its request ID matches.
    private var responseIDs: [UUID: UUID] = [:]
    @Published var response: Exchange?
    @Published var error: String?
    @Published private(set) var running = false
    struct CertificateRetry: Identifiable {
        let context: ExecutionContext
        let target: TLSRetryTarget
        var id: UUID { context.id }
    }
    @Published var certificateRetry: CertificateRetry?
    @Published private(set) var recoveryPending = false
    private var recoveryDecision: CheckedContinuation<RillDialogChoice, Never>?

    func finishRecovery(_ choice: RillDialogChoice) {
        guard let decision = recoveryDecision else { return }
        recoveryDecision = nil
        recoveryPending = false
        decision.resume(returning: choice)
    }
    @Published var search = "" {
        didSet {
            if oldValue != search {
                sidebarCache = nil
                sidebarOrderCache = nil
            }
        }
    }
    // Main-pane membership and editor lookups must never inherit the sidebar filter.
    private var libraryCache: RequestLibraryIndex?
    var library: RequestLibraryIndex {
        if let libraryCache { return libraryCache }
        let result = RequestLibraryIndex(workspace.requests)
        libraryCache = result
        return result
    }
    private var sidebarCache: RequestLibraryIndex?
    var sidebarGroups: [UUID?: [RequestDraft]] { sidebar.groups }
    var sidebar: RequestLibraryIndex {
        if search.isEmpty { return library }
        if let sidebarCache { return sidebarCache }
        let result = RequestLibraryIndex(
            workspace.requests.filter {
                $0.name.localizedCaseInsensitiveContains(search)
                    || $0.url.localizedCaseInsensitiveContains(search)
            })
        sidebarCache = result
        return result
    }

    private var sidebarOrderCache: SidebarOrder? {
        didSet { requestDrag = nil }
    }
    func sidebarOrder(expanded: Set<UUID>) -> SidebarOrder {
        let collections = workspace.collections.map(\.id)
        if let order = sidebarOrderCache, order.expanded == expanded,
            order.collections == collections
        {
            return order
        }
        let order = SidebarOrder(collections: collections, expanded: expanded, index: sidebar)
        sidebarOrderCache = order
        return order
    }

    @Published var selectedRequestRows = Set<UUID>() {
        didSet { requestDrag = nil }
    }
    private var requestDrag: SidebarRequestDrag?

    // SwiftUI evaluates the draggable payload on lift. Share one snapshot
    // across native providers and keep the original revision in the payload.
    func sidebarDragValue(for item: WorkspaceRowItem) -> String {
        if let requestDrag { return requestDrag.value(for: item) }
        let ids =
            selectedRequestRows.count > 1
            ? sidebarOrderCache?.ids.filter(selectedRequestRows.contains) ?? [] : []
        let drag = SidebarRequestDrag(ids: ids, generation: syncGeneration)
        requestDrag = drag
        return drag.value(for: item)
    }
    @Published var focusedCollectionID: UUID?
    @Published var newRequestDestination: NewRequestSheet.Destination?
    @Published var collectionEdit: CollectionEdit?
    @Published var composingDescription: UUID?
    @Published var inspectedHistoryID: UUID?
    @Published private(set) var secretRevision = UUID()
    // These preferences are global. A second window must not keep recording responses or
    // following redirects after a privacy setting has changed elsewhere.
    private var receivingPreferences = false
    private func synchronizePreference<Value: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<WorkbenchStore, Value>
    ) {
        guard !receivingPreferences else { return }
        let value = self[keyPath: keyPath]
        for store in WorkspaceWindows.allStores
        where store !== self && store.preferences === preferences
            && store[keyPath: keyPath] != value
        {
            store.receivingPreferences = true
            store[keyPath: keyPath] = value
            store.receivingPreferences = false
        }
    }

    @Published var followSameOriginRedirects = true {
        didSet {
            preferences.set(followSameOriginRedirects, forKey: "followSameOriginRedirects")
            synchronizePreference(\.followSameOriginRedirects)
            if receivingPreferences { invalidateRemoteReview() }
        }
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
            synchronizePreference(\.responseSettings)
            trimSessionHistory()
            if responseSettings.recordSnapshots && !oldValue.recordSnapshots {
                Task { await loadDurableHistory() }
            }
            if isPrimaryWindow && historyAvailable
                && (responseSettings.recordSnapshots || oldValue.recordSnapshots)
            {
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
        didSet {
            preferences.set(defaultRequestScheme, forKey: "defaultRequestScheme")
            synchronizePreference(\.defaultRequestScheme)
            if receivingPreferences { invalidateRemoteReview() }
        }
    }
    @Published var showCommandExport = false
    @Published var settingsSection: RillSettingsSection?

    func closeSettings() {
        settingsSection = nil
    }

    @Published var lastCollectionRun: RunnerSession?
    let agentChat: AgentChat
    private let windows: WorkspaceWindows
    @Published var showUpdates = false
    @Published var showAccount = false
    @Published var showSuggestion = false

    func invalidateRemoteReview() {
        syncGeneration = UUID()
        agentChat.invalidateAuthority()
        lastCollectionRun = nil
    }

    /// A transfer can change identity or authority without changing the workspace bytes.
    /// Invalidate every window before the first suspension in a replacement.
    func invalidateTransferReviews() {
        for store in windows.stores { store.invalidateRemoteReview() }
    }
    @Published private(set) var agentChatLaunch = UUID()
    @Published private(set) var agentChatVisible = false
    @Published private(set) var offersChatResume = false
    @Published var agentChatExpanded = false

    func closeAgentChat() {
        agentChat.cancelDisclosure()
        agentChatVisible = false
        agentChatExpanded = false
    }

    func testInChat(_ id: UUID) {
        guard canEdit, editor.request(id, in: workspace) != nil else { return }
        openAgentChat()
        guard agentChat.canReviewCollection else { return }
        if selection != id { selection = id }
        agentChat.reviewRequest(id, in: self)
    }

    /// Ordinary launchers land on Home. Review actions and prompt handoffs target
    /// the live chat directly, and returning from Settings keeps the current screen.
    func openAgentHome() {
        if !agentChatVisible {
            offersChatResume = agentChat.hasConversation
        }
        presentAgentChat()
    }

    func openAgentChat(prompt: String = "") {
        offersChatResume = false
        // Bringing the single conversation forward must never replace a draft or a pending review.
        if !prompt.isEmpty, agentChat.empty, !agentChat.locked, agentChat.pending == nil,
            agentChat.attachments.collection == nil, agentChat.attachments.environment == nil
        {
            agentChat.prompt = prompt
        }
        presentAgentChat()
    }

    private func presentAgentChat() {
        agentChatVisible = true
        agentChatLaunch = UUID()
    }

    @Published var showRunner = false
    var apiSearchSource: UUID?
    @Published var showMCPSetup = false
    @Published var showAPITools = false
    @Published var showMocks = false {
        didSet { if !showMocks { mockProjectToReveal = nil } }
    }
    var mockProjectToReveal: UUID?

    /// Only the approved handoff from Ask Rill overrides the panel's normal selection.
    func takeInitialMockProjectID() -> UUID? {
        defer { mockProjectToReveal = nil }
        let projects = workspace.mockProjects ?? []
        return projects.first { $0.id == mockProjectToReveal }?.id
            ?? projects.first { $0.id == welcomeDemoProjectID }?.id
            ?? projects.first?.id
    }

    let mockSessions = MockSessions()
    private var welcomeDemo: WelcomeDemo?
    private var welcomeDemoKey: String { "WelcomeDemo/" + directory.path }
    @Published private(set) var startingWelcomeDemo = false
    @Published private var welcomeDemoListening = false
    @Published var showLiveStreams = false
    @Published var showBrokers = false
    @Published var showGRPC = false
    @Published var showWorkspaceTools = false
    @Published var showHelp = false
    var helpTopic: String?
    var helpQuery = ""

    func openGuide(_ id: String) {
        helpTopic = id
        showHelp = true
    }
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
    @Published var showToolBrowser = false
    @Published var showPalette = false
    @Published var persistenceAvailable = true
    @Published var persistenceHealth: PersistenceHealth = .loading
    struct SaveFailure {
        let message: String
    }
    @Published var showSaveFailure = false
    @Published private(set) var failedSave: SaveFailure? {
        didSet {
            if failedSave == nil { showSaveFailure = false }
        }
    }
    @Published var startupStatus = "Opening your workspace…"
    @Published var loading = true {
        didSet { if !loading { scheduleCheckpoint() } }
    }
    @Published var importing = false {
        didSet {
            windows.refreshAvailability()
            if !importing { scheduleCheckpoint() }
        }
    }
    @Published var peerBusy = false {
        didSet { if !peerBusy { scheduleCheckpoint() } }
    }
    @Published var closing = false {
        didSet { if !closing { scheduleCheckpoint() } }
    }
    @Published private(set) var hasUnsavedChanges = false
    @Published private(set) var checkpointFailed = false
    private lazy var execution = WorkbenchExecution { [weak self] running in
        self?.running = running
    }
    private var saveTask: Task<Void, Never>?
    private var receivingWorkspace = false
    private var leftWorkspace = false
    private var retireAfterRecovery: (() -> Void)?
    private var retryingClose = false
    var retainedForRecovery: Bool { retireAfterRecovery != nil }
    private var lastFailure: DiagnosticFailure?
    private var applyingWorkspace = false
    private var checkpointTask: Task<Void, Never>?
    #if DEBUG
        var checkpointScheduled: Bool { checkpointTask != nil }
    #endif
    private var checkpointNeeded = false
    private var checkpointGeneration = UUID()
    private var checkpointAvailable = true
    private let historyArchive: ExchangeHistory
    let persistence: WorkspaceSession
    private let editorPersistence: EditorSessionPersistence
    private let directory: URL
    private let preferences: UserDefaults
    private let visualPreview: Bool
    private var installationFixture = false

    private(set) var syncGeneration = UUID() {
        didSet { requestDrag = nil }
    }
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
        invalidateTransferReviews()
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
            invalidateTransferReviews()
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
    /// for the generated requests, during synthetic performance checks.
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
        importedCheckpoint: UUID? = nil, credentials: (any CredentialStore)? = nil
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
        windows = WorkspaceWindows.shared(directory: directory, credentials: credentials)
        agentChat = AgentChat(
            windows: windows,
            library: ChatLibrary(
                directory: preview == nil && !InstallationCheck.enabled ? directory : nil,
                preferences: preferences, group: windows.chatHistory))
        historyArchive = windows.history
        followSameOriginRedirects =
            preferences.object(forKey: "followSameOriginRedirects") as? Bool ?? true
        if let data = preferences.data(forKey: "responseSettings"),
            let settings = try? JSONDecoder().decode(ResponseSettings.self, from: data),
            (try? settings.validate()) != nil
        {
            responseSettings = settings
        }
        persistence = windows.persistence
        editorPersistence = windows.editorPersistence
        if let data = preferences.data(forKey: welcomeDemoKey) {
            welcomeDemo = try? JSONDecoder().decode(WelcomeDemo.self, from: data)
        }
        if preferences.string(forKey: "defaultRequestScheme") == "http" {
            defaultRequestScheme = "http"
        }
        let existing = windows.primary
        windows.register(self)
        #if DEBUG
            if let preview {
                seedPreview(preview)
                if preview.hasPrefix("response-") { sampleResponseID = response?.id }
                return
            }
        #endif
        Task {
            defer {
                loading = false
                if existing == nil && hasUnsavedChanges { persist() }
            }
            do {
                if let existing {
                    // Only the first window restores the previous checkpoint. Another open()
                    // would replace our shared revision and could acknowledge external edits.
                    for await opening in existing.$loading.values {
                        if !opening { break }
                    }
                    if responseSettings.recordSnapshots { await loadDurableHistory() }
                    receiveDocument(from: windows.peers(of: self).first ?? existing)
                    persistenceAvailable = existing.persistenceAvailable
                    persistenceHealth = existing.persistenceHealth
                    failedSave = existing.failedSave
                    checkpointAvailable = existing.checkpointAvailable
                    checkpointFailed = existing.checkpointFailed
                    if let id = workspace.requests.first?.id {
                        try editor.open(id)
                        selection = id
                    }
                    return
                }
                if directory.deletingLastPathComponent().lastPathComponent == "Spaces",
                    let id = UUID(uuidString: directory.lastPathComponent)
                {
                    let target = LocalSpaceStorage(
                        root: directory.deletingLastPathComponent().deletingLastPathComponent(),
                        id: id)
                    try await Task.detached { try target.verify() }.value
                }
                workspace = try await persistence.open(emptyIfMissing: true)
                startupStatus = "Restoring your workspace…"
                persistenceHealth = .saved
                if responseSettings.recordSnapshots { await loadDurableHistory() }
                do {
                    startupStatus = "Restoring tabs…"
                    var session = try await editorPersistence.open(in: workspace)
                    if !session.drafts.isEmpty {
                        if session.checkpointID != importedCheckpoint
                            && session.drafts.contains(where: {
                                session.isDirty($0.id, in: workspace)
                            })
                        {
                            let choice: RillDialogChoice = await withCheckedContinuation {
                                decision in
                                guard !closing else {
                                    decision.resume(returning: .cancel)
                                    return
                                }
                                recoveryDecision = decision
                                recoveryPending = true
                            }
                            if choice != .first {
                                // Leave the original checkpoint intact until the next launch
                                // unless removal was explicitly approved.
                                if choice == .cancel { windows.deferredRecovery = true }
                                session.drafts.removeAll()
                                try session.reconcile(with: workspace)
                            }
                        }
                        let revision = await persistence.currentRevision()
                        var recovered = workspace
                        try session.adoptDrafts(
                            in: &recovered, replacingExisting: session.baseRevision == revision)
                        hasUnsavedChanges = recovered.needsSave(comparedTo: workspace)
                        workspace = recovered
                        checkpointNeeded = true
                    }
                    editor = session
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
    }

    /// Coalesce from the first edit. A clean window owns no periodic timer.
    /// Loading, peer activity and an in-flight save rearm from their completion paths.
    private var canCheckpoint: Bool {
        checkpointNeeded && checkpointAvailable && !leftWorkspace && workspaceReady
            && !hasUnsavedChanges && !windows.deferredRecovery && !retainedForRecovery
            && (isPrimaryWindow || !editor.drafts.isEmpty)
            && !windows.peers(of: self).contains { !$0.editor.drafts.isEmpty }
    }

    private func scheduleCheckpoint() {
        guard checkpointTask == nil, canCheckpoint else { return }
        checkpointTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard let self else { return }
            defer {
                self.checkpointTask = nil
                if !Task.isCancelled { self.scheduleCheckpoint() }
            }
            if self.canCheckpoint { _ = await self.checkpoint() }
        }
    }

    func request(_ id: UUID?) -> RequestDraft? {
        editor.request(id) { library.request($0) }
    }
    var selected: RequestDraft? { request(selection) }

    var editorLinkBase: String? {
        selected.flatMap {
            MessageLink.editorBase(
                for: $0, environment: environment, defaultScheme: defaultRequestScheme)
        }
    }
    var environment: RillCore.Environment? { try? resolvedEnvironment(in: workspace) }
    var dirtyCount: Int { editor.drafts.filter { editor.isDirty($0.id, in: workspace) }.count }
    var workspaceReady: Bool { !loading && !importing && !peerBusy && !closing }
    var canEdit: Bool { workspaceReady && !oauthRunning }
    @Published var isPrimaryWindow = true {
        didSet {
            if isPrimaryWindow && !oldValue {
                scheduleCheckpoint()
                accountSync = AccountController(preferences: preferences, path: directory.path)
            }
        }
    }

    /// Store changes made in another window without copying that window's live results or
    /// starting a second save. Keep local tab focus unless the selected item disappeared.
    private func receiveDocument(from source: WorkbenchStore) {
        receivingWorkspace = true
        defer { receivingWorkspace = false }
        if !loading { invalidateRemoteReview() }
        var document = source.workspace
        document.history = workspace.history
        let removedItem =
            document.requests.count < workspace.requests.count
            || document.collections.count < workspace.collections.count
            || (source.importing && !loading)
        workspace = document
        hasUnsavedChanges = source.hasUnsavedChanges
        persistenceHealth = source.persistenceHealth
        guard !loading else { return }
        let active = selection
        if removedItem || !editor.drafts.isEmpty {
            do {
                var refreshed = editor
                try refreshed.reconcile(with: document)
                if refreshed != editor { editor = refreshed }
                if let active, !refreshed.openTabs.contains(active) {
                    selection = refreshed.activeID
                }
            } catch {
                self.error =
                    "The workspace changed in another window. Your open edits are retained."
            }
        }
    }

    /// Close runtime services even when an unsaved document must remain available
    /// for a peer or a later quit retry. Never mark a failed checkpoint as saved.
    func beginWindowClose() {
        closing = true
        finishRecovery(.cancel)
        cancelOAuth()
        agentChat.reset()
        cancel()
    }

    func finishWindowClose(onRetire: @escaping () -> Void) async {
        for await opening in $loading.values { if !opening { break } }
        for await working in $importing.values { if !working { break } }
        guard await flushPendingChanges() else {
            retireAfterRecovery = onRetire
            windows.refreshAvailability()
            return
        }
        leaveWorkspace()
        onRetire()
    }

    /// A surviving window can repair the shared document. Keep this store alive
    /// until its own draft obligations are also satisfied.
    private func retryRetirement() {
        guard let retireAfterRecovery, !hasUnsavedChanges, !retryingClose else { return }
        retryingClose = true
        Task {
            defer { retryingClose = false }
            guard await checkpoint(), !hasUnsavedChanges else { return }
            leaveWorkspace()
            self.retireAfterRecovery = nil
            retireAfterRecovery()
        }
    }

    func flushPendingChanges() async -> Bool {
        await stopLocalListeners()
        return await savePendingChanges()
    }

    func savePendingChanges() async -> Bool {
        await agentChat.library.flush()
        guard await saveWorkspaceNow() else { return false }
        return await checkpoint()
    }

    func leaveWorkspace() {
        // A view or a completed operation may retain the old store after a switch. Its
        // timer must never enqueue another write against the remaining windows' revision.
        leftWorkspace = true
        checkpointTask?.cancel()
        checkpointTask = nil
        closing = true
        if deletion?.chatSession != nil { deletion = nil }
        saveTask?.cancel()
        saveTask = nil
        windows.unregister(self)
        for peer in windows.stores {
            peer.scheduleCheckpoint()
            peer.retryRetirement()
        }
    }
    var allowsLocalSpaces: Bool { !visualPreview && !InstallationCheck.enabled }
    func prepareForSpaceSwitch() async -> Bool {
        guard canEdit, !running, allowsLocalSpaces else { return false }
        importing = true
        cancel()
        guard await saveWorkspaceNow(), await checkpoint() else {
            importing = false
            return false
        }
        await agentChat.library.flush()
        return true
    }

    func stopLocalListeners() async {
        welcomeDemoListening = false
        await mockSessions.stopAll()
    }
    var saveStatus: String {
        #if DEBUG
            if visualPreview && failedSave == nil {
                return "Sample workspace · Autosaves for this session · Resets on quit"
            }
        #endif
        if !persistenceAvailable {
            return persistenceHealth == .conflict
                ? "Workspace conflict · saving paused" : "Workspace unavailable · saving paused"
        }
        if checkpointFailed && persistenceHealth == .saved {
            return "Requests saved · tab recovery unavailable"
        }
        switch persistenceHealth {
        case .loading: return "Opening workspace…"
        case .saved: return apiImportStatus ?? "Saved on this Mac"
        case .pending, .saving: return "Saving…"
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
        guard let index = library.index(of: request.id), workspace.requests[index] != request else {
            return
        }
        // Keep the editor, sidebar, runners and AI reviews on the same value. Send handles
        // scheme expansion. Writing a snapshot never changes the text or the selection.
        editedRequestIndex = index
        workspace.requests[index] = request
    }

    func persist() {
        guard !leftWorkspace, !loading, persistenceAvailable, hasUnsavedChanges, saveTask == nil,
            !windows.isWriting
        else { return }
        persistenceHealth = .pending
        // Start the timer on the first edit so continuous typing cannot postpone saving.
        saveTask = Task {
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            saveTask = nil
            _ = await saveWorkspaceNow()
        }
    }

    private func workspaceSaved() {
        for store in windows.stores {
            store.hasUnsavedChanges = false
            store.scheduleCheckpoint()
            store.failedSave = nil
            store.persistenceHealth = .saved
            store.retryRetirement()
        }
    }

    private func persistenceFailure(_ failure: Error) {
        lastFailure = DiagnosticFailure.classify(failure)
        if (failure as? WorkspaceError) == .conflict {
            invalidateRemoteReview()
            persistenceAvailable = false
            persistenceHealth = .conflict
            failedSave = nil
            error = failure.localizedDescription
        } else {
            persistenceHealth = .failed
            failedSave = SaveFailure(message: failure.localizedDescription)
        }
    }

    func retrySaving() {
        guard failedSave != nil, canEdit, persistenceAvailable, persistenceHealth == .failed else {
            return
        }
        showSaveFailure = false
        Task { _ = await saveWorkspaceNow() }
    }

    /// The timer, tab close, workspace operations and quit all join the same writer.
    /// A write that has reached the storage actor can commit even after cancellation.
    /// Never cancel it or acknowledge a newer edit with its result.
    func saveWorkspaceNow() async -> Bool {
        guard !loading else { return true }
        saveTask?.cancel()
        saveTask = nil
        while hasUnsavedChanges {
            guard !leftWorkspace, persistenceAvailable else { return false }
            let saved = await windows.joinOrSave { [self] in await saveSnapshot() }
            guard saved else { return false }
        }
        return true
    }

    private func saveSnapshot() async -> Bool {
        let snapshot = workspace
        let generation = syncGeneration
        persistenceHealth = .saving
        do {
            #if DEBUG
                if visualPreview {
                    try await validateSample(snapshot)
                } else {
                    try await persistence.save(snapshot)
                }
            #else
                try await persistence.save(snapshot)
            #endif
            if generation == syncGeneration { workspaceSaved() }
            return true
        } catch {
            // A later edit can correct an invalid intermediate value.
            if generation != syncGeneration && (error as? WorkspaceError) != .conflict {
                return true
            }
            for store in windows.stores { store.persistenceFailure(error) }
            return false
        }
    }

    @discardableResult func checkpoint() async -> Bool {
        guard !leftWorkspace, !loading, checkpointNeeded else { return true }
        if windows.deferredRecovery {
            return editor.drafts.isEmpty
        }
        // The legacy checkpoint represents one window's tabs. Secondary views are session-only.
        // A competing draft must never be overwritten by another window's tab-only save.
        guard isPrimaryWindow || !editor.drafts.isEmpty else { return true }
        guard !windows.peers(of: self).contains(where: { !$0.editor.drafts.isEmpty }) else {
            return false
        }
        // Keep the previous recovery file until all its edits are durable.
        guard !hasUnsavedChanges else { return false }
        guard checkpointAvailable else { return false }
        let generation = checkpointGeneration
        var snapshot = editor
        let workspace = workspace
        snapshot.baseRevision = await persistence.currentRevision()
        guard generation == checkpointGeneration, !hasUnsavedChanges else { return false }
        do {
            try await editorPersistence.checkpoint(snapshot, workspace: workspace)
            guard generation == checkpointGeneration, !hasUnsavedChanges else { return false }
            checkpointNeeded = false
            checkpointFailed = false
            for peer in windows.peers(of: self) { peer.retryRetirement() }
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

    @Published var apiImportStatus: String?
    var importedRequestFocus: (id: UUID, section: String)?
    var reviewTestID: UUID?
    @Published var deletion: Deletion?

    /// The native sheet is the only deletion authority. A chat handoff must not
    /// silently discard a draft in either the originating window or a peer.
    func hasEditedMembers(in collection: UUID) -> Bool {
        let drafts = windows.stores.flatMap { $0.editor.drafts }
        guard !drafts.isEmpty else { return false }
        if drafts.contains(where: { $0.collectionID == collection }) { return true }
        let ids = Set(drafts.map(\.id))
        return workspace.requests.contains { $0.collectionID == collection && ids.contains($0.id) }
    }

    var isCurrentWorkspace: Bool {
        !leftWorkspace && (localSpaces == nil || localSpaces?.store === self)
    }
    @Published private(set) var tabFilter: RequestTabFilter = .all
    var visibleTabs: [UUID] {
        guard tabFilter != .all else { return editor.openTabs }
        return editor.openTabs.filter { request($0).map(tabFilter.includes) ?? true }
    }

    func filterTabs(_ filter: RequestTabFilter) {
        tabFilter = filter
        if let selected, !filter.includes(selected) {
            selection = visibleTabs.first { request($0) != nil }
        }
    }

    var canCycleTabs: Bool {
        selection == nil ? !visibleTabs.isEmpty : visibleTabs.count > 1
    }
    func cycleTab(_ offset: Int) {
        guard canCycleTabs, [-1, 1].contains(offset) else { return }
        let tabs = visibleTabs
        guard let selection else {
            // Home keeps the tab strip but has no selected tab.
            self.selection = offset > 0 ? tabs.first : tabs.last
            return
        }
        guard let index = tabs.firstIndex(of: selection) else { return }
        self.selection = tabs[(index + tabs.count + offset) % tabs.count]
    }
    func lastStatus(_ id: UUID) -> Int? {
        guard let responseID = responseIDs[id] else { return nil }
        return workspace.history.first(where: { $0.id == responseID })?.status
    }
    func closeTab(_ id: UUID, force: Bool = false) {
        guard force || !editor.pinnedTabs.contains(id) else { return }
        requestClose([id])
    }

    func closeTabs(_ scope: TabCloseScope, relativeTo anchor: UUID? = nil) {
        let visible = Set(visibleTabs)
        requestClose(editor.tabsToClose(scope, relativeTo: anchor).filter(visible.contains))
    }

    private func requestClose(_ targets: [UUID]) {
        guard canEdit, !targets.isEmpty else { return }
        attempt {
            try editor.closeTabs(targets, in: workspace)
            if editor.openTabs.isEmpty { tabFilter = .all }
            if let active = editor.activeID, !visibleTabs.contains(active) {
                selection = visibleTabs.first
            } else {
                selection = editor.activeID
            }
            Task {
                if await saveWorkspaceNow() { _ = await checkpoint() }
            }
        }
    }

    func reopenTab() {
        attempt {
            try editor.reopen(in: workspace)
            selection = editor.activeID
        }
    }
    #if DEBUG
        // Only the preloaded example should open on a review-specific tab.
        private(set) var sampleResponseID: UUID?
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
    var canRunWelcomeDemo: Bool {
        canEdit && persistenceAvailable && !running && !startingWelcomeDemo
            && composingDescription == nil
            && (selection == nil || isWelcomeDemo)
    }
    var isWelcomeDemo: Bool {
        guard let selected, let welcomeDemo else { return false }
        return welcomeDemo.matches(selected)
    }
    var welcomeDemoNeedsRestart: Bool { isWelcomeDemo && !welcomeDemoListening }
    var welcomeDemoProjectID: UUID? { isWelcomeDemo ? welcomeDemo?.project.id : nil }
    func mockListenerWillChange(_ id: UUID) {
        if welcomeDemo?.project.id == id { welcomeDemoListening = false }
    }

    func runWelcomeDemo() {
        guard canRunWelcomeDemo else { return }
        let token = UUID()
        let generation = syncGeneration
        startingWelcomeDemo = true
        execution.start(token, revision: secretRevision) { [self] in
            defer { startingWelcomeDemo = false }
            var projectID: UUID?
            do {
                var plan = try WelcomeDemo.prepare(
                    previous: welcomeDemo, in: workspace, editor: editor)
                let project = plan.demo.project
                projectID = project.id
                let url = try await mockSessions.startIfNeeded(project, token: token)
                try Task.checkCancellation()
                guard execution.owns(token, revision: secretRevision), canEdit,
                    generation == syncGeneration
                else { throw CancellationError() }
                let request = try plan.demo.bind(to: url, expectedStatus: plan.expectedStatus)
                var session = editor
                try session.open(request.id)
                var document = workspace
                document.mockProjects = plan.projects
                if let index = document.requests.firstIndex(where: { $0.id == request.id }) {
                    document.requests[index] = request
                } else {
                    document.requests.append(request)
                }
                // Publish the request, tab and project only after all three are ready.
                // Release the startup task before selection and Send take ownership.
                execution.finish(token)
                // Share the saved sample's identity before publishing its URL. Only this
                // window owns the listener for that binding, even after a peer restarts it.
                for store in windows.stores {
                    store.welcomeDemo = plan.demo
                    store.welcomeDemoListening = store === self
                }
                preferences.set(try? JSONEncoder().encode(plan.demo), forKey: welcomeDemoKey)
                workspace = document
                editor = session
                selection = request.id
                send()
            } catch {
                if let projectID { await mockSessions.stop(projectID, ifStartedBy: token) }
                guard execution.owns(token, revision: secretRevision), !Task.isCancelled else {
                    return
                }
                switch error {
                case EditingError.invalidSession:
                    self.error = "Close a tab to make room for the sample, then try again."
                case WorkflowError.limit where projectID == nil:
                    self.error =
                        "Local Mocks is full. Free up space for the sample project and try again."
                case WorkflowError.limit:
                    self.error =
                        "Four APIs are already running. Stop one in Local Mocks and try again."
                case _ where generation != syncGeneration:
                    self.error = "The workspace changed. Try the sample again."
                default:
                    self.error =
                        "Couldn’t start the sample API on this Mac. Try again or check Local Mocks."
                }
            }
        }
    }

    func send() {
        if welcomeDemoNeedsRestart {
            runWelcomeDemo()
            return
        }
        send(retry: nil)
    }

    func sendOnce(_ retry: CertificateRetry) {
        guard retry.id == certificateRetry?.id else { return }
        certificateRetry = nil
        guard retry.context.matches(request: selected, environment: environment) else { return }
        send(retry: retry.target)
    }

    private var localTrust: LocalTLSConsent {
        LocalTLSConsent(directory: directory, preferences: preferences)
    }

    func chooseTLSProfile(_ id: UUID?, for request: RequestDraft) {
        guard canEdit, selected == request, request.tlsProfileID != id else { return }
        var edited = request
        edited.tlsProfileID = id
        guard let profile = workspace.tlsProfiles?.first(where: { $0.id == id }),
            profile.mode == .insecure
        else {
            localTrust.replace(edited)
            update(edited)
            return
        }
        let context = ExecutionContext(request: request, environment: environment)
        let revision = syncGeneration
        let origin = AgentMessageInput.currentOrigin(request, environment: environment)
        let destination = origin?.lowercased().hasPrefix("https://") == true ? origin : nil
        let window = NSApp.keyWindow
        Task { @MainActor [weak self, weak window] in
            guard let window, let self,
                await confirmRillActionAsync(
                    "Use insecure TLS?",
                    message:
                        "“\(RunConsole.label(profile.name))” skips certificate and hostname checks. Someone could intercept your data. Use this only for development. Rill remembers this choice for this request and HTTPS destination.",
                    action: "Use insecure TLS", icon: "certificate", destructive: true,
                    detail: destination, in: window),
                self.canEdit, self.syncGeneration == revision,
                context.matches(request: self.selected, environment: self.environment)
            else { return }
            self.update(edited)
            guard self.selected?.tlsProfileID == id else { return }
            self.localTrust.replace(edited)
            if var origin = destination {
                if origin.hasSuffix(":443") { origin.removeLast(4) }
                self.localTrust.replace(edited, origin: origin)
            }
        }
    }

    /// Capture the originating window before the request starts preparing. The same task owns
    /// both the sheet and network operation, so cancelling or editing invalidates the decision.
    private func tlsApproval(for context: ExecutionContext) -> WorkflowEngine.InsecureTLSApproval {
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        let revision = syncGeneration
        let credentials = secretRevision
        let previousResponseID = responseIDs[context.request.id]
        return { @MainActor [weak self, weak window] name, origin in
            guard let self else { return false }
            @MainActor func current() -> Bool {
                !Task.isCancelled && self.execution.owns(context.id, revision: self.secretRevision)
                    && self.canEdit
                    && self.syncGeneration == revision && self.secretRevision == credentials
                    && context.matches(request: self.selected, environment: self.environment)
            }
            guard current() else { return false }
            if self.localTrust.matches(context.request, origin: origin) { return true }
            // Only requests resolving to HTTPS reach this prompt. Keep the previous
            // response available if presentation fails or cancellation ends the task.
            if let previousResponseID,
                let previous = self.workspace.history.first(where: {
                    $0.id == previousResponseID && $0.requestID == context.request.id
                })
            {
                self.responseIDs[context.request.id] = previous.id
                self.response = previous
            }
            guard let window, window.isKeyWindow, NSApp.isActive else { return false }
            let profileName = RunConsole.label(name)
            // The frozen host can itself contain a masked variable or a Keychain value.
            // Only display it when the same origin can be derived from public inputs.
            let visible = AgentMessageInput.currentOrigin(
                context.request, environment: context.environment)
            let detail =
                visible?.caseInsensitiveCompare(origin) == .orderedSame
                    || visible?.caseInsensitiveCompare(origin + ":443") == .orderedSame
                ? origin : "HTTPS destination"
            let approved = await confirmRillActionAsync(
                "Send with insecure TLS?",
                message:
                    "The “\(profileName)” profile skips certificate and hostname checks. Rill can’t confirm who will receive this request. Allow future sends to this destination for this request?",
                action: "Send with Insecure TLS", icon: "certificate", destructive: true,
                detail: detail, in: window)
            guard approved, current() else { return false }
            self.localTrust.replace(context.request, origin: origin)
            self.responseIDs[context.request.id] = nil
            self.response = nil
            return true
        }
    }

    private func send(retry: TLSRetryTarget?) {
        guard !agentChat.usingWorkbenchSession else {
            error = "Wait for the reviewed request to finish using the Workbench session."
            return
        }
        guard canEdit, !running, composingDescription == nil,
            var draft = selected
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
        let context = ExecutionContext(request: draft, environment: environment)
        let request = WorkbenchRequest(
            context: context, settings: responseSettings, workspace: workspace,
            credentials: windows.credentials, demo: welcomeDemo, retry: retry,
            followRedirects: followSameOriginRedirects)
        let approveInsecureTLS = tlsApproval(for: context)
        responseIDs[draft.id] = nil
        response = nil
        execution.start(context.id, revision: secretRevision) { [self] in
            do {
                let exchange = try await request.execute(
                    using: mockSessions, cookies: cookieJar, approveInsecureTLS: approveInsecureTLS)
                try Task.checkCancellation()
                guard execution.owns(context.id, revision: secretRevision) else { return }
                recordResponse(exchange, context: context)
                if responseSettings.recordSnapshots && historyAvailable {
                    do {
                        try await historyArchive.record(
                            exchange, settings: responseSettings, context: context)
                        guard execution.owns(context.id, revision: secretRevision) else { return }
                        historyStatus = "Durable snapshots enabled"
                    } catch {
                        guard execution.owns(context.id, revision: secretRevision) else { return }
                        historyAvailable = false
                        historyStatus = "Snapshot save failed; archive preserved"
                        self.error =
                            "Could not save response snapshot. \(error.localizedDescription)"
                    }
                }
            } catch is CancellationError {} catch let failure as URLError
                where failure.code == .cancelled
            {} catch {
                guard execution.owns(context.id, revision: secretRevision) else { return }
                lastFailure = DiagnosticFailure.classify(error)
                if case WelcomeDemo.Failure.stopped = error { welcomeDemoListening = false }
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
        if execution.cancel() { lastFailure = .cancelled }
    }
    func recordResponse(_ exchange: Exchange, context: ExecutionContext) {
        if exchange.requestID == selection,
            context.matches(request: selected, environment: environment)
        {
            response = exchange
            responseIDs[exchange.requestID] = exchange.id
        }
        agentChat.recordNative(exchange, revision: syncGeneration)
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
                for store in windows.stores {
                    store.responseIDs.removeAll()
                    store.workspace.history = []
                    store.inspectedHistoryID = nil
                    store.invalidateRemoteReview()
                }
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
            profile.oauth != nil
        else { return }
        let authorization: OAuthProfileGrant
        do {
            authorization = try OAuthProfileGrant(
                profile: profile, catalog: workspace.namedSecrets ?? [])
        } catch {
            self.error = error.localizedDescription
            return
        }
        let secrets = windows.credentials.resolver(for: workspace)
        let generation = UUID()
        let originalRevision = secretRevision
        oauthGeneration = generation
        oauthRunning = true
        cancel()
        oauthStatus =
            browser
            ? "Waiting for browser authorization (3 minute limit)…" : "Requesting access token…"
        oauthTask = Task {
            do {
                @MainActor func validate() throws {
                    try Task.checkCancellation()
                    guard self.oauthGeneration == generation, !self.closing, !self.importing,
                        !self.peerBusy, self.persistenceAvailable,
                        self.secretRevision == originalRevision
                    else { throw CancellationError() }
                    try authorization.validate(self.workspace)
                }
                let token = try await authorization.token(
                    browser: browser, secrets: secrets, validate: validate)
                try validate()

                // Only the final Keychain + metadata commit excludes edits in peer windows.
                // Closing waits for this operation, including any rollback on cancellation.
                beginSecretChange()
                defer { importing = false }
                let commitRevision = secretRevision
                try await windows.credentials.vault.set(
                    token.accessToken, for: authorization.secret
                ) { @MainActor [self] in
                    try Task.checkCancellation()
                    guard oauthGeneration == generation, !closing, !peerBusy,
                        persistenceAvailable, secretRevision == commitRevision
                    else { throw CancellationError() }
                    workspace = try authorization.applying(token, to: workspace)
                }
                guard oauthGeneration == generation else { return }
                oauthStatus =
                    "Token stored in native Keychain"
                    + (token.expiresAt == nil
                        ? " (provider supplied no expiry)" : " with provider expiry")
            } catch WorkspaceError.companionRollback {
                // A canceled operation can still fail while reverting the Keychain.
                // Report this independently of the revoked authorization generation.
                invalidateSecretContext()
                for store in windows.stores {
                    store.error = WorkspaceError.companionRollback.localizedDescription
                }
                oauthStatus = "Check Keychain credentials before sending requests."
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
    private func beginSecretChange() {
        importing = true
        invalidateSecretContext()
    }

    // Rotating a Keychain value can leave workspace metadata unchanged. Keep the
    // historical exchange, but never restore it as a response under new credentials.
    func invalidateSecretContext() {
        for store in windows.stores {
            store.cancel()
            if store !== self && store.oauthRunning { store.cancelOAuth() }
            store.secretRevision = UUID()
            store.invalidateRemoteReview()
            store.responseIDs.removeAll()
            store.response = nil
        }
    }
    func setNamedSecret(name: String, value: String, replacing id: UUID? = nil) {
        guard canEdit, persistenceAvailable else { return }
        let secret: NamedSecret
        if let id {
            guard let existing = workspace.namedSecrets?.first(where: { $0.id == id }) else {
                error = AuthenticationError.missingSecret.localizedDescription
                return
            }
            secret = existing
        } else {
            secret = NamedSecret(name: name)
        }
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
        beginSecretChange()
        Task {
            defer { importing = false }
            do {
                try await windows.credentials.vault.set(value, for: secret)
                if !(workspace.namedSecrets ?? []).contains(where: { $0.id == secret.id }) {
                    if workspace.namedSecrets == nil { workspace.namedSecrets = [] }
                    workspace.namedSecrets?.append(secret)
                }
            } catch { self.error = error.localizedDescription }
        }
    }
    func deleteNamedSecret(_ secret: NamedSecret) {
        guard canEdit, persistenceAvailable, workspace.namedSecrets?.contains(secret) == true
        else { return }
        beginSecretChange()
        Task {
            defer { importing = false }
            do {
                try await windows.credentials.vault.delete(secret)
                workspace.namedSecrets?.removeAll { $0.id == secret.id }
            } catch { self.error = error.localizedDescription }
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
    func exportResolver(for snapshot: Workspace) -> NamedSecretResolver {
        windows.credentials.resolver(for: snapshot)
    }

    func reportImportConflict(_ error: Error) {
        for store in windows.stores { store.persistenceFailure(error) }
    }

    /// Only install the revision already committed by the workspace session.
    func acceptImport(_ saved: Workspace) {
        applyingWorkspace = true
        workspace = saved
        applyingWorkspace = false
        workspaceSaved()
    }
    func createBackup() {
        guard canEdit else { return }
        Task { await reviewBackup() }
    }

    private func reviewBackup() async {
        let choice = await presentRillDialog { finish in
            WorkspaceBackupReview(finish: finish).environmentObject(self)
        }
        guard canEdit, choice == .alertFirstButtonReturn || choice == .alertSecondButtonReturn
        else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Rill-workspace.rillbackup"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snapshot = workspace
        let session = choice == .alertSecondButtonReturn ? editor : nil
        Task {
            do {
                try await Task.detached {
                    try WorkspaceBackup.write(workspace: snapshot, editor: session, to: url)
                }.value
            } catch { self.error = error.localizedDescription }
        }
    }
    func restoreBackup(
        chooseFile: @MainActor () -> URL? = {
            let panel = NSOpenPanel()
            return panel.runModal() == .OK ? panel.url : nil
        }
    ) {
        guard canEdit else { return }
        guard !windows.deferredRecovery else {
            error =
                "Restoring a backup would replace your recovery copy. Reopen this workspace in a new session and recover or remove the previous edits first."
            return
        }
        guard let url = chooseFile() else { return }
        importing = true
        cancel()
        Task {
            defer { importing = false }
            var restoreAttempted = false
            do {
                let contents = try await Task.detached { try WorkspaceBackup.load(from: url) }.value
                guard
                    await confirmRillActionAsync(
                        "Replace this workspace?",
                        message:
                            "Restore \(contents.workspace.collections.count) collection(s), \(contents.workspace.requests.count) request(s) and \(contents.editor?.drafts.count ?? 0) draft(s). Restored drafts will be saved as requests. Current editors will be replaced. A pre-restore backup will be retained locally. Auth secrets are not in this backup; matching local Keychain entries are retained.",
                        action: "Restore Backup", icon: "arrow.counterclockwise", destructive: true)
                else { return }
                guard await saveWorkspaceNow() else { return }
                let previous = directory.appendingPathComponent(
                    "backups/before-restore-\(UUID().uuidString).rillbackup")
                restoreAttempted = true
                invalidateTransferReviews()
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
                    var session = try await editorPersistence.restore(fresh, workspace: restored)
                    var recovered = restored
                    try session.adoptDrafts(in: &recovered, replacingExisting: false)
                    editor = session
                    selection = session.activeID
                    workspace = recovered
                    if await saveWorkspaceNow() { _ = await checkpoint() }
                } catch {
                    for store in windows.stores {
                        store.persistenceAvailable = false
                        store.checkpointAvailable = false
                        store.checkpointFailed = true
                    }
                    self.error =
                        "Workspace restored, but session recovery could not be updated. The prior checkpoint and pre-restore backup are preserved."
                }
            } catch {
                if restoreAttempted {
                    for store in windows.stores {
                        store.persistenceAvailable = false
                        store.checkpointAvailable = false
                        store.persistenceHealth = .failed
                    }
                }
                self.error =
                    "Restore did not complete. Original or pre-restore data is retained. Reopen Rill before retrying if saving is paused. \(error.localizedDescription)"
            }
        }
    }
}
