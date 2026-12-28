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
            try await left.createAndSwitch(to: "One", from: first) {}
            guard second.isPrimaryWindow, second.canEdit, right.activeID == nil,
                right.entries.map(\.name) == ["One"], left.store.workspace.collections.isEmpty
            else { throw fail("Switch must preserve the other window") }
            try await right.createAndSwitch(to: "Two", from: second) {}
            left.store.workspace.name = "Renamed"
            left.refreshImportedName("Renamed")
            guard left.activeID != right.activeID, right.title == "Two",
                right.entries.map(\.name) == ["Renamed", "Two"],
                left.entries.map(\.id) == right.entries.map(\.id),
                await left.store.flushPendingChanges(), await right.store.flushPendingChanges()
            else { throw fail("Stale catalog replaced another window’s workspace") }
            print(
                "RILL_WORKSPACE_WINDOWS_OK focus review history pause save checkpoint switch catalog"
            )
        }
    }
#endif
