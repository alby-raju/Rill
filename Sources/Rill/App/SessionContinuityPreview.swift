#if DEBUG
    import Foundation
    import RillCore

    extension RillPreview {
        /// The only credential in these walkthroughs is a random session cookie
        /// issued and checked by the same disposable loopback fixture.
        struct SessionFixture {
            let origin: String
            let login: RequestDraft
            let admin: RequestDraft
            let stock: RequestDraft
            let server: MockServer

            struct Titles: Decodable {
                let login, admin, stock: String
            }

            @MainActor static func start(
                titles: Titles = Titles(
                    login: "Sign in", admin: "Admin profile", stock: "Stock levels")
            ) async throws -> Self {
                let labels = [titles.login, titles.admin, titles.stock]
                guard Set(labels).count == labels.count,
                    labels.allSatisfy({
                        (1...80).contains($0.utf8.count)
                            && $0.allSatisfy { $0.isLetter || $0 == " " }
                    })
                else { throw RillPreview.fail("Invalid fixture titles") }
                let token = "JSESSIONID=" + UUID().uuidString
                var login = MockRoute()
                login.path = "/session"
                login.method = .POST
                login.headers.append(Field(name: "Set-Cookie", value: token + "; Path=/; HttpOnly"))
                var admin = MockRoute()
                admin.path = "/admin"
                admin.requestHeaders = [Field(name: "Cookie", value: token)]
                var unauthorized = MockRoute()
                unauthorized.path = admin.path
                unauthorized.status = 401
                var stock = MockRoute()
                stock.path = "/stock"
                let server = MockServer()
                let origin = try await server.start(routes: [login, admin, unauthorized, stock])
                    .absoluteString
                func draft(_ title: String, _ route: MockRoute) -> RequestDraft {
                    var request = RequestDraft()
                    request.name = title
                    request.url = origin + route.path
                    request.method = route.method
                    request.expectedStatus = "200"
                    return request
                }
                return Self(
                    origin: origin, login: draft(titles.login, login),
                    admin: draft(titles.admin, admin), stock: draft(titles.stock, stock),
                    server: server)
            }

            @MainActor func install(in store: WorkbenchStore) {
                store.selection = nil
                store.editor = EditorSessionState()
                store.focusedCollectionID = nil
                store.response = nil
                store.cookieJar.removeAll()
                var workspace = Workspace()
                workspace.requests = [login, admin, stock]
                store.workspace = workspace
            }

            @MainActor func manual(_ target: RequestDraft, in store: WorkbenchStore) async throws
                -> Int
            {
                store.selection = target.id
                guard store.selected == target, !store.running,
                    target == login || target == admin
                else { throw RillPreview.fail("Unexpected fixture request") }
                store.send()
                for _ in 0..<300 where store.running {
                    try await Task.sleep(for: .milliseconds(20))
                }
                guard !store.running, let exchange = store.response, exchange.requestID == target.id
                else { throw RillPreview.fail("Missing manual exchange") }
                return exchange.status
            }
        }

        static func verifySessionContinuity(_ store: WorkbenchStore) async throws {
            let chat = store.agentChat
            guard capturing, !checkingDeviceChat, !store.allowsLocalSpaces,
                chat.library.temporary, !InstallationCheck.enabled,
                preferences !== UserDefaults.standard
            else { throw fail("Requires a disposable workspace") }
            chat.library.setSaving(false)
            chat.reset()
            let fixture = try await SessionFixture.start()
            defer { Task { await fixture.server.stop() } }
            fixture.install(in: store)
            func reviewed(_ target: RequestDraft) async throws -> Int {
                store.selection = target.id
                let before = await fixture.server.requestCount()
                chat.reviewRequest(target.id, in: store)
                try await settleChat(chat)
                guard chat.plan?.total == 1, chat.plan?.origin == fixture.origin,
                    chat.focusedRequest(in: store) == target,
                    await fixture.server.requestCount() == before
                else { throw fail("Unverified session review") }
                chat.approve(store)
                try await settleChat(chat)
                guard let result = chat.messages.last?.receipt, result.dispatched == 1,
                    result.samples.first?.requestID == target.id,
                    let status = result.statuses.keys.first,
                    await fixture.server.requestCount() == before + 1
                else { throw fail("Missing approved exchange") }
                return status
            }
            let denied = try await reviewed(fixture.admin)
            let manualLogin = try await fixture.manual(fixture.login, in: store)
            let manualAdmin = try await fixture.manual(fixture.admin, in: store)
            let manualToChat = try await reviewed(fixture.admin)
            store.cookieJar.removeAll()
            let chatLogin = try await reviewed(fixture.login)
            let chatAdmin = try await reviewed(fixture.admin)
            let chatToManual = try await fixture.manual(fixture.admin, in: store)
            let observed = [
                denied, manualLogin, manualAdmin, manualToChat, chatLogin, chatAdmin, chatToManual,
            ]
            print("RILL_SESSION_CONTINUITY", observed)
            guard observed == [401, 200, 200, 200, 200, 200, 200],
                await fixture.server.requestCount() == 7
            else { throw fail("Session continuity diverged") }
            // Deleting a cookie in Cookie Manager revokes the reviewed snapshot.
            chat.reviewRequest(fixture.admin.id, in: store)
            try await settleChat(chat)
            guard chat.plan?.sendsStoredCookies == true else { throw fail("No session on review") }
            store.cookieJar.removeAll()
            chat.approve(store)
            try await settleChat(chat)
            guard chat.messages.last?.error == true, !chat.locked,
                !chat.usingWorkbenchSession, await fixture.server.requestCount() == 7
            else { throw fail("A stale review must not send") }

            // A missing binding must fail in the chat UI without exposing its name.
            chat.reset()
            var invalid = fixture.admin
            invalid.auth = .bearer
            invalid.credential = "{{PRIVATE_CREDENTIAL}}"
            store.workspace.requests = [invalid]
            store.selection = invalid.id
            chat.reviewRequest(invalid.id, in: store)
            try await settleChat(chat)
            guard let message = chat.messages.last, message.error, !chat.locked,
                !message.text.contains("PRIVATE_CREDENTIAL"),
                await fixture.server.requestCount() == 7
            else { throw fail("Missing credential was not safely blocked") }
            chat.reset()
            try await verifySessionPlan(fixture, store: store)
            print("RILL_SESSION_CONTINUITY_OK")
        }

        /// Replay the provider protocol to exercise two approval boundaries separately
        /// from language scoring. Only the exact loopback fixture can be approved.
        private static func verifySessionPlan(_ fixture: SessionFixture, store: WorkbenchStore)
            async throws
        {
            let chat = store.agentChat
            defer {
                chat.fixtureReply = nil
                chat.reset()
                store.cookieJar.removeAll()
            }
            for clear in [false, true] {
                chat.reset()
                fixture.install(in: store)
                let before = await fixture.server.requestCount()
                chat.fixtureReply = #"""
                    {"action":"plan","steps":[
                      {"action":"workspace","operation":"run","source":"request","name":"Sign in","collection":""},
                      {"action":"workspace","operation":"run","source":"request","name":"Admin profile","collection":""}
                    ]}
                    """#
                chat.prompt = "Run Sign in and then call Admin profile."
                chat.submit(store)
                try await settleChat(chat)
                func approve(_ target: RequestDraft) async throws {
                    guard chat.plan?.total == 1, chat.plan?.origin == fixture.origin,
                        chat.plan?.usesCookieJar == true,
                        chat.focusedTarget(in: store)?.original == target,
                        chat.focusedTarget(in: store)?.address == nil
                    else { throw fail("Invalid session plan") }
                    chat.approve(store)
                    try await settleChat(chat)
                    guard chat.messages.last?.receipt?.statuses == [200: 1] else {
                        throw fail("Session plan failed")
                    }
                }
                guard chat.remainingSteps == 1, await fixture.server.requestCount() == before
                else { throw fail("Invalid first approval") }
                try await approve(fixture.login)
                guard chat.canAdvance, !store.cookieJar.cookies.isEmpty,
                    await fixture.server.requestCount() == before + 1
                else { throw fail("Missing login result") }
                if clear { store.cookieJar.removeAll() }
                chat.advance(in: store)
                try await settleChat(chat)
                guard await fixture.server.requestCount() == before + 1 else {
                    throw fail("Early second request")
                }
                if clear {
                    guard !chat.locked, chat.messages.last?.error == true else {
                        throw fail("Stale session plan")
                    }
                } else {
                    guard chat.plan?.sendsStoredCookies == true else {
                        throw fail("Lost session between steps")
                    }
                    try await approve(fixture.admin)
                    guard !chat.locked, await fixture.server.requestCount() == before + 2 else {
                        throw fail("Invalid final step")
                    }
                }
            }
            print("RILL_SESSION_PLAN_OK")
        }
    }
#endif
