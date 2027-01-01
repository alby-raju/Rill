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
            case "workspace-backup": return host(WorkspaceBackupReview(finish: { _ in }))
            case "find-request":
                for name in ["List orders", "Get invoice", "Service health", "Order status"] {
                    var sample = RequestDraft()
                    sample.name = name
                    sample.url =
                        "https://example.test/"
                        + name.lowercased().replacingOccurrences(of: " ", with: "-")
                    store.workspace.requests.append(sample)
                }
                return nil
            case "auth-compact":
                var profile = AuthenticationProfile()
                profile.name = "Sample service"
                profile.credentialVariable = ""
                store.workspace.authProfiles = [profile]
                return host(AuthenticationManager())
            case "tls-compact":
                var profile = TLSProfile()
                profile.name = "Test"
                profile.mode = .insecure
                store.workspace.tlsProfiles = [profile]
                return host(TLSManagerView())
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
            case "search-short":
                var health = RequestDraft()
                health.name = "Local health check"
                health.url = "https://example.test/health"
                store.workspace.requests.append(health)
                store.selection = nil
                return nil
            case "api-setup", "api-import-review":
                let spec = """
                    swagger: '2.0'
                    info: {title: Pet API, version: '1'}
                    host: pets.example.test
                    basePath: /v2
                    schemes: [http, https]
                    securityDefinitions:
                      petAuth: {type: oauth2, flow: implicit, authorizationUrl: 'https://pets.example.test/auth', scopes: {write: Write}}
                    paths:
                      /pet:
                        post:
                          summary: Add a new pet to the store
                          operationId: addPet
                          tags: [Pet]
                          security: [{petAuth: [write]}]
                          parameters:
                            - {name: body, in: body, required: true, schema: {type: object, properties: {name: {type: string}}}}
                          responses:
                            '405': {description: Invalid input}
                      /pet/{petId}:
                        get:
                          summary: Find a pet
                          tags: [Pet]
                          parameters:
                            - {name: petId, in: path, required: true, type: integer}
                          responses:
                            '200': {description: Found, schema: {type: object}}
                    """
                let api = try? APIDefinitionLoader.parse(
                    Data(spec.utf8), location: "https://pets.example.test/v2/swagger.json")
                if state == "api-import-review", let api,
                    let plan = try? APIImportPlan(api, current: Workspace(), checkExamples: true)
                {
                    return host(DefinitionReview(plan: plan, refreshing: false) { _ in })
                }
                store.response = nil
                return host(APIToolsView(definition: api))
            case "api-operations":
                let spec = """
                    openapi: 3.1.0
                    info: {title: Customer API}
                    servers: [{url: 'https://example.test'}]
                    paths:
                      /customers:
                        get:
                          summary: List customers
                          operationId: listCustomers
                          tags: [Customers]
                          responses:
                            '200':
                              content:
                                application/json:
                                  schema: {type: array, items: {type: string}}
                        post:
                          summary: Create a customer
                          operationId: createCustomer
                          responses:
                            '201': {description: Created}
                      /customers/{id}:
                        parameters:
                          - {name: id, in: path, required: true, schema: {type: integer}}
                        get:
                          summary: Find a customer
                          operationId: getCustomer
                          responses:
                            '200': {description: Found}
                    """
                let api = try? APIDefinitionLoader.parse(Data(spec.utf8), location: "sample.yaml")
                store.response = response(for: request, state: "response-passed")
                return host(APIToolsView(definition: api))
            case "api-saved":
                store.workspace.apiDefinitions = [
                    APIDefinitionSource(
                        location: "orders.yaml", title: "Sample orders", version: "1.0",
                        snapshot: Data(SpecWalkthrough.sample.utf8))
                ]
                return host(APIToolsView())
            case "api-definitions", "api-address", "api-locations", "api-private", "api-signin",
                "mock-port", "api-sample", "api-mocks", "api-inspection":
                var list = MockRoute()
                list.path = "/orders"
                var one = MockRoute()
                one.path = "/orders/{id}"
                var create = MockRoute()
                create.method = .POST
                create.path = "/orders"
                create.status = 201
                store.workspace.mockProjects = [
                    MockProject(name: "Orders API", routes: [list, one, create]),
                    MockProject(name: "Sample API", routes: [MockRoute()]),
                ]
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
                        origin: "https://api.apps.sandbox.test", cancel: {}, sendOnce: {},
                        saveProfile: { _ in }))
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
            if prefix == "environment" {
                for name in ["new", "close", "actions", "Compare"] {
                    guard let mark = find("environment." + name, in: window.contentView),
                        !mark.visibleRect.isEmpty
                    else { throw fail("Missing environment control " + name) }
                    let rect = mark.convert(mark.bounds, to: nil)
                    guard rect.minX >= 0, rect.maxX <= window.frame.width,
                        name != "close" || rect.midX > window.frame.width * 0.8
                    else { throw fail("Environment layout " + name) }
                }
                return
            }
            let actions =
                prefix == "mock" ? ["new", "import", "actions"] : ["new", "delete"]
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
                find("dialog.close", in: view) != nil
            else { throw fail("unexpected dialog size \(size)") }
            if let text {
                guard let footer = bounds("footer"), abs(text.minX - footer.minX) <= 1,
                    !text.intersects(footer), view.bounds.contains(text),
                    abs(size.height - layout.height) <= 1,
                    abs(footer.maxX - (size.width - inset)) <= 1
                else { throw fail("misaligned confirmation content") }

            }
            if let cancel = bounds("cancel") {
                guard let accept = bounds("accept"), abs(cancel.midY - accept.midY) <= 1,
                    abs(cancel.height - accept.height) <= 1,
                    cancel.minX - accept.maxX >= RillSpacing.controls - 1,
                    abs(cancel.maxX - (size.width - inset)) <= 1,
                    view.bounds.contains(accept), view.bounds.contains(cancel)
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
            case "explain-tool":
                try await verifyDiscovery(store: store, window: window)
            case "explain-label", "explain-search", "explain-terms":
                try await verifyExplanation(state, store: store, window: window)
            case "settings-numbers":
                try await verifyNumbers(store: store, window: window)
            case "runner-results", "runner-previous", "matrix-results", "load-results":
                try await verifyResults(state, store: store, window: window)
            case "guide-headers", "guide-tls", "guide-sse", "guide-mqtt", "guide-settings":
                try await verifyGuide(state, store: store, window: window)
            case "header-hint", "header-browser", "header-choice":
                try await verifySuggestions(state, store: store, window: window)
            case "local-checks":
                try await verifyQueryChecks(store: store, window: window)
            case "runner-flight", "matrix-flight", "load-flight", "runner-cancel":
                try await verifyRunnerActivity(state, store: store, window: window)
            case "help-actions":
                try await verifyHelp(in: window, store: store)
            case "dialog-actions":
                try await verifySheetActions(in: window, store: store)
            case "escape-layers":
                try await verifyEscapeLayers(in: window, store: store)
            case "variable-list":
                try seedReviewEnvironments(store, base: "http://127.0.0.1")
                try await click("variables.browse", in: window)
                guard window.attachedSheet != nil else { throw fail("variable browser") }
            case "import-destination", "import-review":
                try await verifyImport(state, store: store, in: window)
            case "request-autosave":
                try await verifyAutosave()
            case "preview-save", "save-retry", "save-notice", "delete-request", "delete-selection",
                "delete-collection", "delete-saved", "delete-long", "close-drafts":
                try await verifyEdits(state, store: store, in: window)
            case "workbench-review":
                let server = MockServer()
                defer { Task { await server.stop() } }
                openAgentSample(in: store)
                try await prepareWorkbenchReview(store, server: server)
                try await Task.sleep(for: .milliseconds(700))
                guard window.attachedSheet != nil, store.showToolBrowser,
                    WorkspaceTool.groups.flatMap(\.tools).allSatisfy({ $0.isAvailable(in: store) }),
                    store.workspace.environments.count == 4,
                    store.workspace.apiDefinitions?.count == 1,
                    store.selected?.url == "{{baseUrl}}/{{apiVersion}}/customers"
                else { throw fail("workspace review destinations") }
                // An ordinary click still opens the tool after adding Option-click help.
                guard let browser = window.attachedSheet else { throw fail("tool browser") }
                try await click("explain.Environments", in: browser)
                for _ in 0..<30 where !store.showEnvironments {
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard store.showEnvironments, !store.showToolBrowser else {
                    throw fail("opening Environments from the tool browser")
                }
                try await Task.sleep(for: .milliseconds(450))
                store.showEnvironments = false
                try await Task.sleep(for: .milliseconds(500))
                store.send()
                for _ in 0..<120 where store.running || store.response == nil {
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard store.response?.status == 200 else {
                    throw fail("preview server did not answer")
                }
                print("RILL_WORKBENCH_REVIEW_OK")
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
                if state == "environment-first" {
                    guard let form = sheet.attachedSheet else { throw fail("new environment form") }
                    try await click("environment.name", in: form)
                    guard let editor = form.firstResponder as? NSTextView, editor.isFieldEditor
                    else { throw fail("environment name focus") }
                    editor.insertText("Local", replacementRange: editor.selectedRange())
                    try await Task.sleep(for: .milliseconds(150))
                    try await click("environment.create", in: form)
                    try await Task.sleep(for: .milliseconds(750))
                }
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
                        store.workspace.environments.first?.name == "Local",
                        store.workspace.environments.first?.inheritance(
                            in: store.workspace.environments) == .standalone,
                        store.workspace.selectedEnvironmentID == nil,
                        store.workspace.environments.first?.isDefault != true
                    else { throw fail("unexpected default environment") }
                }
                // Each manager presents its destructive action over an existing sheet.
                if state == "environment-first" || state == "mock-first" {
                    try await click(prefix + ".actions", in: sheet)
                    guard
                        let panel = sheet.childWindows?.first(where: {
                            find(prefix + ".delete", in: $0.contentView) != nil
                        })
                    else { throw fail(prefix + " action menu") }
                    if state == "mock-first" {
                        guard let button = find("mock.actions", in: sheet.contentView),
                            find("mock.export", in: panel.contentView) != nil
                        else { throw fail("mock project actions") }
                        let trigger = sheet.convertToScreen(button.convert(button.bounds, to: nil))
                        guard sheet.frame.contains(panel.frame), panel.frame.minY > trigger.maxY,
                            abs(panel.frame.maxX - trigger.maxX) <= 1
                        else { throw fail("mock menu \(panel.frame) outside footer \(trigger)") }
                        print("RILL_MOCK_MENU_OK")
                    }
                    try await click(prefix + ".delete", in: panel)
                } else {
                    try await click(prefix + ".delete", in: sheet)
                }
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
            case "environment-editor", "environment-compare":
                try verifyFooter("environment", in: window)
                let active = store.workspace.selectedEnvironmentID
                guard
                    let other = store.workspace.environments.first(where: { $0.name == "Staging" }),
                    let shared = store.workspace.environments.first(where: { $0.isDefault == true })
                else { throw fail("missing environments") }
                try await click("editable.row." + other.id.uuidString, in: window)
                try await click("environment.standalone", in: window)
                guard
                    store.workspace.environments.first(where: { $0.id == other.id })?.parentID
                        == nil
                else { throw fail("detach parent") }
                try await click("environment.inherit", in: window)
                guard let trigger = find("environment.inherit", in: window.contentView),
                    let panel = window.childWindows?.first(where: {
                        find("actions", in: $0.contentView) != nil
                    }),
                    panel.frame.maxY
                        <= window.convertToScreen(trigger.convert(trigger.bounds, to: nil)).minY
                else { throw fail("inheritance picker must open down") }
                try await click("environment.pin." + shared.id.uuidString, in: panel)
                try await click("environment.Compare", in: window)
                guard store.workspace.selectedEnvironmentID == active,
                    store.workspace.environments.first(where: { $0.id == other.id })?.inheritance(
                        in: store.workspace.environments) == .pinned(shared.id)
                else { throw fail("pinning changed active environment") }
                if state == "environment-editor" {
                    try await click("environment.Editor", in: window)
                    try await verifyEnvironmentSwitch(
                        store: store, window: window, target: other.id)
                    try await verifyRename(other.id, other.name)
                    try await click("environment.cancelRename", in: window)
                }
                print("RILL_ENVIRONMENT_PICKER_OK")
            case "authentication-profiles":
                try verifyFooter("auth", in: window)
                let profile = store.workspace.authProfiles?.first
                try await verifyRename(profile?.id, profile?.name)
            case "authentication-secrets":
                try await click("secret.row", in: window)
                try verifyFooter("secret", in: window)
            case "api-saved":
                guard let form = find("api.sourceForm", in: window.contentView),
                    find("picker.Import or refresh", in: window.contentView) != nil,
                    form.visibleRect.contains(form.bounds.insetBy(dx: 1, dy: 1))
                else { throw fail("saved definitions must fit without scrolling") }
                print("RILL_SAVED_SPEC_FIT_OK")
            case "api-sample":
                let original = store.workspace
                let response = store.response?.id
                try await click("api.paste", in: window)
                try await click("api.paste", in: window)
                try await click("api.sample", in: window)
                try await click("api.example", in: window)
                guard find("api.passed", in: window.contentView) != nil,
                    find("api.row.POST /orders", in: window.contentView) != nil,
                    !store.workspace.needsSave(comparedTo: original), !store.running,
                    store.response?.id == response
                else { throw fail("offline starter spec") }
                print("RILL_API_SAMPLE_OK")
            case "assistant-setup", "assistant-ready", "assistant-other":
                try await click("assistant.ChatGPT desktop", in: window)
                try await click("assistant.server", in: window)
                try await click("assistant.back", in: window)
                try await click("assistant.back", in: window)
                let other = state == "assistant-other"
                try await click(
                    other ? "assistant.Other MCP app" : "assistant.Bob Shell", in: window)
                guard find("assistant.setup", in: window.contentView) != nil else {
                    throw fail("missing assistant setup")
                }
                if state != "assistant-setup" {
                    try await click("assistant.setup", in: window)
                    let board = MessageClipboard.previewBoard
                    if other {
                        guard let json = board.string(forType: .string),
                            let settings = try JSONSerialization.jsonObject(with: Data(json.utf8))
                                as? [String: [String: [String: Any]]],
                            settings["mcpServers"]?["rill"]?["args"] as? [String] == [
                                "mcp", "--api", "--native-approval",
                            ]
                        else { throw fail("MCP connection settings") }
                    } else {
                        try await click("assistant.command", in: window)
                        guard board.string(forType: .string)?.hasSuffix(" && bob chat") == true
                        else {
                            throw fail("Bob launch command")
                        }
                    }
                    try await click("assistant.prompt", in: window)
                    guard board.string(forType: .string) == MCPSetup.prompt else {
                        throw fail("assistant prompt")
                    }
                }
                print("RILL_ASSISTANTS_OK")
            case "api-setup":
                let original = store.workspace
                guard find("api.setupAll", in: window.contentView) != nil,
                    find("api.example", in: window.contentView) == nil
                else {
                    throw fail("undocumented success example")
                }
                try await click("api.body", in: window)
                try await click("api.body", in: window)
                try await click("api.alternative", in: window)
                try await click("api.example", in: window)
                guard find("api.passed", in: window.contentView) != nil,
                    !store.workspace.needsSave(comparedTo: original), !store.running,
                    store.response == nil
                else { throw fail("offline example suggestion") }
                try await click("api.row.POST /pet", in: window)
                print("RILL_API_SETUP_OK")
            case "api-operations":
                let original = store.workspace
                let captured = store.response?.id
                try await click("api.response", in: window)
                guard find("api.failed", in: window.contentView) != nil else {
                    throw fail("expected array contract to reject the object response")
                }
                try await click("api.row.POST /customers", in: window)
                guard find("api.failed", in: window.contentView) == nil else {
                    throw fail("previous check survived a change of operation")
                }
                try await click("api.row.GET /customers", in: window)
                try await click("api.example", in: window)
                guard find("api.passed", in: window.contentView) != nil,
                    !store.workspace.needsSave(comparedTo: original), !store.running,
                    store.response?.id == captured
                else { throw fail("offline operation example") }
                print("RILL_API_OPERATIONS_OK")
            case "api-locations":
                guard find("api.location.3", in: window.contentView) != nil else {
                    throw fail("missing fourth documentation path")
                }
                try await click("explain.Spec locations", in: window, modifiers: .option)
                guard
                    let panel = window.childWindows?.first(where: {
                        $0.isVisible && find("definition.Spec locations", in: $0.contentView) != nil
                    }), find("api.location.3", in: window.contentView) != nil
                else {
                    throw fail("explaining spec locations changed the list")
                }
                try await key("\u{1b}", 53, in: panel)
                guard !panel.isVisible else { throw fail("spec explanation did not close") }
                // SwiftUI keeps the outgoing controls mounted until the disclosure settles.
                func switchOptions(_ button: String, showing: String, hiding: String) async throws {
                    try await click(button, in: window)
                    for _ in 0..<30 {
                        if find(showing, in: window.contentView) != nil,
                            find(hiding, in: window.contentView) == nil
                        {
                            return
                        }
                        try await Task.sleep(for: .milliseconds(50))
                    }
                    throw fail(button + " should show " + showing + " and hide " + hiding)
                }
                let path = "api.location.3"
                let certificate = "explain.Server certificate"
                try await switchOptions("api.access", showing: certificate, hiding: path)
                try await switchOptions("api.locations", showing: path, hiding: certificate)
                print("RILL_SPEC_OPTIONS_OK")
            case "find-request", "search-shortcuts", "search-matches", "search-short":
                if state == "search-shortcuts" {
                    let request = store.selected
                    _ = try await openSearch(in: window, shortcut: true)
                    try await key(
                        "w", 13, in: window, throughApplication: true, modifiers: .command)
                    guard window.isVisible, !store.showPalette, store.selected == request else {
                        throw fail("⌘W should close only Search")
                    }
                    print("RILL_SEARCH_SHORTCUTS_OK")
                    return
                }
                let field = try await openSearch(in: window)
                if state == "find-request" { return }
                let query = state == "search-short" ? "h" : "mock"
                if state == "search-short" {
                    guard
                        GlobalSearchResult.results(query, in: store).first?.subtitle
                            == "GET   /health"
                    else {
                        throw fail("short request match")
                    }
                }
                field.insertText(query, replacementRange: field.selectedRange())
                try await Task.sleep(for: .milliseconds(550))
                guard let palette = find("search.palette", in: window.contentView),
                    window.attachedSheet == nil
                else { throw fail("in-window results") }
                guard window.firstResponder === field, field.string == query else {
                    throw fail("lost search focus")
                }
                guard palette.bounds.height > 68,
                    palette.visibleRect.contains(palette.bounds.insetBy(dx: 1, dy: 1))
                else {
                    throw fail("expanded search \(palette.bounds), visible \(palette.visibleRect)")
                }
                print("RILL_SEARCH_SIZING_OK 68 -> \(palette.bounds.height)")
            case "api-mocks", "mock-port":
                try await click("tab.Mocks", in: window)
                try verifyFooter("mock", in: window)
                let projects = store.workspace.mockProjects
                guard let first = projects?.first?.routes.first else {
                    throw fail("sample mock route")
                }
                guard let initial = find("mock.assignment", in: window.contentView),
                    find("mock.number", in: window.contentView) == nil,
                    find("mock.applyPort", in: window.contentView) == nil
                else { throw fail("automatic port controls") }
                try await sidebarClick(initial, x: initial.bounds.width * 0.75, in: window)
                try await click("mock.cancelPort", in: window)
                try await Task.sleep(for: .milliseconds(300))
                guard let assignment = find("mock.assignment", in: window.contentView),
                    find("mock.number", in: window.contentView) == nil,
                    store.workspace.mockProjects == projects
                else { throw fail("cancel custom port") }
                try await sidebarClick(assignment, x: assignment.bounds.width * 0.75, in: window)
                try await click("mock.number", in: window)
                guard let editor = window.firstResponder as? NSTextView, editor.isFieldEditor else {
                    throw fail("custom port editor focus")
                }
                editor.insertText("65536", replacementRange: editor.selectedRange())
                try await click("mock.applyPort", in: window)
                guard projects == store.workspace.mockProjects,
                    find("mock.number", in: window.contentView) != nil
                else {
                    throw fail("invalid port was accepted")
                }
                editor.insertText("8080", replacementRange: NSRange(location: 0, length: 5))
                try await Task.sleep(for: .milliseconds(300))
                var lastFrame: NSRect?
                for key in ["assignment", "number", "range", "applyPort", "cancelPort"] {
                    guard let control = find("mock." + key, in: window.contentView) else {
                        throw fail("missing port control " + key)
                    }
                    let frame = control.convert(control.bounds, to: nil)
                    if let previous = lastFrame {
                        guard previous.maxX <= frame.minX, abs(previous.midY - frame.midY) < 3
                        else {
                            throw fail("port control placement " + key)
                        }
                    }
                    lastFrame = frame
                }
                if state == "mock-port" { return }
                try await click("mock.applyPort", in: window)
                guard store.workspace.mockProjects?.first?.port == 8080 else {
                    throw fail("custom port was not applied")
                }
                guard let toggle = find("mock.assignment", in: window.contentView),
                    find("mock.number", in: window.contentView) != nil,
                    find("mock.applyPort", in: window.contentView) == nil
                else {
                    throw fail("saved custom port controls")
                }
                try await sidebarClick(toggle, x: toggle.bounds.width * 0.25, in: window)
                try await click("mock.applyPort", in: window)
                print("RILL_MOCK_PORT_OK cancelled, invalid, custom, automatic")
                try await click("mock.route." + first.id.uuidString, in: window)
                try await click("mock.backToRoutes", in: window)
                guard projects == store.workspace.mockProjects else {
                    throw fail("mock navigation changed project")
                }
                print("RILL_MOCK_NAVIGATION_OK")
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
            case "tls-saved-local", "tls-http-local":
                guard var request = store.selected else { throw fail("missing request") }
                request.url = "https://localhost:18750/json"
                request.method = .GET
                request.bodyMode = RequestBodyMode.none
                request.body = ""
                store.update(request)
                if state == "tls-http-local" {
                    try await verifyInsecureTLSSend(in: window, store: store)
                } else {
                    try await verifySavedTrust(in: window, store: store, original: request)
                }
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
                    else {
                        throw fail(
                            action + " · running " + String(store.running) + " · sheet "
                                + String(window.attachedSheet != nil) + " · status "
                                + String(store.response?.status ?? 0) + " · active "
                                + String(NSApp.isActive))
                    }
                }
                try await verifyInsecureTLSSend(in: window, store: store)
            default: return
            }
            try await Task.sleep(for: .milliseconds(350))
            print("RILL_TOOLS_OK \(state)")
        }

        /// Exercise a menu, a nested destructive decision, a focused text editor and an
        /// AppKit panel. Escape must cancel only the frontmost presentation.
        private static func verifyEscapeLayers(in window: NSWindow, store: WorkbenchStore)
            async throws
        {
            func sheet(on owner: NSWindow) async throws -> NSWindow {
                for _ in 0..<50 where owner.attachedSheet == nil {
                    try await Task.sleep(for: .milliseconds(50))
                }
                try await Task.sleep(for: .milliseconds(350))
                guard let sheet = owner.attachedSheet else { throw fail("expected a sheet") }
                return sheet
            }
            func cancel(_ target: NSWindow) async throws {
                try await key("\u{1b}", 53, in: target)
                try await Task.sleep(for: .milliseconds(350))
            }
            var profile = AuthenticationProfile()
            profile.name = "Sample service"
            profile.secretName = "sample_access"
            store.workspace.authProfiles = [profile]
            store.workspace.namedSecrets = [NamedSecret(name: profile.secretName)]
            store.showAuthentication = true
            let auth = try await sheet(on: window)
            try await click("auth.chooseSecret", in: auth)
            guard let trigger = find("auth.chooseSecret", in: auth.contentView),
                let menu = auth.childWindows?.first(where: {
                    $0.isVisible && find("actions", in: $0.contentView) != nil
                }), auth.frame.contains(menu.frame),
                menu.frame.height >= RillControlSize.standard.height,
                menu.frame.maxY
                    <= auth.convertToScreen(trigger.convert(trigger.bounds, to: nil)).minY
            else { throw fail("secret menu outside auth sheet") }
            try await cancel(menu)
            guard !menu.isVisible, window.attachedSheet === auth else { throw fail("menu escape") }
            try await click("auth.delete", in: auth)
            let confirm = try await sheet(on: auth)
            try await cancel(confirm)
            guard auth.attachedSheet == nil, window.attachedSheet === auth,
                store.workspace.authProfiles?.first == profile
            else { throw fail("confirmation escape") }
            try await cancel(auth)
            guard !store.showAuthentication, window.attachedSheet == nil else {
                throw fail("auth escape")
            }

            let editor = try await openSearch(in: window)
            editor.insertText("mock", replacementRange: editor.selectedRange())
            try await Task.sleep(for: .milliseconds(200))
            try await click("find.clear", in: window)
            guard find("search.palette", in: window.contentView)?.bounds.height == 68,
                window.firstResponder === editor, editor.string.isEmpty
            else { throw fail("return to compact search") }
            store.peerBusy = true
            try await Task.sleep(for: .milliseconds(100))
            try await key("\u{1b}", 53, in: window, throughApplication: true)
            store.peerBusy = false
            guard !store.showPalette else { throw fail("search escape during a peer write") }

            for keyPath in [
                \WorkbenchStore.showCommandImport, \.showToolBrowser,
                \.showEnvironments,
                \.showCommandExport, \.showTLS, \.showMocks, \.showRunner, \.showLiveStreams,
                \.showBrokers,
            ] {
                store[keyPath: keyPath] = true
                let tool = try await sheet(on: window)
                let focus = String(describing: type(of: tool.firstResponder ?? tool))
                let editor = (tool.firstResponder as? NSTextView)?.isFieldEditor == true
                try await cancel(tool)
                guard window.attachedSheet == nil, !store[keyPath: keyPath] else {
                    throw fail(
                        "tool escape \(keyPath) start=\(focus) editor=\(editor) attached=\(window.attachedSheet === tool) active=\(store[keyPath: keyPath])"
                    )
                }
            }
            store.settingsSection = .snapshots
            try await Task.sleep(for: .milliseconds(300))
            guard find("settings.panel", in: window.contentView) != nil,
                let escape = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                    isARepeat: false, keyCode: 53)
            else { throw fail("missing settings overlay") }
            // Route through the application, including the overlay's scoped key monitor.
            NSApp.sendEvent(escape)
            try await Task.sleep(for: .milliseconds(300))
            guard store.settingsSection == nil else { throw fail("settings escape") }
            let decision = Task {
                await presentRillDialog(in: window) { finish in
                    WorkspaceBackupReview(finish: finish).environmentObject(store)
                }
            }
            defer { decision.cancel() }
            let backup = try await sheet(on: window)
            try await cancel(backup)
            guard window.attachedSheet == nil, await decision.value == .cancel else {
                throw fail("backup escape")
            }
            print("RILL_ESCAPE_LAYERS_OK")
        }

        /// Click the actual sheet buttons from the normal run loop. Every path must
        /// return control to the presenting window, including when a task is cancelled.
        private static func verifySheetActions(in window: NSWindow, store: WorkbenchStore)
            async throws
        {
            func exercise<T: Sendable>(
                _ layout: RillDialogLayout, _ control: String,
                _ show: @escaping @MainActor () async -> T
            ) async throws -> T {
                let result = Task { @MainActor in await show() }
                defer { result.cancel() }
                // AppKit attaches the sheet before completing the key-window transition.
                // Let it take focus naturally instead of ordering the panel front ourselves.
                for _ in 0..<60 {
                    if let sheet = window.attachedSheet, sheet.isVisible, sheet.isKeyWindow,
                        find(control, in: sheet.contentView) != nil,
                        find("dialog.close", in: sheet.contentView) != nil
                    {
                        break
                    }
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard let panel = window.attachedSheet, panel.isVisible, panel.isKeyWindow else {
                    throw fail(
                        "sheet not ready for \(control), attached=\(window.attachedSheet != nil) "
                            + "active=\(NSApp.isActive)")
                }
                panel.contentView?.layoutSubtreeIfNeeded()
                guard NSApp.modalWindow == nil,
                    let view = panel.contentView,
                    abs(view.bounds.width - layout.width) <= 1,
                    abs(view.bounds.height - layout.height) <= 1,
                    find(control, in: view) != nil, find("dialog.close", in: view) != nil
                else { throw fail("missing sheet or control " + control) }
                try await clickReviewButton(control, in: panel)
                for _ in 0..<60 where window.attachedSheet != nil || !window.isKeyWindow {
                    try await Task.sleep(for: .milliseconds(50))
                }
                guard window.attachedSheet == nil else {
                    throw fail(
                        "sheet still attached after \(control), same=\(window.attachedSheet === panel) "
                            + "key=\(panel.isKeyWindow) active=\(NSApp.isActive)")
                }
                guard window.isKeyWindow else {
                    throw fail(
                        "owner lost focus after \(control), active=\(NSApp.isActive) "
                            + "otherKeyWindow=\(NSApp.keyWindow != nil)")
                }
                return await result.value
            }
            for control in ["confirmation.cancel", "dialog.close", "confirmation.accept"] {
                let result = try await exercise(.decision, control) {
                    await confirmRillActionAsync(
                        "Delete a sample?",
                        message: String(repeating: "Long sample text. ", count: 80),
                        action: "Delete sample", icon: "trash", destructive: true, in: window)
                }
                guard result == (control == "confirmation.accept") else { throw fail(control) }
            }
            let choice = try await exercise(.form, "dialog.second") {
                await presentRillDialog(in: window) { finish in
                    WorkspaceBackupReview(finish: finish).environmentObject(store)
                }
            }
            guard choice == .alertSecondButtonReturn else { throw fail("backup option") }
            let approved = try await exercise(.review, "dialog.review") {
                await presentRillDialog(in: window) { finish in
                    HTTPiePicker(
                        selection: HTTPieSelection(["sample"]),
                        rows: [.init("sample", "Document", "Sample.json")],
                        title: "Choose ZIP documents", subtitle: "Sample", finish: finish)
                }
            }
            guard approved == .OK else { throw fail("document review") }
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
                    abs(content.bounds.height - RillDialogLayout.decision.height) <= 1,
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
