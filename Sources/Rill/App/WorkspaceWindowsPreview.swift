#if DEBUG
    import Foundation
    import RillCore

    extension RillPreview {
        /// Exercise two real store hosts without opening additional AppKit windows. Collections
        /// and tabs only, with no request credentials, model calls or archived conversations.
        static func verifyWorkspaceWindows() async throws {
            let domain = "app.rill.windows-test." + UUID().uuidString
            guard capturing, !InstallationCheck.enabled,
                let defaults = UserDefaults(suiteName: domain)
            else { throw fail("Requires an isolated window test") }
            let files = FileManager.default
            let root = files.temporaryDirectory.appendingPathComponent(domain, isDirectory: true)
            try files.createDirectory(
                at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
            )
            defer {
                defaults.removePersistentDomain(forName: domain)
                try? files.removeItem(at: root)
            }
            let left = LocalSpaces(disposableRoot: root, preferences: defaults)
            let right = LocalSpaces(disposableRoot: root, preferences: defaults)
            let first = left.store
            let second = right.store
            defer {
                for store in [first, second, left.store, right.store] { store.closing = true }
            }
            for _ in 0..<300 where first.loading || second.loading {
                try await Task.sleep(for: .milliseconds(20))
            }
            guard first.isPrimaryWindow, !second.isPrimaryWindow, first.canEdit, second.canEdit,
                first.agentChat !== second.agentChat
            else { throw fail("Window initialization") }
            let chat = first.agentChat
            chat.library.setSaving(false)
            first.followSameOriginRedirects = false
            guard !second.agentChat.library.saving, !second.followSameOriginRedirects else {
                throw fail("Recording and redirect preferences must apply in all windows")
            }

            let group = RequestCollection(name: "Left")
            first.workspace.collections.append(group)
            first.openCollectionTab(group.id)
            second.openSpaceTab()
            guard first.selection == group.id, second.selection != group.id,
                second.workspace.collections == [group]
            else { throw fail("Documents must share changes while focus stays local") }
            chat.fixtureReply =
                #"{"action":"application","tool":"createCollection","target":"","value":"Proposed"}"#
            chat.prompt = "Create a collection called Proposed"
            chat.submit(first)
            try await settleChat(chat)
            guard chat.application != nil, second.agentChat.application == nil else {
                throw fail("Review leaked into another window")
            }
            chat.prompt = "Keep this draft"
            let revision = first.syncGeneration
            second.workspace.collections.append(RequestCollection(name: "Right"))
            chat.applyApplicationAction(first)
            guard first.syncGeneration != revision, chat.application == nil,
                chat.prompt == "Keep this draft", first.selection == group.id,
                first.workspace.collections.map(\.name) == ["Left", "Right"],
                await second.flushPendingChanges(), await first.flushPendingChanges(),
                try WorkspaceFile.load(from: root.appendingPathComponent("workspace.json"))
                    .collections
                    == first.workspace.collections
            else { throw fail("Cross-window edit must invalidate a stale review and save once") }

            let checkpoint = EditorSessionPersistence(
                url: root.appendingPathComponent("editor-session.json"))
            let restored = try await checkpoint.open(in: first.workspace)
            guard restored.activeID == group.id else { throw fail("Competing tab checkpoints") }
            left.applyName("  Home office  ", create: false)
            right.applyName("HOME OFFICE", create: true)
            guard right.defaultMenuTitle == "Home office · Default workspace",
                second.error != nil, right.entries.isEmpty, right.activeID == nil
            else { throw fail("The renamed default must be visible and reserved in both windows") }
            second.error = nil
            try await left.createAndSwitch(to: "One", from: first) {}
            guard !first.importing, second.isPrimaryWindow, second.canEdit, right.activeID == nil,
                right.entries.map(\.name) == ["One"], left.store.workspace.collections.isEmpty
            else { throw fail("Switch must preserve the other window") }
            try await right.createAndSwitch(to: "Two", from: second) {}
            left.applyName("  two ", create: false)
            guard left.store.error != nil, left.title == "One", left.store.workspace.name == "One",
                left.hasWorkspace(named: "Default workspace"),
                left.hasWorkspace(named: "home office")
            else { throw fail("Duplicate rename or loss of the default workspace name") }
            left.store.error = nil
            left.applyName("ONE", create: false)
            guard left.title == "ONE" else { throw fail("Case-only rename") }
            left.applyName("Renamed", create: false)
            guard left.activeID != right.activeID, right.title == "Two",
                right.entries.map(\.name) == ["Renamed", "Two"],
                left.entries.map(\.id) == right.entries.map(\.id),
                await left.store.flushPendingChanges(), await right.store.flushPendingChanges()
            else { throw fail("Stale catalog replaced another window’s workspace") }
            try await right.createAndSwitch(to: "Workspace 1 · Two", from: right.store) {}
            left.store.workspace.name = "TWO"
            left.refreshImportedName("TWO")
            guard right.entries.map(\.name) == ["TWO", "Two", "Workspace 1 · Two"],
                right.menuEntries.map(\.id) == right.entries.map(\.id),
                Set(right.menuEntries.map { $0.name.lowercased() }).count == 3,
                right.menuEntries.last?.name == "Workspace 1 · Two",
                left.menuEntries.map(\.name) == right.menuEntries.map(\.name),
                await left.store.flushPendingChanges()
            else { throw fail("Imported duplicate names must be distinguishable in the menu") }

            // Begin closing as soon as the candidate opens, just before the last
            // listener shutdown suspension. The old window must remain the owner.
            let closing = right.store
            let original = right.activeID
            let entries = right.entries.map(\.id)
            var validations = 0
            do {
                try await right.createAndSwitch(to: "Closing", from: closing) {
                    validations += 1
                    if validations == 3 { closing.beginWindowClose() }
                }
                throw fail("A closed window installed a new workspace")
            } catch EditingError.unsavedChanges {}
            guard closing.closing, !closing.importing, right.store === closing,
                right.activeID == original, right.entries.map(\.id) == entries
            else { throw fail("Interrupted workspace switch retained its lock or catalog entry") }
            print("RILL_SWITCH_CLOSE_OK release-lock preserve-selection")
            print(
                "RILL_WORKSPACE_WINDOWS_OK focus review history pause save checkpoint switch catalog"
            )
        }
    }
#endif
