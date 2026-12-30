#if DEBUG
    import Foundation
    import RillCore
    import RillIntelligence

    extension RillPreview {
        static func verifyCreationChat(_ chat: AgentChat, store: WorkbenchStore, live: Bool)
            async throws
        {
            guard capturing, checkingDeviceChat == live, !checkingProviderChat,
                !InstallationCheck.enabled, preferences !== UserDefaults.standard,
                store.agentChat === chat, chat.library.temporary, !store.allowsLocalSpaces,
                !store.running, store.canEdit, !live || AgentSettings.shared.provider == .device
            else { throw fail("Creation check requires an isolated preview") }
            defer { chat.fixtureReply = nil }
            chat.library.setSaving(false)
            chat.reset()
            var selected = RequestDraft()
            selected.name = "Local health check"
            selected.url = "https://example.invalid/health"
            let archive = RequestCollection(name: "Archive")
            selected.collectionID = archive.id
            var workspace = Workspace()
            workspace.collections = [archive]
            workspace.requests = [selected]
            store.selection = nil
            store.editor = EditorSessionState()
            store.workspace = workspace
            store.selection = selected.id
            store.agentChatExpanded = true

            func submit(_ id: String, _ text: String, _ wire: String) async throws {
                let before = store.workspace
                let selection = store.selection
                chat.fixtureReply = live ? nil : wire
                chat.prompt = text
                chat.submit(store)
                try await settleChat(chat)
                let result = chat.diagnostic
                print(
                    "RILL_CREATION", id, result?.decision?.rawValue ?? "-",
                    chat.evaluationTool ?? "-", result?.phase.rawValue ?? "-",
                    result?.failure?.rawValue ?? "-", result?.calls ?? 0)
                guard store.workspace == before, store.selection == selection, !store.running,
                    chat.plan == nil, chat.review == nil, chat.choice == nil,
                    chat.remainingSteps == 0, result?.phase == .completed,
                    chat.messages.last?.error == false
                else { throw fail("Unexpected action at " + id) }
            }
            func draft(
                _ id: String, _ text: String, _ name: String, _ method: HTTPMethod = .GET,
                parent: String = ""
            ) async throws {
                try await submit(
                    id, text,
                    #"{"action":"application","tool":"createRequest","target":"\#(parent)","value":"\#(name)"}"#
                )
                let title = name.isEmpty ? "New request" : name
                guard let review = chat.application, review.createsRequest,
                    chat.evaluationTool == "createRequest",
                    review.detail.contains((parent.isEmpty ? "Unfiled" : parent) + " / " + title),
                    review.detail.contains(method.rawValue + " · No URL")
                else {
                    throw fail(
                        "Missing draft detail at " + id
                            + " (name=\(chat.application?.detail.contains(title) == true), method=\(chat.application?.detail.contains(method.rawValue) == true))"
                    )
                }
            }

            if !live {
                let original = store.workspace
                chat.fixtureReply =
                    #"{"action":"answer","message":"New GET request created with name 'alby'."}"#
                let originalPrompt = "create a new GET request with name alby"
                chat.prompt = originalPrompt
                chat.submit(store)
                try await settleChat(chat)
                guard store.workspace == original, chat.application == nil, !store.running,
                    chat.messages.last?.error == true, chat.prompt == originalPrompt,
                    !chat.messages.contains(where: { $0.text.contains("request created") })
                else { throw fail("Generated text appeared as an action receipt") }
                chat.reset()
            }
            try await draft("named", "create a new GET request with name alby", "alby")
            let review = chat.reviewID
            try await submit("confirmation", "yes", #"{"action":"reviewPending"}"#)
            if !live {
                try await submit(
                    "repeated-tool", "yes please",
                    #"{"action":"application","tool":"createRequest","target":"","value":""}"#)
                // Even if a provider mistakes “it” for the open health check,
                // keep the unapplied draft and never prepare a send on that tab.
                try await submit(
                    "premature-test", "Can we test the new one?",
                    #"{"action":"workspace","operation":"run","source":"current","name":"","collection":""}"#
                )
            }
            guard chat.reviewID == review, chat.application?.createsRequest == true,
                chat.messages.last?.text.contains("Apply change") == true
            else {
                throw fail("Lost the original review on confirmation")
            }
            chat.applyApplicationAction(store, reviewing: review)
            chat.applyApplicationAction(store, reviewing: review)
            guard store.workspace.requests.count == 2, store.selected?.name == "alby",
                store.selected?.method == .GET, store.selected?.url.isEmpty == true,
                store.workspace.requests.first == selected, store.workspace.history.isEmpty
            else { throw fail("Incorrect approved draft or duplicate application") }
            chat.reset()
            try await draft("unnamed", "can u create a new request", "")
            chat.reset()
            try await draft("unnamed-verb", "create a new GET request", "")
            chat.reset()
            try await draft(
                "parent", "Add a POST request named Invoice to the Archive collection",
                "Invoice", .POST, parent: archive.name)
            chat.reset()
            try await submit(
                "collection", "Make a new collection called Orders",
                #"{"action":"application","tool":"createCollection","target":"","value":"Orders"}"#)
            guard chat.evaluationTool == "createCollection", chat.application?.detail == "Orders"
            else { throw fail("Collection review") }
            chat.reset()
            try await submit(
                "environment", "Create an environment named Sandbox",
                #"{"action":"application","tool":"createEnvironment","target":"","value":"Sandbox"}"#
            )
            guard chat.evaluationTool == "createEnvironment",
                chat.application?.detail.contains("Sandbox") == true
            else { throw fail("Environment review") }
            chat.reset()
            try await submit(
                "directions", "How do I create a GET request?",
                #"{"action":"help","topic":"workspace"}"#)
            guard chat.application == nil, chat.messages.last?.guide != nil else {
                throw fail("Expected guidance for a how-to question")
            }
            chat.reset()
            store.selection = selected.id
            // Reproduce a change of subject with the previous offer still visible
            // and an unrelated saved GET selected in the workbench.
            chat.fixtureReply =
                #"{"action":"application","tool":"createMockProject","target":"","value":"Example"}"#
            chat.prompt = "Create a local mock project called Example"
            chat.submit(store)
            try await settleChat(chat)
            guard let mock = chat.application?.mockProjectID else {
                throw fail("Expected mock setup")
            }
            chat.applyApplicationAction(store)
            guard store.workspace.mockProjects?.last?.id == mock,
                chat.messages.last?.text.contains("Local Mocks") == true
            else { throw fail("Missing panel offer") }
            try await draft(
                "new-topic", "Create a new GET request named Alby Example", "Alby Example")
            guard !store.showMocks, await store.mockSessions.runningIDs().isEmpty
            else { throw fail("A new task used the old panel offer") }
            print("RILL_CREATION_OK live=\(live) reviewed-once no-traffic")
        }

        /// Use an unrelated selected GET and a second mock so neither tab focus nor a
        /// first-item fallback can stand in for the project just created in this chat.
        static func verifyMockDiscussion(_ chat: AgentChat, store: WorkbenchStore, live: Bool)
            async throws
        {
            guard capturing, checkingDeviceChat == live, !checkingProviderChat,
                !InstallationCheck.enabled, preferences !== UserDefaults.standard,
                !store.allowsLocalSpaces, store.agentChat === chat, chat.library.temporary,
                !store.running, store.canEdit, !live || AgentSettings.shared.provider == .device,
                await store.mockSessions.runningIDs().isEmpty
            else { throw fail("Mock discussion requires an isolated preview") }
            defer { chat.fixtureReply = nil }
            chat.library.setSaving(false)
            chat.reset()
            var request = RequestDraft()
            request.name = "Local health check"
            request.url = "https://example.invalid/health"
            let other = MockProject(name: "Warehouse")
            var workspace = Workspace()
            workspace.requests = [request]
            workspace.mockProjects = [other]
            store.selection = nil
            store.editor = EditorSessionState()
            store.workspace = workspace
            store.selection = request.id
            store.agentChatExpanded = true

            // Seed only the offer itself for the device check. The follow-up must be
            // interpreted by the selected model. Log only host-owned identifiers.
            func ask(
                _ step: String, _ message: String, _ reply: String,
                review: String? = nil, seed: Bool = false, stale: Bool = false
            ) async throws {
                let before = store.workspace
                let thread = chat.evaluationThread
                chat.fixtureReply = live && !seed ? nil : reply
                chat.prompt = message
                chat.submit(store)
                try await settleChat(chat)
                let result = chat.diagnostic
                print(
                    "RILL_MOCK_DISCUSSION", step, chat.fixtureReply == nil ? "device" : "fixture",
                    result?.decision?.rawValue ?? "-", chat.evaluationTool ?? "-",
                    result?.phase.rawValue ?? "-", result?.failure?.rawValue ?? "-",
                    result?.calls ?? 0, result?.inputBytes ?? 0, chat.awaitingName?.rawValue ?? "-")
                let expectedResult =
                    stale
                    ? result?.failure == .response && chat.messages.last?.error == true
                    : result?.phase == .completed && chat.messages.last?.error == false
                guard chat.evaluationThread == thread, store.workspace == before,
                    store.selected == request, !store.running, !store.showMocks,
                    await store.mockSessions.runningIDs().isEmpty, chat.plan == nil,
                    chat.review == nil, chat.choice == nil, chat.remainingSteps == 0,
                    chat.evaluationTool == review, (chat.application != nil) == (review != nil),
                    expectedResult
                else { throw fail("Unexpected mock proposal at " + step) }
            }

            try await ask(
                "create", "create a local mock project sample mock",
                #"{"action":"application","tool":"createMockProject","target":"","value":"sample mock"}"#,
                review: "createMockProject")
            guard let id = chat.application?.mockProjectID,
                chat.application?.detail.contains("sample mock") == true
            else { throw fail("Missing name in mock review") }
            chat.applyApplicationAction(store)
            guard var project = store.workspace.mockProjects?.last, project.id == id,
                project.name == "sample mock", project.port == 0
            else { throw fail("Reviewed project was not created") }
            try await ask(
                "configure", "can we configure it to use port 4000",
                #"{"action":"application","tool":"setMockPort","target":"","value":"4000"}"#,
                review: "setMockPort")
            guard chat.application?.mockProjectID == id,
                chat.application?.detail.contains("4000") == true
            else { throw fail("Port review lost the discussed project") }
            chat.applyApplicationAction(store)
            project.port = 4000
            guard store.workspace.mockProjects == [other, project] else {
                throw fail("Wrong project or port changed")
            }
            guard chat.messages.last?.text.contains("open Local Mocks?") == true else {
                throw fail("Missing follow-up after saving the port")
            }
            try await ask(
                "open-discussed", "can we open that?", #"{"action":"acceptOffer"}"#,
                review: "openLocalMocks")
            guard chat.application?.detail.contains(project.name) == true else {
                throw fail("Navigation forgot the project after a port change")
            }
            chat.reset()
            try await ask(
                "create-on-port", "Create a local mock at 4000 port",
                #"{"action":"application","tool":"createMockProjectOnPort","target":"","value":"4000"}"#,
                review: "createMockProjectOnPort")
            let newID = chat.application?.mockProjectID
            chat.applyApplicationAction(store)
            guard let created = store.workspace.mockProjects?.last, created.id == newID,
                created.name == MockProject().name, created.port == 4000,
                store.workspace.mockProjects == [other, project, created]
            else { throw fail("Creating an unnamed project lost its port") }
            try await ask(
                "decline", "No thanks, leave it closed.",
                #"{"action":"answer","purpose":"advice","message":"Okay."}"#)
            guard chat.diagnostic?.decision == .conversation else {
                throw fail("Expected no review on a refusal")
            }

            chat.reset()
            try await ask(
                "unnamed", "can u create a new mock project",
                #"{"action":"application","tool":"createMockProject","target":"","value":""}"#,
                review: "createMockProject")
            let latest = chat.application?.mockProjectID
            chat.applyApplicationAction(store)
            guard store.workspace.mockProjects?.last?.id == latest else {
                throw fail("Expected a separate project")
            }
            try await ask(
                "assign", "now can we assign it to 4000 port?",
                #"{"action":"application","tool":"setMockPort","target":"","value":"4000"}"#,
                review: "setMockPort")
            guard chat.application?.mockProjectID == latest else {
                throw fail("The last created mock should be the subject")
            }
            chat.applyApplicationAction(store)
            try await ask(
                "redirect", "can we configure sample mock project to use port 4001",
                #"{"action":"application","tool":"setMockPort","target":"sample mock","value":"4001"}"#,
                review: "setMockPort")
            guard chat.application?.mockProjectID == id else {
                throw fail("A named project should take precedence over the last one")
            }
            chat.applyApplicationAction(store)
            chat.reset()
            try await ask(
                "named", "can we configure sample mock project to use port 4000",
                #"{"action":"application","tool":"setMockPort","target":"sample mock","value":"4000"}"#,
                review: "setMockPort")
            guard chat.application?.mockProjectID == id else {
                throw fail("Expected the explicitly named project even without chat history")
            }

            chat.reset()
            let accept = #"{"action":"acceptOffer"}"#
            try await ask(
                "offer-create", "Can we create a local mock called haha?",
                #"{"action":"offer","tool":"createMockProject","target":"","value":"haha"}"#,
                seed: true)
            try await ask("accept-create", "yes please", accept, review: "createMockProject")
            guard chat.application?.detail.contains("haha") == true else {
                throw fail("Accepted creation lost the original user-supplied name")
            }
            chat.reset()
            let offer = #"{"action":"offer","tool":"openLocalMocks","target":"","value":""}"#
            let prompt = "Where can I change the local mock settings?"
            if !live {
                try await ask("offer-before-reset", prompt, offer, seed: true)
                chat.reset()
                try await ask("expired-offer", "yes", accept, stale: true)
                chat.reset()
            }
            try await ask("offer-panel", prompt, offer, seed: true)
            try await ask("accept-panel", "can u open it then", accept, review: "openLocalMocks")
            guard chat.application?.title == "Open Local Mocks",
                store.workspace.history.isEmpty, store.workspace.requests == [request]
            else { throw fail("Expected a navigation review without traffic") }
            print("RILL_MOCK_DISCUSSION_OK live=\(live) history-paused port offers no-traffic")
        }

        /// Observed regression. One conversation and no intervening resets, tab selection
        /// or provider overrides. Neither chat nor this fixture can confirm a deletion.
        static func verifyCollectionDiscussion(_ chat: AgentChat, store: WorkbenchStore)
            async throws
        {
            guard checkingDeviceChat, !store.allowsLocalSpaces, chat.library.temporary,
                !InstallationCheck.enabled, chat.fixtureReply == nil
            else { throw fail("Expected an isolated chat") }
            chat.library.setSaving(false)
            store.selection = nil
            store.editor = EditorSessionState()
            store.focusedCollectionID = nil
            var workspace = Workspace()
            let group = RequestCollection(name: "aha")
            var request = RequestDraft(collectionID: group.id)
            request.name = "Local health check"
            request.url = "https://example.invalid/health"
            workspace.collections = [group]
            workspace.requests = [request]
            store.workspace = workspace
            chat.reset()
            store.agentChatExpanded = true
            var failures = [Int]()
            let turns = [
                "Hey", "Do we have any collections?", "does the collection have any api's?",
                "can we delete the collection?", "delete the collection aha",
            ]
            for (step, message) in turns.enumerated() {
                chat.prompt = message
                chat.submit(store)
                try await settleChat(chat)
                let reply = chat.messages.last
                let success: Bool
                switch step {
                case 0:
                    success =
                        reply?.fromUser == false && !chat.locked && chat.observations.isEmpty
                        && chat.diagnostic?.decision == .conversation && reply?.error != true
                case 1:
                    success =
                        !chat.locked && reply?.text.contains(group.name) == true
                        && chat.focusedTarget(in: store)?.item == .collection(group.id)
                case 2:
                    success =
                        !chat.locked && reply?.text.contains(request.name) == true
                        && reply?.text.contains("GET") == true
                        && chat.focusedTarget(in: store)?.item == .collection(group.id)
                default:
                    success =
                        chat.application?.requiresNativeConfirmation == true
                        && chat.application?.subject == .collection(group.id)
                        && chat.application?.detail.contains("1 request") == true
                }
                print(
                    "RILL_DISCUSSION", step, success, chat.observations.map(\.tool),
                    chat.application != nil, chat.choice != nil,
                    chat.diagnostic?.failure?.rawValue ?? "-", chat.diagnostic?.inputBytes ?? 0)
                guard store.workspace == workspace, store.deletion == nil, !store.running else {
                    throw fail("Changed workspace or triggered an unapproved action")
                }
                if !success || reply?.error == true || chat.plan != nil || chat.choice != nil
                    || chat.review != nil
                {
                    failures.append(step)
                }
            }
            guard failures.isEmpty,
                chat.messages.contains(where: { $0.text.contains(request.name) }),
                !zip(chat.messages, chat.messages.dropFirst()).contains(where: {
                    $0.fromUser && $1.fromUser
                })
            else { throw fail("Conversation regression at steps " + String(describing: failures)) }
            print("RILL_DISCUSSION_OK history-paused steps=5 no-traffic no-changes")
        }
    }
#endif
