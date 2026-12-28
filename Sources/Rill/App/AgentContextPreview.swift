#if DEBUG
    import RillCore
    import SwiftUI

    extension RillPreview {
        static func openAgentSample(in store: WorkbenchStore) {
            openSampleCollection(in: store)
            store.workspace.requests[2].collectionID = store.workspace.collections[0].id
            let payments = RequestCollection(name: "Payments")
            store.workspace.collections.append(payments)
            var invoice = RequestDraft(collectionID: payments.id)
            invoice.name = "Get invoice"
            store.workspace.requests.append(invoice)
            store.workspace.environments = [RillCore.Environment(name: "Staging")]
            store.workspace.selectedEnvironmentID = nil
        }

        /// Opt-in on-device check with four GETs and an extra unfiled request.
        static func verifyAllCollectionsReceipt(_ chat: AgentChat, store: WorkbenchStore)
            async throws
        {
            guard capturing, checkingDeviceChat, AgentSettings.deviceIssue == nil,
                !store.allowsLocalSpaces, preferences !== UserDefaults.standard
            else { throw fail("Requires an isolated Apple Intelligence preview") }
            AgentSettings.shared.provider = .device
            openAgentSample(in: store)
            store.selection = nil
            store.editor = EditorSessionState()
            let server = MockServer()
            defer { Task { await server.stop() } }
            try await connectCollectionFixture(store, server: server, payments: true)
            let saved = store.workspace.requests
            store.workspace.requests.append(RequestDraft())
            chat.prompt = "Run all collections"
            chat.submit(store)
            try await settleChat(chat)
            guard chat.plan?.total == 4, chat.reviewedCollection?.allCollections == true,
                chat.reviewedCollection?.requests == saved, store.editor.openTabs.isEmpty,
                await server.requestCount() == 0
            else { throw fail("Expected all four local requests before approval") }
            chat.approve(store)
            try await settleChat(chat)
            chat.approve(store)
            guard chat.messages.last?.receipt?.passed == 4, chat.plan == nil,
                await server.requestCount() == 4
            else { throw fail("Expected one approved run of all filed requests") }
            print("RILL_ALL_RECEIPT_OK live=true closed-tabs collections=2 approved=4 unfiled=0")
        }

        /// The same workflow runs with synthetic provider output or, explicitly,
        /// Apple Intelligence. No plan with an external destination is approved.
        static func verifyChatContext(_ chat: AgentChat, store: WorkbenchStore, live: Bool)
            async throws
        {
            if live {
                guard AgentSettings.deviceIssue == nil else {
                    throw CocoaError(.featureUnsupported)
                }
                AgentSettings.shared.provider = .device
            }
            openSampleCollection(in: store)
            let group = store.workspace.collections[0]
            let orders = store.workspace.requests[1]
            store.workspace.requests[2].collectionID = group.id
            let other = RequestCollection(name: "Payments")
            store.workspace.collections.append(other)
            var saved = RequestDraft(collectionID: other.id)
            saved.name = "Get invoice"
            saved.url = "https://example.test/invoices"
            store.workspace.requests.append(saved)
            var profile = TLSProfile()
            profile.name = "Sandbox"
            store.workspace.tlsProfiles = [profile]
            store.workspace.selectedEnvironmentID = nil
            func ask(_ text: String, _ fixture: String) async throws {
                chat.reset()
                chat.fixtureReply = live ? nil : fixture
                chat.prompt = text
                chat.submit(store)
                try await settleChat(chat)
                print(
                    "Synthetic agent check", text, "choices", chat.choice?.matches.count ?? 0,
                    "steps", chat.plan?.total ?? 0, "edit", chat.review != nil,
                    "app action", chat.application?.title ?? "none")
                guard !store.running, chat.messages.last?.error != true else {
                    throw fail(
                        "Agent proposal failed for " + text + " · "
                            + (chat.messages.last?.text ?? ""))
                }
            }
            let single = workspaceReply("run", "current", "")
            let unnamed = workspaceReply("run", "collection", "")
            let all = workspaceReply("run", "allCollections", "")
            if !live {
                try await ask("Run the other collection", unnamed)
                guard chat.choice?.matches == [.collection(group.id), .collection(other.id)],
                    chat.plan == nil
                else { throw fail("Missing title selected the open collection") }
            }
            for text in ["lets run the collection", "Can we test all requests in this collection?"]
            {
                try await ask(text, single)
                guard chat.plan?.total == 3, chat.reviewedCollection?.group == group,
                    chat.choice == nil
                else { throw fail("Unexpected active collection") }
            }
            try await ask("Run List orders", workspaceReply("run", "request", orders.name))
            guard chat.plan?.total == 1, chat.focusedRequest(in: store)?.id == orders.id else {
                throw fail("Explicit request lost to open collection")
            }
            try await ask(
                "Run the Payments collection", workspaceReply("run", "collection", other.name))
            guard chat.reviewedCollection?.group == other, chat.plan?.total == 1 else {
                throw fail("Explicit collection lost to active tab")
            }
            store.selection = nil
            store.editor = EditorSessionState()
            try await ask(
                "hey, let's run the Store API collection",
                workspaceReply("run", "collection", group.name))
            guard chat.reviewedCollection?.group == group, chat.plan?.total == 3 else {
                throw fail("Named collection from Home")
            }
            try await ask("Run the collection", unnamed)
            let groups = store.workspace.collections.map { AgentChat.Item.collection($0.id) }
            guard chat.choice?.matches == groups, chat.plan == nil else {
                throw fail("Ambiguous collection must offer a collection picker")
            }
            if !live {
                // The original failure was an invented example title with a partial
                // match on a request. A group reference must never suggest a member.
                try await ask(
                    "lets run the collection", workspaceReply("run", "collection", "Orders"))
                guard chat.choice?.matches == groups, chat.plan == nil else {
                    throw fail("Invented title crossed collection boundary")
                }
            }
            try await ask("run the all the collection together", all)
            guard chat.reviewedCollection?.allCollections == true, chat.plan?.total == 4 else {
                throw fail("Review all collections from Home")
            }
            try await ask(
                "Change List orders to POST",
                #"{"action":"workspace","operation":"edit","source":"request","name":"List orders","collection":"","edit":{"kind":"method","value":"POST"}}"#
            )
            guard chat.review?.updated.id == orders.id, chat.review?.updated.method == .POST,
                store.workspace.requests[1] == orders
            else { throw fail("Named edit review") }
            chat.applyEdit(store)
            guard store.workspace.requests[1].method == .POST,
                store.selection == nil, store.editor.openTabs.isEmpty
            else { throw fail("Closed edit") }
            if !live {
                // Changing focus alone must not replace the discussed request.
                store.selection = saved.id
                chat.fixtureReply =
                    #"{"action":"workspace","operation":"edit","source":"previous","name":"","collection":"","edit":{"kind":"method","value":"PUT"}}"#
                chat.prompt = "Make it a PUT"
                chat.submit(store)
                try await settleChat(chat)
                guard chat.review?.updated.id == orders.id, chat.review?.updated.method == .PUT,
                    store.selected == saved
                else { throw fail("Stale follow-up targeted the new tab") }
                try await ask("Run another request", workspaceReply("run", "request", ""))
                guard chat.choice?.matches.contains(.request(saved.id)) == true, chat.plan == nil
                else { throw fail("Missing title selected the open request") }
                let override = "https://temporary.invalid"
                try await ask(
                    "Explain this request on \(override)", workspaceReply("explain", "current", ""))
                chat.fixtureReply =
                    #"{"action":"application","tool":"setTimeout","target":"$previous","value":"17"}"#
                chat.prompt = "Give it a timeout of 17 seconds"
                chat.submit(store)
                try await settleChat(chat)
                guard chat.application?.subject == .request(saved.id),
                    chat.focusedTarget(in: store)?.address?.origin == override,
                    store.selected == saved, !store.running
                else { throw fail("Pending change lost the discussed server") }
                store.selection = nil
                store.editor = EditorSessionState()
            }
            try await ask(
                "Use the Sandbox TLS profile for List orders",
                #"{"action":"workspace","operation":"edit","source":"request","name":"List orders","collection":"","edit":{"kind":"setTLSProfile","name":"Sandbox"}}"#
            )
            guard chat.review?.updated.tlsProfileID == profile.id,
                store.workspace.requests[1].tlsProfileID == nil
            else { throw fail("TLS edit review") }
            store.workspace.tlsProfiles?[0].name = "Changed"
            chat.applyEdit(store)
            guard chat.messages.last?.error == true, store.workspace.requests[1].tlsProfileID == nil
            else { throw fail("Stale TLS approval") }
            try await ask(
                "Switch to dark mode",
                #"{"action":"application","tool":"setAppearance","target":"","value":"dark"}"#)
            guard let reviewed = chat.application, reviewed.detail.contains("dark") else {
                throw fail("Appearance proposal")
            }
            chat.applyApplicationAction(store)
            guard preferences.string(forKey: "appearance") == "dark",
                (try? reviewed.apply(in: store)) == nil
            else { throw fail("Single-use setting") }
            try await ask(
                "List my collections",
                #"{"action":"application","tool":"listCollections","target":"","value":""}"#)
            guard chat.messages.last?.text.contains(other.name) == true, !chat.locked,
                chat.observations.first?.count == 2
            else {
                throw fail("Local inventory")
            }
            try await ask(
                "Take me to local mocks",
                #"{"action":"application","tool":"openLocalMocks","target":"","value":""}"#)
            guard chat.application?.title == "Open Local Mocks", !store.showMocks else {
                throw fail("Tool handoff without confirmation")
            }
            try await ask(
                "Create a collection called Receipts",
                #"{"action":"application","tool":"createCollection","target":"","value":"Receipts"}"#
            )
            guard chat.application != nil, store.workspace.collections.count == 2 else {
                throw fail("Collection creation review")
            }
            chat.applyApplicationAction(store)
            guard store.workspace.collections.last?.name == "Receipts" else {
                throw fail("Collection creation")
            }
            if !live {
                try await ask(
                    "Rename Receipts to Invoices",
                    #"{"action":"application","tool":"renameCollection","target":"Receipts","value":"Invoices"}"#
                )
                store.workspace.collections[2].name = "Changes"
                chat.applyApplicationAction(store)
                guard chat.messages.last?.error == true,
                    store.workspace.collections[2].name == "Changes"
                else { throw fail("Stale workspace action") }
            }
            if !live {
                let plan =
                    #"{"action":"plan","steps":[{"action":"application","tool":"listCollections","target":"","value":""},{"action":"workspace","operation":"run","source":"allCollections","name":"","collection":""}]}"#
                try await ask("List my collections, then run all collections", plan)
                guard chat.application == nil, chat.remainingSteps == 1, chat.canAdvance,
                    chat.observations.first?.tool == "listCollections"
                else {
                    throw fail("Read did not pause before the next review")
                }
                guard chat.canAdvance, chat.plan == nil, !store.running else {
                    throw fail("Review boundary")
                }
                chat.advance(in: store)
                try await settleChat(chat)
                guard chat.plan?.total == 4, !store.running else { throw fail("Ordered proposal") }
                chat.withdraw()
                guard chat.plan == nil, !chat.canAdvance else { throw fail("Stopped sequence") }
                try await ask("List my collections, then run all collections", plan)
                store.workspace.requests[0].name = "Changed between steps"
                chat.advance(in: store)
                try await settleChat(chat)
                guard chat.plan == nil, chat.messages.last?.error == true else {
                    throw fail("Stale sequence")
                }
                let scoped =
                    #"{"action":"plan","steps":[{"action":"application","tool":"inspectCollection","target":"Payments","value":""},{"action":"application","tool":"openCollection","target":"$previous","value":""}]}"#
                try await ask("Inspect Payments then open it", scoped)
                guard chat.canAdvance, chat.focusedTarget(in: store)?.item == .collection(other.id)
                else { throw fail("Read did not bind the original collection") }
                chat.prompt = "What is in this workspace?"
                chat.fixtureReply =
                    #"{"action":"application","tool":"listCollections","target":"","value":""}"#
                chat.submit(store)
                try await settleChat(chat)
                chat.advance(in: store)
                try await settleChat(chat)
                guard !chat.canAdvance, chat.application == nil, chat.messages.last?.error == true
                else { throw fail("A read redirected the previous step's subject") }
                print("RILL_PLAN_OK ordered review stop stale subject no-traffic")
                try await verifyNativeReceipt(chat, store: store)
            }
            try await ask("Run all collections", all)
            guard chat.plan?.total == 4, chat.reviewedCollection?.allCollections == true,
                !store.running, store.editor.openTabs.isEmpty
            else { throw fail("All collection review") }
            print(
                "RILL_AGENT_CONTEXT_OK live=\(live) tools=\(AgentApplication.capabilities.count) scope edits TLS settings inventory stale no-traffic"
            )
        }

        /// Replay only the model proposal. Receipts go through the same publication
        /// and lookup path as an exchange completed outside the chat window.
        private static func verifyNativeReceipt(_ chat: AgentChat, store: WorkbenchStore)
            async throws
        {
            let workspace = store.workspace
            let revision = store.syncGeneration
            let request = workspace.requests[1]
            let failed = response(for: request, state: "response-failed")
            let other = response(for: workspace.requests[0], state: "response-passed")
            let selection = store.selection
            let editor = store.editor
            defer {
                chat.reset()
                store.selection = selection
                store.editor = editor
            }
            store.selection = request.id
            let open = store.editor
            func query(
                _ message: String = "How did the current request do?", source: String = "current"
            ) async throws -> String {
                chat.fixtureReply = workspaceReply("results", source, "")
                chat.prompt = message
                chat.submit(store)
                try await settleChat(chat)
                guard let answer = chat.messages.last, !answer.fromUser, !answer.error,
                    answer.receipt == nil, !chat.locked, !store.running,
                    store.workspace == workspace,
                    store.selection == request.id, store.editor == open,
                    store.syncGeneration == revision
                else { throw fail("Native result lookup must be read-only") }
                return answer.text
            }
            chat.reset()
            chat.recordNative(failed, revision: revision)
            chat.recordNative(other, revision: revision)
            let answer = try await query()
            guard answer.contains(request.name), answer.contains("workbench"),
                answer.contains("HTTP 200"), answer.contains("1 of 1 checks failed")
            else { throw fail("Lost the matching native response behind another request") }

            chat.reset()
            chat.recordNative(failed, revision: revision)
            guard
                try await query("What happened on my previous run?", source: "previous").contains(
                    "1 of 1 checks failed")
            else {
                throw fail("Could not retrieve the sole Workbench receipt before any chat run")
            }
            let missing = "I don’t have a completed run"
            chat.reset()
            guard try await query().hasPrefix(missing) else {
                throw fail("Native response escaped its conversation")
            }
            chat.reset()
            chat.recordNative(other, revision: revision)
            guard try await query().hasPrefix(missing) else {
                throw fail("Native response from another request was substituted")
            }
            chat.reset()
            chat.recordNative(failed, revision: UUID())
            guard try await query().hasPrefix(missing) else {
                throw fail("Native response from an earlier workspace revision was substituted")
            }
            chat.reset()
            chat.recordNative(failed, revision: revision)
            guard try await query("What happened on https://other.invalid").hasPrefix(missing)
            else { throw fail("Native response was reused for an overridden server") }
            print("RILL_NATIVE_RECEIPT_OK current thread request revision origin no-traffic")
        }
    }
#endif
