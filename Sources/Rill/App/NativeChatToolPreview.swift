#if DEBUG
    import Foundation
    import RillCore
    import RillIntelligence

    extension RillPreview {
        /// The fixture has no live window, provider, workspace or network destination.
        /// Exercise the same typed proposal decoder and native handlers as the chat.
        static func verifyNativeChatTools() throws {
            func failure(_ step: String) -> Error {
                NSError(
                    domain: "Native chat tool fixture", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: step])
            }
            guard capturing else { throw failure("Requires isolated preview") }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
                UUID().uuidString)
            let store = WorkbenchStore(
                preview: "empty", storageDirectory: directory, preferences: preferences)
            defer { if !store.closing { store.leaveWorkspace() } }
            guard !store.allowsLocalSpaces, store.agentChat.library.temporary else {
                throw failure("Persistent store")
            }
            let group = RequestCollection(name: "PrivateGroup")
            var draft = RequestDraft(collectionID: group.id)
            draft.name = "PrivateRequest"
            draft.method = .PATCH
            draft.body = "hidden-payload"
            draft.headers = [Field(name: "PrivateHeader", value: "hidden-header")]
            draft.credential = "hidden-password"
            var environment = RillCore.Environment(name: "PrivateEnvironment")
            environment.variables = [Field(name: "PrivateSlot", value: "hidden-variable")]
            store.workspace.collections = [group]
            store.workspace.requests = [draft]
            store.workspace.environments = [environment]
            store.workspace.selectedEnvironmentID = environment.id
            let capabilities = AgentApplication.capabilities
            func call(_ tool: String, _ target: String = "") throws -> AgentToolCall {
                let message =
                    target.isEmpty || target.hasPrefix("$") ? "Review it" : "Review " + target
                let turn = try AgentConversation(message: message, capabilities: capabilities)
                let object = ["action": "application", "tool": tool, "target": target, "value": ""]
                let reply = String(decoding: try JSONEncoder().encode(object), as: UTF8.self)
                guard case .application(let decoded) = try turn.interpret(reply) else {
                    throw failure("Invalid proposal " + tool)
                }
                return decoded
            }
            func read(
                _ tool: String, _ target: String = "", previous: AgentApplication.Subject? = nil
            )
                throws -> AgentApplication.Observation
            {
                guard
                    let observation = try AgentApplication.observe(
                        call(tool, target), in: store, previous: previous)
                else {
                    throw failure("Missing read handler " + tool)
                }
                let wire = String(
                    decoding: try JSONEncoder().encode(observation.result), as: UTF8.self)
                guard !observation.display.contains("hidden-"), !wire.contains("Private"),
                    !wire.contains("PATCH"), !wire.contains("hidden-"),
                    !wire.contains(group.id.uuidString), !wire.contains(draft.id.uuidString)
                else { throw failure("Disclosure " + tool) }
                return observation
            }
            let targets = [
                "inspectRequest": draft.name, "inspectEnvironment": environment.name,
                "inspectCollection": group.name,
            ]
            let revision = store.syncGeneration
            let editor = store.editor
            for capability in capabilities where capability.effect == .inspect {
                let observation = try read(capability.id, targets[capability.id] ?? "")
                guard !observation.needsClarification, observation.result.tool == capability.id,
                    !observation.display.isEmpty
                else { throw failure("Unexpected clarification " + capability.id) }
            }
            let sole = try read("listCollections")
            let members = try read("listRequests", "$previous", previous: sole.subject)
            guard sole.subject == .collection(group.id), sole.result.count == 1,
                members.subject == sole.subject, members.result.count == 1,
                members.display.contains("PATCH"), members.display.contains(draft.name),
                try read("listRequests").subject == .request(draft.id),
                try read("inspectRequest", "$previous", previous: sole.subject).needsClarification,
                try read("inspectCollection", "$previous", previous: .collection(UUID()))
                    .needsClarification,
                store.syncGeneration == revision, store.editor == editor, store.selection == nil,
                !store.running, store.deletion == nil
            else { throw failure("Read identity or side effect") }

            func deletion(_ target: String) throws -> AgentApplication {
                let proposed = try call("reviewDeleteCollection", target)
                guard try AgentApplication.observe(proposed, in: store) == nil else {
                    throw failure("Deletion treated as a read")
                }
                return try AgentApplication(proposed, in: store)
            }
            func requireQuestion(_ target: String) throws {
                do {
                    _ = try deletion(target)
                    throw failure("Unresolved deletion accepted")
                } catch let issue as AgentApplication.Clarification {
                    guard !issue.question.isEmpty else { throw failure("Missing clarification") }
                }
            }
            try requireQuestion("")
            try requireQuestion("$previous")
            try requireQuestion("Missing")
            store.workspace.collections.append(RequestCollection(name: group.name))
            try requireQuestion(group.name)
            guard try read("listCollections").subject == nil,
                try read("inspectCollection", group.name).needsClarification,
                store.deletion == nil
            else { throw failure("Ambiguous collection picked") }
            store.workspace.collections.removeLast()
            let stale = try deletion(group.name)
            store.workspace.collections[0].name = "Different"
            guard (try? stale.apply(in: store)) == nil, store.deletion == nil else {
                throw failure("Stale handoff")
            }
            store.openCollectionTab(group.id)
            let review = try deletion("$current")
            let before = store.syncGeneration
            guard review.subject == .collection(group.id), review.requiresNativeConfirmation,
                store.deletion == nil
            else { throw failure("Review must precede confirmation") }
            _ = try review.apply(in: store)
            guard let sheet = store.deletion, sheet.collectionID == group.id,
                sheet.generation == before, sheet.requestIDs == [draft.id],
                store.syncGeneration == before, (try? review.apply(in: store)) == nil
            else { throw failure("Native confirmation identity") }
            store.workspace.requests[0].name = "Changed"
            store.confirmDeletion(sheet)
            guard store.workspace.collections.count == 1, store.workspace.requests.count == 1 else {
                throw failure("Stale confirmation changed membership")
            }
            store.deletion = nil
            let peer = WorkbenchStore(
                preview: "empty", storageDirectory: directory, preferences: preferences)
            defer { peer.leaveWorkspace() }
            try peer.editor.update(draft, savedIn: store.workspace)
            guard (try? deletion("$current")) == nil, store.deletion == nil else {
                throw failure("Unprotected draft in another window")
            }
            peer.editor.discard(draft.id)
            _ = try deletion("$current").apply(in: store)
            guard let interrupted = store.deletion else { throw failure("Missing sheet") }
            let replacement = WorkbenchStore(preview: "empty", preferences: preferences)
            defer { replacement.leaveWorkspace() }
            replacement.workspace = store.workspace
            let nextRevision = replacement.syncGeneration
            store.leaveWorkspace()
            store.confirmDeletion(interrupted)
            replacement.confirmDeletion(interrupted)
            guard store.deletion == nil, store.workspace.collections.count == 1,
                replacement.workspace.collections.count == 1,
                replacement.syncGeneration == nextRevision
            else { throw failure("Confirmation crossed a workspace switch") }
            print(
                "RILL_NATIVE_CHAT_TOOLS_OK read privacy identity clarification approval stale drafts switch"
            )
        }
    }
#endif
