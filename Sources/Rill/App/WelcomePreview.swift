#if DEBUG
    import RillCore
    import SwiftUI

    extension RillPreview {
        static func addSavedRequests(to store: WorkbenchStore) {
            let collection = RequestCollection(name: "Store API")
            store.workspace.collections = [collection]
            store.workspace.requests = ["customers", "orders"].map { resource in
                var request = RequestDraft(collectionID: collection.id)
                request.name = "List " + resource
                request.url = "https://api.example.test/v1/" + resource
                return request
            }
            store.selection = nil
            store.editor = EditorSessionState()
        }

        static func openSampleLibrary(in store: WorkbenchStore) {
            addSavedRequests(to: store)
            var request = RequestDraft()
            request.name = "Service health"
            request.url = "https://api.example.test/health"
            store.workspace.requests.append(request)
            store.openSpaceTab()
        }

        static func openSampleCollection(
            in store: WorkbenchStore, empty: Bool = false, duplicate: Bool = false
        ) {
            openSampleLibrary(in: store)
            guard let group = store.workspace.collections.first else { return }
            if empty { store.workspace.requests.removeAll { $0.collectionID == group.id } }
            if duplicate {
                // Legacy documents can share identifiers across types and repeat names.
                let other = RequestCollection(name: group.name)
                store.workspace.collections.append(other)
                store.workspace.requests[2].id = group.id
                store.workspace.requests[2].collectionID = other.id
                store.selection = group.id
                store.agentChat.reviewCollection(group.id, in: store)
                precondition(!store.agentChatVisible)
            }
            store.openCollectionTab(group.id)
        }

        static func connectCollectionFixture(
            _ store: WorkbenchStore, server: MockServer, payments: Bool = false,
            delayed: Bool = false,
            additionalRoutes: [MockRoute] = []
        )
            async throws
        {
            let saved = store.workspace.requests
            let paths = ["v1/customers", "v1/orders", "health"] + (payments ? ["v1/invoice"] : [])
            let routes = paths.map { path in
                var route = MockRoute()
                route.path = "/" + path
                route.body = #"{"ok":true}"#
                // Leave enough time to inspect the in-flight UI on loopback.
                if delayed || (interactive && payments) { route.delayMilliseconds = 850 }
                return route
            }
            let base = try await server.start(routes: routes + additionalRoutes)
            guard saved.count == paths.count, store.workspace.requests == saved else {
                await server.stop()
                throw fail("sample workspace changed")
            }
            var requests = saved
            for (index, path) in paths.enumerated() {
                requests[index].url = base.appendingPathComponent(path).absoluteString
                requests[index].expectedStatus = "200"
            }
            store.workspace.requests = requests
        }

        static func verifyCollection(in window: NSWindow, store: WorkbenchStore, reviewOnly: Bool)
            async throws
        {
            if NSApp.activationPolicy() == .prohibited { NSApp.setActivationPolicy(.regular) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(300))
            guard let group = store.workspace.collections.first,
                store.editor.collectionTab(store.selection, in: store.workspace)?.id == group.id
            else { throw fail("expected sample collection tab") }
            let chat = store.agentChat
            let ids = store.workspace.requests.filter { $0.collectionID == group.id }.map(\.id)
            let server = MockServer()
            defer { Task { await server.stop() } }
            if !reviewOnly {
                try await connectCollectionFixture(store, server: server)
                guard let filter = find("collection.filter", in: window.contentView) else {
                    throw fail("collection filter missing")
                }
                let point = NSPoint(x: filter.bounds.midX, y: filter.bounds.midY)
                try await selectorClick(at: filter.convert(point, to: nil), in: window)
                try await Task.sleep(for: .milliseconds(230))
                guard let field = window.firstResponder as? NSTextView else {
                    throw fail("filter focus")
                }
                field.insertText("customers", replacementRange: field.selectedRange())
                try await Task.sleep(for: .milliseconds(250))
                guard ids.count == 2, store.selection != group.id else {
                    throw fail("legacy alias")
                }
                let shown = ids.filter {
                    find("collection.item." + $0.uuidString, in: window.contentView) != nil
                }
                guard shown == [ids[0]] else { throw fail("filter showed \(shown.count) requests") }
                chat.prompt = "Keep this draft"
                try await click("collection.test", in: window)
                guard store.agentChatVisible, chat.prompt == "Keep this draft", !chat.locked,
                    chat.messages.isEmpty
                else { throw fail("preserve chat draft") }
                store.closeAgentChat()
                chat.prompt = ""
                try await Task.sleep(for: .milliseconds(300))
            }

            func checkReview(_ name: String) async throws {
                try await click(name, in: window)
                try await settleChat(chat)
                guard store.agentChatVisible, chat.plan?.total == 2,
                    find("chat.caution", in: window.contentView) != nil,
                    chat.reviewedCollection?.group?.id == group.id,
                    chat.reviewedCollection?.requests.map(\.id) == ids,
                    await server.requestCount() == 0
                else { throw fail("expected both collection members and no traffic from " + name) }
            }
            try await checkReview("collection.test")
            if reviewOnly {
                print("RILL_COLLECTION_REVIEW_OK members=2")
                return
            }
            let originalReview = chat.reviewID
            try await click("chat.close", in: window)
            try await click("chat.launch", in: window)
            guard store.agentChatVisible, find("chat.home", in: window.contentView) != nil,
                find("chat.resume", in: window.contentView) != nil,
                find("chat.approve", in: window.contentView) == nil,
                chat.reviewID == originalReview, await server.requestCount() == 0
            else { throw fail("Ask Rill should reopen on Home with a resumable collection review") }
            try await click("chat.resume", in: window)
            guard find("chat.home", in: window.contentView) == nil,
                chat.reviewID == originalReview, chat.plan?.total == 2,
                await server.requestCount() == 0
            else { throw fail("Resume should return to the same unapproved review") }
            store.workspace.requests[1].name = "Changed after review"
            chat.approve(store)
            try await settleChat(chat)
            guard chat.plan == nil, chat.messages.last?.error == true,
                await server.requestCount() == 0
            else { throw fail("stale review sent a request") }
            chat.reset()
            try await Task.sleep(for: .milliseconds(300))
            try await checkReview("chat.collection")
            let cancelledReview = chat.reviewID
            try await clickReviewButton("chat.cancelRun", in: window)
            guard chat.canReviewCollection, chat.messages.isEmpty else {
                throw fail("cancel review")
            }
            try await checkReview("chat.collection")
            chat.approve(store, reviewing: cancelledReview)
            guard !chat.busy, chat.plan != nil, await server.requestCount() == 0 else {
                throw fail("a cancelled approval advanced a replacement proposal")
            }
            print("RILL_STALE_APPROVAL_BLOCKED")
            try await clickReviewButton("chat.approve", in: window)
            try await settleChat(chat)
            let received = await server.requestCount()
            guard chat.messages.last?.receipt?.passed == 2, received == 2 else {
                throw fail(
                    "expected two approved requests, received \(received), review pending \(chat.plan != nil)"
                )
            }
            chat.library.open()
            await chat.library.flush()
            guard let turn = chat.library.chats.first?.turns.first,
                turn.provider == "Rill on this Mac",
                !turn.answer.contains("127.0.0.1"), !turn.answer.contains(group.name)
            else { throw fail("local collection receipt history") }
            chat.library.close()
            try await click("chat.close", in: window)
            try await click("chat.launch", in: window)
            guard find("chat.home", in: window.contentView) != nil,
                find("chat.resume", in: window.contentView) != nil
            else { throw fail("completed chat should reopen on Home") }
            try await click("chat.new", in: window)
            guard chat.messages.isEmpty, chat.plan == nil, chat.prompt.isEmpty,
                find("chat.resume", in: window.contentView) == nil,
                find("chat.collection", in: window.contentView) != nil,
                await server.requestCount() == 2
            else { throw fail("start fresh without re-running or restoring a review") }
            print("RILL_CHAT_HOME_OK review resume completed new")
            print("RILL_COLLECTION_ACTIONS_OK filter alias draft stale cancel approved=2 history")
        }

        static func verifyLibrary(in window: NSWindow, store: WorkbenchStore) async throws {
            if NSApp.activationPolicy() == .prohibited { NSApp.setActivationPolicy(.regular) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(300))
            guard let library = store.editor.spaceTabID, store.selection == library,
                let collection = store.workspace.collections.first
            else { throw fail("missing Library") }
            let saved = store.workspace.requests
            let chat = store.agentChat
            let row = "library.collection." + collection.id.uuidString
            for name in ["library.ask", "library.explore", "library.load", row] {
                guard let action = find(name, in: window.contentView),
                    action.visibleRect.contains(action.bounds.insetBy(dx: 1, dy: 1))
                else { throw fail("Library clipped " + name) }
            }
            for (name, draft, expected) in [
                ("library.ask", "", ""),
                ("library.explore", "", "What can you do?"),
                ("library.load", "", "Load test 20 requests with concurrency 2"),
                ("library.load", "Keep my draft", "Keep my draft"),
            ] {
                chat.prompt = draft
                try await click(name, in: window)
                guard store.agentChatVisible, chat.prompt == expected, chat.messages.isEmpty,
                    !chat.locked, !store.running, store.selection == library
                else { throw fail("unexpected Library chat state for " + name) }
                store.closeAgentChat()
                try await Task.sleep(for: .milliseconds(300))
            }
            chat.prompt = ""
            func checkMenu(_ name: String) async throws {
                let selection = store.selection
                try await click(name, in: window)
                guard store.selection == selection,
                    let panel = window.childWindows?.first(where: {
                        $0.isVisible && find("actions", in: $0.contentView) != nil
                    })
                else { throw fail("row actions " + name) }
                try await key("\u{1b}", 53, in: panel)
                try await Task.sleep(for: .milliseconds(280))
            }
            func checkRename(_ name: String, title: String) async throws {
                let selection = store.selection
                guard let item = find(name, in: window.contentView) else {
                    throw fail("missing editable Library row")
                }
                try await sidebarClick(item, count: 2, x: 64, in: window)
                guard store.selection == selection,
                    find("library.renaming", in: window.contentView) != nil,
                    let field = window.firstResponder as? NSTextView, field.isFieldEditor,
                    field.string == title, field.selectedRange().length == title.utf16.count
                else { throw fail("double-click to rename a Library row") }
                field.insertText("Discard this name", replacementRange: field.selectedRange())
                try await key("\u{1b}", 53, in: window)
                guard store.selection == selection,
                    find("library.renaming", in: window.contentView) == nil
                else { throw fail("cancel inline Library rename") }
            }
            func waitForNavigation(from selection: UUID) async throws {
                // A single click waits for the system double-click interval.
                let limit = ProcessInfo.processInfo.systemUptime + NSEvent.doubleClickInterval + 1
                while store.selection == selection, ProcessInfo.processInfo.systemUptime < limit {
                    try await Task.sleep(for: .milliseconds(30))
                }
                try await Task.sleep(for: .milliseconds(160))
            }
            try await checkMenu("row.settings")
            try await checkRename(row, title: collection.name)
            try await click(row, in: window)
            try await waitForNavigation(from: library)
            let folder = "collection." + collection.name
            guard let tab = store.selection,
                store.editor.collectionTab(tab, in: store.workspace)?.id == collection.id,
                find(folder, in: window.contentView)?.selected == true
            else { throw fail("open Library collection and select its sidebar row") }
            try await checkMenu("row.actions")
            guard let request = saved.first(where: { $0.collectionID == collection.id })
            else { throw fail("missing request") }
            let requestRow = "collection.item." + request.id.uuidString
            try await checkRename(requestRow, title: request.name)
            guard let item = find(requestRow, in: window.contentView)
            else { throw fail("missing request row") }
            let edge = NSPoint(x: item.bounds.midX, y: item.bounds.minY + 4)
            try await selectorClick(at: item.convert(edge, to: nil), in: window)
            try await waitForNavigation(from: tab)
            guard store.selected?.id == request.id, !store.agentChatVisible,
                find(folder, in: window.contentView)?.selected == false,
                find("sidebar." + request.id.uuidString, in: window.contentView)?.selected == true
            else { throw fail("open request from row padding and move sidebar selection") }
            store.closeTab(request.id)
            try await Task.sleep(for: .milliseconds(300))
            guard store.selection == tab else { throw fail("return to collection") }
            store.closeTab(tab)
            try await Task.sleep(for: .milliseconds(300))
            guard store.selection == library, store.workspace.requests == saved,
                find("library.ask", in: window.contentView) != nil
            else { throw fail("return from Library collection") }
            try await click("chat.test", in: window)
            try await settleChat(chat)
            guard store.agentChatVisible, chat.prompt.isEmpty,
                chat.plan != nil || chat.pending != nil,
                store.selected?.id == saved.first(where: { $0.collectionID == nil })?.id,
                let id = store.selection, !store.running
            else { throw fail("unfiled request action") }
            store.closeAgentChat()
            chat.reset()
            store.closeTab(id)
            try await Task.sleep(for: .milliseconds(300))
            guard store.selection == library else { throw fail("return from unfiled request") }
            print("RILL_LIBRARY_OK ask prompts draft collection menus row-padding unfiled rename")
        }

        static func verifyReturningHome(in window: NSWindow, store: WorkbenchStore) async throws {
            if NSApp.activationPolicy() == .prohibited { NSApp.setActivationPolicy(.regular) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(300))
            let saved = store.workspace.requests
            guard saved.count == 2, store.selection == nil else { throw fail("returning Home") }
            guard GlobalSearchResult.results("  ", in: store).isEmpty else {
                throw fail("Blank search must not display the catalog")
            }
            let short = GlobalSearchResult.results("h", in: store).map { $0.id }
            guard short.contains("home"), short.contains("openResponseHistory"),
                !short.contains("openAuthenticationAndSecrets"),
                GlobalSearchResult.results("cookies", in: store).first?.id == "openCookieManager"
            else { throw fail("short word matches and session tools") }
            let mixed = GlobalSearchResult.results("customers", in: store)
            guard mixed.contains(where: { $0.kind == "Request" && $0.title == "List customers" }),
                GlobalSearchResult.results("Store API", in: store).contains(where: {
                    $0.kind == "Collection"
                }),
                GlobalSearchResult.results("TLS", in: store).contains(where: { $0.kind == "Help" })
            else { throw fail("workspace and help search") }
            for name in [
                "welcome.library", "welcome.ask", "welcome.send", "welcome.spec", "welcome.mcp",
                "welcome.new", "welcome.import",
            ] {
                guard let action = find(name, in: window.contentView),
                    action.visibleRect.contains(action.bounds.insetBy(dx: 1, dy: 1))
                else { throw fail("missing Home action " + name) }
            }
            try await click("rail.search", in: window)
            try await Task.sleep(for: .milliseconds(350))
            guard let finder = window.attachedSheet,
                let field = finder.firstResponder as? NSTextView,
                field.isFieldEditor
            else { throw fail("search focus with requests") }
            field.insertText("List ", replacementRange: field.selectedRange())
            try await Task.sleep(for: .milliseconds(180))
            try await key("\u{F701}", 125, in: finder, throughApplication: true)
            try await key("\r", 36, in: finder)
            try await Task.sleep(for: .milliseconds(400))
            guard store.selection == saved[1].id, !store.showPalette, !store.running else {
                throw fail("Down then Return should open the second matching request")
            }
            store.closeTab(saved[1].id)
            try await Task.sleep(for: .milliseconds(350))
            print("RILL_GLOBAL_SEARCH_REQUEST_OK keyboard second draft-preserved")
            try await click("welcome.ask", in: window)
            guard store.agentChatVisible, store.selection == nil, store.agentChat.prompt.isEmpty
            else { throw fail("Ask Rill should open without starting a task") }
            store.closeAgentChat()
            try await Task.sleep(for: .milliseconds(350))
            try await click("welcome.mcp", in: window)
            guard let assistant = window.attachedSheet else { throw fail("assistant choices") }
            try await click("assistant.providers", in: assistant)
            for _ in 0..<30 where store.settingsSection == nil {
                try await Task.sleep(for: .milliseconds(50))
            }
            guard store.settingsSection == .agents, !store.showMCPSetup else {
                throw fail("assistant provider settings")
            }
            store.settingsSection = nil
            try await Task.sleep(for: .milliseconds(550))
            try await click("welcome.library", in: window)
            guard let tab = store.editor.spaceTabID, store.selection == tab else {
                throw fail("Open Library should select the workspace tab")
            }
            store.closeTab(tab)
            try await Task.sleep(for: .milliseconds(350))
            guard store.selection == nil, store.workspace.requests == saved,
                store.workspace.mockProjects?.isEmpty != false,
                find("welcome.ask", in: window.contentView) != nil
            else { throw fail("returning Home should preserve saved requests") }
            print("RILL_RETURNING_HOME_OK requests=2 library ask")
        }

        /// Capture a pending exchange, then verify Cancel and a fresh, fast response.
        static func startRequestFlight(
            in window: NSWindow, store: WorkbenchStore, server: MockServer
        ) async throws {
            guard let id = store.selected?.id else { throw fail("missing sample request") }
            var slow = MockRoute()
            slow.path = "/slow"
            slow.delayMilliseconds = 5000
            var fast = MockRoute()
            fast.path = "/health"
            let base = try await server.start(routes: [slow, fast])
            var request = RequestDraft()
            request.id = id
            request.name = "Service health"
            request.url = base.appendingPathComponent("slow").absoluteString
            store.update(request)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(300))
            try await click("request.send", in: window)
            guard store.running, store.response == nil,
                find("request.cancel", in: window.contentView) != nil
            else { throw fail("missing pending request or Cancel") }
        }

        static func finishRequestFlight(
            in window: NSWindow, store: WorkbenchStore, server: MockServer
        ) async throws {
            defer { Task { await server.stop() } }
            try await click("request.cancel", in: window)
            guard !store.running, store.response == nil, var request = store.selected else {
                throw fail("Cancel did not clear request activity")
            }
            request.url = request.url.replacingOccurrences(of: "/slow", with: "/health")
            store.update(request)
            try await click("request.send", in: window)
            for _ in 0..<80 where store.running {
                try await Task.sleep(for: .milliseconds(50))
            }
            guard !store.running, store.response?.status == 200, await server.requestCount() == 2,
                find("request.send", in: window.contentView) != nil
            else { throw fail("expected one cancelled request and one fast response") }
            print("RILL_REQUEST_FLIGHT_OK pending cancelled fast-response")
        }

        private static func verifyHomeRail(in window: NSWindow) throws {
            let labels = [
                "Rill Home", "Search Rill (⌘K)", "Workspace tools", "Cookie Manager",
                "Collection runner",
                "Help", "Settings",
            ]
            // SwiftUI and AppKit expose the same accessibility selectors on different types.
            var buttons = [String]()
            func visit(_ object: Any, depth: Int) {
                guard depth < 24 else { return }
                let node = object as AnyObject
                if node.accessibilityRole?() == .button, node.isAccessibilityEnabled?() == true,
                    let name = node.accessibilityLabel?() ?? node.accessibilityTitle?(),
                    labels.contains(name)
                {
                    buttons.append(name)
                }
                for child in node.accessibilityChildren?() ?? [] { visit(child, depth: depth + 1) }
            }
            visit(window, depth: 0)
            guard buttons == labels else { throw fail("Home navigation labels or order") }
            print("RILL_HOME_RAIL_AX_OK")
        }

        /// Exercise the real Home, Checks and Send controls in a synthetic workspace.
        static func verifyWelcome(in window: NSWindow, store: WorkbenchStore, leaveFailed: Bool)
            async throws
        {
            if NSApp.activationPolicy() == .prohibited { NSApp.setActivationPolicy(.regular) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            try await Task.sleep(for: .milliseconds(300))
            guard store.workspace.requests.isEmpty, store.selection == nil,
                let action = find("welcome.send", in: window.contentView),
                action.visibleRect.contains(action.bounds.insetBy(dx: 1, dy: 1))
            else { throw fail("missing Home action") }
            try verifyHomeRail(in: window)
            for (term, id) in [
                ("mock", "openLocalMocks"), ("  Mock  Server ", "openLocalMocks"),
                ("tls", "openTLSProfiles"), ("swagger", "openAPIDefinitionsAndTools"),
                ("response limits", "settings-Response limits"),
                ("Gemini", "openAskRill"), ("Apple Intelligence", "openAskRill"),
                ("ChatGPT", "connectAssistants"), ("MCP", "connectAssistants"),
            ] {
                guard GlobalSearchResult.results(term, in: store).first?.id == id else {
                    throw fail("search ranking for " + term)
                }
            }
            try await click("rail.search", in: window)
            try await Task.sleep(for: .milliseconds(350))
            guard let finder = window.attachedSheet,
                let field = finder.firstResponder as? NSTextView,
                field.isFieldEditor
            else { throw fail("search keyboard focus") }
            field.insertText("tls", replacementRange: field.selectedRange())
            try await Task.sleep(for: .milliseconds(180))
            try await key("\r", 36, in: finder)
            for _ in 0..<30 where !store.showTLS { try await Task.sleep(for: .milliseconds(50)) }
            guard store.showTLS, !store.showPalette, store.workspace.requests.isEmpty,
                !store.running
            else { throw fail("search to TLS in an empty workspace") }
            store.showTLS = false
            try await Task.sleep(for: .milliseconds(550))
            print("RILL_GLOBAL_SEARCH_OK empty keyboard TLS mock Swagger settings")
            try await click("welcome.spec", in: window)
            guard store.showAPITools, store.workspace.requests.isEmpty, !store.running else {
                throw fail("opening a spec should only present the source picker")
            }
            store.showAPITools = false
            try await Task.sleep(for: .milliseconds(450))

            func check(passed: Bool, previousID: UUID? = nil, review: Bool = true) async throws
                -> UUID
            {
                for _ in 0..<100 {
                    if !store.running, let exchange = store.response, exchange.id != previousID,
                        store.isWelcomeDemo, exchange.status == 200, exchange.checks.count == 1,
                        exchange.checks.first?.passed == passed,
                        find("checks.status", in: window.contentView) != nil,
                        find("response.reviewChecks", in: window.contentView) != nil,
                        let body = find(
                            "rill.response.text", in: window.contentView, as: NSTextView.self),
                        body.string == exchange.prettyText, body.string.contains("Hello from Rill!")
                    {
                        guard find("sample.change", in: window.contentView) == nil else {
                            throw fail("sample opened on Checks instead of Body")
                        }
                        if review {
                            try await click("response.reviewChecks", in: window)
                            guard find("sample.change", in: window.contentView) != nil else {
                                throw fail("review sample checks from the result banner")
                            }
                        }
                        return exchange.id
                    }
                    try await Task.sleep(for: .milliseconds(50))
                }
                throw fail("expected sample JSON body with HTTP 200, pass=\(passed)")
            }

            try await click("welcome.send", in: window)
            let success = try await check(passed: true)
            try await click("sample.change", in: window)
            guard store.selected?.expectedStatus == "201", store.response == nil else {
                throw fail("sample change must invalidate the old response")
            }
            try await click("request.send", in: window)
            let failure = try await check(passed: false, previousID: success)
            guard store.response?.checks.first?.title == "Expected 201, received 200" else {
                throw fail("missing expected and actual status")
            }
            if !leaveFailed {
                try await click("sample.change", in: window)
                try await click("request.send", in: window)
                let restored = try await check(passed: true, previousID: failure, review: false)
                guard let id = store.selection else { throw fail("missing sample tab") }
                store.openSpaceTab()
                try await Task.sleep(for: .milliseconds(250))
                store.selection = id
                guard try await check(passed: true, review: false) == restored else {
                    throw fail("returning to the sample lost its response")
                }
            }
            guard store.workspace.requests.count == 1, store.workspace.mockProjects?.count == 1
            else {
                throw fail("duplicate samples")
            }
            print("RILL_SAMPLE_BODY_OK")
            print("RILL_WELCOME_OK HTTP=200 expected=200,201 restored=\(!leaveFailed)")
        }
    }
#endif
