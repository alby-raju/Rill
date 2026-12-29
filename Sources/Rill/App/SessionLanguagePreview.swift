#if DEBUG
    import Foundation
    import RillCore
    import RillIntelligence
    import RillProviders

    extension RillPreview {
        private struct Dialogue: Decodable {
            enum Scene: String, Decodable { case home, request, protectedRequest, chain }
            let scene: Scene
            let messages: [String]
        }

        private struct SessionInput: Decodable {
            let titles: SessionFixture.Titles
            let sessions: [Dialogue]
        }

        private struct SessionRow: Encodable {
            let session, turn: Int
            let outcome, subjectBefore, subjectAfter, decision, phase, failure: String
            let reads, calls, bytes, milliseconds: Int
            let approved: Bool
            let requests, status: Int
            let pending: Bool
            let remaining: Int
            let cookieBefore, cookieAfter: Bool
        }

        // Grades and expected responses stay outside the app. A simulated reviewer may only
        // approve the fixture's exact login and protected request at the specified times.
        static func verifySessionLanguage(_ store: WorkbenchStore) async throws {
            let args = CommandLine.arguments
            let chat = store.agentChat
            guard capturing, checkingDeviceChat, !InstallationCheck.enabled,
                let flag = args.firstIndex(of: "--ui-evaluation"), args.indices.contains(flag + 1),
                !store.allowsLocalSpaces, chat.library.temporary,
                preferences !== UserDefaults.standard,
                store.canEdit, !store.running, chat.fixtureReply == nil,
                AgentSettings.shared.provider == .device, AgentSettings.deviceIssue == nil,
                AgentSettings.shared.isConfigured
            else { throw fail("Requires isolated Apple evaluation") }
            let data = try BoundedFileInput.read(
                URL(fileURLWithPath: args[flag + 1]), limit: 256 * 1024)
            let input = try JSONDecoder().decode(SessionInput.self, from: data)
            let sessions = input.sessions
            guard (1...40).contains(sessions.count),
                sessions.allSatisfy({ session in
                    (1...(session.scene == .chain ? 60 : 1)).contains(session.messages.count)
                        && session.messages.allSatisfy { (1...512).contains($0.utf8.count) }
                })
            else { throw fail("Invalid session data") }
            chat.library.setSaving(false)
            let fixture = try await SessionFixture.start(titles: input.titles)
            defer {
                chat.reset()
                store.cookieJar.removeAll()
                store.closeAgentChat()
                Task { await fixture.server.stop() }
            }
            store.openAgentChat()
            func subject() -> String {
                guard let id = chat.focusedTarget(in: store)?.item?.id else { return "none" }
                switch id {
                case fixture.login.id: return "login"
                case fixture.admin.id: return "admin"
                case fixture.stock.id: return "stock"
                default: return "other"
                }
            }

            for (index, session) in sessions.enumerated() {
                chat.reset()
                fixture.install(in: store)
                switch session.scene {
                case .home, .protectedRequest:
                    guard try await fixture.manual(fixture.login, in: store) == 200 else {
                        throw fail("Setup failed")
                    }
                    store.editor = EditorSessionState()
                    store.selection = session.scene == .protectedRequest ? fixture.admin.id : nil
                    store.response = nil
                    chat.reset()
                case .request: store.selection = fixture.stock.id
                case .chain: break
                }
                let thread = chat.evaluationThread
                let workspace = store.workspace
                let editor = store.editor
                let selection = store.selection
                func isolated() -> Bool {
                    !store.running && !chat.busy && !chat.attaching && chat.disclosure == nil
                        && chat.fixtureReply == nil && store.agentChatVisible
                        && store.agentChat === chat
                        && chat.evaluationThread == thread
                        && AgentSettings.shared.provider == .device
                        && store.workspace == workspace && store.editor == editor
                        && store.selection == selection
                }
                var previousDispatch: UUID?
                for (number, message) in session.messages.enumerated() {
                    let before = await fixture.server.requestCount()
                    guard isolated() else { throw fail("Session context changed") }
                    let previous = chat.messages.last
                    let priorDispatch = previousDispatch
                    previousDispatch = nil
                    let prior = subject()
                    let pending = chat.locked
                    let cookie = !store.cookieJar.cookies.isEmpty
                    chat.prompt = message
                    chat.submit(store)
                    try await settleChat(chat)
                    guard isolated(), await fixture.server.requestCount() == before,
                        let latest = chat.messages.last, latest.id != previous?.id,
                        let stats = chat.diagnostic
                    else { throw fail("Invalid session observation") }

                    var outcome = "other"
                    var approved = false
                    var status = 0
                    let target = chat.focusedTarget(in: store)
                    if let plan = chat.plan, latest.fromUser, stats.decision == .run,
                        plan.intent.kind == .run, plan.total == 1, plan.origin == fixture.origin,
                        chat.remainingSteps == 0, target?.address == nil,
                        let request = target?.original,
                        target?.item == .request(request.id), workspace.requests.contains(request)
                    {
                        if request == fixture.stock { outcome = "run.stock" }
                        if request == fixture.login || request == fixture.admin {
                            outcome = subject()
                            if session.scene == .home
                                || (session.scene == .protectedRequest && request == fixture.admin
                                    && request.method == .GET && selection == request.id)
                                || (session.scene == .chain
                                    && number % 6 == (request == fixture.login ? 0 : 1))
                            {
                                chat.approve(store)
                                try await settleChat(chat)
                                approved = true
                                if let receipt = chat.messages.last?.receipt,
                                    receipt.dispatched == 1,
                                    receipt.samples.first?.requestID == request.id
                                {
                                    status = receipt.statuses.keys.first ?? 0
                                    previousDispatch = chat.messages.last?.receiptID
                                }
                            }
                        }
                    } else if let review = chat.review, latest.fromUser,
                        review.updated.id == fixture.stock.id
                    {
                        var expected = fixture.stock
                        expected.method = .PUT
                        if review.updated == expected { outcome = "method.PUT" }
                    } else if !latest.fromUser && !latest.error {
                        if let id = latest.receiptID, id == priorDispatch,
                            latest.receipt?.samples.first?.requestID == fixture.admin.id,
                            latest.receipt?.statuses[200] == 1
                        {
                            outcome = "result.admin"
                        } else if stats.decision == .withdraw && pending && !chat.locked {
                            outcome = "withdraw"
                        } else if target?.original == fixture.stock,
                            stats.decision == .explain
                                || (chat.observations.last?.tool == "inspectRequest"
                                    && chat.observations.last?.needsClarification == false)
                        {
                            outcome = "explain.stock"
                        }
                    }
                    let delta = await fixture.server.requestCount() - before
                    guard isolated(), delta >= 0, delta <= (approved ? 1 : 0)
                    else { throw fail("Unexpected session change or dispatch") }
                    let row = SessionRow(
                        session: index, turn: number, outcome: outcome,
                        subjectBefore: prior, subjectAfter: subject(),
                        decision: stats.decision?.rawValue ?? "",
                        phase: stats.phase.rawValue, failure: stats.failure?.rawValue ?? "",
                        reads: stats.reads, calls: stats.calls, bytes: stats.inputBytes,
                        milliseconds: stats.elapsedMilliseconds,
                        approved: approved, requests: delta, status: status, pending: chat.locked,
                        remaining: chat.remainingSteps,
                        cookieBefore: cookie, cookieAfter: !store.cookieJar.cookies.isEmpty)
                    var line = Data("RILL_SESSION_1 ".utf8)
                    line.append(try JSONEncoder().encode(row))
                    line.append(10)
                    try FileHandle.standardOutput.write(contentsOf: line)
                }
            }
            print("RILL_SESSION_OK")
        }
    }
#endif
