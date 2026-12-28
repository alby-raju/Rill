#if DEBUG
    import RillCore
    import SwiftUI

    extension RillPreview {
        /// Render tool roots against the disposable store. No send, import, account
        /// connection or secret hydration is necessary to inspect these surfaces.
        static func toolSurface(_ state: String, store: WorkbenchStore) -> NSView? {
            func host<V: View>(_ view: V) -> NSView {
                NSHostingView(
                    rootView: view.environmentObject(store)
                        .defaultAppStorage(preferences).preferredColorScheme(scheme))
            }
            guard let request = store.selected else { return nil }
            let group = RequestCollection(name: "Customer API")
            switch state {
            case "new-request", "edit-collection", "workspace-library", "collection-overview":
                store.workspace.collections = [group, RequestCollection(name: "Orders")]
                store.workspace.requests[0].collectionID = group.id
                if state == "new-request" { return host(NewRequestSheet(collectionID: group.id)) }
                if state == "edit-collection" {
                    return host(
                        CollectionEditor(edit: CollectionEdit(creating: false, collection: group)))
                }
                if state == "workspace-library" {
                    store.openSpaceTab()
                } else {
                    store.openCollectionTab(group.id)
                }
                return nil
            case "find-request": return host(RequestSearch())
            case "command-import": return host(CommandImportView())
            case "command-export": return host(CommandExportView())
            case "foreign-scripts": return host(ForeignScriptReviewView())
            case "web-session": return host(InteractivePageView(address: "https://example.test/"))
            case "message-tools", "message-search":
                return host(
                    MessageTools(
                        source: .constant(request.body), editable: state == "message-tools",
                        incomplete: false, kind: .json, baseURL: nil, linkMenu: nil))
            case "environment-table":
                var local = RillCore.Environment(name: "Local")
                local.variables = [Field(name: "base_url", value: "https://example.test")]
                store.workspace.environments = [local, RillCore.Environment(name: "Staging")]
                return host(EnvironmentTable().frame(width: 850, height: 530))
            case "api-definitions", "api-mocks", "api-inspection":
                store.workspace.mockProjects = [MockProject()]
                return host(APIToolsView())
            case "complete-request":
                return host(
                    CompleteRequestPreview(
                        input: .init(
                            request: request, environment: nil, profiles: [], secrets: [],
                            cookies: store.cookieJar)))
            case "session-history":
                let item = response(for: request, state: "response-passed")
                store.workspace.history = [item, response(for: request, state: "response-failed")]
                store.inspectedHistoryID = item.id
                return host(HistoryView())
            case "cookies":
                return host(
                    CookieManagerView(jar: store.cookieJar, request: request, environment: nil))
            case "mock-empty": return host(MockWorkbenchView())
            case "tls-retry":
                var sample = request
                sample.url = "https://api.apps.sandbox.test/customers"
                store.update(sample)
                return host(
                    CertificateRetryView(
                        origin: "https://api.apps.sandbox.test", cancel: {}, sendOnce: {}))
            case "authentication-empty": return host(AuthenticationManager())
            case "mock-project":
                store.workspace.mockProjects = [MockProject()]
                return host(MockWorkbenchView())
            case "mock-routes", "mock-json", "mock-calls":
                store.workspace.mockProjects = [
                    MockProject(name: "Customers", routes: [MockRoute()])
                ]
                return host(MockWorkbenchView())
            case "runner", "runner-matrix", "runner-load":
                store.workspace.environments = [
                    RillCore.Environment(name: "Development"),
                    RillCore.Environment(name: "Staging"),
                ]
                return host(RunnerView())
            case "live-streams": return host(LiveStreamsView())
            case "grpc": return host(GRPCWorkbenchView())
            case "brokers": return host(BrokerWorkbenchView())
            case "kafka": return host(KafkaWorkbenchView().frame(width: 980, height: 660))
            case "integrations", "folder-sync", "sharing", "extensions":
                return host(WorkspaceToolsView())
            case "offline-help": return host(OfflineHelpView())
            case "updates": return host(RillUpdateView(discovery: ReleaseDiscovery()))
            default: return nil
            }
        }

        static func auditButtons(in root: NSView) throws {
            root.layoutSubtreeIfNeeded()
            var frames = [NSRect]()
            var failures = [String]()
            func visit(_ view: NSView) {
                if let probe = view as? ControlProbe.Marker,
                    let name = probe.identifier?.rawValue, name.hasPrefix("height."),
                    let expected = Int(name.dropFirst("height.".count)),
                    !probe.visibleRect.isEmpty
                {
                    let frame = probe.convert(probe.bounds, to: root)
                    if abs(frame.height - CGFloat(expected)) > 1 {
                        failures.append("expected \(expected)pt at \(frame)")
                    }
                    // Compare immediate neighbors only. Independent panes need not share a row.
                    for other in frames where abs(other.midY - frame.midY) < 10 {
                        let gap = max(frame.minX - other.maxX, other.minX - frame.maxX)
                        if gap < -1
                            || (gap <= RillSpacing.controls && abs(frame.midY - other.midY) > 1)
                        {
                            failures.append("check adjacent actions \(other), \(frame)")
                        }
                    }
                    frames.append(frame)
                }
                for child in view.subviews { visit(child) }
            }
            visit(root)
            print("Button audit: \(frames.count) visible actions")
            if !failures.isEmpty { throw fail(failures.joined(separator: ", ")) }
        }

        private static func verifyFooter(_ prefix: String, in window: NSWindow) throws {
            window.contentView?.layoutSubtreeIfNeeded()
            let actions =
                prefix == "mock" ? ["new", "import", "export", "delete"] : ["new", "delete"]
            var previous: NSRect?
            for action in actions {
                let name = prefix + "." + action
                guard let mark = find(name, in: window.contentView) else { throw fail(name) }
                let rect = mark.convert(mark.bounds, to: nil)
                guard abs(rect.height - RillControlSize.standard.height) <= 1,
                    rect.width > 0, rect.minX >= 0, rect.maxX <= window.frame.width
                else { throw fail("\(name) bounds \(rect)") }
                if let previous {
                    guard abs(previous.midY - rect.midY) <= 1,
                        rect.minX - previous.maxX >= RillSpacing.controls - 1
                    else { throw fail("\(name) misaligned \(previous) \(rect)") }
                }
                previous = rect
            }
        }

        static func verifyDialog(_ window: NSWindow) throws {
            guard let view = window.contentView else { throw fail("missing dialog content") }
            view.layoutSubtreeIfNeeded()
            let size = view.bounds.size
            func bounds(_ name: String) -> NSRect? {
                guard let mark = find("confirmation." + name, in: view) else { return nil }
                return mark.convert(mark.bounds, to: view)
            }
            let text = bounds("text")
            let layout = text == nil ? RillDialogLayout.prompt : .decision
            let inset = layout.inset
            guard abs(size.width - layout.width) <= 1, size.height >= layout.height - 1,
                size.width / size.height <= 1.5
            else { throw fail("unexpected dialog size \(size)") }
            if let text {
                guard let footer = bounds("footer"), abs(text.minX - footer.minX) <= 1,
                    !text.intersects(footer), view.bounds.contains(text),
                    abs(max(text.minY - footer.maxY, footer.minY - text.maxY) - 20) <= 1,
                    abs(footer.maxX - (size.width - inset)) <= 1
                else { throw fail("misaligned confirmation content") }
                if let message = bounds("message"), text.contains(message) {
                    let gap = max(message.minY - footer.maxY, footer.minY - message.maxY)
                    guard abs(gap - 20) <= 1 else { throw fail("confirmation spacing \(gap)") }
                    print("Confirmation spacing \(gap)")
                }
            }
            if let cancel = bounds("cancel") {
                guard let accept = bounds("accept"), abs(cancel.midY - accept.midY) <= 1,
                    abs(cancel.height - accept.height) <= 1,
                    abs(accept.minX - cancel.maxX - RillSpacing.controls) <= 1,
                    abs(accept.maxX - (size.width - inset)) <= 1
                else { throw fail("misaligned confirmation actions") }
            }
            print("Dialog size \(size)")
        }

        static func verifyTool(_ state: String, store: WorkbenchStore, in window: NSWindow)
            async throws
        {
            func verifyRename(_ id: UUID?, _ name: String?) async throws {
                guard let id, let name,
                    let row = find("editable.row." + id.uuidString, in: window.contentView)
                else { throw fail("missing editable row in \(state)") }
                window.makeFirstResponder(nil)
                try await sidebarClick(row, count: 2, in: window)
                guard let field = window.firstResponder as? NSTextView, field.isFieldEditor,
                    field.string == name
                else { throw fail("double-click did not focus the name field in \(state)") }
                window.makeFirstResponder(nil)
                print("RILL_EDITOR_RENAME_OK \(state)")
            }

            switch state {
            case "help-actions":
                try await verifyHelp(in: window, store: store)
            case "dialog-actions":
                try verifyModalActions()
            case "import-destination", "import-review":
                try await verifyImport(state, store: store, in: window)
            case "request-autosave":
                try await verifyAutosave()
            case "preview-save", "save-retry", "save-notice", "delete-request", "delete-selection",
                "delete-collection", "delete-saved", "delete-long", "close-drafts":
                try await verifyEdits(state, store: store, in: window)
            case "environment-first", "tls-first", "mock-first":
                let button: String
                switch state {
                case "environment-first":
                    store.showEnvironments = true
                    button = "environment.new"
                case "mock-first":
                    store.showMocks = true
                    button = "mock.new"
                default:
                    store.showTLS = true
                    button = "tls.new"
                }
                try await Task.sleep(for: .milliseconds(600))
                guard let sheet = window.attachedSheet else { throw fail("missing \(state) sheet") }
                let size = sheet.frame.size
                try await click(button, in: sheet)
                try await Task.sleep(for: .milliseconds(500))
                guard sheet.frame.width > size.width, sheet.frame.height > size.height else {
                    throw fail(
                        "\(state) failed to expand from \(size) to editor at \(sheet.frame.size)")
                }
                let prefix = String(button.prefix(while: { $0 != "." }))
                try verifyFooter(prefix, in: sheet)
                if state == "mock-first" {
                    try await click("mock.addRoute", in: sheet)
                    guard store.workspace.mockProjects?.first?.routes.count == 1 else {
                        throw fail("first route")
                    }
                    try verifyFooter("mock", in: sheet)
                }
                if state == "environment-first" {
                    guard store.workspace.environments.count == 1,
                        store.workspace.environments.first?.isDefault != true
                    else { throw fail("unexpected default environment") }
                }
                // Each manager presents its destructive action over an existing sheet.
                try await click(prefix + ".delete", in: sheet)
                try await Task.sleep(for: .milliseconds(500))
                guard let prompt = sheet.attachedSheet else { throw fail("missing deletion sheet") }
                try verifyDialog(prompt)
                try await click("confirmation.cancel", in: prompt)
                try await Task.sleep(for: .milliseconds(300))
                try verifyFooter(prefix, in: sheet)
            case "mock-project", "mock-routes", "mock-json", "mock-calls":
                if state == "mock-json" { try await click("tab.JSON", in: window) }
                if state == "mock-calls" { try await click("tab.Calls", in: window) }
                try verifyFooter("mock", in: window)
                if state == "mock-project" {
                    let project = store.workspace.mockProjects?.first
                    try await verifyRename(project?.id, project?.name)
                }
            case "tls-profiles":
                try verifyFooter("tls", in: window)
                let profile = store.workspace.tlsProfiles?.first
                try await verifyRename(profile?.id, profile?.name)
            case "environment-editor":
                try verifyFooter("environment", in: window)
                let environment = store.workspace.environments.first
                try await verifyRename(environment?.id, environment?.name)
            case "authentication-profiles":
                try verifyFooter("auth", in: window)
                let profile = store.workspace.authProfiles?.first
                try await verifyRename(profile?.id, profile?.name)
            case "authentication-secrets":
                try await click("secret.row", in: window)
                try verifyFooter("secret", in: window)
            case "api-mocks":
                try await click("tab.Mocks", in: window)
                try verifyFooter("mock", in: window)
            case "api-inspection": try await click("tab.Inspection", in: window)
            case "folder-sync": try await click("tab.Folder sync", in: window)
            case "sharing": try await click("tab.Read-only sharing", in: window)
            case "extensions": try await click("tab.Local extensions", in: window)
            case "workflow":
                func verifySections() throws {
                    func rect(_ name: String) throws -> NSRect {
                        guard let view = find("workflow." + name, in: window.contentView) else {
                            throw fail(name)
                        }
                        return view.convert(view.bounds, to: nil)
                    }
                    window.contentView?.layoutSubtreeIfNeeded()
                    let a = try rect("assertions")
                    let b = try rect("extractions")
                    guard abs(a.minX - b.minX) < 1, abs(a.width - b.width) < 1, a.minY >= b.maxY
                    else { throw fail("workflow sections are not aligned and stacked") }
                }
                guard let original = store.selected, let response = store.response,
                    original.assertions?.isEmpty != false, original.extractions?.isEmpty != false
                else { throw fail("workflow suggestions changed the draft") }
                try verifySections()
                try await click("Capture variable", in: window)
                guard let capture = store.selected?.extractions?.first, capture.kind == .json,
                    capture.selector == "$.ok", capture.variable == "isHealthy",
                    store.selected?.assertions == original.assertions
                else { throw fail("unexpected suggested capture") }
                try await click("Add assertion", in: window)
                guard let assertion = store.selected?.assertions?.first,
                    assertion.kind == .jsonEquals, assertion.selector == "$.ok",
                    assertion.expected == "true", store.selected?.extractions == [capture]
                else { throw fail("lost companion assertion after accepting capture") }
                try verifySections()
                try await click("Capture variable", in: window)
                try await click("Add assertion", in: window)
                guard store.selected?.extractions?.count == 2,
                    store.selected?.assertions?.count == 2
                else { throw fail("workflow rows") }
                store.update(original)
                store.response = response
                try await Task.sleep(for: .milliseconds(250))
                try verifySections()
                print("RILL_WORKFLOW_SUGGESTIONS_OK")
            case "runner-matrix", "runner-load":
                try await click(
                    state == "runner-matrix" ? "tab.Environment matrix" : "tab.Load test",
                    in: window)
            case "tls-retry-local":
                // This state requires scripts/tls-fixture.py. Only send a synthetic loopback request.
                guard var request = store.selected else { throw fail("missing request") }
                request.url = "https://localhost:18750/json"
                request.method = .GET
                request.bodyMode = RequestBodyMode.none
                request.body = ""
                store.update(request)
                for action in ["confirmation.cancel", "confirmation.accept", "confirmation.cancel"]
                {
                    store.send()
                    for _ in 0..<100 where window.attachedSheet == nil {
                        try await Task.sleep(for: .milliseconds(50))
                    }
                    guard let sheet = window.attachedSheet,
                        store.certificateRetry?.target.displayOrigin == "https://localhost:18750"
                    else {
                        throw fail("missing certificate confirmation")
                    }
                    try await Task.sleep(for: .milliseconds(350))
                    try verifyDialog(sheet)
                    try await click(action, in: sheet)
                    for _ in 0..<100 where store.running || window.attachedSheet != nil {
                        try await Task.sleep(for: .milliseconds(50))
                    }
                    guard store.certificateRetry == nil, store.selected == request,
                        store.response?.status == (action == "confirmation.accept" ? 200 : nil)
                    else { throw fail(action) }
                }
            default: return
            }
            try await Task.sleep(for: .milliseconds(350))
            print("RILL_TOOLS_OK \(state)")
        }

        /// Exercise AppKit's modal run loop on synthetic decisions only. A timeout
        /// closes the test panel if keyboard focus or hit testing regresses.
        private static func verifyModalActions() throws {
            func exercise<T>(
                _ layout: RillDialogLayout, _ control: String, _ show: () -> T
            ) throws -> T {
                var sent = false
                var timedOut = false
                let timeout = Timer(
                    fire: Date(timeIntervalSinceNow: 4), interval: 0, repeats: false
                ) { _ in
                    MainActor.assumeIsolated {
                        timedOut = true
                        NSApp.abortModal()
                    }
                }
                let click = Timer(
                    fire: Date(timeIntervalSinceNow: 0.45), interval: 0, repeats: false
                ) { _ in
                    MainActor.assumeIsolated {
                        print(
                            "Modal \(control) size \(String(describing: NSApp.modalWindow?.contentView?.bounds))"
                        )
                        guard let panel = NSApp.modalWindow, let view = panel.contentView,
                            abs(view.bounds.width - layout.width) <= 1,
                            abs(
                                view.bounds.height
                                    - (control.hasPrefix("confirmation.") ? 260 : layout.height))
                                <= 1,
                            let mark = find(control, in: view)
                        else {
                            NSApp.abortModal()
                            return
                        }
                        let rect = mark.convert(mark.bounds, to: nil)
                        let point = NSPoint(x: rect.midX, y: rect.midY)
                        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                            guard
                                let event = NSEvent.mouseEvent(
                                    with: type, location: point, modifierFlags: [],
                                    timestamp: ProcessInfo.processInfo.systemUptime,
                                    windowNumber: panel.windowNumber, context: nil, eventNumber: 1,
                                    clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
                            else {
                                NSApp.abortModal()
                                return
                            }
                            NSApp.postEvent(event, atStart: false)
                        }
                        sent = true
                    }
                }
                RunLoop.main.add(timeout, forMode: .modalPanel)
                RunLoop.main.add(click, forMode: .modalPanel)
                defer {
                    click.invalidate()
                    timeout.invalidate()
                }
                let result = show()
                guard sent && !timedOut else {
                    throw fail("modal control \(control), sent \(sent), timeout \(timedOut)")
                }
                return result
            }
            for accepted in [false, true] {
                let result = try exercise(
                    .decision, accepted ? "confirmation.accept" : "confirmation.cancel"
                ) {
                    confirmRillAction(
                        "Delete a sample?",
                        message: String(repeating: "Long sample text. ", count: 80),
                        action: "Delete sample", icon: "trash", destructive: true)
                }
                guard result == accepted else { throw fail("modal confirmation") }
            }
            let choice = try exercise(.form, "dialog.second") {
                chooseRillAction(
                    "Backup", detail: "Sample", icon: "archivebox",
                    first: "Workspace Only", second: "Include Drafts")
            }
            guard choice == .second else { throw fail("modal option") }
            let approved = try exercise(.review, "dialog.review") {
                runRillDialog { finish in
                    HTTPiePicker(
                        selection: HTTPieSelection(["sample"]),
                        rows: [.init("sample", "Document", "Sample.json")],
                        title: "Choose ZIP documents", subtitle: "Sample", finish: finish)
                }
            }
            guard approved == .OK else { throw fail("modal review") }
        }

        private static func verifyImport(
            _ state: String, store: WorkbenchStore, in window: NSWindow
        ) async throws {
            let original = store.workspace
            let rows = (1...36).map { number in
                [
                    "name": "Check customer profile \(number)",
                    "request": "https://api.example.test/customers/\(number)",
                ]
            }
            let source = try PostmanImporter.parse(
                JSONSerialization.data(withJSONObject: [
                    "info": ["schema": "https://example.test/v2.1.0/schema", "name": "Customers"],
                    "item": rows, "event": [["listen": "test"]],
                    "variable": [["key": "region", "value": "west"]],
                ]))
            func sheet(_ controls: [String]) async throws -> NSWindow {
                for _ in 0..<60 where window.attachedSheet == nil {
                    try await Task.sleep(for: .milliseconds(50))
                }
                try await Task.sleep(for: .milliseconds(450))
                guard let panel = window.attachedSheet, let view = panel.contentView
                else { throw fail("missing import sheet") }
                view.layoutSubtreeIfNeeded()
                for name in controls {
                    guard let mark = find("import." + name, in: view),
                        !mark.bounds.isEmpty,
                        view.bounds.insetBy(dx: 16, dy: 16).contains(
                            mark.convert(mark.bounds, to: view))
                    else { throw fail("clipped import control \(name)") }
                }
                return panel
            }
            let choice = Task {
                await store.chooseDestination(source, in: window, canCreate: true)
            }
            let picker = try await sheet(["destination", "review"])
            if state == "import-destination" { return }
            try await click("import.destination", in: picker, trailing: true)
            _ = try await sheet(["name", "review"])
            try await click("import.review", in: picker)
            guard let destination = await choice.value, destination.create == "Imported workspace"
            else { throw fail("new workspace choice") }
            let plan = try ForeignImportPlan(
                source, current: destination.baseline(original), metadata: destination.metadata)
            func review() async -> Bool {
                await presentImportSheet(in: window) { finish in
                    ImportReview(
                        format: ForeignImportFormat.postman.rawValue,
                        destination: destination.summary(currentName: "Preview"),
                        preview: plan.preview, finish: finish)
                }
            }
            let controls = ["counts", "requests", "notes", "cancel", "apply"]
            let preview = Task { await review() }
            try await click("import.cancel", in: sheet(controls))
            guard await !preview.value, store.workspace == original else {
                throw fail("cancelled import changed workspace")
            }
            let confirmation = Task { await review() }
            try await click("import.apply", in: sheet(controls))
            guard await confirmation.value, store.workspace == original else {
                throw fail("preview must return approval without writing the plan")
            }
            Task { _ = await review() }
            _ = try await sheet(controls)
        }

        private static func verifyEdits(_ state: String, store: WorkbenchStore, in window: NSWindow)
            async throws
        {
            guard var request = store.selected else { throw fail("missing sample request") }
            let collection = RequestCollection(name: "Customer API")
            if state == "delete-collection" {
                store.workspace.collections = [collection]
                store.workspace.requests[0].collectionID = collection.id
                request.collectionID = collection.id
            }
            if state == "save-retry" || state == "save-notice" { store.failNextSampleSave = true }
            if state == "delete-saved" {
                store.workspace.requests[0].name = "Inspect a response"
            } else {
                request.name =
                    state == "delete-long"
                    ? "Inspect a response for a customer with multiple active subscriptions "
                        + "and an outstanding invoice in the staging environment"
                    : "Create a customer record"
                store.update(request)
            }
            try await Task.sleep(for: .milliseconds(200))
            func sheet() async throws -> NSWindow {
                try await Task.sleep(for: .milliseconds(850))
                guard let sheet = window.attachedSheet else { throw fail("missing \(state) sheet") }
                try verifyDialog(sheet)
                return sheet
            }
            switch state {
            case "delete-saved", "delete-long":
                store.deleteRequests([request.id])
                let dialog = try await sheet()
                guard store.deletion?.requestIDs == [request.id],
                    let content = dialog.contentView,
                    content.bounds.height <= 261,
                    (content.bounds.height > RillDialogLayout.decision.height + 1)
                        == (state == "delete-long"),
                    let title = find("confirmation.title", in: content),
                    (title.bounds.height > 30) == (state == "delete-long")
                else { throw fail("dialog did not fit the deletion message") }
            case "delete-request", "delete-selection", "delete-collection":
                if state == "delete-selection" {
                    var other = RequestDraft()
                    other.name = "List customers"
                    store.workspace.requests.append(other)
                }
                let ids = store.workspace.requests.map(\.id)
                func present() {
                    if state != "delete-collection" {
                        store.deleteRequests(ids)
                    } else {
                        store.deleteCollection(collection)
                    }
                }
                present()
                try await click("confirmation.cancel", in: sheet())
                try await Task.sleep(for: .milliseconds(250))
                guard store.deletion == nil, store.selected == request,
                    store.workspace.requests.contains(request)
                else { throw fail("cancel discarded edits") }
                let original = store.workspace
                try await Task.sleep(for: .milliseconds(350))
                present()
                try await click("confirmation.accept", in: sheet())
                try await Task.sleep(for: .milliseconds(250))
                guard store.workspace.requests.isEmpty, store.workspace.collections.isEmpty,
                    store.dirtyCount == 0, store.editor.openTabs.isEmpty, store.error == nil
                else {
                    throw fail(
                        "confirmed deletion, remaining requests \(store.workspace.requests.count), tabs \(store.editor.openTabs.count), drafts \(store.dirtyCount), pending \(store.deletion != nil), error \(store.error != nil)"
                    )
                }
                store.workspace = original
                store.selection = request.id
                store.update(request)
                present()
                _ = try await sheet()
            case "close-drafts":
                request.url = "partly-typed.example"
                store.update(request)
                try await click("request.name", in: window)
                guard let field = window.firstResponder as? NSTextView, field.isFieldEditor,
                    field.string == request.name
                else { throw fail("request title editing") }
                request.name = "Latest customer request"
                field.insertText(
                    request.name,
                    replacementRange: NSRange(location: 0, length: field.string.utf16.count))
                try await Task.sleep(for: .milliseconds(300))
                guard window.firstResponder === field, store.selected == request,
                    !store.hasUnsavedChanges
                else {
                    throw fail("autosave changed the URL or interrupted typing")
                }
                field.insertText(
                    "!", replacementRange: NSRange(location: field.string.utf16.count, length: 0))
                request.name += "!"
                store.closeTab(request.id)
                try await Task.sleep(for: .milliseconds(350))
                guard window.attachedSheet == nil, store.editor.openTabs.isEmpty,
                    store.workspace.requests.contains(request), !store.hasUnsavedChanges
                else { throw fail("automatic save on close") }
                store.reopenTab()
                guard store.selected == request else { throw fail("reopen after close") }
                store.newRequest()
                guard var other = store.selected else { throw fail("new request") }
                other.name = "Second request"
                store.update(other)
                store.closeTabs(.all)
                try await Task.sleep(for: .milliseconds(350))
                guard window.attachedSheet == nil, store.editor.openTabs.isEmpty,
                    store.workspace.requests.contains(request),
                    store.workspace.requests.contains(other),
                    !store.hasUnsavedChanges, await store.flushPendingChanges()
                else { throw fail("automatic save on close all") }
                store.reopenTab()
                guard store.selected == other else { throw fail("reopen after close all") }
            default:
                try await Task.sleep(for: .milliseconds(400))
                if state == "save-retry" || state == "save-notice" {
                    guard store.failedSave != nil, store.hasUnsavedChanges,
                        store.workspace.requests.contains(request), store.error == nil,
                        window.attachedSheet == nil
                    else { throw fail("failed autosave lost edits or interrupted typing") }
                    try await click("save.review", in: window)
                    let failed = try await sheet()
                    if state == "save-notice" { return }
                    try await click("save.cancel", in: failed)
                    try await Task.sleep(for: .milliseconds(350))
                    try await click("save.review", in: window)
                    try await click("save.retry", in: sheet())
                    try await Task.sleep(for: .milliseconds(350))
                }
                guard store.workspace.requests.contains(request), store.failedSave == nil,
                    !store.hasUnsavedChanges, await store.checkpoint(), !store.checkpointFailed,
                    store.error == nil, window.attachedSheet == nil
                else { throw fail("sample autosave or checkpoint") }
                store.closeTab(request.id)
                store.reopenTab()
                guard store.selected == request else { throw fail("reopen after saving") }
                try await Task.sleep(for: .milliseconds(250))
            }
            print("Verified sample edits for \(state)")
        }
    }
#endif
