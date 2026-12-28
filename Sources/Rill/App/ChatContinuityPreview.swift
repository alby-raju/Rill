#if DEBUG
    import Foundation
    import RillCore
    import RillIntelligence

    extension RillPreview {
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
