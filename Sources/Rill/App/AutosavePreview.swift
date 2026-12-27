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
        }

        private let state = Mutex(State())
        let resume = DispatchSemaphore(value: 0)
        var blocked: Bool { state.withLock { $0.blocked } }
        func denyWrites(_ deny: Bool) { state.withLock { $0.deny = deny } }
        func read(_ id: UUID) -> String { state.withLock { $0.values[id] ?? "" } }

        func write(_ value: String, id: UUID) throws {
            if value == "synthetic-credential-in-flight" {
                state.withLock { $0.blocked = true }
                guard resume.wait(timeout: .now() + 5) == .success else {
                    throw WorkspaceError.unavailable
                }
            }
            try state.withLock {
                $0.blocked = false
                if $0.deny { throw NSError(domain: NSOSStatusErrorDomain, code: -1) }
                $0.values[id] = value.isEmpty ? nil : value
            }
        }
    }

    extension RillPreview {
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

            @MainActor func open() async throws -> WorkbenchStore {
                let store = WorkbenchStore(
                    storageDirectory: directory, preferences: preferences, credentials: credentials)
                try await wait("open") { !store.loading }
                guard store.canEdit, store.persistenceAvailable, store.error == nil,
                    !store.checkpointFailed
                else { throw failure("isolated workspace") }
                return store
            }

            let store = try await open()
            defer { store.closing = true }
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
            let reopened = try await open()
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
