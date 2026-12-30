import RillIntelligence

#if DEBUG
    import Foundation
    import RillCore

    extension RillPreview {
        private struct ApplicationState: Equatable {
            let workspace: Workspace
            let editor: EditorSessionState
            let selection: UUID?
            let focus: UUID?
            let settings: String

            @MainActor init(_ store: WorkbenchStore) {
                workspace = store.workspace
                editor = store.editor
                selection = store.selection
                focus = store.focusedCollectionID
                settings = AgentApplication.summary(in: store)
            }
        }

        /// Direct topic links stay local. Free-text questions use the same adapter as edits.
        private static func verifyOfflineGuide(in store: WorkbenchStore) async throws {
            let chat = store.agentChat
            guard capturing, !checkingDeviceChat, !InstallationCheck.enabled, !chat.library.saving
            else { throw fail("Requires a disposable workspace") }
            let before = ApplicationState(store)
            chat.reset()
            for topic in ["workspace", "collection", "bob", "import"] {
                chat.showHelp(topic)
                guard chat.messages.last?.guide?.id == topic, !chat.locked,
                    ApplicationState(store) == before
                else { throw fail("Local Help") }
                store.openGuide(topic)
                guard store.showHelp, store.helpTopic == topic else {
                    throw fail("Chat source link")
                }
                store.showHelp = false
                store.helpTopic = nil
            }
            chat.reset()
            func submit(_ text: String, reply: String) async throws {
                chat.fixtureReply = reply
                chat.prompt = text
                chat.submit(store)
                try await settleChat(chat)
                guard !store.running, chat.plan == nil, ApplicationState(store) == before else {
                    throw fail("Unapproved change")
                }
            }
            try await submit(
                "How do collections work?", reply: #"{"action":"help","topic":"collection"}"#)
            try await submit(
                "Can u create a new one?",
                reply: #"{"action":"application","tool":"createCollection","target":"","value":""}"#
            )
            guard chat.awaitingName == .collection else { throw fail("Missing name prompt") }
            try await submit(
                "Authentication",
                reply:
                    #"{"action":"application","tool":"createCollection","target":"","value":"Authentication"}"#
            )
            guard chat.application?.detail == "Authentication" else { throw fail("Lost name") }
            try await submit(
                "What does this do?", reply: #"{"action":"help","topic":"collection"}"#)
            guard chat.application?.detail == "Authentication" else {
                throw fail("Lost pending review")
            }
            chat.edit()
            guard chat.prompt == "Authentication", chat.application == nil else {
                throw fail("Lost edit")
            }
            try await submit(
                "Today",
                reply:
                    #"{"action":"application","tool":"createCollection","target":"","value":"Today"}"#
            )
            chat.applyApplicationAction(store)
            chat.applyApplicationAction(store)
            guard store.workspace.collections.map(\.name) == ["Today"],
                store.workspace.requests.isEmpty
            else { throw fail("Single-use creation") }
            chat.reset()
            print("RILL_AGENT_GUIDE_OK workspace follow-up bob import source edit no-provider")
        }

        /// A separate, empty catalog can exercise the real save, checkpoint and switch path.
        /// No credential-bearing requests or chat history are ever created in this fixture.
        private static func verifyWorkspaceCreation() async throws {
            let domain = "app.rill.space-test." + UUID().uuidString
            guard let defaults = UserDefaults(suiteName: domain) else { throw fail("Preferences") }
            let files = FileManager.default
            let root = files.temporaryDirectory.appendingPathComponent(domain, isDirectory: true)
            try files.createDirectory(
                at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
            )
            defer {
                defaults.removePersistentDomain(forName: domain)
                try? files.removeItem(at: root)
            }
            let spaces = LocalSpaces(disposableRoot: root, preferences: defaults)
            let original = spaces.store
            defer {
                original.closing = true
                spaces.store.closing = true
            }
            for _ in 0..<300 where original.loading {
                try await Task.sleep(for: .milliseconds(20))
            }
            guard original.canEdit, original.persistenceAvailable,
                original.workspace.requests.isEmpty
            else { throw fail("Cannot open disposable workspace") }
            let session = original.agentChat
            session.library.setSaving(false)

            func submit(_ message: String) async throws {
                session.prompt = message
                session.submit(original)
                try await settleChat(session)
            }
            session.fixtureReply =
                #"{"action":"application","tool":"createWorkspace","target":"","value":""}"#
            try await submit("Hey, can you just create me a workspace?")
            guard session.awaitingName == .workspace, session.application == nil,
                session.messages.last?.error == false,
                session.messages.last?.fromUser == false, spaces.entries.isEmpty
            else { throw fail("Ask for a missing workspace name") }
            session.fixtureReply =
                #"{"action":"application","tool":"createWorkspace","target":"","value":"Team QA"}"#
            try await submit("Team QA")
            guard let review = session.application, review.createsWorkspace,
                review.detail.contains("Team QA"), spaces.entries.isEmpty,
                !files.fileExists(atPath: root.appendingPathComponent("Spaces").path)
            else { throw fail("Workspace follow-up or premature creation") }
            session.edit()
            session.applyApplicationAction(original)
            guard spaces.store === original, spaces.entries.isEmpty, !session.busy else {
                throw fail("Cancelled workspace review")
            }
            try await verifyOfflineGuide(in: original)
            session.fixtureReply =
                #"{"action":"application","tool":"createWorkspace","target":"","value":"Team QA"}"#
            guard spaces.store === original, spaces.entries.isEmpty else {
                throw fail("Collection must stay in the current workspace")
            }

            for invalid in [
                "", " Team", "Team\nQA", "{{token}}", "https://example.test",
                "Default workspace", String(repeating: "📝", count: 65),
            ] {
                guard
                    (try? AgentApplication(creating: .workspace, named: invalid, in: original))
                        == nil
                else { throw fail("Invalid workspace name accepted") }
            }
            let phrase = "Create a workspace called Team QA"
            let turn = try AgentConversation(
                message: phrase, capabilities: AgentApplication.capabilities)
            func suggested(_ name: String) throws -> AgentApplication {
                let text =
                    #"{"action":"application","tool":"createWorkspace","target":"","value":"\#(name)"}"#
                guard case .application(let call) = try turn.interpret(text) else {
                    throw fail("Expected a proposed workspace")
                }
                return try AgentApplication(call, in: original)
            }
            guard (try? suggested("Invented")) == nil,
                try suggested("Team QA").createsWorkspace, spaces.entries.isEmpty
            else { throw fail("Workspace title must come from the current user message") }
            session.reset()
            try await submit(phrase)
            original.workspace.name = "Source"
            session.applyApplicationAction(original)
            try await settleChat(session)
            guard session.messages.last?.error == true, spaces.store === original,
                original.canEdit, spaces.entries.isEmpty
            else { throw fail("Stale workspace approval") }

            // Block the storage directory without modifying file permissions or accessing
            // any path outside this disposable root.
            let blocked = root.appendingPathComponent("Spaces")
            try Data().write(to: blocked, options: .withoutOverwriting)
            session.reset()
            try await submit(phrase)
            guard let failed = session.application else { throw fail("Missing workspace review") }
            session.applyApplicationAction(original)
            try await settleChat(session)
            guard session.messages.last?.error == true, original.canEdit,
                spaces.store === original, spaces.activeID == nil, spaces.entries.isEmpty,
                original.workspace.name == "Source",
                session.messages.last?.text.contains(domain) == false
            else { throw fail("Storage failure must leave the current space open") }
            try files.removeItem(at: blocked)
            guard (try? await failed.createWorkspace(in: original)) == nil else {
                throw fail("Reused workspace approval")
            }
            do {
                try await spaces.createAndSwitch(to: "Interrupted", from: original) {
                    if files.fileExists(atPath: blocked.path) { throw CancellationError() }
                }
                throw fail("Switched after cancellation")
            } catch is CancellationError {
                guard spaces.store === original, original.canEdit, spaces.entries.isEmpty,
                    try files.contentsOfDirectory(atPath: blocked.path).isEmpty
                else { throw fail("Cancelled creation left a workspace behind") }
            }
            session.reset()
            try await submit(phrase)
            session.applyApplicationAction(original)
            session.applyApplicationAction(original)
            try await settleChat(session)
            let source = try WorkspaceFile.load(from: root.appendingPathComponent("workspace.json"))
            guard let id = spaces.activeID, spaces.entries.count == 1,
                spaces.store !== original, spaces.store.canEdit, spaces.title == "Team QA",
                spaces.store.workspace.name == "Team QA",
                spaces.store.workspace.collections.isEmpty,
                spaces.store.agentChat.messages.isEmpty, session.messages.isEmpty,
                source.name == "Source", source.collections.map(\.name) == ["Today"],
                defaults.string(forKey: "RillActiveSpace") == id.uuidString,
                (try? AgentApplication(creating: .workspace, named: "team qa", in: spaces.store))
                    == nil
            else { throw fail("Workspace switch must preserve the source and reset chat") }
            try LocalSpaceStorage(root: root, id: id).verify()
            print("RILL_AGENT_SPACE_OK name review cancel stale failure save switch single-use")
        }

        /// Exercise the real chat review flow with synthetic model replies in a disposable store.
        static func verifyApplicationActions(_ chat: AgentChat, store: WorkbenchStore) async throws
        {
            guard capturing, !checkingDeviceChat, !InstallationCheck.enabled,
                preferences !== UserDefaults.standard, !store.allowsLocalSpaces,
                store.agentChat === chat, store.canEdit, !store.running
            else { throw fail("Application checks require an isolated preview") }
            defer { chat.fixtureReply = nil }
            try await verifyWorkspaceCreation()
            try await verifyWorkspaceWindows()

            let hidden = "SYNTHETIC_PRIVATE_VALUE"
            var defaults = Environment(name: "Defaults")
            defaults.isDefault = true
            defaults.variables = [Field(name: "region", value: hidden)]
            var profile = AuthenticationProfile()
            profile.name = "Local client"
            profile.credentialVariable = "access"
            let orders = RequestCollection(name: "Orders")
            let archive = RequestCollection(name: "Archive")
            var restricted = RequestCollection(name: "Restricted")
            restricted.authProfileID = profile.id
            var request = RequestDraft(collectionID: orders.id)
            request.name = "List orders"
            request.url = "https://api.example.test/orders"
            request.headers = [Field(name: "X-Sample", value: hidden)]
            var sample = Workspace()
            sample.collections = [orders, archive, restricted]
            sample.requests = [request]
            sample.environments = [defaults]
            sample.selectedEnvironmentID = defaults.id
            sample.authProfiles = [profile]
            store.selection = nil
            store.editor = EditorSessionState()
            store.workspace = sample
            store.focusedCollectionID = nil

            func ask(
                _ text: String, _ tool: String, target: String = "", value: String = "",
                method: String? = nil, reject: Bool = false, attachment: URL? = nil,
                followUp: Bool = false, clarify: Bool = false
            ) async throws {
                if !followUp { chat.reset() }
                if let attachment {
                    chat.attach([attachment])
                    try await settleChat(chat)
                    guard chat.attachments.collection != nil else { throw fail("Attachment") }
                }
                let before = ApplicationState(store)
                var reply = [
                    "action": "application", "tool": tool, "target": target, "value": value,
                ]
                reply["method"] = method
                chat.fixtureReply = String(
                    decoding: try JSONEncoder().encode(reply), as: UTF8.self)
                chat.prompt = text
                chat.submit(store)
                try await settleChat(chat)
                guard ApplicationState(store) == before, !store.running, chat.plan == nil,
                    chat.choice == nil, chat.review == nil
                else { throw fail("Unapproved change while proposing " + tool) }
                if let result = chat.observations.last {
                    guard result.tool == tool, result.needsClarification == reject,
                        chat.application == nil, !chat.locked, let answer = chat.messages.last,
                        !answer.fromUser, !answer.text.contains(hidden)
                    else {
                        throw fail("Incorrect local observation for " + tool)
                    }
                } else if clarify {
                    guard chat.application == nil, !chat.locked, let answer = chat.messages.last,
                        !answer.fromUser, !answer.error, answer.text.contains("?")
                    else { throw fail("Expected clarification for " + text) }
                } else if reject {
                    guard chat.application == nil, chat.messages.last?.error == true else {
                        throw fail("Expected rejection for " + text)
                    }
                } else {
                    guard let action = chat.application, chat.locked,
                        !action.detail.contains(hidden), chat.messages.last?.fromUser == true
                    else { throw fail("Missing or unsafe review for " + text) }
                }
            }

            func apply(stale: Bool = false) throws {
                guard let proposed = chat.application else { throw fail("Missing proposal") }
                let before = ApplicationState(store)
                chat.applyApplicationAction(store)
                guard !chat.locked, !store.running, chat.messages.last?.fromUser == false,
                    chat.messages.last?.error == stale,
                    !stale || ApplicationState(store) == before
                else { throw fail("Unexpected approval result for " + proposed.title) }
            }

            let file = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + ".json")
            try JSONEncoder().encode(sample).write(to: file, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: file) }
            try await ask(
                "Rename List orders to Inventory", "renameRequest", target: request.name,
                value: "Inventory", reject: true, attachment: file)
            try await ask("Inspect Defaults", "inspectEnvironment", target: defaults.name)
            guard chat.messages.last?.text.contains("1 enabled") == true else {
                throw fail("Environment summary")
            }
            guard !chat.locked else { throw fail("Inspection requested approval") }
            try await ask("Create an environment called Test", "createEnvironment", value: "Test")
            try apply()
            guard store.workspace.environments.count == 2,
                let created = store.workspace.environments.last, created.name == "Test",
                created.isLocalOnly == true, created.parentID == nil,
                created.inheritance(in: store.workspace.environments) == .standalone,
                store.workspace.selectedEnvironmentID == defaults.id
            else { throw fail("New local environment changed the active environment") }
            try await ask("Inspect Test", "inspectEnvironment", target: "Test")
            guard chat.messages.last?.text.contains("Standalone") == true,
                chat.messages.last?.text.contains(hidden) == false
            else { throw fail("Standalone environment inspection") }
            try await ask("Select Test", "selectEnvironment", target: "Test")
            try apply()
            guard store.workspace.selectedEnvironmentID == created.id else {
                throw fail("Environment selection")
            }
            try await ask(
                "Rename Test to Staging", "renameEnvironment", target: "Test", value: "Staging")
            try apply()
            var renamed = created
            renamed.name = "Staging"
            guard store.workspace.environments == [defaults, renamed],
                store.workspace.selectedEnvironmentID == created.id
            else { throw fail("Environment rename lost identity or defaults") }
            try await ask(
                "Create an environment called staging", "createEnvironment", value: "staging",
                reject: true)
            try await ask("Clear the active environment", "clearEnvironment")
            try apply()
            guard store.workspace.selectedEnvironmentID == nil else {
                throw fail("Clear environment")
            }

            let rename = "Rename List orders to Order history"
            try await ask(rename, "renameRequest", target: request.name, value: "Order history")
            let beforeCancel = ApplicationState(store)
            chat.edit()
            chat.applyApplicationAction(store)
            guard chat.prompt == rename, !chat.locked, ApplicationState(store) == beforeCancel
            else { throw fail("Cancelled request action") }
            try await ask(rename, "renameRequest", target: request.name, value: "Order history")
            var draft = request
            draft.name = "Unsaved"
            try store.editor.update(draft, savedIn: store.workspace)
            try apply(stale: true)
            try await ask(
                rename, "renameRequest", target: request.name, value: "Order history", reject: true)
            store.editor.discard(request.id)
            try await ask(rename, "renameRequest", target: request.name, value: "Order history")
            try apply()
            request.name = "Order history"
            guard store.workspace.requests == [request] else { throw fail("Request rename") }
            try await ask(
                "Move Order history to Restricted", "moveRequest",
                target: request.name, value: restricted.name, reject: true)
            try await ask(
                "Move Order history to Archive", "moveRequest",
                target: request.name, value: archive.name)
            try apply()
            request.collectionID = archive.id
            guard store.workspace.requests == [request] else { throw fail("Request move") }
            try await ask("Duplicate Order history", "duplicateRequest", target: request.name)
            try apply()
            guard let copy = store.selected, copy.id != request.id else {
                throw fail("Duplicate did not open independently")
            }
            var expected = request
            expected.id = copy.id
            expected.name += " copy"
            guard store.workspace.requests == [request, expected], copy == expected else {
                throw fail("Duplicate changed the source or lost its configuration")
            }
            try await ask("Inspect Order history", "inspectRequest", target: request.name)
            try await ask(
                "Rename Order history", "renameRequest",
                target: request.name, value: "Invented", reject: true)
            try await ask(
                "Delete Order history", "deleteRequest", target: request.name, reject: true)

            preferences.set("automatic", forKey: "requestLayout")
            preferences.set(true, forKey: "editorWrap")
            preferences.set(12.0, forKey: "editorFontSize")
            store.followSameOriginRedirects = true
            try await ask("Use a vertical layout", "setRequestLayout", value: "vertical")
            try apply()
            try await ask("Turn wrapping off", "setEditorWrap", value: "off")
            try apply()
            try await ask("Stop following redirects", "setFollowRedirects", value: "off")
            try apply()
            guard preferences.string(forKey: "requestLayout") == "vertical",
                !preferences.bool(forKey: "editorWrap"), !store.followSameOriginRedirects,
                !preferences.bool(forKey: "followSameOriginRedirects")
            else { throw fail("Approved preview settings") }
            try await ask("Use a bigger font", "setEditorFontSize", value: "17", reject: true)
            try await ask("Use 27 point text", "setEditorFontSize", value: "27", reject: true)
            try await ask("Use 17 point text", "setEditorFontSize", value: "17")
            preferences.set(true, forKey: "editorWrap")
            try apply(stale: true)
            guard preferences.double(forKey: "editorFontSize") == 12 else {
                throw fail("Stale settings approval")
            }
            try await ask("Use 17 point text", "setEditorFontSize", value: "17")
            try apply()
            guard preferences.double(forKey: "editorFontSize") == 17,
                store.workspace.history.isEmpty,
                store.workspace.requests == [request, expected], store.failedSave == nil
            else { throw fail("Final application state") }

            try await ask("Create a request in Archive", "createRequest", target: "Archive")
            guard chat.application?.subject == .collection(archive.id),
                chat.application?.detail.contains("Archive / New request\nGET · No URL") == true
            else { throw fail("Unnamed GET lost its collection or default title") }
            try apply()
            guard let blank = store.selected, blank.collectionID == archive.id,
                blank.name == "New request", blank.method == .GET, blank.url.isEmpty
            else { throw fail("Blank request did not match its review") }
            try await ask(
                "Create a PATCH request in Archive at https://api.example.test/items",
                "createRequest", target: "Archive", method: "PATCH")
            guard let detail = chat.application?.detail,
                detail.contains("Archive / New request 2"),
                detail.contains("PATCH · https://api.example.test/items")
            else { throw fail("Missing method, local URL or unique request name in review") }
            try apply()
            guard let patch = store.selected, patch.name == "New request 2",
                patch.method == .PATCH, patch.collectionID == archive.id,
                patch.url == "https://api.example.test/items",
                store.workspace.requests.contains(blank),
                chat.messages.allSatisfy({ !$0.text.contains("api.example.test") })
            else { throw fail("PATCH draft changed its sibling or disclosed its URL") }
            try await ask(
                "Create a POST request in Restricted", "createRequest", target: "Restricted")
            guard chat.application?.detail.contains("Restricted / New request\nPOST") == true,
                chat.application?.detail.contains("Inherits collection authentication") == true
            else { throw fail("Missing method or inherited authentication warning") }
            try apply()
            guard store.selected?.method == .POST, store.selected?.collectionID == restricted.id,
                store.selected?.authProfileID == profile.id, store.workspace.history.isEmpty
            else { throw fail("Request creation lost its parent or sent traffic") }
            try await ask(
                "Create a request named NEW REQUEST in Archive", "createRequest",
                target: "Archive", value: "NEW REQUEST", reject: true)
            try await ask(
                "Create a request in Archive", "createRequest",
                target: "Archive", value: "Invented", reject: true)
            try await ask(
                "Create a request in Missing", "createRequest", target: "Missing", reject: true)
            try await ask("Create a request in Archive", "createRequest", target: "Archive")
            store.selection = blank.id
            try apply(stale: true)
            try await ask(
                "Create a GET named Metrics in Archive at https://api.example.test/metrics",
                "createRequest", target: "Archive", value: "Metrics")
            guard chat.application?.detail.contains("Archive / Metrics\nGET") == true else {
                throw fail("Named GET lost its collection or method in review")
            }
            try apply()
            guard let createdRequest = store.selected, createdRequest.name == "Metrics",
                createdRequest.url == "https://api.example.test/metrics",
                createdRequest.collectionID == archive.id,
                createdRequest.method == .GET,
                chat.messages.allSatisfy({ !$0.text.contains("api.example.test") })
            else { throw fail("Create GET draft with private address") }
            print("RILL_DRAFT_CHAT_OK named defaults GET POST PATCH parent stale no-traffic")
            try await ask(
                "Set the Metrics timeout to 9 seconds", "setTimeout", target: "Metrics", value: "9")
            try apply()
            try await ask(
                "Expect 204 for Metrics", "setExpectedStatus", target: "Metrics", value: "204")
            try apply()
            guard store.selected?.timeout == 9, store.selected?.expectedStatus == "204" else {
                throw fail("Timeout and response check")
            }
            try await ask(
                "Set the Metrics timeout to 9 seconds", "setTimeout", target: "Metrics",
                value: "90", reject: true)
            let selectedBeforeMock = store.selected
            let listenersBeforeMock = await store.mockSessions.runningIDs()
            try await ask(
                "Create a mock project called Warehouse", "createMockProject", value: "Warehouse")
            try apply()
            guard let warehouse = store.workspace.mockProjects?.last, warehouse.name == "Warehouse",
                warehouse.port == 0, store.workspace.history.isEmpty
            else {
                throw fail("Create mock project")
            }
            try await ask(
                "Create a local mock named Sample on port 4001", "createMockProjectOnPort",
                target: "Sample", value: "4001", followUp: true)
            try apply()
            guard let mock = store.workspace.mockProjects?.last, mock.id != warehouse.id,
                mock.name == "Sample", mock.port == 4001
            else { throw fail("Create a named mock on the requested port") }
            try await ask("Can we open it?", "openLocalMocks", followUp: true)
            guard chat.application?.detail.contains(mock.name) == true,
                !store.showMocks, store.mockProjectToReveal == nil
            else { throw fail("Opening a mock must wait for approval") }
            try apply()
            guard store.showMocks, store.takeInitialMockProjectID() == mock.id,
                store.takeInitialMockProjectID() == warehouse.id
            else { throw fail("Local Mocks should reveal the discussed project once") }
            store.showMocks = false
            store.openAgentChat()
            try await ask(
                "Set Warehouse to port 4002", "setMockPort", target: warehouse.name,
                value: "4002", followUp: true)
            try apply()
            try await ask(
                "Now can we assign it to 4000 port?", "setMockPort", value: "4000",
                followUp: true)
            guard chat.application?.mockProjectID == warehouse.id,
                chat.application?.detail.contains("4002 → 4000") == true
            else { throw fail("Port review lost the mock just changed") }
            try apply()
            guard store.workspace.mockProjects?.map(\.port) == [4000, 4001],
                store.selected == selectedBeforeMock, store.workspace.history.isEmpty,
                await store.mockSessions.runningIDs() == listenersBeforeMock
            else { throw fail("Mock follow-up changed another project, a request or a listener") }
            try await ask(
                "Set \(mock.name) to port 4003", "setMockPort", value: "4003",
                followUp: true, clarify: true)
            try await ask("Set it to port 4003", "setMockPort", value: "4003", clarify: true)
            try await ask(
                "Set Warehouse to port 4004", "setMockPort", target: warehouse.name,
                value: "4004")
            try await ask(
                "Set Missing to port 4003", "setMockPort", target: "Missing",
                value: "4003", followUp: true, clarify: true)
            try await ask(
                "Set it to port 4003", "setMockPort", value: "4003", followUp: true, clarify: true)
            try await ask(
                "Set Warehouse to port 4004", "setMockPort", target: warehouse.name,
                value: "4004")
            store.workspace.mockProjects?[0].port = 4005
            try apply(stale: true)
            print("RILL_MOCK_CHAT_OK create open port follow-up conflict reset stale no-listener")
            // Bind each step to the actual copy, even though both titles are private.
            chat.reset()
            chat.fixtureReply = """
                {"action":"plan","steps":[
                {"action":"application","tool":"duplicateRequest","target":"$current","value":""},
                {"action":"application","tool":"setTimeout","target":"$previous","value":"12"},
                {"action":"workspace","operation":"run","source":"previous","name":"","collection":""}]}
                """
            chat.prompt =
                "Duplicate this request, set the copy’s timeout to 12 seconds, then run it."
            chat.submit(store)
            try await settleChat(chat)
            guard chat.remainingSteps == 2, !chat.canAdvance, chat.plan == nil,
                chat.application?.subject == .request(createdRequest.id)
            else { throw fail("Expected a scoped duplicate review") }
            chat.applyApplicationAction(store)
            guard let duplicate = store.selected, duplicate.id != createdRequest.id,
                chat.canAdvance, duplicate.timeout == 9
            else { throw fail("A new request must be the next subject") }
            chat.advance(in: store)
            try await settleChat(chat)
            guard chat.application?.subject == .request(duplicate.id), store.selected?.timeout == 9
            else { throw fail("Missing review for copy timeout") }
            chat.applyApplicationAction(store)
            guard store.selected?.timeout == 12, chat.canAdvance,
                store.workspace.requests.first(where: { $0.id == createdRequest.id })?.timeout == 9
            else { throw fail("Source request changed") }
            chat.advance(in: store)
            try await settleChat(chat)
            guard chat.plan?.total == 1, !store.running,
                chat.focusedRequest(in: store)?.id == duplicate.id
            else {
                throw fail("Run review did not follow the edited copy")
            }
            chat.withdraw()
            guard !chat.canAdvance, chat.plan == nil, !store.running else {
                throw fail("Run cancellation")
            }
            try await ask(
                "Inspect that collection", "inspectCollection", target: "$current", reject: true)
            try await ask(
                "Open the previous request", "openRequest", target: "$previous", reject: true)
            print("RILL_BOUND_STEPS_OK duplicate timeout reviewed-copy stale-reference no-traffic")
            try await ask("Switch to Staging", "selectEnvironment", target: renamed.name)
            print(
                "RILL_AGENT_APP_ACTIONS_OK environments requests settings stale cancellation no-traffic"
            )
        }
    }
#endif
