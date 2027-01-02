import Combine
import RillCore
import SwiftUI

#if DEBUG
    @preconcurrency import ScreenCaptureKit
#endif

/// Debug-only, synthetic visual QA. Release builds never interpret preview arguments.
@MainActor enum RillPreview {
    #if DEBUG
        // A borderless snapshot surface normally cannot focus a text field.
        // Interactive tool checks need the same keyboard behavior as a sheet.
        private final class PreviewSurfaceWindow: NSWindow {
            override var canBecomeKey: Bool { RillPreview.checkingTools }
        }

        // Finder launches these separate review bundles without snapshot arguments.
        // Use synthetic stores even when relaunched or opened in a new window.
        private enum WorkspaceReview: String {
            case welcome = "app.rill.workbench.preview.welcome"
            case returning = "app.rill.workbench.preview.returning"
            case library = "app.rill.workbench.preview.library"
            case collection = "app.rill.workbench.preview.collection"
            case agent = "app.rill.workbench.preview.agent"
            case workbench = "app.rill.workbench.preview.workbench"
        }
        private static let workspaceReview =
            capturing ? nil : WorkspaceReview(rawValue: Bundle.main.bundleIdentifier ?? "")
        static let layoutReview =
            capturing
            ? argument("--ui-state") == "response-layout"
            : Bundle.main.bundleIdentifier == "app.rill.workbench.preview.layout"
        static let glassReview =
            Bundle.main.bundleIdentifier == "app.rill.workbench.preview.glass"
            || Bundle.main.bundleIdentifier == "app.rill.workbench.preview.menus"
        static let toolsReview =
            Bundle.main.bundleIdentifier == "app.rill.workbench.preview.tools" && !capturing
        static let buttonsReview =
            Bundle.main.bundleIdentifier == "app.rill.workbench.preview.buttons" && !capturing
        static let requestsReview =
            ["app.rill.workbench.preview.requests", "app.rill.workbench.preview.studio"]
            .contains(Bundle.main.bundleIdentifier ?? "") && !capturing
        static let chatReview =
            [
                "app.rill.workbench.preview.chat", "app.rill.workbench.preview.chat-expanded",
                "app.rill.workbench.preview.assistant", "app.rill.workbench.preview.autosave",
                "app.rill.workbench.preview.polish", "app.rill.workbench.preview.chat-review",
            ]
            .contains(Bundle.main.bundleIdentifier ?? "") && !capturing
        private static let chatServer = MockServer()
        static let interactive =
            (workspaceReview != nil || layoutReview || glassReview || toolsReview
                || buttonsReview
                || chatReview
                || requestsReview
                || Bundle.main.bundleIdentifier == "app.rill.workbench.preview.review"
                || Bundle.main.bundleIdentifier == "app.rill.workbench.preview")
            && !capturing
        static let capturing: Bool = {
            argument("--ui-state") != nil && argument("--ui-snapshot") != nil
        }()
    #endif
    static var isRendering: Bool {
        #if DEBUG
            return interactive || capturing
        #else
            return false
        #endif
    }
    private static let preferenceDomain = "app.rill.visual-preview." + UUID().uuidString
    static let preferences: UserDefaults =
        InstallationCheck.enabled
        ? InstallationCheck.preferences
        : isRendering ? UserDefaults(suiteName: preferenceDomain)! : .standard

    #if DEBUG
        static let checkingDeviceChat =
            capturing
            && [
                "agent-device", "agent-typing", "agent-language", "agent-context", "agent-receipt",
                "agent-all-receipt", "agent-evaluation", "agent-discussion",
                "agent-session-language", "agent-device-mocks", "agent-device-creation",
            ]
            .contains(
                argument("--ui-state") ?? "")
        static let checkingProviderChat = capturing && argument("--ui-state") == "agent-providers"
        static let checkingDeviceMocks = capturing && argument("--ui-state") == "agent-device-mocks"
        static let showingDeviceUsage =
            checkingProviderChat || (capturing && argument("--ui-state") == "settings-usage")
        static let checkingAgentNavigation =
            capturing && argument("--ui-state") == "agent-navigation"
        static weak var chatAnchor: NSView?
        static var toggleChatScreen: (() -> Void)?
        static let checkingWelcome =
            capturing && ["welcome-demo", "welcome-failure"].contains(argument("--ui-state") ?? "")
        static let checkingButtons = capturing && argument("--ui-button-audit") == "yes"
        static let checkingTools: Bool = {
            capturing
                && [
                    "preview-save", "save-retry", "save-notice", "delete-request",
                    "delete-saved", "delete-long", "delete-selection", "delete-collection",
                    "import-destination", "import-review", "dialog-actions", "escape-layers",
                    "variable-list", "help-actions", "guide-tls", "guide-sse", "guide-mqtt",
                    "guide-settings", "settings-numbers", "explain-label", "explain-search",
                    "explain-terms", "explain-tool",
                    "runner-results", "runner-previous", "matrix-results", "load-results",
                    "header-hint", "header-browser", "header-choice", "guide-headers",
                    "local-checks",
                    "runner-flight", "matrix-flight", "load-flight", "runner-cancel",
                    "close-drafts", "request-autosave", "settings-bob", "settings-openai",
                    "settings-gemini", "agent-providers",
                    "workflow", "agent-history", "agent-history-expanded", "agent-history-check",
                    "environment-first", "environment-compare", "workbench-review",
                    "tls-retry-local", "tls-saved-local", "tls-http-local", "runner-matrix",
                    "runner-load", "tls-first", "mock-first",
                    "mock-json", "mock-calls", "mock-project", "mock-routes",
                    "environment-editor", "tls-profiles", "authentication-profiles",
                    "authentication-secrets",
                    "api-sample", "assistant-setup", "assistant-ready", "assistant-other",
                    "api-operations", "api-setup", "api-import-review", "api-locations",
                    "api-mocks", "mock-port", "api-saved",
                    "find-request", "search-shortcuts", "search-matches", "search-short",
                    "api-inspection",
                    "folder-sync", "sharing",
                    "extensions",
                ].contains(argument("--ui-state") ?? "")
        }()
        static let checkingLayout: Bool = {
            isRendering && argument("--ui-state")?.hasPrefix("selector-layout") == true
        }()
        static let accessibleSelector: Bool = {
            argument("--ui-state")?.hasSuffix("-accessible") == true
        }()
        static let selectors = PassthroughSubject<WorkbenchSelector?, Never>()
        static let responseSections = PassthroughSubject<String, Never>()
        static let responseFormatting = PassthroughSubject<Bool, Never>()
        static let requestSections = PassthroughSubject<String, Never>()
        static let selectAllRequests = PassthroughSubject<Void, Never>()
        private static weak var previewStore: WorkbenchStore?
    #endif
    static func makeStore() -> WorkbenchStore {
        if InstallationCheck.enabled { return InstallationCheck.makeStore() }
        #if DEBUG
            if let workspaceReview {
                let store = WorkbenchStore(preview: "empty", preferences: preferences)
                switch workspaceReview {
                case .workbench:
                    openAgentSample(in: store)
                    store.workspace.name = "Rill preview"
                    previewStore = store
                case .welcome: break
                case .returning: addSavedRequests(to: store)
                case .library: openSampleLibrary(in: store)
                case .collection, .agent:
                    if workspaceReview == .agent {
                        openAgentSample(in: store)
                    } else {
                        openSampleCollection(in: store)
                    }
                    previewStore = store
                }
                return store
            }
            let responseFind = capturing && argument("--ui-state") == "response-find"
            if interactive || layoutReview || checkingClipboard || responseFind {
                let store = WorkbenchStore(preview: "response-passed", preferences: preferences)
                previewStore = store
                if capturing, let layout = argument("--ui-layout") {
                    preferences.set(layout, forKey: "requestLayout")
                } else if requestsReview {
                    preferences.set("vertical", forKey: "requestLayout")
                } else if buttonsReview {
                    store.workspace.mockProjects = [MockProject()]
                    store.showMocks = true
                } else if toolsReview, var request = store.selected {
                    preferences.set("vertical", forKey: "requestLayout")
                    // The example should not require a token in a user's own API response.
                    var extraction = ResponseExtraction()
                    extraction.enabled = false
                    request.expectedStatus = ""
                    request.assertions = [ResponseAssertion()]
                    request.extractions = [extraction]
                    store.update(request)
                }
                store.workspace.name = "Preview"
                if responseFind {
                    store.response?.body = Data(
                        #"[{"userId":1042,"name":"Zoë Chen"},{"userId":1075,"name":"Alex Morgan"},{"userId":1091,"name":"Mina Park"}]"#
                            .utf8)
                }
                store.response?.headers = [
                    Field(name: "Content-Type", value: "application/json"),
                    Field(name: "Cache-Control", value: "public, max-age=30"),
                    Field(name: "Content-Encoding", value: "br"),
                    Field(name: "X-Request-Id", value: "rill-demo-42"),
                    Field(name: "Vary", value: "Accept-Encoding"),
                    Field(name: "Vary", value: "Origin"),
                ]
                return store
            }
            if let state = argument("--ui-state"), capturing {
                let store = WorkbenchStore(
                    preview: ["blank", "intro", "welcome-demo", "welcome-failure"].contains(state)
                        ? "empty" : state,
                    preferences: preferences)
                previewStore = store
                if state == "agent-chat", var request = store.selected {
                    request.name = "Service health"
                    request.method = .GET
                    request.url = "https://staging.example.com/health"
                    store.update(request)
                }
                if state == "welcome-returning" { addSavedRequests(to: store) }
                if state == "library-actions" { openSampleLibrary(in: store) }
                if state == "library-scale" {
                    openScaledLibrary(
                        in: store, size: argument("--ui-library-size").flatMap(Int.init) ?? 10000)
                }
                if [
                    "collection-home", "collection-chat", "collection-review",
                    "collection-actions-ai",
                    "collection-empty", "motion-idle", "motion-hidden",
                ].contains(state) {
                    openSampleCollection(
                        in: store, empty: state == "collection-empty",
                        duplicate: state == "collection-actions-ai")
                    if state == "collection-chat" { store.openAgentChat() }
                }
                if state == "workspace-overview" { store.openSpaceTab() }
                if state.hasPrefix("selector-environment") {
                    store.workspace.environments = (0..<12).map { index in
                        RillCore.Environment(
                            name: "Synthetic environment \(index) with a long descriptive name")
                    }
                }
                if state == "request-rename", var request = store.selected {
                    request.name = "List customers"
                    request.method = .GET
                    store.update(request)
                    var other = RequestDraft()
                    other.name = "List orders"
                    store.workspace.requests.append(other)
                }
                if state == "bulk-requests" {
                    let collection = RequestCollection(name: "Sample API")
                    store.workspace.collections = [collection]
                    store.workspace.requests = ["List customers", "Create customer", "List orders"]
                        .map {
                            var request = RequestDraft(collectionID: collection.id)
                            request.name = $0
                            return request
                        }
                    store.selection = store.workspace.requests.first?.id
                }
                if state == "path-parameters", var request = store.selected {
                    request.url += "/:name"
                    RequestPathParameters.synchronize(&request)
                    if request.pathParameters?.first?.name == "name" {
                        request.pathParameters?[0].value = "Alex"
                    }
                    request.parameters = [Field(name: "details", value: "full")]
                    store.update(request)
                }
                if state.hasPrefix("header-") || state == "guide-headers",
                    var request = store.selected
                {
                    request.headers = [Field(name: "", value: "")]
                    store.update(request)
                }
                if state == "checks-preview", var request = store.selected {
                    request.name = "List customers"
                    request.method = .GET
                    request.bodyMode = RequestBodyMode.none
                    request.body = ""
                    request.url = "https://api.example.test/v1/customers?page=2"
                    request.headers = [Field(name: "Cache-Control", value: "no-cache")]
                    store.update(request)
                }
                if let layout = argument("--ui-layout") {
                    preferences.set(layout, forKey: "requestLayout")
                } else if state == "response-resize" {
                    preferences.set("vertical", forKey: "requestLayout")
                }
                if state == "body", let token = argument("--ui-method"),
                    let method = HTTPMethod(rawValue: token), var request = store.selected
                {
                    request.method = method
                    store.update(request)
                }
                if state == "graphql" {
                    store.workspace.requests[0].graphql = GraphQLConfiguration()
                }
                if state == "graphql-zoom", var request = store.selected {
                    request.method = .GET
                    request.graphql = nil
                    request.inactiveGraphQL = nil
                    request.bodyMode = RequestBodyMode.none
                    request.body = ""
                    store.update(request)
                }
                if state == "workflow", var request = store.selected {
                    request.name = "Local health check"
                    request.method = .GET
                    request.url = "https://api.example.test/health"
                    request.body = ""
                    request.bodyMode = nil
                    store.update(request)
                    var exchange = response(for: request, state: "response-passed")
                    exchange.body = Data(#"{"ok":true}"#.utf8)
                    store.response = exchange
                }
                if ["auth-collection", "tls-dropdown"].contains(state), var request = store.selected
                {
                    let group = RequestCollection(name: "Sample collection")
                    store.workspace.collections = [group]
                    store.workspace.requests[0].collectionID = group.id
                    request.collectionID = group.id
                    request.inheritsCollectionAuth = true
                    if state == "tls-dropdown" {
                        store.workspace.tlsProfiles = reviewTLSProfiles
                    }
                    store.update(request)
                }
                if state == "form", var request = store.selected {
                    request.selectBody(.form, replaceAlternative: false)
                    request.editForm([Field(name: "customer", value: "Alex Morgan")])
                    store.update(request)
                }
                if state == "multipart" || state == "binary", var request = store.selected {
                    request.selectBody(
                        state == "binary" ? .binary : .multipart, replaceAlternative: false)
                    if state == "multipart" { request.editMultipart([MultipartPart()]) }
                    store.update(request)
                }
                if ["collections-expanded", "collections-collapsed"].contains(state) {
                    let collection = RequestCollection(name: "Sample collection")
                    store.workspace.collections = [collection]
                    store.workspace.requests[0].collectionID = collection.id
                    preferences.set(
                        state == "collections-collapsed" ? collection.id.uuidString : "",
                        forKey: "collapsedCollectionIDs")
                }
                if state == "blank" {
                    store.newRequest()
                    precondition(
                        store.selected?.bodyMode == RequestBodyMode.none,
                        "Blank requests must explicitly start without a body")
                }
                return store
            }
        #endif
        return WorkbenchStore(storageDirectory: LocalSpaces.startupDirectory)
    }
    static let section: String = {
        #if DEBUG
            if layoutReview { return "Checks" }
            if toolsReview { return "Workflow" }
            if argument("--ui-snapshot") != nil {
                switch argument("--ui-state") {
                case "response-failed", "response-passed", "response-unchecked", "checks-preview":
                    return "Checks"
                case "body", "payload-zoom", "blank", "form", "multipart", "binary": return "Body"
                case "graphql", "graphql-zoom", "local-checks": return "GraphQL"
                case "auth", "auth-collection", "tls-dropdown": return "Auth"
                case "workflow": return "Workflow"
                case "headers", "header-hint", "header-browser", "header-choice", "guide-headers":
                    return "Headers"
                default: break
                }
            }
        #endif
        return "Parameters"
    }()
    static var scheme: ColorScheme? {
        #if DEBUG
            if argument("--ui-snapshot") != nil {
                if argument("--ui-state") == "appearance-switch" { return nil }
                return argument("--ui-appearance") == "light" ? .light : .dark
            }
        #endif
        return nil
    }
    static func captureIfRequested() async {
        #if DEBUG
            if workspaceReview == .workbench, let store = previewStore {
                guard store.workspace.requests.first?.url == "https://api.example.test/v1/customers"
                else { return }
                // Finder can recreate this single-window preview without quitting the app.
                // Release the previous sample listener before seeding the new store.
                await chatServer.stop()
                do { try await prepareWorkbenchReview(store, server: chatServer) } catch {
                    store.error =
                        "Could not prepare the local review workspace. "
                        + error.localizedDescription
                }
                return
            }
            if workspaceReview == .collection || workspaceReview == .agent, let store = previewStore
            {
                if store.workspace.requests.first?.url == "https://api.example.test/v1/customers" {
                    do {
                        try await connectCollectionFixture(
                            store, server: chatServer, payments: workspaceReview == .agent)
                    } catch {
                        store.error = "Could not start the local sample API."
                    }
                }
                return
            }
            if chatReview || requestsReview, let store = previewStore, let selected = store.selected
            {
                // Make the isolated review copy usable without an IBM account when possible.
                if chatReview, AgentSettings.deviceIssue == nil {
                    AgentSettings.shared.provider = .device
                }
                var route = MockRoute()
                route.path = "/health"
                route.body = #"{"ok":true}"#
                route.delayMilliseconds = 180
                if let origin = try? await chatServer.start(routes: [route]) {
                    var request = RequestDraft()
                    request.id = selected.id
                    request.url = origin.appendingPathComponent("health").absoluteString
                    request.name = "Local health check"
                    if requestsReview {
                        request.headers = [Field(name: "Accept", value: "application/json")]
                        request.expectedStatus = "200"
                    }
                    store.update(request)
                    guard store.selected?.url == request.url else { return }
                    print(
                        requestsReview ? "RILL_REQUESTS_PREVIEW_READY" : "RILL_CHAT_PREVIEW_READY")
                    fflush(stdout)
                }
                return
            }
            guard let path = argument("--ui-snapshot"), argument("--ui-state") != nil else {
                return
            }
            do {
                let introduction = argument("--ui-state") == "intro"
                try await Task.sleep(for: .milliseconds(introduction ? 50 : 800))
                guard
                    let window = NSApplication.shared.windows.first(where: {
                        $0.contentView != nil && $0.isVisible
                    }), var view = window.contentView
                else { finish(1) }
                let compact = argument("--ui-width").flatMap(Double.init) ?? 1440
                let previewHeight = argument("--ui-height").flatMap(Double.init) ?? 920
                window.setContentSize(
                    NSSize(width: max(1050, compact), height: max(700, previewHeight)))
                if argument("--ui-state") == "glass-transition"
                    || argument("--ui-state") == "tabs-menu-close"
                    || layoutReview || checkingTools || checkingDeviceChat
                {
                    // A command-line preview can start with activation prohibited. A second
                    // sheet must regain focus after cancelling the first, just like in the app.
                    if (checkingTools || checkingDeviceChat
                        || argument("--ui-state") == "tabs-menu-close")
                        && NSApp.activationPolicy() == .prohibited
                    {
                        NSApp.setActivationPolicy(.regular)
                    }
                    window.makeKeyAndOrderFront(nil)
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    try await Task.sleep(for: .milliseconds(250))
                }
                if argument("--ui-state") == "fullscreen" {
                    if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
                    window.makeKeyAndOrderFront(nil)
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    try await Task.sleep(for: .milliseconds(450))
                    if !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
                    for _ in 0..<80 where !window.styleMask.contains(.fullScreen) {
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    try await Task.sleep(for: .milliseconds(1100))
                    guard window.styleMask.contains(.fullScreen) else {
                        throw fail("WindowServer did not enter full screen")
                    }
                    if argument("--ui-chat") == "expanded", let store = previewStore {
                        store.openAgentChat()
                        store.agentChatExpanded = true
                        try await Task.sleep(for: .milliseconds(350))
                    }
                }
                if argument("--ui-state") == "bulk-requests", let store = previewStore {
                    let active = store.selection
                    let tabs = store.editor.openTabs
                    selectAllRequests.send(())
                    try await Task.sleep(for: .milliseconds(200))
                    guard store.selection == active, store.editor.openTabs == tabs else {
                        throw CocoaError(.coderInvalidValue)
                    }
                    print("RILL_BULK_SELECTION_OK")
                }
                if argument("--ui-state") == "appearance-switch", let store = previewStore {
                    try await verifyAppearance(in: window, store: store)
                }
                if argument("--ui-state") == "agent-typing", let store = previewStore {
                    try await verifyLiveTyping(in: window, store: store)
                    if argument("--ui-chat") == "usage" {
                        try await click("chat.settings", in: window)
                    }
                }
                if checkingProviderChat, let store = previewStore {
                    try await verifyProviders(in: window, store: store)
                }
                if checkingAgentNavigation, let store = previewStore {
                    try await verifyChatNavigation(in: window, store: store)
                }
                if argument("--ui-state") == "control-sizes" {
                    try verifyControlSizes()
                }
                if argument("--ui-state") == "response-colors", let store = previewStore,
                    let request = store.selected, let root = window.contentView
                {
                    try await verifyResponseInteraction(
                        store, root: root, window: window, request: request)
                }
                if argument("--ui-state") == "response-resize" {
                    try await verifyTabResizing(window)
                }
                if argument("--ui-state") == "response-copy", let store = previewStore {
                    try await verifyClipboard(in: window, store: store)
                }
                if let state = argument("--ui-state"), state.hasPrefix("selector-") {
                    selectors.send(state.hasPrefix("selector-layout") ? .layout : .environment)
                    try await Task.sleep(for: .milliseconds(200))
                    do {
                        guard let root = window.contentView else {
                            throw CocoaError(.coderInvalidValue)
                        }
                        root.layoutSubtreeIfNeeded()
                        func find(_ view: NSView, id: String = "rill.selector.bounds") -> NSView? {
                            if view.identifier?.rawValue == id { return view }
                            for child in view.subviews {
                                if let match = find(child, id: id) { return match }
                            }
                            return nil
                        }
                        func settleDismissal() async throws {
                            for _ in 0..<40 {
                                root.layoutSubtreeIfNeeded()
                                if find(root) == nil { return }
                                try await Task.sleep(for: .milliseconds(25))
                            }
                        }
                        guard let panel = find(root) else { throw CocoaError(.coderInvalidValue) }
                        let rect = panel.convert(panel.bounds, to: root)
                        guard rect.width >= 250, rect.height >= 150,
                            rect.height <= (state.hasPrefix("selector-layout") ? 360 : 600),
                            root.bounds.insetBy(dx: -1, dy: -1).contains(rect)
                        else {
                            fputs("Selector escaped workbench: \(rect) in \(root.bounds)\n", stderr)
                            throw CocoaError(.coderInvalidValue)
                        }
                        print(
                            "RILL_SELECTOR_CONTAINED state=\(state) rect=\(rect) window=\(root.bounds)"
                        )
                        fflush(stdout)
                        window.makeKeyAndOrderFront(nil)
                        NSApplication.shared.activate(ignoringOtherApps: true)
                        try await Task.sleep(for: .milliseconds(350))
                        guard
                            let escape = NSEvent.keyEvent(
                                with: .keyDown, location: .zero, modifierFlags: [],
                                timestamp: ProcessInfo.processInfo.systemUptime,
                                windowNumber: window.windowNumber, context: nil,
                                characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                isARepeat: false, keyCode: 53
                            )
                        else { throw CocoaError(.coderInvalidValue) }
                        if !window.performKeyEquivalent(with: escape) { window.sendEvent(escape) }
                        try await settleDismissal()
                        guard find(root) == nil else {
                            fputs("Escape did not dismiss selector\n", stderr)
                            throw CocoaError(.coderInvalidValue)
                        }
                        selectors.send(state.hasPrefix("selector-layout") ? .layout : .environment)
                        try await Task.sleep(for: .milliseconds(350))
                        let outside = root.convert(
                            NSPoint(x: root.bounds.width * 0.4, y: root.bounds.height * 0.5),
                            to: nil)
                        try await selectorClick(at: outside, in: window)
                        try await settleDismissal()
                        guard find(root) == nil else {
                            fputs("Click-away did not dismiss selector\n", stderr)
                            throw CocoaError(.coderInvalidValue)
                        }
                        if state.hasPrefix("selector-layout") {
                            let name = "Sample REST API"
                            try await click("request.name", in: window)
                            guard let editor = window.firstResponder as? NSTextView,
                                editor.isFieldEditor, editor.string == previewStore?.selected?.name
                            else { throw fail("request title editing") }
                            editor.insertText(
                                name,
                                replacementRange: NSRange(
                                    location: 0, length: editor.string.utf16.count))
                            try await Task.sleep(for: .milliseconds(100))
                            for value in ["vertical", "horizontal", "automatic"] {
                                try await click("layout.button", in: window)
                                guard let choice = find(root, id: "rill.selector.choice." + value)
                                else {
                                    throw CocoaError(.coderInvalidValue)
                                }
                                let point = choice.convert(
                                    NSPoint(x: choice.bounds.midX, y: choice.bounds.midY), to: nil)
                                try await selectorClick(at: point, in: window)
                                try await settleDismissal()
                                try await Task.sleep(for: .milliseconds(120))
                                guard previewStore?.selected?.name == name else {
                                    throw fail("layout changed the request name")
                                }
                                if let field = window.firstResponder as? NSTextView,
                                    field.isFieldEditor, field.string == name
                                {
                                    throw fail(
                                        "layout returned focus to the request title (\(value))")
                                }
                                guard find(root) == nil,
                                    preferences.string(forKey: "requestLayout") == value
                                else {
                                    fputs("Layout choice failed: \(value)\n", stderr)
                                    throw CocoaError(.coderInvalidValue)
                                }
                            }
                        } else {
                            selectors.send(.environment)
                            try await Task.sleep(for: .milliseconds(350))
                            guard let store = previewStore,
                                let editor = window.firstResponder as? NSTextView,
                                editor.isFieldEditor, editor.string.isEmpty,
                                let target = store.workspace.environments.last
                            else {
                                fputs("Environment search did not receive keyboard focus\n", stderr)
                                throw CocoaError(.coderInvalidValue)
                            }
                            func submit() throws {
                                guard
                                    let enter = NSEvent.keyEvent(
                                        with: .keyDown, location: .zero, modifierFlags: [],
                                        timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: window.windowNumber, context: nil,
                                        characters: "\r", charactersIgnoringModifiers: "\r",
                                        isARepeat: false, keyCode: 36)
                                else { throw CocoaError(.coderInvalidValue) }
                                window.sendEvent(enter)
                            }
                            let previous = store.workspace.selectedEnvironmentID
                            editor.insertText(
                                "environment 1", replacementRange: NSRange(location: 0, length: 0))
                            try await Task.sleep(for: .milliseconds(100))
                            try submit()
                            try await Task.sleep(for: .milliseconds(200))
                            guard find(root) != nil,
                                store.workspace.selectedEnvironmentID == previous,
                                let active = window.firstResponder as? NSTextView,
                                active.string == "environment 1"
                            else {
                                fputs("Ambiguous search changed selection or lost focus\n", stderr)
                                throw CocoaError(.coderInvalidValue)
                            }
                            active.insertText(
                                "1",
                                replacementRange: NSRange(
                                    location: active.string.utf16.count, length: 0))
                            try await Task.sleep(for: .milliseconds(100))
                            try submit()
                            try await settleDismissal()
                            guard find(root) == nil,
                                store.workspace.selectedEnvironmentID == target.id
                            else {
                                fputs(
                                    "Keyboard selection of the matching environment failed\n",
                                    stderr)
                                throw CocoaError(.coderInvalidValue)
                            }
                        }
                        print("RILL_SELECTOR_INTERACTIONS_OK state=\(state)")
                        if state != "selector-layout-closed" {
                            selectors.send(
                                state.hasPrefix("selector-layout") ? .layout : .environment)
                        }
                        try await Task.sleep(for: .milliseconds(350))

                    }
                }

                func showSurface(_ host: NSView, size: NSSize) {
                    if argument("--ui-window-preview") == "yes", let container = window.contentView
                    {
                        let surface = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
                        surface.blendingMode = .withinWindow
                        surface.material = .sheet
                        surface.state = .active
                        surface.wantsLayer = true
                        surface.layer?.cornerRadius = 14
                        surface.layer?.masksToBounds = true
                        let dimmer = NSView(frame: container.bounds)
                        dimmer.wantsLayer = true
                        dimmer.layer?.backgroundColor =
                            NSColor.black.withAlphaComponent(0.35).cgColor
                        container.addSubview(dimmer)
                        surface.setFrameOrigin(
                            NSPoint(
                                x: (container.bounds.width - size.width) / 2,
                                y: (container.bounds.height - size.height) / 2))
                        dimmer.addSubview(surface)
                        host.frame = surface.bounds
                        surface.addSubview(host)
                        return
                    }
                    let panel = PreviewSurfaceWindow(
                        contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                        backing: .buffered, defer: false)
                    panel.contentView = host
                    host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    panel.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    window.addChildWindow(panel, ordered: .above)
                    panel.orderFront(nil)
                }
                if let state = argument("--ui-state"), let store = previewStore {
                    let settings: [String: RillSettingsSection] = [
                        "settings-general": .general, "settings-limits": .limits,
                        "settings-snapshots": .snapshots, "settings-agents": .agents,
                        "settings-usage": .agents,
                        "settings-bob": .agents, "settings-openai": .agents,
                        "settings-gemini": .agents,
                    ]
                    if let host = toolSurface(state, store: store) {
                        showSurface(host, size: host.fittingSize)
                        view = host
                    } else if [
                        "assistants", "assistant-setup", "assistant-ready", "assistant-other",
                        "assistant-connection",
                    ].contains(state) {
                        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
                            .appendingPathComponent("Rill API Tests", isDirectory: true)
                        let host = NSHostingView(
                            rootView: MCPSetupView(folder: folder) { _ in }.preferredColorScheme(
                                scheme))
                        showSurface(host, size: host.fittingSize)
                        view = host
                    } else if [
                        "updates-checking", "updates-current", "updates-download", "updates-failed",
                    ].contains(state) {
                        let discovery = try await ReleaseDiscovery.preview(state)
                        let host = NSHostingView(
                            rootView: RillUpdateView(discovery: discovery)
                                .preferredColorScheme(scheme))
                        showSurface(host, size: host.fittingSize)
                        view = host
                    } else if state == "api-schema" {
                        let host = NSHostingView(
                            rootView: APIToolsView().environmentObject(store)
                                .preferredColorScheme(scheme))
                        showSurface(host, size: host.fittingSize)
                        view = host
                    } else if let section = settings[state] {
                        store.settingsSection = section
                        try await Task.sleep(for: .milliseconds(300))
                        if state == "settings-bob" {
                            try await click("bob.tab", in: window)
                        } else if state == "settings-openai" {
                            try await click("openai.responses.tab", in: window)
                        } else if state == "settings-gemini" {
                            try await click("google.gemini.tab", in: window)
                        }
                    } else if state == "authentication-profiles"
                        || state == "authentication-secrets"
                    {
                        var profile = AuthenticationProfile()
                        profile.name = "Sample service"
                        profile.oauth = OAuthConfiguration()
                        profile.secretName = "sample_access"
                        store.workspace.authProfiles = [profile]
                        store.workspace.namedSecrets = [NamedSecret(name: "sample_access")]
                        let host = NSHostingView(
                            rootView: AuthenticationManager(
                                showSecrets: state == "authentication-secrets"
                            )
                            .environmentObject(store).preferredColorScheme(scheme))
                        showSurface(host, size: NSSize(width: 850, height: 620))
                        view = host
                    } else if state == "tls-profiles" || state == "tls-empty" {
                        store.workspace.tlsProfiles = state == "tls-empty" ? [] : [TLSProfile()]
                        let host = NSHostingView(
                            rootView: TLSManagerView().environmentObject(store)
                                .preferredColorScheme(scheme))
                        showSurface(host, size: host.fittingSize)
                        view = host
                    } else if state == "account-sync" {
                        let host = NSHostingView(
                            rootView: AccountSyncView(controller: store.accountSync)
                                .environmentObject(store).preferredColorScheme(scheme))
                        showSurface(host, size: NSSize(width: 740, height: 580))
                        view = host
                    } else if [
                        "agent-chat", "agent-thinking", "agent-results", "agent-review",
                        "agent-attach",
                        "agent-choice", "agent-named", "agent-explain", "agent-home",
                        "agent-select", "agent-collection", "agent-language", "agent-context",
                        "agent-application", "agent-app-actions", "agent-receipt", "agent-guide",
                        "agent-all-receipt", "agent-evaluation", "agent-discussion",
                        "agent-session-language", "agent-mocks", "agent-device-mocks",
                        "agent-device-creation", "agent-creation",
                        "agent-cookie-continuity", "agent-server", "agent-expanded", "agent-edit",
                        "agent-answer",
                        "agent-device", "agent-history", "agent-history-expanded",
                        "agent-history-check",
                    ].contains(state) {
                        let session = store.agentChat
                        if checkingDeviceChat {
                            AgentSettings.shared.enableEvaluation()
                            guard AgentSettings.shared.isConfigured else {
                                throw fail("Apple preview unavailable")
                            }
                        }
                        if state == "agent-cookie-continuity" {
                            try await verifySessionContinuity(store)
                        } else if state == "agent-session-language" {
                            try await verifySessionLanguage(store)
                        } else if state == "agent-discussion" {
                            try await verifyCollectionDiscussion(session, store: store)
                        } else if state == "agent-device-creation" || state == "agent-creation" {
                            try await verifyCreationChat(
                                session, store: store, live: checkingDeviceChat)
                        } else if state == "agent-mocks" || checkingDeviceMocks {
                            try await verifyMockDiscussion(
                                session, store: store, live: checkingDeviceMocks)
                        } else if state == "agent-evaluation" {
                            try await verifyConversationEvaluation(in: window, store: store)
                        } else if state.hasPrefix("agent-history") {
                            store.agentChatExpanded = state == "agent-history-expanded"
                        } else if ["agent-language", "agent-select", "agent-collection"].contains(
                            state)
                        {
                            try await verifyWorkspaceChat(session, store: store, state: state)
                        } else if state == "agent-guide" {
                            store.agentChatExpanded = true
                            session.showHelp("workspace")
                            guard session.messages.last?.guide?.id == "workspace", !session.locked
                            else {
                                throw fail("Guide question must be read-only")
                            }
                        } else if state == "agent-app-actions" {
                            try await verifyApplicationActions(session, store: store)
                            try verifyNativeChatTools()
                        } else if ["agent-context", "agent-application"].contains(state) {
                            try await verifyChatContext(
                                session, store: store, live: checkingDeviceChat)
                        } else if state == "agent-receipt" {
                            try await verifyDeviceReceipt(session, store: store)
                        } else if state == "agent-all-receipt" {
                            try await verifyAllCollectionsReceipt(session, store: store)
                        } else if checkingDeviceChat {
                            try await verifyDeviceChat(session, store: store)
                        } else if ["agent-choice", "agent-named", "agent-explain", "agent-home"]
                            .contains(state)
                        {
                            try await verifyNamedRequests(session, store: store, state: state)
                        } else if state == "agent-results" {
                            try await verifyChat(session, store: store)
                        } else if state == "agent-edit" || state == "agent-answer" {
                            try await verifyConversation(session, store: store, state: state)
                        } else if state == "agent-thinking" {
                            AgentSettings.shared.enableEvaluation()
                            session.showThinkingPreview()
                        } else if state == "agent-expanded" {
                            store.agentChatExpanded = true
                        } else if state != "agent-chat" {
                            try await verifyAttachments(session, store: store, state: state)
                        }
                        store.openAgentChat()
                        for _ in 0..<60 where chatAnchor?.window?.isVisible != true {
                            try await Task.sleep(for: .milliseconds(25))
                        }
                        guard let panel = chatAnchor?.window else {
                            throw CocoaError(.coderInvalidValue)
                        }
                        panel.makeKeyAndOrderFront(nil)
                        if ["agent-chat", "agent-expanded", "agent-thinking"].contains(state) {
                            // Capture the activation button after the panel's arrival spring settles.
                            try await Task.sleep(for: .milliseconds(450))
                        }
                        if state.hasPrefix("agent-history") {
                            try await verifyChatHistory(store, window: panel, state: state)
                        }
                    } else if state == "request-suggestion" {
                        let host = NSHostingView(
                            rootView: RequestSuggestionView()
                                .environmentObject(store).preferredColorScheme(scheme))
                        showSurface(host, size: NSSize(width: 720, height: 600))
                        view = host
                    } else if state == "workspace-tools" {
                        let host = NSHostingView(
                            rootView: WorkspaceToolsBrowser { _ in }
                                .environmentObject(store).preferredColorScheme(scheme))
                        showSurface(host, size: NSSize(width: 650, height: 575))
                        view = host
                    } else if state == "environment-create" {
                        try seedReviewEnvironments(store, base: "http://127.0.0.1:8080")
                        let host = NSHostingView(
                            rootView: EnvironmentForm(
                                creation: EnvironmentCreation(), created: { _ in }
                            ).environmentObject(store).preferredColorScheme(scheme))
                        showSurface(host, size: host.fittingSize)
                        view = host
                    } else if [
                        "environment-empty", "environment-editor", "environment-overview",
                        "environment-compare",
                    ].contains(state) {
                        if state != "environment-empty" {
                            try seedReviewEnvironments(store, base: "http://127.0.0.1:8080")
                        }
                        let host = NSHostingView(
                            rootView: EnvironmentEditor().environmentObject(store)
                                .preferredColorScheme(scheme))
                        showSurface(host, size: host.fittingSize)
                        view = host
                    } else if state == "copy-request" || state == "move-request",
                        let request = store.workspace.requests.first
                    {
                        store.workspace.collections = [
                            RequestCollection(name: "Customer API"),
                            RequestCollection(name: "Archived requests"),
                        ]
                        store.workspace.requests[0].collectionID = store.workspace.collections[0].id
                        let host = NSHostingView(
                            rootView: RequestTransferSheet(
                                transfer: RequestTransfer(
                                    requestIDs: [request.id], copy: state == "copy-request")
                            ).environmentObject(store).preferredColorScheme(scheme))
                        showSurface(host, size: host.fittingSize)
                        view = host
                    }
                }
                view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(introduction ? 30 : 300))
                if checkingTools, let state = argument("--ui-state"), let store = previewStore {
                    try await verifyTool(state, store: store, in: view.window ?? window)
                }
                if checkingButtons {
                    try auditButtons(in: window.attachedSheet?.contentView ?? view)
                }
                if argument("--ui-state") == "collection-transfer", let store = previewStore,
                    var request = store.workspace.requests.first
                {
                    let first = RequestCollection(name: "Customer API")
                    let second = RequestCollection(name: "Archived requests")
                    store.workspace.collections = [first, second]
                    request.collectionID = first.id
                    store.workspace.requests = [request]
                    var draft = request
                    draft.body = "edited synthetic payload"
                    store.update(draft)
                    try store.transferRequest(request.id, to: second.id, copy: false)
                    precondition(
                        store.workspace.requests[0].id == request.id
                            && store.workspace.requests[0].body == draft.body)
                    precondition(
                        store.editor.request(request.id, in: store.workspace)?.body == draft.body
                            && store.editor.request(request.id, in: store.workspace)?.collectionID
                                == second.id
                    )
                    try store.transferRequest(request.id, to: first.id, copy: true)
                    guard let copy = store.workspace.requests.first(where: { $0.id != request.id })
                    else { preconditionFailure("Copy missing") }
                    precondition(copy.body == draft.body && copy.collectionID == first.id)
                    store.reorder(request.id, target: copy.id, after: false)
                    precondition(
                        store.workspace.requests.first?.id == request.id
                            && store.editor.request(request.id, in: store.workspace)?.collectionID
                                == first.id
                    )
                    print(
                        "Collection transfer: visible draft copied; move/reorder retain identity and edited payload"
                    )
                    view.layoutSubtreeIfNeeded()
                }
                if argument("--ui-state") == "tabs-close", let store = previewStore {
                    let start = ProcessInfo.processInfo.systemUptime
                    store.closeTabs(.all)
                    let model = ProcessInfo.processInfo.systemUptime - start
                    await Task.yield()
                    view.layoutSubtreeIfNeeded()
                    let layout = ProcessInfo.processInfo.systemUptime - start
                    try await Task.sleep(for: .milliseconds(100))
                    precondition(
                        store.editor.openTabs.isEmpty && store.selection == nil,
                        "Bulk close must remain closed after UI updates")
                    print(
                        String(
                            format: "Bulk close: model %.3f ms; model + layout %.3f ms; 100 tabs",
                            model * 1000, layout * 1000))
                }
                if argument("--ui-state") == "tabs-menu-close", let store = previewStore {
                    // Let pending layout and appearance changes settle before tracking the menu.
                    view.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(250))
                    func findMenu(_ root: NSView) -> RequestTabMenu.MenuView? {
                        if let menu = root as? RequestTabMenu.MenuView, !menu.visibleRect.isEmpty {
                            return menu
                        }
                        return root.subviews.lazy.compactMap { findMenu($0) }.first
                    }
                    guard let menuView = findMenu(view) else {
                        throw fail("Tab menu overlay missing")
                    }
                    let driver = MenuDiagnosticDriver(store: store, menuView: menuView)
                    let timer = Timer(
                        timeInterval: 0.05, target: driver,
                        selector: #selector(MenuDiagnosticDriver.step), userInfo: nil, repeats: true
                    )
                    driver.timer = timer
                    RunLoop.main.add(timer, forMode: .eventTracking)
                    do {
                        defer { timer.invalidate() }
                        try menuView.openDiagnosticMenu()
                    }
                    if let failure = driver.failure { throw fail(failure) }
                    guard driver.ticks == 30 else {
                        throw fail("Menu dismissed after \(driver.ticks) of 30 live updates")
                    }
                    try await Task.sleep(for: .milliseconds(100))
                    guard store.editor.openTabs.isEmpty && store.selection == nil else {
                        throw fail("Menu Close All must close every tab")
                    }
                    print(
                        "Stable tab menu: 30 live state updates, one menu build, Close All action passed (100 tabs)"
                    )
                }
                var captureWindow =
                    chatAnchor?.window
                    ?? (checkingTools ? (window.attachedSheet ?? window) : window)
                if captureWindow !== window, let content = captureWindow.contentView {
                    view = content
                }
                if checkingControls, let store = previewStore {
                    switch argument("--ui-state") {
                    case "about": captureWindow = try await verifyAbout(in: window)
                    case "collection-actions-ai", "collection-review":
                        try await verifyCollection(
                            in: window, store: store,
                            reviewOnly: argument("--ui-state") == "collection-review")
                    case "request-flight":
                        try await startRequestFlight(in: window, store: store, server: chatServer)
                    case "response-find":
                        try await verifyResponseFind(in: window, store: store)
                    case "response-spacing", "response-spacing-request":
                        try await verifyResponseSpacing(
                            in: window, store: store,
                            showRequest: argument("--ui-state") == "response-spacing-request")
                    case "library-actions":
                        try await verifyLibrary(in: window, store: store)
                    case "library-scale":
                        try await verifyScaledLibrary(in: window, store: store)
                    case "motion-hidden":
                        try await measureHiddenMotion(in: window, store: store)
                    case "motion-idle":
                        try await measureIdleMotion(in: window, store: store)
                    case "welcome-returning":
                        try await verifyReturningHome(in: window, store: store)
                    case "welcome-demo", "welcome-failure":
                        try await verifyWelcome(
                            in: window, store: store,
                            leaveFailed: argument("--ui-state") == "welcome-failure")
                    case "rail-actions":
                        try await verifyRail(in: window, store: store)
                    case "payload-zoom":
                        try await verifyPayloadGutter(in: window, store: store)
                    case "graphql-zoom":
                        try await verifyGraphQLZoom(in: window, store: store)
                    case "checks-preview":
                        try await verifyChecksAndPreview(in: window, store: store)
                    case "dropdown-edge":
                        captureWindow = try await verifyEdge(in: window)
                    case "collection-actions":
                        captureWindow = try await verifyCollectionActions(in: window, store: store)
                    case "request-rename":
                        try await previewRequestRename(in: window, store: store)
                    case "live-http", "live-curl":
                        try await verifyLiveFormat(
                            argument("--ui-state") == "live-http" ? "Raw HTTP" : "cURL",
                            in: window, store: store)
                    case "preview-format":
                        captureWindow = try await verifyDropdown(
                            "Preview format", in: window, store: store)
                    case "method-colors", "tls-dropdown":
                        let method = argument("--ui-state") == "method-colors"
                        captureWindow = try await verifyDropdown(
                            method ? "HTTP method" : "TLS profile", in: window, store: store)
                    default: captureWindow = try await verifyControlClicks(in: window, store: store)
                    }
                    if let content = captureWindow.contentView { view = content }
                    try await Task.sleep(for: .milliseconds(250))
                }
                let bitmap: NSBitmapImageRep
                if argument("--ui-window-preview") == "yes" {
                    // NSView caching can omit composited SwiftUI layers. Only
                    // capture the synthetic window owned by this debug process.
                    if checkingControls, captureWindow.parent === window,
                        let content = captureWindow.contentView, let root = window.contentView
                    {
                        // ScreenCaptureKit can reject separate borderless panels. After
                        // testing the real child window, composite its view in the debug
                        // window at the exact coordinates just verified.
                        let bounds = window.convertFromScreen(captureWindow.frame)
                        captureWindow.contentView = nil
                        root.addSubview(content)
                        content.frame = root.convert(bounds, from: nil)
                        captureWindow.orderOut(nil)
                        captureWindow = window
                        try await Task.sleep(for: .milliseconds(300))
                    }
                    // AppKit sheets belong to their parent surface. Capturing them as separate
                    // streams can fail or scale the entire window into the sheet's small bounds.
                    if checkingTools, captureWindow === window.attachedSheet {
                        captureWindow = window
                    }
                    let available = try await SCShareableContent.currentProcess
                    guard
                        let own = available.windows.first(where: {
                            Int($0.windowID) == captureWindow.windowNumber
                                && $0.owningApplication?.processID
                                    == ProcessInfo.processInfo.processIdentifier
                        })
                    else { finish(1) }
                    let config = SCStreamConfiguration()
                    config.width = Int(own.frame.width)
                    config.height = Int(own.frame.height)
                    config.showsCursor = false
                    config.includeChildWindows = true
                    config.ignoreShadowsSingleWindow = true
                    if argument("--ui-state") == "glass-transition" {
                        requestSections.send("Body")
                        try await Task.sleep(for: .milliseconds(95))
                    }
                    let captured = try await SCScreenshotManager.captureImage(
                        contentFilter: SCContentFilter(desktopIndependentWindow: own),
                        configuration: config)
                    bitmap = NSBitmapImageRep(cgImage: captured)
                } else {
                    guard let snapshot = view.bitmapImageRepForCachingDisplay(in: view.bounds)
                    else {
                        finish(1)
                    }
                    view.cacheDisplay(in: view.bounds, to: snapshot)
                    bitmap = snapshot
                }
                guard let data = bitmap.representation(using: .png, properties: [:]) else {
                    finish(1)
                }
                if argument("--ui-state") == "request-flight", let store = previewStore {
                    try await finishRequestFlight(in: window, store: store, server: chatServer)
                }
                try data.write(to: URL(fileURLWithPath: path), options: .atomic)
                if argument("--ui-state") == "fullscreen" {
                    window.toggleFullScreen(nil)
                    try await Task.sleep(for: .seconds(1))
                    // Sample blank areas on either side of the native sidebar divider.
                    // A separate toolbar material used to make them visibly different.
                    if argument("--ui-window-preview") == "yes" {
                        guard let sidebar = bitmap.colorAt(x: 160, y: 17)?.usingColorSpace(.sRGB),
                            let detail = bitmap.colorAt(x: 470, y: 17)?.usingColorSpace(.sRGB),
                            abs(sidebar.redComponent - detail.redComponent) < 0.012,
                            abs(sidebar.greenComponent - detail.greenComponent) < 0.012,
                            abs(sidebar.blueComponent - detail.blueComponent) < 0.012
                        else { throw fail("two-tone title bar") }
                        print("RILL_FULLSCREEN_CHROME_OK")
                    }
                }
                finish(0)
            } catch {
                fputs("Visual QA failed: \(error)\n", stderr)
                finish(1)
            }
        #endif
    }
    #if DEBUG
        static func verifyChatFooter(in window: NSWindow, expanded: Bool, sharing: Bool = false)
            throws
        {
            window.contentView?.layoutSubtreeIfNeeded()
            func frame(_ name: String) throws -> NSRect {
                guard let control = find(name, in: window.contentView),
                    control.visibleRect.contains(control.bounds.insetBy(dx: 1, dy: 1))
                else { throw fail("Missing or clipped footer control " + name) }
                return control.convert(control.bounds, to: nil)
            }
            let provider = try frame("chat.provider")
            let history = try frame("chat.footerHistory")
            let settings = try frame("chat.settings")
            let caution = try frame("chat.caution")
            guard
                let content = find("chat.send", in: window.contentView)
                    ?? find("chat.searchHelp", in: window.contentView)
                    ?? find("chat.home", in: window.contentView),
                provider.maxY <= content.convert(content.bounds, to: nil).minY,
                settings.minY >= caution.maxY + 8,
                abs(history.midY - settings.midY) <= 1,
                abs(history.width - settings.width) <= 1,
                min(history.height, settings.height) >= RillControlSize.compact.height - 0.5,
                history.maxX + 8 <= settings.minX
            else { throw fail("Chat footer actions misaligned \(history) \(settings)") }
            var last = provider
            if sharing {
                let stop = try frame("chat.stopSharing")
                guard stop.minX >= provider.maxX + 8, abs(stop.midY - provider.midY) <= 1
                else { throw fail("Stop sharing crowded the provider label") }
                last = stop
            }
            if AgentSettings.shared.evaluationEnabled {
                let power = try frame("chat.disable")
                guard power.minX >= last.maxX + 8, abs(power.midY - provider.midY) <= 1
                else { throw fail("AI power control misaligned") }
                last = power
            }
            if expanded {
                guard last.maxX + 16 <= history.minX
                else { throw fail("Provider controls crowded the history button") }
            } else {
                guard provider.minY >= history.maxY + 8, abs(provider.minX - history.minX) <= 1
                else { throw fail("Compact provider and history rows misaligned") }
            }
        }

        private static func verifyChatNavigation(in window: NSWindow, store: WorkbenchStore)
            async throws
        {
            if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            let session = store.agentChat
            store.openAgentChat()
            for _ in 0..<60 {
                if chatAnchor?.window?.isVisible == true { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            NSApp.activate(ignoringOtherApps: true)
            chatAnchor?.window?.makeKeyAndOrderFront(nil)
            for _ in 0..<60 {
                if chatAnchor?.window?.isKeyWindow == true && store.agentChatVisible { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            // The entrance scale also affects converted window coordinates.
            try await Task.sleep(for: .milliseconds(550))
            guard let panel = chatAnchor?.window, panel === window, store.agentChatVisible,
                panel.isKeyWindow, !store.agentChatExpanded,
                let editor = panel.firstResponder as? NSTextView, editor.string.isEmpty,
                let expand = toggleChatScreen
            else {
                fputs("Chat did not receive keyboard focus\n", stderr)
                throw CocoaError(.coderInvalidValue)
            }
            try verifyChatFooter(in: window, expanded: false)
            session.fixtureReply = workspaceReply("run", "address", "")
            editor.insertText(
                "GET http://127.0.0.1:1/health", replacementRange: NSRange(location: 0, length: 0))
            try await Task.sleep(for: .milliseconds(90))
            guard
                let enter = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil,
                    characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false,
                    keyCode: 36)
            else { throw CocoaError(.coderInvalidValue) }
            panel.sendEvent(enter)
            try await Task.sleep(for: .milliseconds(300))
            try await settleChat(session)
            guard session.plan?.total == 1, !store.running else {
                fputs(
                    "Return failed in fixture: key=\(panel.isKeyWindow), typed=\(session.prompt.count), messages=\(session.messages.count), last=\(session.messages.last?.text ?? "none")\n",
                    stderr)
                throw CocoaError(.coderInvalidValue)
            }
            store.openAgentChat(prompt: "Performance test this")
            try await Task.sleep(for: .milliseconds(300))
            guard chatAnchor?.window === panel, session.prompt.isEmpty, session.plan?.total == 1
            else {
                throw CocoaError(.coderInvalidValue)
            }
            let workbenchFrame = window.frame
            let compact = chatAnchor?.bounds.size ?? .zero
            guard compact.width > 360, compact.width < 500 else {
                throw CocoaError(.coderInvalidValue)
            }
            for expanded in [true, false] {
                expand()
                try await Task.sleep(for: .milliseconds(500))
                guard store.agentChatExpanded == expanded, window.frame == workbenchFrame,
                    chatAnchor?.window === window, let size = chatAnchor?.bounds.size,
                    expanded ? size.width > compact.width : size == compact,
                    session.plan?.total == 1
                else {
                    fputs("Chat resize changed layout or lost the review\n", stderr)
                    throw CocoaError(.coderInvalidValue)
                }
                try verifyChatFooter(in: window, expanded: expanded)
                if expanded {
                    guard
                        let focusURL = NSEvent.keyEvent(
                            with: .keyDown, location: .zero, modifierFlags: .command,
                            timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber, context: nil,
                            characters: "l", charactersIgnoringModifiers: "l",
                            isARepeat: false, keyCode: 37)
                    else { throw fail("Focus URL key event") }
                    let focused = window.firstResponder
                    _ = window.performKeyEquivalent(with: focusURL)
                    try await Task.sleep(for: .milliseconds(180))
                    guard window.firstResponder === focused, store.agentChatExpanded,
                        session.plan?.total == 1
                    else { throw fail("Focus URL reached behind expanded Ask Rill") }
                    print("RILL_CHAT_FOCUS_OK")
                }
            }
            try await clickReviewButton("chat.settings", in: window)
            try await Task.sleep(for: .milliseconds(500))
            guard store.settingsSection == .agents,
                find("settings.panel", in: window.contentView)?.window === window,
                window.attachedSheet == nil, panel.isVisible, chatAnchor?.window === panel,
                session.plan?.total == 1
            else {
                throw fail(
                    "AI settings overlay: section=\(String(describing: store.settingsSection)), control=\(find("settings.panel", in: window.contentView) != nil), key=\(window.isKeyWindow), anchor=\(chatAnchor?.window === panel), intact=\(session.plan?.total == 1)"
                )
            }
            try await click("bob.tab", in: window)
            guard AgentSettings.shared.provider == .device,
                let choose = find("bob.choose", in: window.contentView),
                let clear = find("bob.clear", in: window.contentView)
            else { throw fail("Bob setup changed the active model or is missing controls") }
            let left = choose.convert(choose.bounds, to: nil)
            let right = clear.convert(clear.bounds, to: nil)
            guard left.maxX <= right.minX, abs(left.midY - right.midY) < 1,
                abs(left.width - right.width) < 1, abs(left.height - right.height) < 1
            else { throw fail("Bob Shell alignment \(left) \(right)") }
            let settings = AgentSettings.shared
            settings.program = URL(fileURLWithPath: "/synthetic/bob")
            settings.key = "fixture"
            try await Task.sleep(for: .milliseconds(200))
            try await click("bob.clear", in: window)
            guard settings.program == nil, settings.key == "fixture", !settings.bobReady,
                settings.provider == .device
            else { throw fail("Clear Bob Shell changed the key or provider") }
            settings.key = ""
            try await click("settings.done", in: window)
            guard store.settingsSection == nil, session.plan?.total == 1 else {
                throw fail("dismiss Settings")
            }
            // A sheet or another application can take focus during a synthetic click.
            // Exercise the shortcut only once this workbench owns the key window again.
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            for _ in 0..<40 {
                NSApp.mainMenu?.update()
                if window.isKeyWindow,
                    NSApp.mainMenu?.items.first?.submenu?.items.contains(where: {
                        $0.keyEquivalent == "," && $0.isEnabled
                    }) == true
                {
                    break
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard window.isKeyWindow,
                let shortcut = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .command,
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil, characters: ",", charactersIgnoringModifiers: ",",
                    isARepeat: false,
                    keyCode: 43), NSApp.mainMenu?.performKeyEquivalent(with: shortcut) == true
            else {
                let shortcuts = NSApp.mainMenu?.items.first?.submenu?.items.filter {
                    $0.keyEquivalent == ","
                }
                throw fail(
                    "Settings shortcut, window key \(window.isKeyWindow), items \(shortcuts?.count ?? -1), enabled \(shortcuts?.first?.isEnabled == true), loading \(store.loading), closing \(store.closing)"
                )
            }
            try await Task.sleep(for: .milliseconds(300))
            guard find("settings.done", in: window.contentView) != nil,
                find("bob.choose", in: window.contentView) == nil,
                store.settingsSection == .general
            else { throw fail("Settings did not return to General") }
            guard
                let escape = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                    isARepeat: false,
                    keyCode: 53)
            else { throw fail("Escape key event") }
            window.makeKeyAndOrderFront(nil)
            if !window.performKeyEquivalent(with: escape) { window.sendEvent(escape) }
            try await Task.sleep(for: .milliseconds(250))
            guard store.settingsSection == nil, store.agentChatVisible, session.plan?.total == 1
            else {
                throw fail(
                    "Escape from Settings: section=\(String(describing: store.settingsSection)), chat=\(store.agentChatVisible), key=\(window.isKeyWindow)"
                )
            }
            store.closeAgentChat()
            try await Task.sleep(for: .milliseconds(250))
            guard !store.agentChatVisible, session.plan?.total == 1 else {
                throw CocoaError(.coderInvalidValue)
            }
            store.openAgentHome()
            try await Task.sleep(for: .milliseconds(500))
            guard !store.agentChatExpanded, session.plan?.total == 1,
                find("chat.home", in: window.contentView) != nil,
                find("chat.resume", in: window.contentView) != nil,
                find("chat.approve", in: window.contentView) == nil, !store.running
            else { throw fail("expected chat Home after closing a pending review") }
            try verifyChatFooter(in: window, expanded: false)
            try await click("chat.new", in: window)
            guard session.plan == nil, session.messages.isEmpty, !store.running,
                find("chat.resume", in: window.contentView) == nil
            else { throw fail("New chat from Home should clear the previous review") }
            session.showHelp("welcome")
            session.prompt = "Unsent follow-up"
            try await click("chat.close", in: window)
            try await click("chat.launch", in: window)
            guard find("chat.home", in: window.contentView) != nil,
                find("chat.resume", in: window.contentView) != nil,
                session.prompt == "Unsent follow-up", !session.messages.isEmpty
            else { throw fail("reopen Home without losing an unsent follow-up") }
            print(
                "RILL_AGENT_NAVIGATION_OK focus return popup expand restore settings bob-alignment shortcut escape retained-plan hide reopen reset"
            )
        }

        /// Type into the real composer with the model enabled. Exercise both send paths
        /// after visiting Bob setup, and verify a setup failure cannot swallow a turn.
        private static func verifyLiveTyping(in window: NSWindow, store: WorkbenchStore)
            async throws
        {
            guard AgentSettings.deviceIssue == nil else { throw CocoaError(.featureUnsupported) }
            let chat = store.agentChat
            let settings = AgentSettings.shared
            if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            store.openAgentChat()
            store.agentChatExpanded = true
            try await Task.sleep(for: .milliseconds(550))
            try await click("chat.settings", in: window)
            try await click("bob.tab", in: window)
            guard settings.provider == .device, !settings.bobReady else {
                throw fail("Bob setup changed provider")
            }
            try await click("settings.done", in: window)

            func type(_ text: String, button: Bool) async throws {
                for _ in 0..<60 where !(window.firstResponder is NSTextView) {
                    try await Task.sleep(for: .milliseconds(25))
                }
                guard let editor = window.firstResponder as? NSTextView, editor.string.isEmpty
                else {
                    throw fail("composer focus or clearing")
                }
                let count = chat.messages.count
                editor.insertText(text, replacementRange: NSRange(location: 0, length: 0))
                try await Task.sleep(for: .milliseconds(120))
                guard chat.prompt == text else { throw fail("typed text missing") }
                if button {
                    try await click("chat.send", in: window)
                } else {
                    try await key("\r", 36, in: window)
                }
                guard chat.messages.count > count, chat.messages[count].fromUser,
                    chat.messages[count].text == text, chat.prompt.isEmpty
                else { throw fail("message missing after Send") }
                try await settleChat(chat)
                try await Task.sleep(for: .milliseconds(220))
                print(
                    "RILL_TYPING_TURN", count / 2, chat.diagnostic?.decision?.rawValue ?? "-",
                    chat.diagnostic?.calls ?? 0, chat.messages.last?.guide?.id ?? "-")
                guard chat.messages.count == count + 2, chat.messages.last?.fromUser == false,
                    !store.running
                else {
                    throw fail("unexpected reply count")
                }
            }

            // An unavailable adapter keeps the draft. Searching the bundled handbook is
            // a distinct control. Switching back must not automatically submit that draft.
            settings.provider = .bob
            try await Task.sleep(for: .milliseconds(250))
            guard !chat.canInterpret, let editor = window.firstResponder as? NSTextView else {
                throw fail("unavailable provider or focus")
            }
            let draft = "workspace"
            editor.insertText(draft, replacementRange: NSRange(location: 0, length: 0))
            try await Task.sleep(for: .milliseconds(180))
            try await key("\r", 36, in: window)
            guard chat.prompt == draft, chat.messages.isEmpty, !store.running, !chat.busy,
                find("chat.send", in: window.contentView) == nil
            else { throw fail("offline draft") }
            try await click("chat.searchHelp", in: window)
            guard store.showHelp, store.helpQuery == draft, chat.prompt == draft, !store.running
            else {
                throw fail("explicit offline Help lookup")
            }
            store.showHelp = false
            try await Task.sleep(for: .milliseconds(600))
            settings.provider = .device
            try await Task.sleep(for: .milliseconds(250))
            guard chat.prompt == draft, chat.messages.isEmpty, !chat.busy else {
                throw fail("provider change submitted draft")
            }
            print("RILL_CHAT_OFFLINE_OK draft preserved explicit-help no-fallback")
            try await click("chat.new", in: window)
            guard chat.messages.isEmpty, chat.usage == nil, chat.prompt.isEmpty
            else { throw fail("New chat") }
            try await Task.sleep(for: .milliseconds(300))
            guard !settings.evaluationEnabled else { throw fail("Unexpected activation") }
            try await click("chat.enable", in: window)
            guard settings.isConfigured, settings.evaluationEnabled, chat.messages.isEmpty
            else { throw fail("Enable Apple Intelligence") }
            var live = false
            let token = chat.$usage.sink {
                if $0?.complete == false && ($0?.used ?? 0) > 0 { live = true }
            }
            defer { token.cancel() }
            try await type("hey", button: false)
            guard chat.messages.last?.error == false else { throw fail("first answer") }
            try await type("What is an HTTP 404?", button: true)
            guard chat.messages.last?.error == false, chat.diagnostic?.decision == .conversation
            else { throw fail("Expected general HTTP advice with a selected request") }
            let answer = chat.messages.last?.text
            try await type("How can I troubleshoot it?", button: false)
            guard chat.messages.last?.text != answer else { throw fail("repeated previous answer") }
            guard chat.messages.last?.error == false, chat.messages.count == 6,
                chat.diagnostic?.decision == .conversation
            else {
                throw fail("follow-up")
            }
            #if compiler(>=6.4)
                if #available(macOS 27, *) {
                    guard live, let usage = chat.usage, usage.complete, usage.used > 0,
                        usage.used <= usage.capacity, usage.input != nil
                    else { throw fail("live token counts") }
                    print(
                        "RILL_DEVICE_USAGE_OK live final=\(usage.used) capacity=\(usage.capacity)")
                }
            #endif
            print(
                "RILL_CHAT_TYPING_OK setup offline-help retained-draft new-chat return click follow-up no-traffic"
            )
        }

        private static let singleRun = workspaceReply("run", "current", "")

        /// Explicit, opt-in integration check. Only synthetic data and the on-device model.
        private static func verifyDeviceChat(_ session: AgentChat, store: WorkbenchStore)
            async throws
        {
            guard AgentSettings.deviceIssue == nil, let selected = store.selected else {
                throw CocoaError(.featureUnsupported)
            }
            AgentSettings.shared.provider = .device
            var request = RequestDraft()
            request.id = selected.id
            request.name = "Create customer"
            request.url = "https://api.example.com/customers"
            request.method = .POST
            store.update(request)
            func send(_ question: String) async throws {
                session.prompt = question
                session.submit(store)
                try await settleChat(session)
                print(
                    "Synthetic device turn", question, "review", session.review != nil, "plan",
                    session.plan?.total ?? 0, "choices", session.choice?.matches.count ?? 0,
                    "application", session.application?.title ?? "-")
                guard session.messages.last?.error != true, !store.running else {
                    print("Agent check failed", session.messages.last?.text ?? "no reply")
                    throw CocoaError(.coderInvalidValue)
                }
            }
            try await send("How do I create a workspace?")
            guard session.messages.last?.guide?.id == "workspace", !session.locked else {
                throw fail("Expected the local workspace guide")
            }
            try await send("Explain step 2 in more detail")
            guard let answer = session.messages.last, !answer.fromUser, !answer.error,
                answer.guide == nil, !answer.text.isEmpty, !session.locked,
                store.selected == request
            else { throw fail("Expected a read-only guide explanation") }
            print("RILL_DEVICE_GUIDE_OK local advisor no-traffic")
            session.reset()
            try await send("Hey, what can you do?")
            guard !session.locked, session.messages.last?.fromUser == false else {
                throw CocoaError(.coderInvalidValue)
            }
            try await send("Explain this request to me.")
            guard !session.locked, session.messages.last?.fromUser == false else {
                throw CocoaError(.coderInvalidValue)
            }
            try await send("Add a JSON body with a sample customer name and city.")
            guard session.review != nil, store.selected == request else {
                throw CocoaError(.coderInvalidValue)
            }
            session.applyEdit(store)
            guard store.selected?.body.isEmpty == false else {
                throw CocoaError(.coderInvalidValue)
            }
            try await send("Now run this request.")
            guard session.plan?.total == 1, session.plan?.origin == "https://api.example.com",
                !store.running
            else { throw CocoaError(.coderInvalidValue) }
            print("RILL_DEVICE_CHAT_OK capabilities explain propose apply review no-traffic")
        }

        private static func verifyChatHistory(
            _ store: WorkbenchStore, window: NSWindow, state: String
        ) async throws {
            let session = store.agentChat
            let library = session.library
            guard library.temporary else {
                throw fail("history preview used a persistent workspace")
            }
            func ask(_ question: String, _ answer: String) async throws {
                session.fixtureReply =
                    #"{"action":"answer","purpose":"advice","message":"\#(answer)"}"#
                session.prompt = question
                session.submit(store)
                try await settleChat(session)
                guard session.messages.last?.text.hasSuffix(answer) == true else {
                    throw fail("history reply")
                }
            }
            if state == "agent-history-check" {
                session.prompt = "A cancelled question"
                session.submit(store)
                session.stop()
                try await settleChat(session)
                guard session.messages.last?.text == "Stopped." else {
                    throw fail("cancelled chat")
                }
                session.reset()
            }
            try await ask(
                "Which status codes should I check?",
                "Check the documented success code and one validation failure.")
            try await ask(
                "What does HTTP 415 mean?",
                "The server does not accept the media type of this request.")
            try await click("chat.new", in: window)
            try await ask(
                "How can I reuse a response value?",
                "Open Workflow and choose Capture variable. Select the JSON path or header to capture."
            )
            try await ask(
                "Where can I use it?", "Reference the variable in a later request in the same run.")
            session.prompt = "Keep this draft"
            try await click("chat.history", in: window)
            await library.flush()
            guard library.chats.count == 2, let first = library.chats.first,
                first.turns.count == 2, library.chats.last?.matches("media type") == true
            else { throw fail("missing searchable history") }
            if state == "agent-history" { return }
            try await click("history.chat." + first.id.uuidString, in: window)
            guard find("history.chat.delete", in: window.contentView) != nil else {
                throw fail("missing chat reader")
            }
            if state == "agent-history-expanded" { return }
            try await click("history.chat.delete", in: window)
            try await Task.sleep(for: .milliseconds(650))
            guard let sheet = window.attachedSheet else {
                throw fail("missing history confirmation")
            }
            try await click("confirmation.accept", in: sheet)
            try await Task.sleep(for: .milliseconds(350))
            await library.flush()
            guard library.chats.count == 1, library.chats.first?.id != first.id else {
                throw fail(
                    "delete chat, remaining \(library.chats.count), sheet \(window.attachedSheet != nil)"
                )
            }
            try await click("history.chat.toggle", in: window, trailing: true)
            try await click("chat.back", in: window)
            guard !library.saving, session.prompt == "Keep this draft", session.messages.count == 4
            else {
                throw fail("history changed current chat")
            }
            try await ask("Explain HTTP 429", "Private session reply")
            try await click("chat.history", in: window)
            await library.flush()
            guard library.chats.count == 1, library.chats.first?.matches("Private session") == false
            else {
                throw fail("paused history saved a reply")
            }
            try await click("history.chat.clear", in: window)
            try await Task.sleep(for: .milliseconds(650))
            guard let confirmation = window.attachedSheet else {
                throw fail("missing clear confirmation")
            }
            try await click("confirmation.accept", in: confirmation)
            try await Task.sleep(for: .milliseconds(350))
            await library.flush()
            guard library.chats.isEmpty, session.messages.count == 6 else {
                throw fail(
                    "clear history, saved \(library.chats.count), live \(session.messages.count), presented \(window.attachedSheet != nil)"
                )
            }
            guard let requestID = store.selected?.id else { throw fail("missing request") }
            store.testInChat(requestID)
            try await Task.sleep(for: .milliseconds(300))
            guard find("chat.back", in: window.contentView) == nil,
                find("chat.send", in: window.contentView) != nil,
                session.prompt.isEmpty, session.messages.count >= 7,
                session.plan != nil || session.pending != nil
            else { throw fail("Test with AI stayed in history") }
            try await ChatLibrary.verifySubmissionPrivacy()
            print(
                "RILL_CHAT_HISTORY_OK cancel new browse delete pause return clear relaunch submission-privacy"
            )
        }

        private static func verifyConversation(
            _ session: AgentChat, store: WorkbenchStore, state: String
        ) async throws {
            guard let selected = store.selected else { throw CocoaError(.coderInvalidValue) }
            var draft = RequestDraft()
            draft.id = selected.id
            draft.name = "Create customer"
            draft.method = .POST
            draft.url = "https://api.example.com/customers"
            store.update(draft)
            session.fixtureReply =
                #"{"action":"answer","purpose":"advice","message":"This POST has no body. If the server expects JSON, you can start with a small sample and check for a 201 response. Which fields does it require?"}"#
            session.prompt = "What’s missing from this request?"
            session.submit(store)
            try await settleChat(session)
            guard session.messages.last?.text.contains("201") == true, !session.locked,
                store.selected == draft
            else { throw CocoaError(.coderInvalidValue) }
            if state == "agent-answer" { return }
            session.fixtureReply =
                #"{"action":"edit","edit":{"kind":"json","value":"{\"name\":\"Sam\",\"active\":true}"}}"#
            session.prompt = "Add a name and an active flag."
            session.submit(store)
            try await settleChat(session)
            guard session.review != nil, session.plan == nil, store.selected == draft else {
                throw CocoaError(.coderInvalidValue)
            }
            if state == "agent-edit" { return }
            session.applyEdit(store)
            guard store.selected?.body == #"{"name":"Sam","active":true}"#, !store.running else {
                throw CocoaError(.coderInvalidValue)
            }
            session.fixtureReply = #"{"action":"edit","edit":{"kind":"removeBody"}}"#
            session.prompt = "Remove that payload."
            session.submit(store)
            try await settleChat(session)
            guard session.review != nil, var changed = store.selected else {
                throw CocoaError(.coderInvalidValue)
            }
            changed.name = "Edited during review"
            store.update(changed)
            session.applyEdit(store)
            guard store.selected == changed, session.messages.last?.error == true else {
                throw CocoaError(.coderInvalidValue)
            }
            session.reset()
            changed.url = "{{baseUrl}}/health"
            store.update(changed)
            session.fixtureReply = singleRun
            session.prompt = "Run my current request"
            session.submit(store)
            try await settleChat(session)
            guard session.pending != nil else { throw CocoaError(.coderInvalidValue) }
            changed.name = "Changed while waiting for a server"
            store.update(changed)
            session.fixtureReply = #"{"action":"resume"}"#
            session.prompt = "https://staging.example.com"
            session.submit(store)
            try await settleChat(session)
            guard session.plan == nil, session.messages.last?.error == true,
                session.pending == nil, !session.prompt.isEmpty
            else {
                throw CocoaError(.coderInvalidValue)
            }
            session.reset()
            print("RILL_AGENT_EDIT_OK answer review apply stale-rejection stale-server")
        }

        private static func verifyAttachments(
            _ session: AgentChat, store: WorkbenchStore, state: String
        ) async throws {
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent(
                UUID().uuidString)
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: temp) }
            let collection = temp.appendingPathComponent("Storefront.json")
            let environment = temp.appendingPathComponent("Staging.json")
            try Data(
                """
                {"info":{"name":"Storefront","schema":"https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},
                 "item":[{"name":"List products","request":{"method":"GET","url":"{{baseUrl}}/products"}},
                         {"name":"Recent orders","request":{"method":"GET","url":"{{baseUrl}}/orders"}},
                         {"name":"Service status","request":{"method":"GET","url":"{{baseUrl}}/health"}}]}
                """.utf8
            ).write(to: collection)
            try Data(
                """
                {"name":"Staging","_postman_variable_scope":"environment","values":[{"key":"locale","value":"en"}]}
                """.utf8
            ).write(to: environment)
            session.attach([environment])
            try await settleChat(session)
            session.fixtureReply = workspaceReply("run", "current", "")
            session.prompt = "Try the active request"
            session.submit(store)
            guard session.plan == nil, session.disclosure == nil, session.diagnostic?.calls == 0,
                session.messages.last?.error == true, !store.running, !session.prompt.isEmpty
            else { throw fail("An environment needs its matching collection") }
            session.reset()
            session.attach([environment, collection])
            try await settleChat(session)
            guard session.attachments.collection?.name == collection.lastPathComponent,
                session.attachments.environment?.name == environment.lastPathComponent
            else { throw CocoaError(.coderInvalidValue) }
            session.fixtureReply = workspaceReply("run", "attachment", "")
            session.prompt = "Run this attached JSON file"
            if state == "agent-attach" { return }
            session.submit(store)
            try await settleChat(session)
            guard session.fileChoice != nil, session.plan == nil, !session.busy else {
                throw fail("Must choose the operation")
            }
            session.chooseOperation(1, in: store)
            try await settleChat(session)
            guard session.pending != nil, session.plan == nil, !session.busy else {
                throw CocoaError(.coderInvalidValue)
            }
            if state == "agent-server" { return }
            session.fixtureReply = #"{"action":"resume"}"#
            session.prompt = "https://staging.example.com"
            session.submit(store)
            try await settleChat(session)
            guard session.plan?.total == 1, session.plan?.origin == "https://staging.example.com",
                session.plan?.steps.first?.contains("Recent orders") == true
            else {
                throw CocoaError(.coderInvalidValue)
            }
            let plan = session.plan
            session.fixtureReply = workspaceReply("explain", "previous", "")
            session.prompt = "Why are we using it?"
            session.submit(store)
            try await settleChat(session)
            guard session.plan?.steps == plan?.steps,
                session.messages.last?.text.contains("Recent orders") == true, !store.running
            else { throw fail("Lost the pending operation on follow-up") }
            session.fixtureReply =
                #"{"action":"answer","purpose":"advice","message":"Use Approve & Run to send."}"#
            session.prompt = "yes"
            session.submit(store)
            try await settleChat(session)
            guard session.plan != nil, !store.running, session.messages.last?.receipt == nil else {
                throw fail("Prose approved a review")
            }
            session.removeAttachment(collection: true)
            guard session.plan == nil, session.pending == nil,
                session.attachments.environment == nil
            else { throw fail("Stale attachment review") }
            session.attach([environment, collection])
            try await settleChat(session)
            session.reviewFile(in: store)
            guard session.fileChoice != nil else { throw fail("Missing replacement choice") }
            session.chooseOperation(1, in: store)
            try await settleChat(session)
            guard let pending = session.pending, session.plan == nil else {
                throw fail("Old origin was reused")
            }
            session.reviewFile(in: store)
            guard session.pending?.id == pending.id, session.fileChoice == nil, !session.busy else {
                throw fail("A second attachment review replaced the pending server question")
            }
            session.setServer("https://staging.example.com", in: store)
            try await settleChat(session)
            guard session.plan?.total == 1, !store.running else {
                throw fail("Missing fresh review")
            }
            print("RILL_CHAT_ATTACHMENTS_OK environment collection server review follow-up replace")
        }

        static func settleChat(_ session: AgentChat) async throws {
            for _ in 0..<(checkingDeviceChat ? 1500 : 300) {
                if !session.busy && !session.attaching { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            throw CocoaError(.coderInvalidValue)
        }

        static func workspaceReply(_ operation: String, _ source: String, _ name: String)
            -> String
        {
            if operation == "load" {
                return
                    #"{"action":"workspace","operation":"load","source":"\#(source)","name":"\#(name)","collection":"","count":10,"concurrency":1}"#
            }
            return
                #"{"action":"workspace","operation":"\#(operation)","source":"\#(source)","name":"\#(name)","collection":""}"#
        }

        /// Use the same Home workspace for deterministic UI tests and the opt-in real model check.
        private static func verifyWorkspaceChat(
            _ session: AgentChat, store: WorkbenchStore, state: String
        ) async throws {
            let live = state == "agent-language"
            if live {
                guard AgentSettings.deviceIssue == nil else {
                    throw CocoaError(.featureUnsupported)
                }
                AgentSettings.shared.provider = .device
            }
            let group = RequestCollection(name: "Boobo")
            var first = RequestDraft()
            first.collectionID = group.id
            first.name = "Ahaa"
            first.url = "https://example.test/health"
            var second = RequestDraft()
            second.name = "Aha copy"
            second.collectionID = group.id
            second.url = "https://staging.example.test/status"
            store.selection = nil
            store.editor = EditorSessionState()
            store.workspace.collections = [group]
            store.workspace.requests = [first, second]
            store.workspace.selectedEnvironmentID = nil
            func send(_ text: String, _ op: String, _ source: String, _ name: String = "")
                async throws
            {
                session.fixtureReply = live ? nil : workspaceReply(op, source, name)
                session.prompt = text
                session.submit(store)
                try await settleChat(session)
                guard name.isEmpty || session.choice == nil else {
                    throw fail("Unexpected picker for a unique title")
                }
                print(
                    "Synthetic workspace turn", text, "choices", session.choice?.matches.count ?? 0,
                    "review", session.plan?.total ?? 0,
                    session.messages.last?.text.prefix(140) ?? "")
                guard !store.running, session.messages.last?.error != true,
                    store.editor.openTabs.isEmpty
                else { throw fail("Unexpected workspace turn failure") }
            }
            try await send("Send", "run", "unspecified")
            guard
                session.choice?.matches == [
                    .collection(group.id), .request(first.id), .request(second.id),
                ], session.plan == nil
            else {
                throw fail("Send should open the workspace picker")
            }
            if state == "agent-select" { return }
            session.choose(.request(first.id), in: store)
            try await settleChat(session)
            guard session.focusedRequest(in: store)?.id == first.id, session.plan?.total == 1 else {
                throw fail("Picker target")
            }
            session.reset()
            for text in ["Hit Ahaa request", "can we execute Ahaa API"] {
                try await send(text, "run", "request", first.name)
                guard session.plan?.origin == "https://example.test", session.plan?.total == 1
                else { throw fail("Closed named request") }
                session.edit()
            }
            try await send("What happened with Ahaa?", "results", "named", first.name)
            guard session.plan == nil, session.messages.last?.fromUser == false,
                session.messages.last?.text.contains("completed run") == true
            else { throw fail("Invented result") }
            try await send("Execute Boobo", "run", "named", group.name)
            guard
                session.plan?.stepOrigins == [
                    "https://example.test", "https://staging.example.test",
                ],
                session.reviewedCollection?.group == group
            else { throw fail("Saved collection lookup") }
            // Never approve a valid plan for external addresses. A stale plan must be rejected.
            if !live {
                store.workspace.requests[1].name = "Changed"
                session.approve(store)
                guard !session.busy, session.plan == nil, session.messages.last?.error == true
                else {
                    throw fail("Changed collection kept approval")
                }
                store.workspace.requests[1] = second
            }
            session.reset()
            try await send("Execute Boobo collection", "run", "collection", group.name)
            guard session.plan?.total == 2, session.reviewedCollection?.group == group else {
                throw fail("Explicit collection lookup")
            }
            print(
                "RILL_WORKSPACE_CHAT_OK picker requests collection mixed-origins results live=\(live)"
            )
        }

        /// A real on-device conversation. Only approve a single local fixture request.
        private static func verifyDeviceReceipt(_ session: AgentChat, store: WorkbenchStore)
            async throws
        {
            guard AgentSettings.deviceIssue == nil else { throw CocoaError(.featureUnsupported) }
            AgentSettings.shared.provider = .device
            var route = MockRoute()
            route.path = "/health"
            let server = MockServer()
            let origin = try await server.start(routes: [route]).absoluteString
            do {
                var first = RequestDraft()
                first.name = "Ahaa"
                first.url = "\(origin)/health"
                var second = RequestDraft()
                second.name = "Aha copy"
                second.url = "\(origin)/status"
                store.selection = nil
                store.editor = EditorSessionState()
                store.workspace.collections = []
                store.workspace.requests = [first, second]
                store.workspace.selectedEnvironmentID = nil
                session.prompt = "Could we give Ahaa a try?"
                session.submit(store)
                try await settleChat(session)
                // A unique title identifies a review. Only approval can send.
                guard session.choice == nil, session.plan?.origin == origin,
                    session.plan?.total == 1,
                    session.focusedRequest(in: store)?.id == first.id,
                    await server.requestCount() == 0
                else { throw fail("Local fixture review") }
                session.approve(store)
                try await settleChat(session)
                guard session.messages.last?.receipt?.passed == 1 else {
                    throw fail("Local fixture run")
                }
                for question in ["What happened with Ahaa?", "Did it pass?"] {
                    session.prompt = question
                    session.submit(store)
                    try await settleChat(session)
                    guard session.choice == nil, session.plan == nil,
                        session.messages.last?.receipt?.statuses == [200: 1],
                        await server.requestCount() == 1
                    else { throw fail("Missing on-device receipt follow-up: \(question)") }
                }
                print("RILL_DEVICE_RECEIPT_OK approved=1 follow-ups=2 extra-traffic=0")
            } catch {
                await server.stop()
                throw error
            }
            await server.stop()
        }

        /// Exercise lookup, stale approvals and fresh turns without touching the user's workspace.
        private static func verifyNamedRequests(
            _ session: AgentChat, store: WorkbenchStore, state: String
        ) async throws {
            func request(_ name: String, _ url: String) -> RequestDraft {
                var draft = RequestDraft()
                draft.name = name
                draft.url = url
                draft.expectedStatus = "200"
                return draft
            }
            func ask(
                _ prompt: String, _ source: String = "current", _ name: String = "",
                _ operation: String = "run"
            ) async throws {
                session.fixtureReply =
                    operation == "resume"
                    ? #"{"action":"resume"}"# : workspaceReply(operation, source, name)
                session.prompt = prompt
                session.submit(store)
                try await settleChat(session)
                guard !store.running, session.messages.last?.error != true else {
                    throw fail("Unexpected error for synthetic request: \(prompt)")
                }
            }
            let north = request("North Login API", "https://north.example.test/login")
            let south = request("South Login API", "https://south.example.test/login")
            let summary = request(
                "Admin Summary", "https://sandbox.example.test/api/v1/admin/summary")
            let environment = RillCore.Environment(name: "Sandbox")
            store.selection = nil
            store.editor = EditorSessionState()
            if state == "agent-home" || state == "agent-named" {
                let draft = request("Ahaa", "https://example.test/health")
                let copy = request("Aha copy", "https://copy.example.test/status")
                store.workspace.selectedEnvironmentID = nil
                store.workspace.requests = [
                    draft, copy, request("Empty", ""), request("Staging", "{{baseUrl}}/health"),
                ]
                try await ask("Hit Empty request", "request", "Empty")
                guard session.pending == nil, session.plan == nil,
                    session.messages.last?.text.contains("Empty") == true,
                    session.messages.last?.text.contains("no URL") == true
                else { throw fail("Empty saved URL should identify its request") }
                try await ask("Hit Staging API", "request", "Staging")
                guard session.pending != nil,
                    session.messages.last?.text.contains("Staging") == true
                else { throw fail("Unresolved saved server should identify its request") }
                try await ask("https://stage.example.test", "address", "", "resume")
                guard session.configuration?.name == "Staging",
                    session.plan?.origin == "https://stage.example.test"
                else { throw fail("Lost the named request after supplying a server") }
                session.reset()
                store.workspace.requests = [draft, copy]
                try await ask("Hit Ahaa request", "request", "Ahaa")
                guard session.plan?.origin == "https://example.test", session.plan?.total == 1,
                    session.configuration?.name == draft.name, store.editor.openTabs.isEmpty
                else { throw fail("Hit did not select the saved request from Home") }
                session.reset()
                // Reproduce a previous question asking for a URL in the same chat.
                session.fixtureReply = singleRun
                try await ask("Hit the API", "address")
                guard session.pending != nil else { throw fail("Expected a pending URL prompt") }
                session.fixtureReply = nil
                try await ask("can we execute Ahaa API", "request", "Ahaa")
                guard session.pending == nil, session.plan?.origin == "https://example.test",
                    session.plan?.total == 1, session.configuration?.name == draft.name,
                    store.editor.openTabs.isEmpty, store.selected == nil
                else { throw fail("New named command did not replace the pending URL prompt") }
                print(
                    "RILL_HOME_REQUEST_OK hit can-we pending-url empty-url server-reply no-traffic")
                if state == "agent-home" { return }
                session.reset()
            }
            store.workspace.requests = [north, south, summary]
            store.workspace.environments = [environment]
            store.workspace.selectedEnvironmentID = environment.id
            try await ask("Hey, let’s execute the login API.", "request", "login API")
            guard
                session.choice?.matches == [
                    .request(north.id), .request(south.id), .request(summary.id),
                ],
                session.plan == nil
            else {
                throw fail("Ambiguous request should prompt for a choice")
            }
            if state == "agent-choice" { return }
            session.choose(.request(south.id), in: store)
            try await settleChat(session)
            guard store.editor.openTabs.isEmpty,
                session.plan?.origin == "https://south.example.test",
                session.configuration?.environment == "Sandbox"
            else { throw fail("Named request failed to bind to the reviewed configuration") }
            // Change the chosen target before approval. The attempted approval must be rejected.
            store.workspace.requests[1].name = "South sign in"
            session.approve(store)
            guard !session.busy, session.plan == nil, session.messages.last?.error == true else {
                throw fail("A changed target kept its old approval")
            }
            try await ask("Execute North Login API", "request", "North Login API")
            guard session.plan?.origin == "https://north.example.test" else {
                throw fail("Closed request lookup")
            }
            session.edit()
            try await ask(
                "Run North Login API against https://other.example.test", "request",
                "North Login API")
            session.edit()
            try await ask("Explain this request", "previous", "", "explain")
            guard session.messages.last?.text.contains("https://other.example.test/login") == true
            else {
                throw fail("Explanation dropped the explicit server")
            }
            store.selection = summary.id
            session.fixtureReply = workspaceReply("load", "current", "")
            try await ask("Try that again", "previous")
            guard session.configuration?.name.hasSuffix(north.name) == true,
                session.plan?.origin == "https://other.example.test"
            else {
                throw fail("Discussed request silently switched to a different tab")
            }
            session.edit()
            try await ask("Lets load test this", "current", "", "load")
            guard session.plan?.total == 10, session.plan?.origin == "https://sandbox.example.test"
            else {
                throw fail("Fresh load test reused the previous request")
            }
            session.edit()
            store.closeTab(summary.id)
            store.selection = north.id
            session.fixtureReply = singleRun
            try await ask("execute the API end point")
            guard session.plan?.origin == "https://north.example.test" else {
                throw fail("Fresh command kept the old destination")
            }
            session.edit()
            store.selection = summary.id
            try await ask("Explain this request", "current", "", "explain")
            guard let answer = session.messages.last?.text,
                answer.contains("/api/v1/admin/summary"),
                answer.contains("undocumented"), session.plan == nil
            else { throw fail("Missing local route explanation") }
            if state == "agent-explain" { return }
            try await ask("Lets load test Admin Summary", "request", "Admin Summary", "load")
            guard session.plan?.total == 10, session.configuration?.name == summary.name else {
                throw fail("Named load test")
            }
            print("RILL_NAMED_REQUEST_OK choice closed-tab stale-review fresh-run explanation load")
        }

        /// Exercise the same session, review action and receipt the chat uses.
        private static func verifyChat(_ session: AgentChat, store: WorkbenchStore) async throws {
            var route = MockRoute()
            route.path = "/health"
            let server = MockServer()
            var delayed = MockRoute()
            delayed.path = "/delayed"
            delayed.delayMilliseconds = 2000
            let origin = try await server.start(routes: [route, delayed]).absoluteString
            do {
                try await verifyConversation(session, store: store, state: "verify")
                session.fixtureReply = workspaceReply("run", "address", "")
                session.prompt = "GET \(origin)/health"
                session.submit(store)
                try await settleChat(session)
                guard session.plan?.total == 1, await server.requestCount() == 0 else {
                    throw CocoaError(.coderInvalidValue)
                }
                session.edit()
                guard session.plan == nil, !session.prompt.isEmpty else {
                    throw fail("Edit should return the draft and dismiss review")
                }
                session.fixtureReply = #"{"action":"withdraw"}"#
                session.prompt = "Don't run https://other.invalid"
                session.submit(store)
                try await settleChat(session)
                guard session.plan == nil, session.messages.last?.error == true,
                    session.diagnostic?.failure == .response, !session.prompt.isEmpty,
                    await server.requestCount() == 0
                else { throw fail("Reported cancellation with no pending review") }
                session.fixtureReply = workspaceReply("run", "address", "")
                session.prompt = "GET \(origin)/health"
                session.submit(store)
                try await settleChat(session)
                guard session.plan?.total == 1, session.plan?.origin == origin else {
                    throw fail("Could not restore the reviewed target")
                }
                session.fixtureReply = #"{"action":"withdraw"}"#
                session.prompt = "Cancel that review"
                session.submit(store)
                try await settleChat(session)
                guard session.plan == nil, session.messages.last?.error == false,
                    session.diagnostic?.decision == .withdraw,
                    await server.requestCount() == 0
                else { throw fail("Could not withdraw an actual pending review") }
                session.fixtureReply =
                    #"{"action":"workspace","operation":"load","source":"previous","name":"","collection":"","count":20,"concurrency":2}"#
                session.prompt = "Two at a time, run this twenty times"
                session.submit(store)
                try await settleChat(session)
                guard session.plan?.total == 20, session.plan?.origin == origin,
                    session.plan?.intent.concurrency == 2, await server.requestCount() == 0
                else {
                    throw CocoaError(.coderInvalidValue)
                }
                session.approve(store)
                session.approve(store)
                try await settleChat(session)
                guard await server.requestCount() == 20, !session.locked,
                    let result = session.messages.last?.receipt, result.passed == 20,
                    result.failed == 0, result.statuses == [200: 20], !result.cancelled
                else { throw CocoaError(.coderInvalidValue) }
                session.reset()
                guard let selection = store.selected else { throw CocoaError(.coderInvalidValue) }
                var draft = RequestDraft()
                draft.id = selection.id
                draft.name = "Service health"
                draft.url = "\(origin)/health"
                store.update(draft)
                var sent = 20
                for (message, expected) in [
                    ("Hey, let’s run this particular request", 1), ("Performance test this", 10),
                ] {
                    session.fixtureReply =
                        expected == 1 ? singleRun : workspaceReply("load", "current", "")
                    session.prompt = message
                    session.submit(store)
                    try await settleChat(session)
                    guard session.plan?.total == expected, session.plan?.origin == origin,
                        await server.requestCount() == sent
                    else { throw CocoaError(.coderInvalidValue) }
                    session.approve(store)
                    try await settleChat(session)
                    sent += expected
                    guard await server.requestCount() == sent,
                        session.messages.last?.receipt?.passed == expected
                    else { throw CocoaError(.coderInvalidValue) }
                }
                session.fixtureReply = workspaceReply("results", "current", "")
                session.prompt = "What happened with Service health?"
                session.submit(store)
                try await settleChat(session)
                guard session.messages.last?.receipt?.passed == 10, session.plan == nil,
                    await server.requestCount() == sent
                else { throw fail("Receipt follow-up sent extra traffic") }
                session.fixtureReply = workspaceReply("results", "current", "")
                session.prompt = "What was the result on https://other.invalid"
                session.submit(store)
                try await settleChat(session)
                guard session.messages.last?.receipt == nil, session.plan == nil,
                    session.messages.last?.text.contains("completed run") == true,
                    await server.requestCount() == sent
                else { throw fail("Server receipt check: \(session.messages.last?.text ?? "-")") }
                // Another preview must not claim the result for Service health.
                let otherURL = origin + "/status"
                session.fixtureReply = workspaceReply("run", "address", "")
                session.prompt = "Try " + otherURL
                session.submit(store)
                try await settleChat(session)
                guard session.plan != nil else { throw fail("New URL review") }
                session.edit()
                session.fixtureReply = workspaceReply("results", "previous", "")
                session.prompt = "Did that pass?"
                session.submit(store)
                try await settleChat(session)
                guard session.messages.last?.receipt == nil, session.plan == nil,
                    session.messages.last?.text.contains("completed run") == true,
                    await server.requestCount() == sent
                else { throw fail("Wrong result for a different target") }
                print("RILL_RESULT_FOLLOWUP_OK")
                session.reset()
                session.fixtureReply = workspaceReply("run", "address", "")
                session.prompt = "GET \(origin)/delayed"
                session.submit(store)
                try await settleChat(session)
                guard session.plan?.total == 1 else { throw fail("Delay review") }
                session.approve(store)
                for _ in 0..<100 {
                    if await server.requestCount() > sent { break }
                    try await Task.sleep(for: .milliseconds(10))
                }
                guard session.busy, await server.requestCount() == sent + 1
                else { throw fail("Expected a pending dispatch") }
                store.invalidateRemoteReview()
                try await settleChat(session)
                guard let partial = session.messages.last?.receipt,
                    partial.cancelled, partial.uncertain == 1, !session.locked,
                    session.plan == nil, await server.requestCount() == sent + 1
                else { throw fail("Revocation lost a dispatched request") }
                print("RILL_INTERRUPTED_RUN_OK")
                print(
                    "RILL_AGENT_OK review edit rejected-target follow-up concurrency approve receipt current performance"
                )
            } catch {
                await server.stop()
                throw error
            }
            await server.stop()
        }

        private static func verifyControlSizes() throws {
            var count = 0
            func measure<Content: View>(_ control: Content) -> NSSize {
                NSHostingView(rootView: control.fixedSize()).fittingSize
            }
            func check(_ name: String, _ measured: NSSize, height: CGFloat, width: CGFloat? = nil)
                throws
            {
                guard abs(measured.height - height) <= 1,
                    width.map({ abs(measured.width - $0) <= 1 }) ?? true
                else {
                    fputs("Unexpected control size for \(name): \(measured)\n", stderr)
                    throw CocoaError(.coderInvalidValue)
                }
                count += 1
            }
            for (name, size, expected): (String, RillControlSize, CGFloat) in [
                ("standard", .standard, 34), ("compact", .compact, 28), ("row", .row, 48),
            ] {
                try check(
                    name + " button",
                    measure(Button("Action") {}.buttonStyle(RillButtonStyle(size: size))),
                    height: expected)
                if size != .row {
                    try check(
                        name + " destructive action",
                        measure(
                            Button("Delete project", systemImage: "trash", role: .destructive) {}
                                .rillControls(size: size)), height: expected)
                    try check(
                        name + " menu",
                        measure(RillMenu("Import") { Button("Open") {} }.rillControls(size: size)),
                        height: expected)
                    try check(
                        name + " inherited selector",
                        measure(
                            RillSelect(
                                title: "Format", value: "Summary", selection: .constant("Summary"),
                                options: [("Summary", "Summary")]
                            ).rillControls(size: size)),
                        height: expected)
                    try check(
                        name + " field",
                        measure(
                            TextField("Value", text: .constant("")).textFieldStyle(
                                RillTextFieldStyle(size: size))),
                        height: expected)
                }
            }
            for (size, expected): (RillControlSize, CGFloat) in [(.icon, 34), (.compactIcon, 28)] {
                try check(
                    "icon button",
                    measure(
                        Button(action: {}) { Image(systemName: "plus") }
                            .buttonStyle(RillButtonStyle(size: size))), height: expected,
                    width: expected)
            }
            try check(
                "send",
                measure(
                    Button("Send", systemImage: "arrow.up.right") {}
                        .buttonStyle(RillButtonStyle(emphasis: .primary, size: .send))), height: 44,
                width: 108)
            try check(
                "selector",
                measure(
                    RillSelect(
                        title: "Method", value: "GET",
                        selection: .constant("GET"), options: [("GET", "GET")]
                    )), height: 34)
            try check(
                "compact selector",
                measure(
                    RillSelect(
                        title: "Format", value: "Summary", selection: .constant("Summary"),
                        size: .compact, options: [("Summary", "Summary")]
                    )), height: 28)
            try check(
                "segments",
                measure(
                    RillSegments(
                        title: "Mode", selection: .constant(false),
                        options: [(false, "First"), (true, "Second")])), height: 34)
            try check(
                "checkbox",
                measure(
                    Toggle("Enabled", isOn: .constant(true))
                        .toggleStyle(RillCheckboxStyle(iconOnly: true))), height: 22, width: 22)
            try check(
                "switch",
                measure(
                    Toggle("Enabled", isOn: .constant(false))
                        .toggleStyle(RillSwitchStyle(iconOnly: true))), height: 22, width: 34)
            try check("zoom", measure(PayloadZoom()), height: 28, width: 100)
            try check(
                "stepper",
                measure(
                    RillStepper(
                        title: "Preview", value: .constant(512),
                        range: 1...8192, step: 128, unit: "KiB")), height: 28)
            if let store = previewStore {
                // The sidebar is 220 pt at minimum, with 12 pt insets on both sides.
                try check(
                    "sidebar new request",
                    measure(NewRequestControl().environmentObject(store).frame(width: 196)),
                    height: 34, width: 196)
            } else {
                throw CocoaError(.coderInvalidValue)
            }
            print("RILL_CONTROL_SIZES_OK cases=\(count)")
        }

        @MainActor private final class MenuDiagnosticDriver: NSObject {
            let store: WorkbenchStore
            let menuView: RequestTabMenu.MenuView
            weak var timer: Timer?
            var failure: String?
            var ticks = 0
            init(store: WorkbenchStore, menuView: RequestTabMenu.MenuView) {
                self.store = store
                self.menuView = menuView
            }
            @objc func step() {
                ticks += 1
                store.search = ticks.isMultiple(of: 2) ? "Request" : ""
                if ticks == 30 {
                    timer?.invalidate()
                    timer = nil
                    guard let menu = menuView.diagnosticMenu else {
                        failure = "Menu dismissed before diagnostic action"
                        return
                    }
                    defer { menu.cancelTracking() }
                    let closeAll = menu.indexOfItem(withTag: RequestTabMenu.Action.all.rawValue)
                    guard menu.items.indices.contains(closeAll),
                        menu.numberOfItems == 10 && menuView.diagnosticBuildCount == 1
                            && menu.item(withTag: RequestTabMenu.Action.move.rawValue)?.title
                                == "Move to collection…"
                            && menu.item(withTag: RequestTabMenu.Action.askRill.rawValue)?.title
                                == "Test in Ask Rill"
                            && menu.item(withTag: RequestTabMenu.Action.duplicate.rawValue)
                                != nil
                    else {
                        failure = "Live updates changed the tab menu or its actions"
                        return
                    }
                    menu.performActionForItem(at: closeAll)
                }
            }
        }
        static func response(for request: RequestDraft, state: String) -> Exchange {
            // Exercise the real persisted response shape without exposing a production-only fixture API.
            struct Fixture: Encodable {
                let id = UUID(), date = Date()
                let requestID: UUID
                let requestName: String
                let method: HTTPMethod
                let url: String
                let status = 200
                let duration = 0.003
                let headers = [Field(name: "Content-Type", value: "application/json")]
                let body = Data(
                    #"{"id":42,"name":"Rill demo","active":true,"items":[{"id":1,"price":12.5}],"unicode":"Hello 👋 café"}"#
                        .utf8)
                let checks: [CheckResult]
            }
            let checks =
                state == "response-unchecked"
                ? []
                : [
                    CheckResult(
                        title: "Status equals \(state == "response-passed" ? 200 : 201)",
                        passed: state == "response-passed")
                ]
            let fixture = Fixture(
                requestID: request.id, requestName: request.name, method: request.method,
                url: request.url, checks: checks)
            return try! JSONDecoder().decode(Exchange.self, from: JSONEncoder().encode(fixture))
        }
        private static func verifyTabResizing(_ window: NSWindow) async throws {
            let vertical = argument("--ui-layout") == "horizontal"
            func find(_ view: NSView) -> NSSplitView? {
                for child in view.subviews { if let found = find(child) { return found } }
                if let split = view as? NSSplitView, split.isVertical == vertical,
                    split.identifier?.rawValue == "rill.request.split"
                {
                    return split
                }
                return nil
            }
            try await Task.sleep(for: .milliseconds(150))
            guard let root = window.contentView, let split = find(root) else {
                throw CocoaError(.coderInvalidValue)
            }
            func position() -> CGFloat {
                vertical
                    ? split.arrangedSubviews[0].frame.width : split.arrangedSubviews[0].frame.height
            }
            // A flexible tab strip once consumed half the free window height.
            // Verify room for the 140/180 pt panes, scaling down when WindowServer
            // clamps the window, before deriving targets from the split itself.
            let requiredHeight = min(140 + 180, root.bounds.height * 0.5)
            guard split.bounds.height >= requiredHeight else {
                fputs(
                    "Editor collapsed: \(split.bounds.size) in \(root.bounds.size), need \(requiredHeight) pt\n",
                    stderr)
                throw CocoaError(.coderInvalidValue)
            }
            // WindowServer may clamp the requested window to the runner's display.
            // Choose two legal positions from the actual viewport using the app's
            // documented pane minima, not a developer Mac's absolute coordinates.
            let extent = vertical ? split.bounds.width : split.bounds.height
            let minimum: CGFloat = vertical ? 350 : min(140, extent * 0.35)
            let responseMinimum: CGFloat = vertical ? 350 : min(180, extent * 0.4)
            let maximum = extent - split.dividerThickness - responseMinimum
            let midpoint = (extent - split.dividerThickness) / 2
            guard abs(position() - midpoint) <= 2 else {
                fputs("Uneven default split: \(position()) vs \(midpoint)\n", stderr)
                throw CocoaError(.coderInvalidValue)
            }
            guard maximum - minimum >= 10 else {
                fputs("Resize fixture viewport too small: \(split.bounds.size)\n", stderr)
                throw CocoaError(.coderInvalidValue)
            }
            // Native drags must respect both pane minima. A double click on the
            // divider restores the balanced layout without changing the window.
            for (proposed, expected) in [(CGFloat.zero, minimum), (extent, maximum)] {
                split.setPosition(proposed, ofDividerAt: 0)
                root.layoutSubtreeIfNeeded()
                guard abs(position() - expected) <= 2 else {
                    throw fail("Divider limit \(position()) vs \(expected)")
                }
            }
            let center = position() + split.dividerThickness / 2
            let point =
                vertical
                ? NSPoint(x: center, y: split.bounds.midY)
                : NSPoint(x: split.bounds.midX, y: center)
            guard
                let reset = NSEvent.mouseEvent(
                    with: .leftMouseDown, location: split.convert(point, to: nil),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                    clickCount: 2, pressure: 1)
            else { throw fail("Divider reset event") }
            split.mouseDown(with: reset)
            root.layoutSubtreeIfNeeded()
            guard abs(position() - midpoint) <= 2 else { throw fail("Divider double click") }
            let targets = [
                minimum + (maximum - minimum) * 0.3,
                minimum + (maximum - minimum) * 0.7,
            ]
            print(
                "RILL_TAB_RESIZE_VIEWPORT size=\(split.bounds.size) initial=\(position()) targets=\(targets)"
            )
            var count = 0
            guard let store = previewStore, let request = store.selected else {
                throw CocoaError(.coderInvalidValue)
            }
            for validation in ["response-unchecked", "response-failed", "response-passed"] {
                store.response = response(for: request, state: validation)
                for requestTab in [
                    "Parameters", "Headers", "Body", "GraphQL", "Auth", "Checks", "Workflow",
                ] {
                    let previous = position()
                    requestSections.send(requestTab)
                    try await Task.sleep(for: .milliseconds(60))
                    // Settle pending native editor changes before simulating the next drag.
                    // A tab change itself must preserve the user's divider position.
                    root.layoutSubtreeIfNeeded()
                    guard abs(position() - previous) <= 3 else {
                        fputs(
                            "Divider shifted on request tab \(requestTab): \(position()) vs \(previous)\n",
                            stderr)
                        throw CocoaError(.coderInvalidValue)
                    }
                    for target in targets {
                        split.setPosition(target, ofDividerAt: 0)
                        split.layoutSubtreeIfNeeded()
                        try await Task.sleep(for: .milliseconds(60))
                        root.layoutSubtreeIfNeeded()
                        guard abs(position() - target) <= 3 else {
                            fputs(
                                "Resize rejected in request tab \(requestTab): \(position()) vs \(target)\n",
                                stderr)
                            throw CocoaError(.coderInvalidValue)
                        }
                        for responseTab in [
                            "Body", "Headers", "Checks", "Request", "Timeline", "Preview",
                        ] {
                            responseSections.send(responseTab)
                            try await Task.sleep(for: .milliseconds(60))
                            root.layoutSubtreeIfNeeded()
                            guard abs(position() - target) <= 3 else {
                                fputs(
                                    "Divider shifted in \(validation) \(requestTab)/\(responseTab): \(position()) vs \(target), viewport \(split.bounds.size), panes \(split.arrangedSubviews.map(\.frame))\n",
                                    stderr)
                                throw CocoaError(.coderInvalidValue)
                            }
                            count += 1
                        }
                    }
                }
            }
            try await verifyResponseInteraction(store, root: root, window: window, request: request)
            store.response = response(for: request, state: "response-failed")
            try await Task.sleep(for: .milliseconds(100))
            responseSections.send("Checks")
            print(
                "RILL_TAB_RESIZE_OK orientation=\(vertical ? "horizontal" : "vertical") cases=\(count)"
            )
        }
        private static func verifyResponseInteraction(
            _ store: WorkbenchStore, root: NSView, window: NSWindow, request: RequestDraft
        ) async throws {
            func findText(_ parent: NSView) -> NSTextView? {
                if parent.identifier?.rawValue == "rill.response.text" {
                    return parent as? NSTextView
                }
                for child in parent.subviews {
                    if let view = findText(child) { return view }
                }
                return nil
            }
            func waitForBody(pretty: Bool) async throws -> NSTextView {
                for _ in 0..<100 {
                    try await Task.sleep(for: .milliseconds(30))
                    root.layoutSubtreeIfNeeded()
                    if let text = findText(root), !text.visibleRect.isEmpty,
                        text.string.hasPrefix(pretty ? "[\n  {" : "[{"),
                        text.string.hasSuffix("]"), text.string.utf8.count > 200_000,
                        !text.isEditable, text.isSelectable
                    {
                        return text
                    }
                }
                fputs("Missing large response body, pretty=\(pretty)\n", stderr)
                throw CocoaError(.coderInvalidValue)
            }
            func selectHeaders() async throws {
                guard findText(root) != nil else { throw fail("expected response body") }
                responseSections.send("Headers")
                for _ in 0..<100 {
                    try await Task.sleep(for: .milliseconds(30))
                    root.layoutSubtreeIfNeeded()
                    if findText(root) == nil { return }
                }
                throw fail("response never switched to Headers")
            }
            let context = ExecutionContext(request: request, environment: store.environment)
            var large = response(for: request, state: "response-passed")
            let row = #"{"id":12,"name":"sample"}"#
            large.body = Data(("[" + String(repeating: row + ",", count: 12000) + row + "]").utf8)
            store.recordResponse(large, context: context)
            func coloredBody(_ phase: String) async throws -> NSTextView {
                let text = try await waitForBody(pretty: true)
                let string = text.string as NSString
                let tokens = [
                    ("\"id\"", RillSyntax.key), ("12", RillSyntax.violet),
                    ("\"sample\"", RillSyntax.value),
                ]
                let checks = tokens.map { (string.range(of: $0.0).location, $0.1) }
                for _ in 0..<40 {
                    if let layout = text.layoutManager,
                        checks.allSatisfy({ index, expected in
                            guard index != NSNotFound, index < string.length else { return false }
                            return
                                (layout.temporaryAttribute(
                                    .foregroundColor, atCharacterIndex: index, effectiveRange: nil)
                                as? NSColor) == expected
                        })
                    {
                        return text
                    }
                    try await Task.sleep(for: .milliseconds(25))
                }
                throw fail("Missing JSON colors in \(text.visibleRect) during \(phase)")
            }
            var body = try await coloredBody("initial display")
            let initial =
                preferences.string(forKey: "requestLayout") == "horizontal"
                ? "horizontal" : "vertical"
            for orientation in [initial == "horizontal" ? "vertical" : "horizontal", initial] {
                preferences.set(orientation, forKey: "requestLayout")
                for _ in 0..<60 where findText(root) === body {
                    try await Task.sleep(for: .milliseconds(25))
                }
                let next = try await coloredBody("switch to " + orientation)
                guard next !== body, store.response?.id == large.id else {
                    throw fail("Layout did not rebuild the body for the same exchange")
                }
                body = next
            }
            print("RILL_LAYOUT_COLORS_OK \(initial) round-trip")
            if argument("--ui-state") == "response-colors" { return }
            responseFormatting.send(false)
            _ = try await waitForBody(pretty: false)
            // Simulate a second completion for the same request, even if the running
            // state was too brief for SwiftUI to observe. Both tab and format reset.
            try await selectHeaders()
            large.id = UUID()
            store.recordResponse(large, context: context)
            _ = try await waitForBody(pretty: true)
            responseFormatting.send(false)
            _ = try await waitForBody(pretty: false)
            responseFormatting.send(true)
            let text = try await waitForBody(pretty: true)
            guard window.makeFirstResponder(text) else { throw CocoaError(.coderInvalidValue) }
            let range = NSRange(location: 7, length: 16)
            text.setSelectedRange(range)
            store.update(request)
            store.togglePin(request.id)
            try await Task.sleep(for: .milliseconds(80))
            guard store.response?.id == large.id, findText(root) === text,
                text.selectedRange() == range
            else { throw CocoaError(.coderInvalidValue) }
            store.togglePin(request.id)
            try await selectHeaders()
            store.newRequest()
            guard store.response == nil, let other = store.selected, other.id != request.id else {
                throw CocoaError(.coderInvalidValue)
            }
            let second = response(for: other, state: "response-unchecked")
            store.recordResponse(
                second, context: ExecutionContext(request: other, environment: store.environment))
            try await Task.sleep(for: .milliseconds(100))
            store.selection = request.id
            _ = try await waitForBody(pretty: true)
            guard store.response?.id == large.id else { throw CocoaError(.coderInvalidValue) }
            print("RILL_RESPONSE_RESET_OK")
            store.cycleTab(1)
            guard store.response?.id == second.id else { throw CocoaError(.coderInvalidValue) }
            var edited = other
            edited.url = "https://api.example.test/edited"
            store.update(edited)
            store.selection = request.id
            store.selection = other.id
            guard store.response == nil else { throw CocoaError(.coderInvalidValue) }
            store.responseSettings.sessionCount = 1
            store.selection = request.id
            guard store.response == nil else { throw CocoaError(.coderInvalidValue) }
            store.recordResponse(large, context: context)
            store.selection = other.id
            let environment = RillCore.Environment(name: "Other synthetic environment")
            store.workspace.environments = [environment]
            store.workspace.selectedEnvironmentID = environment.id
            store.selection = request.id
            guard store.response == nil else { throw CocoaError(.coderInvalidValue) }
            let current = response(for: request, state: "response-passed")
            store.recordResponse(
                current, context: ExecutionContext(request: request, environment: store.environment)
            )
            guard store.response?.id == current.id else { throw fail("missing current response") }
            store.invalidateSecretContext()
            guard store.response == nil else { throw fail("stale response after secret update") }
            store.selection = other.id
            store.selection = request.id
            guard store.response == nil, store.workspace.history.first?.id == current.id else {
                throw fail("secret update must invalidate restoration and preserve history")
            }
            print("RILL_RESPONSE_INTERACTION_OK")
        }
        private static func finish(_ status: Int32) -> Never {
            UserDefaults.standard.removePersistentDomain(forName: preferenceDomain)
            exit(status)
        }
        private static func argument(_ name: String) -> String? {
            let args = CommandLine.arguments
            guard let index = args.firstIndex(of: name), args.indices.contains(index + 1) else {
                return nil
            }
            return args[index + 1]
        }
    #endif
}
