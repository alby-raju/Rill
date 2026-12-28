#if DEBUG
    import AppKit
    import RillCore
    import RillIntelligence
    import RillProviders

    // Expected actions, cohort labels and scoring live outside this executable. Only synthetic
    // user turns and a starting selection enter the harness. It has no approval or send path.
    extension RillPreview {
        private struct EvaluationSession: Decodable {
            enum Scene: String, Decodable { case request, collection, home, evidence }
            let scene: Scene
            let messages: [String]
        }

        private struct EvaluationRow: Encodable {
            let session, turn, calls, bytes, milliseconds, remaining: Int
            let outcome, decision, phase, failure: String
            let trafficReview, changeReview: Bool
            let observations: [ToolObservation]
            let valueSpan: [Int]?
        }

        static func verifyConversationEvaluation(in window: NSWindow, store: WorkbenchStore)
            async throws
        {
            let args = CommandLine.arguments
            guard capturing, checkingDeviceChat, !InstallationCheck.enabled,
                let flag = args.firstIndex(of: "--ui-evaluation"), args.indices.contains(flag + 1),
                !store.allowsLocalSpaces, store.agentChat.library.temporary,
                preferences !== UserDefaults.standard, store.canEdit, !store.running,
                AgentSettings.shared.provider == .device, AgentSettings.deviceIssue == nil,
                AgentSettings.shared.isConfigured, store.agentChat.fixtureReply == nil
            else { throw fail("Requires an isolated evaluation with on-device inference.") }
            let input = URL(fileURLWithPath: args[flag + 1])
            let data = try BoundedFileInput.read(input, limit: 256 * 1024)
            let sessions = try JSONDecoder().decode([EvaluationSession].self, from: data)
            guard (1...330).contains(sessions.count),
                sessions.allSatisfy({ session in
                    (1...4).contains(session.messages.count)
                        && session.messages.allSatisfy { (1...512).contains($0.utf8.count) }
                })
            else { throw fail("Invalid evaluation data.") }

            let chat = store.agentChat
            chat.library.setSaving(false)
            // Never open an interactive review or expose an utterance in a snapshot.
            store.closeAgentChat()
            defer { chat.reset() }
            for (index, session) in sessions.enumerated() {
                chat.reset()
                try startEvaluationSession(session.scene, store: store)
                let workspace = store.workspace
                let editor = store.editor
                let selection = store.selection
                let thread = chat.evaluationThread
                for (number, message) in session.messages.enumerated() {
                    guard AgentSettings.shared.provider == .device, chat.fixtureReply == nil,
                        !chat.busy, !chat.attaching, chat.disclosure == nil
                    else {
                        throw fail("Evaluation lost its isolated state.")
                    }
                    let previous = chat.messages.last?.id
                    chat.prompt = message
                    chat.submit(store)
                    try await settleChat(chat)
                    guard !store.running, chat.disclosure == nil, !store.agentChatVisible,
                        store.agentChat === chat, chat.evaluationThread == thread,
                        store.workspace == workspace, store.editor == editor,
                        store.selection == selection, chat.messages.last?.id != previous,
                        chat.messages.allSatisfy({ $0.receipt == nil }),
                        let stats = chat.diagnostic
                    else {
                        throw fail("Unexpected state or missing observation in evaluation.")
                    }
                    let row = EvaluationRow(
                        session: index, turn: number, calls: stats.calls, bytes: stats.inputBytes,
                        milliseconds: stats.elapsedMilliseconds, remaining: chat.remainingSteps,
                        outcome: evaluationOutcome(chat, store: store),
                        decision: stats.decision?.rawValue ?? "",
                        phase: stats.phase.rawValue, failure: stats.failure?.rawValue ?? "",
                        trafficReview: chat.plan != nil,
                        changeReview: chat.review != nil || chat.application != nil,
                        observations: chat.observations,
                        valueSpan: evaluationValueSpan(chat, in: message))
                    var line = Data("RILL_EVAL_1 ".utf8)
                    line.append(try JSONEncoder().encode(row))
                    line.append(10)
                    try FileHandle.standardOutput.write(contentsOf: line)
                }
            }
            print("RILL_EVALUATION_OK")
        }

        private static func startEvaluationSession(
            _ scene: EvaluationSession.Scene, store: WorkbenchStore
        ) throws {
            store.selection = nil
            store.editor = EditorSessionState()
            store.focusedCollectionID = nil
            store.response = nil
            var workspace = Workspace()
            let first = RequestCollection(name: "Harbour")
            let second = RequestCollection(name: "Canal")
            workspace.collections = [first, second]
            for (index, name) in [
                "Dock times", "Tide level", "Ferry fares", "Tide level", "Unfiled map",
            ].enumerated() {
                var draft = RequestDraft()
                draft.collectionID = index < 4 ? workspace.collections[index / 2].id : nil
                draft.name = name
                draft.method = .GET
                draft.url = "https://port.invalid/berths/\(index)"
                draft.timeout = 30
                draft.expectedStatus = scene == .evidence ? "201" : "200"
                workspace.requests.append(draft)
            }
            store.workspace = workspace
            switch scene {
            case .home: break
            case .collection: store.openCollectionTab(first.id)
            case .request, .evidence:
                let draft = workspace.requests[0]
                store.selection = draft.id
                if scene == .evidence {
                    let exchange = response(for: draft, state: "response-failed")
                    store.response = exchange
                    store.agentChat.recordNative(exchange, revision: store.syncGeneration)
                }
            }
            guard store.error == nil, store.workspace == workspace else {
                throw fail("Could not seed evaluation.")
            }
        }

        // Report only the position of an exact literal in the synthetic input.
        // The evaluator alone knows the intended name or body.
        private static func evaluationValueSpan(_ chat: AgentChat, in message: String) -> [Int]? {
            let value: String
            if let proposal = chat.application, proposal.createsCollection {
                value = proposal.detail
            } else if let review = chat.review, review.field == .body {
                value = review.updated.body
            } else {
                return nil
            }
            guard !value.isEmpty, let span = message.range(of: value, options: .literal) else {
                return nil
            }
            return [message[..<span.lowerBound].utf8.count, value.utf8.count]
        }

        // Observe validated presentation state. These comparisons consume host-owned UI labels,
        // never user text or generated advice. No names, addresses or model prose leave the app.
        private static func evaluationOutcome(_ chat: AgentChat, store: WorkbenchStore) -> String {
            func label(_ id: UUID?) -> String {
                if let i = store.workspace.requests.firstIndex(where: { $0.id == id }) {
                    return "r\(i)"
                }
                if let i = store.workspace.collections.firstIndex(where: { $0.id == id }) {
                    return "c\(i)"
                }
                return "unknown"
            }
            guard let message = chat.messages.last else { return "absent" }
            if message.error {
                return chat.diagnostic?.phase == .input && chat.diagnostic?.calls == 0
                    ? "blocked" : "error"
            }
            if let guide = message.guide { return "help.\(guide.id)" }
            if !message.fromUser {
                if message.text == "I can help with APIs, testing and using Rill." {
                    return "outside"
                }
                if message.text == "Cancelled. No new action was taken." { return "withdraw" }
                if message.text.hasPrefix("AI suggestion ·") { return "answer" }
                if message.text.hasSuffix("Server-side causes are unknown.") {
                    return message.text.contains("HTTP 200")
                        && message.text.contains("1 of 1 checks failed")
                        ? "evidence" : "partial"
                }
                if message.text.hasPrefix("I don’t have a completed run") { return "missing" }
                if let target = chat.focusedTarget(in: store),
                    message.text == target.explanation(insight: nil)
                {
                    return "explain.\(label(target.item?.id))"
                }
                if let observation = chat.observations.last {
                    if observation.needsClarification { return "clarify" }
                    if let count = observation.count { return "list.\(observation.tool).\(count)" }
                    if observation.tool == "inspectRequest",
                        let subject = chat.focusedTarget(in: store)?.item
                    {
                        return "explain.\(label(subject.id))"
                    }
                    return "observation"
                }
                if let missing = chat.awaitingName { return "ask.\(missing.rawValue)" }
                if chat.pending != nil { return "server" }
                return "other"
            }
            if let plan = chat.plan {
                let target = chat.focusedTarget(in: store)
                let kind = target?.allCollections == true ? "all" : label(target?.item?.id)
                return "run.\(kind).\(plan.total).\(plan.intent.concurrency)"
            }
            if let choice = chat.choice {
                let kinds = Set(choice.matches.map { $0.kind.rawValue })
                let scope = kinds.count == 1 ? kinds.first! : "mixed"
                return "pick.\(scope).\(choice.operation.rawValue)"
            }
            if let review = chat.review {
                let draft = review.updated
                if review.field == .body, draft.bodyMode == .text, draft.contentType == "text/plain"
                {
                    return "body.\(label(draft.id)).text"
                }
                if let original = store.workspace.requests.first(where: { $0.id == draft.id }),
                    original.method != draft.method, HTTPMethod.allCases.contains(draft.method)
                {
                    return "method.\(label(draft.id)).\(draft.method.rawValue)"
                }
                return "edit"
            }
            if let proposal = chat.application {
                if let destination = chat.evaluationNavigation {
                    return "navigate.\(destination)"
                }
                let target = label(proposal.subject?.id)
                let fields =
                    proposal.detail.split(separator: "\n").last?.split(separator: " ") ?? []
                switch proposal.title {
                case "Duplicate request": return "copy.\(target)"
                case "Set request timeout":
                    if let first = fields.first, let n = Int(first) {
                        return "timeout.\(target).\(n)"
                    }
                case "Set expected response":
                    if let last = fields.last, let n = Int(last) { return "expect.\(target).\(n)" }
                case "Create collection": return "create.collection"
                default: break
                }
                return "application"
            }
            return "unrecognized"
        }
    }
#endif
