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

        /// Exercise the real chat review flow with synthetic model replies in a disposable store.
        static func verifyApplicationActions(_ chat: AgentChat, store: WorkbenchStore) async throws
        {
            guard capturing, !checkingDeviceChat, !InstallationCheck.enabled,
                preferences !== UserDefaults.standard, !store.allowsLocalSpaces,
                store.agentChat === chat, store.canEdit, !store.running
            else { throw fail("Application checks require an isolated preview") }
            defer { chat.fixtureReply = nil }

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
                reject: Bool = false, attachment: URL? = nil
            ) async throws {
                chat.reset()
                if let attachment {
                    chat.attach([attachment])
                    try await settleChat(chat)
                    guard chat.attachments.collection != nil else { throw fail("Attachment") }
                }
                let before = ApplicationState(store)
                let reply = [
                    "action": "application", "tool": tool, "target": target, "value": value,
                ]
                chat.fixtureReply = String(
                    decoding: try JSONEncoder().encode(reply), as: UTF8.self)
                chat.prompt = text
                chat.submit(store)
                try await settleChat(chat)
                guard ApplicationState(store) == before, !store.running, chat.plan == nil,
                    chat.choice == nil, chat.review == nil
                else { throw fail("Unapproved change while proposing " + tool) }
                if reject {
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
            guard let summary = chat.application, summary.detail.contains("1 enabled") else {
                throw fail("Environment summary")
            }
            try apply()
            guard (try? summary.apply(in: store)) == nil else { throw fail("Reused approval") }
            try await ask("Create an environment called Test", "createEnvironment", value: "Test")
            try apply()
            guard store.workspace.environments.count == 2,
                let created = store.workspace.environments.last, created.name == "Test",
                created.isLocalOnly == true, created.parentID == defaults.id,
                store.workspace.selectedEnvironmentID == defaults.id
            else { throw fail("New local environment changed the active environment") }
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
            try apply()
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
            try await ask(
                "Create a GET named Metrics in Archive at https://api.example.test/metrics",
                "createRequest", target: "Archive", value: "Metrics")
            try apply()
            guard let createdRequest = store.selected, createdRequest.name == "Metrics",
                createdRequest.url == "https://api.example.test/metrics",
                createdRequest.collectionID == archive.id,
                createdRequest.method == .GET,
                chat.messages.allSatisfy({ !$0.text.contains("api.example.test") })
            else { throw fail("Create GET draft with private address") }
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
            try await ask(
                "Create a mock project called Warehouse", "createMockProject", value: "Warehouse")
            try apply()
            guard store.workspace.mockProjects?.last?.name == "Warehouse",
                store.workspace.history.isEmpty
            else {
                throw fail("Create mock project")
            }
            try await ask("Switch to Staging", "selectEnvironment", target: renamed.name)
            print(
                "RILL_AGENT_APP_ACTIONS_OK environments requests settings stale cancellation no-traffic"
            )
        }
    }
#endif
