import RillCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class WorkbenchStore: ObservableObject {
    weak var localSpaces: LocalSpaces?
    @Published var workspace = Workspace() {
        didSet {
            if workspace.requests != oldValue.requests { sidebarCache = nil }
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
                workspace.needsSave(comparedTo: oldValue)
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
            } else if oldValue.requests != workspace.requests {
                responseIDs = responseIDs.filter { id, _ in
                    editor.request(id, in: oldValue) == editor.request(id, in: workspace)
                }
            }
            if changedContext || editor.request(selection, in: oldValue) != selected {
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
            }
        }
    }
    @Published var selection: UUID? {
        didSet {
            guard oldValue != selection else { return }
            if let selected, !tabFilter.includes(selected) { tabFilter = .all }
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
    @Published var selectedRequestRows = Set<UUID>()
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
    @Published var loading = true
    @Published var importing = false {
        didSet { windows.refreshAvailability() }
    }
    @Published var peerBusy = false
    @Published var closing = false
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
    private var checkpointNeeded = false
    private var checkpointGeneration = UUID()
    private var checkpointAvailable = true
    private let historyArchive: ExchangeHistory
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
                        if preview == "response-passed" {
                            request.url =
                                "https://api.example.test:8443/v1/customers?page=2&limit=10"
                        }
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
                        sampleResponseID = response?.id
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
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !self.leftWorkspace, !self.retainedForRecovery else { return }
                if !self.importing && !self.closing && !self.hasUnsavedChanges {
                    _ = await self.checkpoint()
                }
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
    var workspaceReady: Bool { !loading && !importing && !peerBusy && !closing }
    var canEdit: Bool { workspaceReady && !oauthRunning }
    @Published var isPrimaryWindow = true {
        didSet {
            if isPrimaryWindow && !oldValue {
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
        closing = true
        if deletion?.chatSession != nil { deletion = nil }
        saveTask?.cancel()
        saveTask = nil
        windows.unregister(self)
        for peer in windows.stores { peer.retryRetirement() }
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
        case .saved: return "Saved on this Mac"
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
        guard let index = workspace.requests.firstIndex(where: { $0.id == request.id }) else {
            return
        }
        // Keep the editor, sidebar, runners and AI reviews on the same value. Send handles
        // scheme expansion. Writing a snapshot never changes the text or the selection.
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
    private func saveWorkspaceNow() async -> Bool {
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
        attempt { try addRequest(request) }
    }

    func addRequest(_ request: RequestDraft) throws {
        guard canEdit, !workspace.requests.contains(where: { $0.id == request.id }) else {
            throw EditingError.invalidSession
        }
        // A full tab bar must not leave a saved request the user couldn't open.
        try editor.open(request.id)
        workspace.requests.append(request)
        selection = request.id
    }

    var importedRequestFocus: (id: UUID, section: String)?
    var reviewTestID: UUID?
    func makeResponseTest() {
        guard canEdit, let selected, let response, !running else { return }
        attempt {
            let test = try selected.testCopy(from: response)
            try addRequest(test)
            reviewTestID = test.id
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
        let collectionIDs: Set<UUID>
        let collectionSummary: String
        var collectionID: UUID? { collectionIDs.count == 1 ? collectionIDs.first : nil }
        let requestIDs: [UUID]
        let generation: UUID
        let title: String
        let chatSession: UUID?
        var actionTitle: String {
            if collectionIDs.count > 1 { return "Delete collections" }
            if collectionID != nil { return "Delete collection" }
            return requestIDs.count == 1 ? "Delete request" : "Delete requests"
        }
        var message: String {
            var detail: String
            if collectionIDs.count > 1 {
                let members = requestIDs.count == 1 ? "1 request" : "\(requestIDs.count) requests"
                detail =
                    "\(collectionSummary)\nThis removes the selected collections and \(members), including hidden requests. Their tabs will close."
            } else if collectionID != nil {
                let count = requestIDs.count
                switch count {
                case 0: detail = "This will remove the empty collection from this workspace."
                case 1: detail = "This will delete the collection and its only request."
                default:
                    detail = "This will delete the collection and all \(count) requests in it."
                }
            } else {
                detail =
                    requestIDs.count == 1
                    ? "This removes the request and closes its tab."
                    : "This removes the requests and closes their tabs."
            }
            return detail + "\nYou can’t undo this."
        }
    }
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

    func deleteCollection(_ collection: RequestCollection, fromChat: Bool = false) {
        guard canEdit, let current = workspace.collections.first(where: { $0.id == collection.id })
        else { return }
        let ids = workspace.requests.filter { $0.collectionID == current.id }.map(\.id)
        deletion = Deletion(
            collectionIDs: [current.id], collectionSummary: "", requestIDs: ids,
            generation: syncGeneration,
            title: "Delete “\(current.name)”?",
            chatSession: fromChat ? AgentSettings.shared.session : nil)
    }

    func deleteCollections(_ ids: Set<UUID>) {
        guard canEdit, !ids.isEmpty else { return }
        let groups = workspace.collections.filter { ids.contains($0.id) }
        guard groups.count == ids.count else {
            error = EditingError.missingItem.localizedDescription
            return
        }
        if groups.count == 1 {
            deleteCollection(groups[0])
            return
        }
        let names = groups.prefix(3).map { "“\(String($0.name.prefix(50)))”" }.joined(
            separator: ", ")
        let summary = names + (groups.count > 3 ? " and \(groups.count - 3) more" : "")
        deletion = Deletion(
            collectionIDs: ids, collectionSummary: summary,
            requestIDs: workspace.requests.filter { $0.collectionID.map(ids.contains) == true }.map(
                \.id),
            generation: syncGeneration, title: "Delete \(ids.count) collections?", chatSession: nil)
    }

    func confirmDeletion(_ item: Deletion) {
        guard canEdit else { return }
        // A different window may have changed the selection during confirmation.
        guard item.generation == syncGeneration else {
            error = "The selection changed. Review it before deleting."
            return
        }
        if let session = item.chatSession {
            guard session == AgentSettings.shared.session, persistenceAvailable, failedSave == nil,
                !leftWorkspace, localSpaces == nil || localSpaces?.store === self,
                !running, let id = item.collectionID,
                workspace.collections.contains(where: { $0.id == id }), !hasEditedMembers(in: id),
                workspace.requests.filter({ $0.collectionID == id }).map(\.id) == item.requestIDs
            else {
                error =
                    "The review is out of date. Check the collection and any unsaved edits first."
                return
            }
        }
        attempt {
            if !item.collectionIDs.isEmpty {
                let ids = item.collectionIDs
                guard
                    workspace.requests.filter({ $0.collectionID.map(ids.contains) == true }).map(
                        \.id) == item.requestIDs
                else {
                    throw EditingError.missingItem
                }
                let removed = try WorkspaceOperations.deleteCollections(ids, in: &workspace)
                editor.remove(removed)
                for id in ids { editor.removeCollectionTab(id, in: workspace) }
                if focusedCollectionID.map(ids.contains) == true { focusedCollectionID = nil }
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

    func transferRequests(_ ids: [UUID], toNewCollection name: String, copy: Bool) throws {
        let collection = RequestCollection(name: name)
        try applyRequestBatch(
            ids, action: copy ? .copy(to: collection.id) : .move(to: collection.id),
            creating: collection)
        focusedCollectionID = collection.id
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

    func duplicateRequests(_ ids: [UUID]) {
        attempt { try applyRequestBatch(ids, action: .duplicate) }
    }

    func deleteRequests(_ ids: [UUID]) {
        guard canEdit, !ids.isEmpty else { return }
        guard let requests = try? editor.requests(ids, in: workspace) else {
            error = EditingError.missingItem.localizedDescription
            return
        }
        deletion = Deletion(
            collectionIDs: [], collectionSummary: "", requestIDs: ids, generation: syncGeneration,
            title: requests.count == 1
                ? "Delete “\(requests[0].name)”?" : "Delete \(requests.count) requests?",
            chatSession: nil)
    }

    private func applyRequestBatch(
        _ ids: [UUID], action: RequestBatchAction, creating collection: RequestCollection? = nil
    ) throws {
        guard canEdit else { throw EditingError.missingItem }
        var document = workspace
        var session = editor
        // Validate the new collection and the entire transfer before publishing either change.
        if let collection {
            document.collections.append(collection)
            try WorkspaceOperations.renameCollection(
                collection.id, to: collection.name, in: &document)
        }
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
        guard canEdit, id != target else { return }
        attempt { try placeRequests([id], relativeTo: target, after: after) }
    }

    func placeRequests(_ ids: [UUID], relativeTo target: UUID, after: Bool) throws {
        guard let anchor = workspace.requests.first(where: { $0.id == target }) else {
            throw EditingError.missingItem
        }
        try applyRequestBatch(
            ids, action: .move(to: anchor.collectionID, relativeTo: target, after: after))
        focusedCollectionID = anchor.collectionID
    }

    func shiftRequests(_ ids: Set<UUID>, later: Bool) {
        guard canEdit else { return }
        attempt { try WorkspaceOperations.shift(ids, later: later, in: &workspace) }
    }

    func reorderSelected(_ offset: Int) {
        // Filtering or collapsing a collection can hide the active tab's row.
        if !selectedRequestRows.isEmpty {
            shiftRequests(selectedRequestRows, later: offset > 0)
        } else if let selection {
            shiftRequests([selection], later: offset > 0)
        }
    }
    func togglePin(_ id: UUID) {
        if editor.pinnedTabs.contains(id) {
            editor.pinnedTabs.remove(id)
        } else {
            editor.pinnedTabs.insert(id)
        }
    }
    @Published private(set) var tabFilter: RequestTabFilter = .all
    var visibleTabs: [UUID] { editor.visibleTabs(tabFilter, in: workspace) }

    func filterTabs(_ filter: RequestTabFilter) {
        tabFilter = filter
        if let selected, !filter.includes(selected) {
            selection = visibleTabs.first { editor.request($0, in: workspace) != nil }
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
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importing = true
        cancel()
        Task {
            defer { importing = false }
            do {
                guard await saveWorkspaceNow() else { return }
                let current = workspace
                let plan = try await Task.detached {
                    try WorkspaceImportPlan(
                        incoming: WorkspaceFile.load(from: url), current: current)
                }.value
                let approved = await presentImportSheet(in: window) { finish in
                    ImportReview(
                        format: "Rill workspace",
                        destination: localSpaces?.title ?? workspace.name ?? "Default workspace",
                        preview: plan.preview, finish: finish)
                }
                guard approved else { return }
                invalidateTransferReviews()
                let merged = try await persistence.applyImport(plan, current: workspace)
                applyingWorkspace = true
                workspace = merged
                applyingWorkspace = false
                workspaceSaved()
            } catch {
                self.error =
                    "Import failed without applying incoming changes. \(error.localizedDescription)"
                if (error as? WorkspaceError) == .conflict {
                    for store in windows.stores { store.persistenceFailure(error) }
                }
            }
        }
    }
    func exportInterchange(_ target: String) {
        guard canEdit else { return }
        Task { await reviewExport(target) }
    }

    private func reviewExport(_ target: String) async {
        let revision = syncGeneration
        let selectedID = selection
        let choice = await chooseRillAction(
            "Export " + target + "?",
            detail:
                "URLs, bodies, file paths and unmarked variables may contain secrets. Postman and Insomnia export current requests; Insomnia includes the selected environment. Foreign scripts are omitted to avoid enabling them in another app; Bruno exports a ZIP bundle with plain environments and omits scripts; form/file-body exports fail explicitly. Native secret references need local configuration. HAR exports the current request without sending it, with an explicitly unexecuted response placeholder. Masked HAR also redacts query values and nonessential headers. File references are exported as metadata only; unsupported profiles or bodies fail before writing.",
            icon: "square.and.arrow.up", first: "Export Masked",
            second: "Include Auth and Resolved Masked Values")
        guard choice != .cancel, canEdit, revision == syncGeneration, selection == selectedID else {
            return
        }
        let include = choice == .second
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
        let resolver = windows.credentials.resolver(for: snapshot)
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
    func applyAPIDefinition(
        _ definition: APIDefinition, refreshing id: UUID?, singleRequest: Bool = false,
        access: APIImportAccess? = nil
    ) async -> Bool {
        guard canEdit, persistenceAvailable else { return false }
        importing = true
        cancel()
        defer { importing = false }
        guard await saveWorkspaceNow() else { return false }
        do {
            let current = workspace
            let plan = try await Task.detached {
                try APIImportPlan(
                    definition, current: current, refreshing: id, access: access,
                    checkExamples: id == nil && !singleRequest)
            }.value
            let accepted = try plan.applying(to: current)
            let decision = await presentRillDialog { finish in
                if singleRequest, id == nil, definition.operations.count == 1,
                    let operation = definition.operations.first
                {
                    FirstRequestReview(
                        operation: operation, workspace: accepted,
                        accessSummary: plan.accessSummary, finish: finish)
                } else {
                    DefinitionReview(plan: plan, refreshing: id != nil, finish: finish)
                }
            }
            guard decision == .OK else { return false }
            let updated = try await persistence.applyAPIPlan(plan, current: workspace)
            applyingWorkspace = true
            workspace = updated
            applyingWorkspace = false
            workspaceSaved()
            return true
        } catch {
            if (error as? WorkspaceError) == .conflict {
                for store in windows.stores { store.persistenceFailure(error) }
            }
            self.error = error.localizedDescription
            return false
        }
    }
    func importForeign(_ format: ForeignImportFormat) {
        guard canEdit, persistenceAvailable, let window = NSApp.keyWindow ?? NSApp.mainWindow else {
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = format == .bruno
        panel.allowedContentTypes =
            format == .bruno
            ? [UTType(filenameExtension: "bru") ?? .plainText, .zip, .json]
            : (format == .insomnia
                ? [.json, .yaml, .zip] : format == .postman ? [.json, .zip] : [.json])
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importForeign(format, in: window, file: url)
    }
    func pasteForeign(_ format: ForeignImportFormat) {
        guard canEdit, persistenceAvailable, let window = NSApp.keyWindow ?? NSApp.mainWindow else {
            return
        }
        guard let text = NSPasteboard.general.string(forType: .string),
            text.utf8.count <= ResourceLimits.workspaceBytes
        else {
            error = "Paste a text document up to 32 MiB."
            return
        }
        importForeign(format, in: window, data: Data(text.utf8))
    }
    private func importForeign(
        _ format: ForeignImportFormat, in window: NSWindow, file: URL? = nil, data: Data? = nil
    ) {
        importing = true
        cancel()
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
                    guard let (selected, restore) = try await selectHTTPie(document, in: window)
                    else {
                        return
                    }
                    incoming = try await Task.detached {
                        try document.imported(selected, restoreEditingData: restore)
                    }.value
                } else if let file, format != .bruno, file.pathExtension.lowercased() == "zip" {
                    let dump = try await Task.detached {
                        try ForeignDump(url: file, format: format)
                    }.value
                    guard let selected = await selectDump(dump, in: window) else { return }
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
                guard
                    let destination = await chooseDestination(
                        incoming, in: window,
                        canCreate: localSpaces != nil && allowsLocalSpaces && !running
                    )
                else { return }
                let baseline = destination.baseline(workspace)
                let plan = try await Task.detached {
                    // After explicit review, import the selected tabs in the same atomic
                    // workspace transaction as the rest of the requests.
                    var proposed = incoming
                    proposed.workspace.requests.append(contentsOf: proposed.drafts)
                    proposed.drafts.removeAll()
                    return try ForeignImportPlan(
                        proposed, current: baseline, metadata: destination.metadata)
                }.value
                let approved = await presentImportSheet(in: window) { finish in
                    ImportReview(
                        format: format.rawValue,
                        destination: destination.summary(
                            currentName: localSpaces?.title ?? workspace.name ?? "Default workspace"
                        ),
                        preview: plan.preview, drafts: incoming.drafts.count, finish: finish)
                }
                guard approved else { return }
                if let name = destination.create {
                    guard let localSpaces, await checkpoint() else { return }
                    try await localSpaces.applyImportInNewSpace(plan, name: name)
                    return
                }
                invalidateTransferReviews()
                let updated = try await persistence.applyForeignImport(plan, current: workspace)
                applyingWorkspace = true
                workspace = updated
                applyingWorkspace = false
                if destination.metadata.contains(.name) {
                    localSpaces?.refreshImportedName(workspace.name)
                }
                workspaceSaved()
            } catch {
                self.error = "Foreign import did not complete. \(error.localizedDescription)"
                if (error as? WorkspaceError) == .conflict {
                    for store in windows.stores { store.persistenceFailure(error) }
                }
            }
        }
    }
    func importCommand(_ result: CommandImport) async -> Bool {
        guard canEdit, persistenceAvailable else { return false }
        importing = true
        cancel()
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
                for store in windows.stores { store.persistenceFailure(error) }
            }
            return false
        }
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
