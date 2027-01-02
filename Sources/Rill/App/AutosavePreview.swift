#if DEBUG
    import Foundation
    import RillCore
    import Synchronization

    /// Hold one credential write before the repository commits its JSON. This exercises
    /// a real in-flight edit without relying on the machine's disk speed or Keychain.
    private final class AutosaveCredentials: CredentialStore {
        private struct State {
            var values = [UUID: String]()
            var blocked = false
            var deny = false
            var denyDelete = false
            var blockedRead: UUID?
        }

        private let state = Mutex(State())
        let resume = DispatchSemaphore(value: 0)
        var blocked: Bool { state.withLock { $0.blocked } }
        var count: Int { state.withLock { $0.values.count } }
        func denyWrites(_ deny: Bool) { state.withLock { $0.deny = deny } }
        func denyDeletes(_ deny: Bool) { state.withLock { $0.denyDelete = deny } }
        func holdRead(_ id: UUID) { state.withLock { $0.blockedRead = id } }
        func read(_ id: UUID) -> String {
            let hold = state.withLock {
                guard $0.blockedRead == id else { return false }
                $0.blockedRead = nil
                $0.blocked = true
                return true
            }
            if hold {
                _ = resume.wait(timeout: .now() + 5)
                state.withLock { $0.blocked = false }
            }
            return state.withLock { $0.values[id] ?? "" }
        }

        func write(_ value: String, id: UUID) throws {
            if value == "synthetic-credential-in-flight" {
                state.withLock { $0.blocked = true }
                guard resume.wait(timeout: .now() + 5) == .success else {
                    throw WorkspaceError.unavailable
                }
            }
            try state.withLock {
                $0.blocked = false
                if $0.deny || (value.isEmpty && $0.denyDelete) {
                    throw NSError(domain: NSOSStatusErrorDomain, code: -1)
                }
                $0.values[id] = value.isEmpty ? nil : value
            }
        }
    }

    extension RillPreview {
        /// Hold the Keychain substitute across a main-actor suspension. No browser,
        /// external identity provider, process secrets or real credentials are needed.
        private static func verifyCredentialLifecycle(at directory: URL, preferences: UserDefaults)
            async throws
        {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: false)
            let credentials = AutosaveCredentials()
            let owner = WorkbenchStore(
                storageDirectory: directory, preferences: preferences, credentials: credentials)
            let peer = WorkbenchStore(
                storageDirectory: directory, preferences: preferences, credentials: credentials)
            defer {
                credentials.resume.signal()
                owner.cancelOAuth()
                peer.cancel()
                owner.leaveWorkspace()
                peer.leaveWorkspace()
                Task { await owner.mockSessions.stopAll() }
            }
            @MainActor func wait(_ stage: String, until ready: @MainActor () async -> Bool)
                async throws
            {
                for _ in 0..<300 {
                    if await ready() { return }
                    try await Task.sleep(for: .milliseconds(15))
                }
                throw fail("Credential lifecycle: " + stage)
            }
            try await wait("isolated windows") { owner.canEdit && peer.canEdit }
            var token = MockRoute()
            token.path = "/token"
            token.method = .POST
            token.body =
                #"{"access_token":"synthetic-credential-in-flight","token_type":"bearer","expires_in":300}"#
            var slow = MockRoute()
            slow.path = "/slow"
            slow.delayMilliseconds = 700
            slow.status = 202
            slow.requestHeaders = [
                Field(name: "Authorization", value: "Bearer synthetic-credential-in-flight")
            ]
            var rotated = MockRoute()
            rotated.path = slow.path
            rotated.status = 201
            rotated.requestHeaders = [
                Field(name: "Authorization", value: "Bearer synthetic-rotation")
            ]
            let project = MockProject(routes: [token, slow, rotated])
            try await owner.mockSessions.start(project)
            guard let base = await owner.mockSessions.snapshot(project.id)?.baseURL else {
                throw fail("Missing synthetic OAuth listener")
            }
            let client = NamedSecret(name: "preview.client")
            try credentials.write("synthetic-client", id: client.id)
            var configuration = OAuthConfiguration()
            configuration.tokenEndpoint = base.absoluteString + token.path
            configuration.clientID = "preview"
            configuration.clientSecretName = client.name
            configuration.clientAuthentication = .basic
            var target = AuthenticationProfile()
            target.oauth = configuration
            target.secretName = "preview.access"
            var other = AuthenticationProfile()
            other.secretName = "preview.other"
            owner.workspace.namedSecrets = [client]
            owner.workspace.authProfiles = [other, target]

            // Exercise the code exchange directly without opening a browser. A
            // configuration change during Keychain access must prevent transmission.
            let grant = try OAuthProfileGrant(profile: target, catalog: [client])
            let resolver = WorkspaceCredentials(storage: credentials).resolver(for: owner.workspace)
            credentials.holdRead(client.id)
            let codeExchange = Task {
                try await grant.exchange(
                    secrets: resolver, code: "fixture", redirect: base,
                    verifier: String(repeating: "v", count: 43)
                ) { try grant.validate(owner.workspace) }
            }
            try await wait("client credential lookup") { credentials.blocked }
            peer.workspace.authProfiles = [other]
            credentials.resume.signal()
            do {
                _ = try await codeExchange.value
                throw fail("Stale OAuth exchange accepted")
            } catch OAuthError.invalidConfiguration {}
            guard await owner.mockSessions.snapshot(project.id)?.requestCount == 0
            else { throw fail("Stale OAuth exchange sent") }
            owner.workspace.authProfiles = [other, target]

            // Simulate a previously queued deletion during the write, even though
            // newly initiated edits are excluded by the peer lock.
            owner.acquireOAuth(profileID: target.id, browser: false)
            try await wait("held grant") { credentials.blocked }
            guard peer.peerBusy, !peer.canEdit else { throw fail("Unprotected token commit") }
            peer.workspace.authProfiles = [other]
            credentials.resume.signal()
            try await wait("stale grant") { !owner.oauthRunning && !owner.importing }
            guard owner.workspace.authProfiles == [other], owner.workspace.namedSecrets == [client],
                credentials.count == 1, owner.error != nil
            else { throw fail("Stale grant published") }
            owner.error = nil

            owner.workspace.authProfiles = [other, target]
            owner.acquireOAuth(profileID: target.id, browser: false)
            try await wait("cancel grant") { credentials.blocked }
            owner.cancelOAuth()
            credentials.resume.signal()
            try await wait("rollback") { !owner.importing }
            guard credentials.count == 1, owner.workspace.namedSecrets == [client] else {
                throw fail("Canceled grant left an orphan")
            }

            owner.acquireOAuth(profileID: target.id, browser: false)
            try await wait("rollback denial") { credentials.blocked }
            credentials.denyDeletes(true)
            owner.cancelOAuth()
            credentials.resume.signal()
            try await wait("rollback error surfaced") { !owner.importing }
            credentials.denyDeletes(false)
            guard owner.error == WorkspaceError.companionRollback.localizedDescription,
                peer.error == owner.error, owner.workspace.namedSecrets == [client]
            else {
                throw fail("Cancellation concealed a rollback failure")
            }
            owner.error = nil
            peer.error = nil
            print("RILL_OAUTH_BOUNDARY_OK revalidate-before-dispatch rollback-error")

            owner.acquireOAuth(profileID: target.id, browser: false)
            try await wait("reordered grant") { credentials.blocked }
            peer.workspace.authProfiles = [target, other]
            credentials.resume.signal()
            try await wait("publish grant") { !owner.oauthRunning && !owner.importing }
            guard
                let access = peer.workspace.namedSecrets?.first(where: {
                    $0.name == target.secretName
                }),
                credentials.read(access.id) == "synthetic-credential-in-flight",
                peer.workspace.authProfiles?.first?.tokenExpiresAt != nil,
                peer.workspace.authProfiles?.last == other
            else { throw fail("Incorrect OAuth destination") }

            var request = RequestDraft()
            request.url = base.absoluteString + slow.path
            request.authProfileID = target.id
            owner.workspace.requests = [request]
            peer.selection = request.id
            let revision = peer.secretRevision
            peer.send()
            try await wait("request in flight") {
                await owner.mockSessions.snapshot(project.id)?.records.last?.responseStatus
                    == slow.status
            }
            owner.setNamedSecret(
                name: access.name, value: "synthetic-rotation", replacing: access.id)
            try await wait("credential rotation") { !owner.importing }
            guard peer.secretRevision != revision, !peer.running,
                credentials.read(access.id) == "synthetic-rotation"
            else { throw fail("Peer send survived rotation") }
            peer.send()
            try await wait("rotated send") { !peer.running }
            try await Task.sleep(for: .milliseconds(800))
            guard peer.response?.status == rotated.status, peer.workspace.history.count == 1,
                peer.workspace.history.first?.id == peer.response?.id
            else {
                throw fail("Late peer response")
            }
            print("RILL_CREDENTIAL_WINDOWS_OK delete cancel rollback reorder rotate late-reply")

            // Join an in-flight write from a second window after editing its snapshot.
            // Both callers must wait until the newer revision is durable.
            request.credential = "synthetic-credential-in-flight"
            owner.workspace.requests = [request]
            let firstSave = Task { await owner.savePendingChanges() }
            try await wait("held workspace write") { credentials.blocked }
            request.credential = "synthetic-revised"
            request.name = "Revised by peer"
            peer.workspace.requests = [request]
            let joined = Task { await peer.savePendingChanges() }
            await Task.yield()
            credentials.resume.signal()
            guard await firstSave.value, await joined.value, !owner.hasUnsavedChanges,
                !peer.hasUnsavedChanges, credentials.read(request.id) == request.credential,
                try WorkspaceFile.load(from: directory.appendingPathComponent("workspace.json"))
                    .requests.first?.name == request.name
            else { throw fail("Shared writer acknowledged stale metadata") }
            print("RILL_SHARED_WRITER_OK peer revision join")

            // The closed window must relinquish its listener and sync role even if
            // the last credential cannot be saved until another window retries.
            credentials.denyWrites(true)
            request.credential = "synthetic-close"
            owner.workspace.requests = [request]
            guard !(await owner.savePendingChanges()),
                await owner.mockSessions.runningIDs().contains(project.id)
            else { throw fail("Failed quit preparation stopped an active listener") }
            var retired = false
            owner.beginWindowClose()
            await owner.finishWindowClose { retired = true }
            guard !retired, owner.retainedForRecovery, owner.hasUnsavedChanges, owner.closing,
                peer.isPrimaryWindow, !owner.isPrimaryWindow, peer.failedSave != nil,
                await owner.mockSessions.runningIDs().isEmpty
            else { throw fail("Failed-close teardown") }
            credentials.denyWrites(false)
            peer.retrySaving()
            try await wait("closed window retry") {
                retired && !owner.hasUnsavedChanges && !peer.hasUnsavedChanges
            }
            guard !owner.retainedForRecovery, credentials.read(request.id) == request.credential,
                await peer.flushPendingChanges()
            else { throw fail("Closed window lost its edits") }
            print("RILL_FAILED_CLOSE_OK stop-listeners promote retry retire")
        }

        static func verifyAutosave() async throws {
            let domain = "app.rill.autosave-test." + UUID().uuidString
            guard let preferences = UserDefaults(suiteName: domain) else {
                throw WorkspaceError.unavailable
            }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(domain)
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
            let file = directory.appendingPathComponent("workspace.json")
            let checkpoint = directory.appendingPathComponent("editor-session.json")
            let credentials = AutosaveCredentials()
            defer {
                credentials.resume.signal()
                preferences.removePersistentDomain(forName: domain)
                try? FileManager.default.removeItem(at: directory)
            }

            func failure(_ stage: String) -> CocoaError {
                fputs("Autosave check failed at \(stage)\n", stderr)
                return CocoaError(.coderInvalidValue)
            }

            @MainActor func wait(_ stage: String, until ready: () -> Bool) async throws {
                for _ in 0..<300 {
                    if ready() { return }
                    try await Task.sleep(for: .milliseconds(15))
                }
                throw failure(stage)
            }

            @MainActor func open(at location: URL, recovery: RillDialogChoice? = nil) async throws
                -> WorkbenchStore
            {
                let store = WorkbenchStore(
                    storageDirectory: location, preferences: preferences, credentials: credentials)
                if let recovery {
                    try await wait("recovery decision") { store.recoveryPending || !store.loading }
                    guard store.recoveryPending else { throw failure("missing recovery copy") }
                    store.finishRecovery(recovery)
                }
                try await wait("open") { !store.loading }
                guard store.canEdit, store.persistenceAvailable, store.error == nil,
                    !store.checkpointFailed
                else { throw failure("isolated workspace") }
                return store
            }

            try await verifyCredentialLifecycle(
                at: directory.appendingPathComponent("Credentials"), preferences: preferences)

            // A deferred draft must outlive the window that made the decision. Use a
            // separate directory and a synthetic credential for this legacy checkpoint.
            let recoveryDirectory = directory.appendingPathComponent("Recovery", isDirectory: true)
            try FileManager.default.createDirectory(
                at: recoveryDirectory, withIntermediateDirectories: false)
            let legacy = EditorSessionPersistence(
                url: recoveryDirectory.appendingPathComponent("editor-session.json"),
                credentials: credentials)
            let empty = Workspace()
            var session = try await legacy.open(in: empty)
            var draft = RequestDraft()
            draft.url = "https://example.invalid/unsaved"
            draft.auth = .bearer
            draft.credential = "synthetic-credential-deferred"
            try session.update(draft, savedIn: empty)
            try await legacy.checkpoint(session, workspace: empty)
            let original = try await legacy.open(in: empty)
            let owner = try await open(at: recoveryDirectory, recovery: .cancel)
            defer { owner.closing = true }
            let peer = try await open(at: recoveryDirectory)
            defer { peer.closing = true }
            guard !peer.isPrimaryWindow, owner.workspace.requests.isEmpty,
                await owner.flushPendingChanges()
            else { throw failure("defer draft recovery") }
            owner.leaveWorkspace()
            peer.openSpaceTab()
            var askedForBackup = false
            peer.restoreBackup {
                askedForBackup = true
                return nil
            }
            guard peer.isPrimaryWindow, peer.editor.spaceTabID != nil, !askedForBackup,
                peer.error?.contains("recovery copy") == true, await peer.flushPendingChanges(),
                try await legacy.open(in: empty) == original,
                credentials.read(draft.id) == draft.credential
            else { throw failure("protect deferred recovery during tab changes and restore") }
            peer.leaveWorkspace()
            let recovered = try await open(at: recoveryDirectory, recovery: .first)
            defer { recovered.closing = true }
            guard recovered.selected == draft, await recovered.flushPendingChanges(),
                try await legacy.open(in: recovered.workspace).drafts.isEmpty
            else { throw failure("recover deferred draft on reopen") }
            recovered.leaveWorkspace()
            print("RILL_DEFERRED_RECOVERY_OK close promote tabs restore reopen")

            let demoDirectory = directory.appendingPathComponent("Demo", isDirectory: true)
            try FileManager.default.createDirectory(
                at: demoDirectory, withIntermediateDirectories: false)
            let demo = try await open(at: demoDirectory)
            defer { demo.closing = true }
            let otherWindow = try await open(at: demoDirectory)
            defer { otherWindow.closing = true }
            guard demo.selection == nil, demo.canRunWelcomeDemo else { throw failure("Home") }
            demo.runWelcomeDemo()
            demo.cancel()
            try await wait("cancel startup") { !demo.startingWelcomeDemo }
            guard demo.workspace.requests.isEmpty, await demo.mockSessions.runningIDs().isEmpty
            else { throw failure("sample cancellation") }
            demo.runWelcomeDemo()
            demo.runWelcomeDemo()
            try await wait("sample run") { !demo.running }
            guard var sample = demo.selected, demo.isWelcomeDemo, !demo.welcomeDemoNeedsRestart,
                demo.response?.status == 200, demo.response?.checks.map(\.passed) == [true],
                let project = demo.workspace.mockProjects?.first,
                await demo.mockSessions.snapshot(project.id)?.requestCount == 1
            else { throw failure("first check") }
            sample.expectedStatus = "201"
            demo.update(sample)
            // The peer was open before the sample existed. It must recognize this
            // address and rebind to its own listener before sending.
            otherWindow.selection = sample.id
            guard otherWindow.selected == sample, otherWindow.welcomeDemoNeedsRestart,
                await otherWindow.mockSessions.runningIDs().isEmpty
            else { throw failure("recognize a sample created in another window") }
            otherWindow.send()
            try await wait("sample in second window") { !otherWindow.running }
            guard let rebound = otherWindow.selected, rebound.url != sample.url,
                rebound.id == sample.id, rebound.expectedStatus == sample.expectedStatus,
                otherWindow.response?.status == 200, !otherWindow.welcomeDemoNeedsRestart,
                await otherWindow.mockSessions.snapshot(project.id)?.requestCount == 1,
                await demo.mockSessions.snapshot(project.id)?.requestCount == 1,
                demo.selected == rebound, demo.welcomeDemoNeedsRestart
            else { throw failure("only the window owning the current listener can send") }
            sample = rebound
            otherWindow.closing = true
            guard await otherWindow.flushPendingChanges(),
                await otherWindow.mockSessions.runningIDs().isEmpty
            else { throw failure("stop peer sample") }
            otherWindow.leaveWorkspace()
            var edited = sample
            edited.name = "Edited after peer closed"
            demo.update(edited)
            demo.send()
            try await wait("stopped peer address") { !demo.running }
            guard demo.error == WelcomeDemo.Failure.editedSampleStopped.localizedDescription,
                demo.response == nil, demo.selected == edited,
                await demo.mockSessions.snapshot(project.id)?.requestCount == 1
            else { throw failure("reject stopped peer address even with an older listener") }
            demo.error = nil
            demo.update(sample)
            print("RILL_WELCOME_WINDOWS_OK discover rebind close stale-address")
            demo.closing = true
            guard await demo.flushPendingChanges(), await demo.mockSessions.runningIDs().isEmpty
            else { throw failure("sample save and stop") }
            demo.leaveWorkspace()
            let resumed = try await open(at: demoDirectory)
            defer { resumed.closing = true }
            guard resumed.selected == sample, resumed.welcomeDemoNeedsRestart,
                await resumed.mockSessions.runningIDs().isEmpty
            else { throw failure("sample relaunch") }
            var renamed = sample
            renamed.name = "Renamed sample"
            resumed.update(renamed)
            resumed.send()
            try await wait("stale address") { !resumed.running }
            guard resumed.error == WelcomeDemo.Failure.editedSampleStopped.localizedDescription,
                resumed.response == nil, resumed.selected == renamed
            else { throw failure("stopped sample must preserve edits and reject stale address") }
            resumed.error = nil
            resumed.update(sample)
            resumed.send()
            try await wait("sample restart") { !resumed.running }
            guard resumed.selected?.id == sample.id, resumed.workspace.requests.count == 1,
                resumed.workspace.mockProjects == [project],
                resumed.response?.checks.map(\.passed) == [false],
                resumed.response?.checks.first?.title == "Expected 201, received 200",
                await resumed.mockSessions.snapshot(project.id)?.requestCount == 1
            else { throw failure("saved check") }
            resumed.workspace.mockProjects = []
            guard resumed.welcomeDemoNeedsRestart else { throw failure("deleted project") }
            resumed.send()
            try await wait("replace deleted sample") { !resumed.running }
            guard resumed.workspace.requests.count == 1, resumed.selected?.id == sample.id,
                resumed.workspace.mockProjects?.count == 1,
                resumed.workspace.mockProjects?.first?.id != project.id,
                resumed.response?.checks.map(\.passed) == [false],
                await resumed.flushPendingChanges()
            else { throw failure("recreated sample") }
            resumed.closing = true
            print("RILL_WELCOME_OK cancel start save quit relaunch restart recreate")

            let store = try await open(at: directory)
            defer { store.closing = true }
            store.newRequest()
            guard var first = store.selected else { throw failure("starter request") }
            first.method = .POST
            first.url = "https://example.invalid/orders"
            first.auth = .bearer
            first.credential = "synthetic-credential-original"
            first.bodyMode = .text
            for index in 1...25 {
                first.body = "{\"order\":\(index)}"
                store.update(first)
            }
            guard store.hasUnsavedChanges else { throw failure("pending edits") }
            try await wait("automatic commit") { !store.hasUnsavedChanges }
            guard try WorkspaceFile.load(from: file).requests.first?.body == first.body,
                credentials.read(first.id) == first.credential
            else { throw failure("rapid edits") }

            guard store.checkpointScheduled else { throw failure("missing checkpoint after save") }
            try await wait("event-driven checkpoint") { !store.checkpointScheduled }
            let automatic = try JSONDecoder().decode(
                EditorSessionState.self, from: Data(contentsOf: checkpoint))
            guard automatic.activeID == first.id, automatic.openTabs == [first.id],
                !store.checkpointFailed
            else { throw failure("idle checkpoint") }
            print("RILL_CHECKPOINT_OK first-edit idle-no-timer")

            var transient = first
            transient.body = "intermediate"
            transient.credential = "synthetic-credential-in-flight"
            store.update(transient)
            try await wait("in-flight credential") { credentials.blocked }
            store.update(first)
            credentials.resume.signal()
            try await wait("correcting commit") {
                !store.hasUnsavedChanges && !credentials.blocked
                    && credentials.read(first.id) == first.credential
            }
            guard try WorkspaceFile.load(from: file).requests.first?.body == first.body else {
                throw failure("in-flight revert")
            }

            first.name = "Latest order"
            store.update(first)
            store.closeTab(first.id)
            try await wait("single close") {
                store.editor.openTabs.isEmpty && !store.hasUnsavedChanges
            }
            guard try WorkspaceFile.load(from: file).requests.first?.name == first.name
            else { throw failure("single close persistence") }
            store.reopenTab()
            guard store.selected == first else { throw failure("reopen") }
            store.newRequest()
            guard var second = store.selected, second.id != first.id else {
                throw failure("second tab")
            }
            second.name = "List orders"
            store.update(second)
            store.selection = first.id
            first.body = #"{"order":26}"#
            store.update(first)
            store.closeTabs(.all)
            try await wait("bulk close") {
                store.editor.openTabs.isEmpty && !store.hasUnsavedChanges
            }
            let saved = try WorkspaceFile.load(from: file)
            guard saved.requests.count == 2,
                saved.requests.first?.body == first.body, saved.requests.last?.name == second.name
            else { throw failure("bulk close persistence") }
            store.reopenTab()
            store.reopenTab()
            guard Set(store.editor.openTabs) == [first.id, second.id] else {
                throw failure("bulk reopen")
            }

            store.selection = first.id
            credentials.denyWrites(true)
            let previousURL = first.url
            first.url = "https://staging.example.invalid/orders"
            first.credential = "synthetic-credential-retried"
            store.update(first)
            try await wait("credential failure") { store.failedSave != nil }
            guard store.selected == first, store.hasUnsavedChanges,
                credentials.read(first.id) != first.credential,
                try WorkspaceFile.load(from: file).requests.first?.url == previousURL,
                try Data(contentsOf: file).range(of: Data("synthetic-credential".utf8)) == nil
            else { throw failure("failure retention") }
            store.selection = second.id
            credentials.denyWrites(false)
            store.retrySaving()
            try await wait("retry") { store.failedSave == nil && !store.hasUnsavedChanges }
            guard credentials.read(first.id) == first.credential, store.selected == second else {
                throw failure("retry from another tab")
            }

            second.name = "At quit"
            store.update(second)
            store.closing = true
            guard await store.flushPendingChanges() else { throw failure("quit") }
            for url in [file, checkpoint] {
                guard try Data(contentsOf: url).range(of: Data("synthetic-credential".utf8)) == nil
                else { throw failure("credential redaction") }
            }
            let tabs = try JSONDecoder().decode(
                EditorSessionState.self, from: Data(contentsOf: checkpoint))
            guard tabs.drafts.isEmpty, tabs.activeID == second.id else {
                throw failure("final checkpoint")
            }
            store.leaveWorkspace()
            let reopened = try await open(at: directory)
            defer { reopened.closing = true }
            guard reopened.workspace.requests == [first, second], reopened.selected == second,
                reopened.editor.openTabs == tabs.openTabs, !reopened.hasUnsavedChanges
            else { throw failure("relaunch") }

            let repository = WorkspaceRepository(url: file)
            let snapshot = try repository.load()
            var external = snapshot.workspace
            external.requests[1].name = "Other editor"
            _ = try repository.commit(external, expecting: snapshot.revision)
            second.name = "Local edit"
            reopened.update(second)
            try await wait("conflict") { reopened.persistenceHealth == .conflict }
            guard !reopened.persistenceAvailable, reopened.selected == second,
                try repository.load().workspace.requests[1].name == "Other editor"
            else { throw failure("competing session") }
            print(
                "RILL_AUTOSAVE_OK rapid revert close bulk reopen retry redaction quit relaunch conflict"
            )
        }
    }
#endif
