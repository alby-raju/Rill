import Combine
import RillCore
import SwiftUI

#if DEBUG
    @preconcurrency import ScreenCaptureKit
#endif

/// Debug-only, synthetic visual QA. Release builds never interpret preview arguments.
@MainActor enum RillPreview {
    #if DEBUG
        // Finder launches this separate review bundle without snapshot arguments.
        // Keep it on the synthetic store even when relaunched or opened in a new window.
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
        static let interactive =
            (layoutReview || glassReview || toolsReview || buttonsReview
                || Bundle.main.bundleIdentifier == "app.rill.workbench.preview.review"
                || Bundle.main.bundleIdentifier == "app.rill.workbench.preview")
            && !capturing
        static var capturing: Bool {
            argument("--ui-state") != nil && argument("--ui-snapshot") != nil
        }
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
        static let checkingButtons = capturing && argument("--ui-button-audit") == "yes"
        static var checkingTools: Bool {
            capturing
                && [
                    "preview-save", "save-retry", "save-notice", "delete-request",
                    "delete-saved", "delete-long", "delete-selection", "delete-collection",
                    "close-drafts",
                    "workflow", "environment-first", "tls-retry-local", "runner-matrix",
                    "runner-load", "tls-first", "mock-first",
                    "mock-json", "mock-calls", "mock-project", "mock-routes",
                    "environment-editor", "tls-profiles", "authentication-profiles",
                    "authentication-secrets",
                    "api-mocks", "api-inspection", "folder-sync", "sharing", "extensions",
                ].contains(argument("--ui-state") ?? "")
        }
        static var checkingLayout: Bool {
            isRendering && argument("--ui-state")?.hasPrefix("selector-layout") == true
        }
        static var accessibleSelector: Bool {
            argument("--ui-state")?.hasSuffix("-accessible") == true
        }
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
            if interactive || layoutReview || checkingClipboard {
                let store = WorkbenchStore(preview: "response-passed", preferences: preferences)
                previewStore = store
                if capturing, let layout = argument("--ui-layout") {
                    preferences.set(layout, forKey: "requestLayout")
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
                    preview: ["blank", "intro"].contains(state) ? "empty" : state,
                    preferences: preferences)
                previewStore = store
                if state.hasPrefix("selector-environment") {
                    store.workspace.environments = (0..<12).map { index in
                        RillCore.Environment(
                            name: "Synthetic environment \(index) with a long descriptive name")
                    }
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
                if state == "graphql" {
                    store.workspace.requests[0].graphql = GraphQLConfiguration()
                }
                if state == "workflow", var request = store.selected {
                    request.assertions = [ResponseAssertion()]
                    request.extractions = [ResponseExtraction()]
                    store.update(request)
                }
                if ["auth-collection", "tls-dropdown"].contains(state), var request = store.selected
                {
                    let group = RequestCollection(name: "Sample collection")
                    store.workspace.collections = [group]
                    store.workspace.requests[0].collectionID = group.id
                    request.collectionID = group.id
                    request.inheritsCollectionAuth = true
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
    static var section: String {
        #if DEBUG
            if layoutReview { return "Checks" }
            if toolsReview { return "Workflow" }
            if argument("--ui-snapshot") != nil {
                switch argument("--ui-state") {
                case "response-failed", "response-passed", "response-unchecked", "checks-preview":
                    return "Checks"
                case "body", "blank", "form", "multipart", "binary": return "Body"
                case "graphql": return "GraphQL"
                case "auth", "auth-collection", "tls-dropdown": return "Auth"
                case "workflow": return "Workflow"
                default: break
                }
            }
        #endif
        return "Parameters"
    }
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
                    || layoutReview || checkingTools
                {
                    window.makeKeyAndOrderFront(nil)
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    try await Task.sleep(for: .milliseconds(250))
                }
                if argument("--ui-state") == "fullscreen" {
                    window.makeKeyAndOrderFront(nil)
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    if !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
                    try await Task.sleep(for: .seconds(2))
                    guard window.styleMask.contains(.fullScreen) else {
                        throw CocoaError(.coderInvalidValue)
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
                if argument("--ui-state") == "appearance-switch" {
                    try await verifyAppearance(in: window)
                }
                if argument("--ui-state") == "control-sizes" {
                    try verifyControlSizes()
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
                        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                            guard
                                let event = NSEvent.mouseEvent(
                                    with: type, location: outside, modifierFlags: [],
                                    timestamp: ProcessInfo.processInfo.systemUptime,
                                    windowNumber: window.windowNumber, context: nil,
                                    eventNumber: 1, clickCount: 1, pressure: 1
                                )
                            else { throw CocoaError(.coderInvalidValue) }
                            window.sendEvent(event)
                            try await Task.sleep(for: .milliseconds(40))
                        }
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
                                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                                    guard
                                        let event = NSEvent.mouseEvent(
                                            with: type, location: point, modifierFlags: [],
                                            timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil,
                                            eventNumber: 1, clickCount: 1, pressure: 1
                                        )
                                    else { throw CocoaError(.coderInvalidValue) }
                                    window.sendEvent(event)
                                    try await Task.sleep(for: .milliseconds(40))
                                }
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
                    let panel = NSWindow(
                        contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                        backing: .buffered, defer: false)
                    panel.contentView = host
                    host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    panel.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    window.addChildWindow(panel, ordered: .above)
                    panel.orderFront(nil)
                }
                if let state = argument("--ui-state"), let store = previewStore {
                    let settings = [
                        "settings-general": "General", "settings-limits": "Response limits",
                        "settings-snapshots": "Snapshots",
                    ]
                    if let host = toolSurface(state, store: store) {
                        showSurface(host, size: host.fittingSize)
                        view = host
                    } else if state == "api-schema" {
                        let host = NSHostingView(
                            rootView: APIToolsView().environmentObject(store)
                                .preferredColorScheme(scheme))
                        showSurface(host, size: host.fittingSize)
                        view = host
                    } else if let section = settings[state] {
                        let host = NSHostingView(
                            rootView: RillSettingsView(
                                section: .constant(section), appearance: .constant("system")
                            ).environmentObject(store).preferredColorScheme(scheme))
                        showSurface(host, size: host.fittingSize)
                        view = host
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
                    } else if state == "agent-chat" || state == "agent-results" {
                        let session = AgentChat()
                        if state == "agent-results" {
                            try await verifyChat(session, store: store)
                        }
                        let host = NSHostingView(
                            rootView: AgentChatView(session: session).environmentObject(store)
                                .preferredColorScheme(
                                    scheme))
                        showSurface(host, size: NSSize(width: 940, height: 680))
                        view = host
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
                    } else if state == "environment-empty" || state == "environment-editor" {
                        if state == "environment-editor" {
                            var local = RillCore.Environment(name: "Local development")
                            local.variables = [
                                Field(name: "base_url", value: "http://localhost:8080"),
                                Field(name: "api_version", value: "v1"),
                            ]
                            store.workspace.environments = [
                                local, RillCore.Environment(name: "Staging"),
                            ]
                            store.workspace.selectedEnvironmentID = local.id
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
                    draft.body = "unsaved synthetic payload"
                    try store.editor.update(draft, savedIn: store.workspace)
                    try store.transferRequest(request.id, to: second.id, copy: false)
                    precondition(
                        store.workspace.requests[0].id == request.id
                            && store.workspace.requests[0].body == request.body)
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
                        "Collection transfer: visible draft copied; move/reorder retain identity and unsaved payload"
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
                    func findMenu(_ root: NSView) -> RequestTabMenu.MenuView? {
                        if let menu = root as? RequestTabMenu.MenuView, !menu.visibleRect.isEmpty {
                            return menu
                        }
                        return root.subviews.lazy.compactMap { findMenu($0) }.first
                    }
                    guard let menuView = findMenu(view) else {
                        preconditionFailure("Tab menu overlay missing")
                    }
                    let driver = MenuDiagnosticDriver(store: store, menuView: menuView)
                    let timer = Timer(
                        timeInterval: 0.05, target: driver,
                        selector: #selector(MenuDiagnosticDriver.step), userInfo: nil, repeats: true
                    )
                    driver.timer = timer
                    RunLoop.main.add(timer, forMode: .eventTracking)
                    menuView.openDiagnosticMenu()
                    timer.invalidate()
                    precondition(
                        driver.ticks == 30, "Menu diagnostic must exercise every live update")
                    try await Task.sleep(for: .milliseconds(100))
                    precondition(
                        store.editor.openTabs.isEmpty && store.selection == nil,
                        "Menu Close All must close every tab")
                    print(
                        "Stable tab menu: 30 live state updates, one menu build, Close All action passed (100 tabs)"
                    )
                }
                var captureWindow = checkingTools ? (window.attachedSheet ?? window) : window
                if captureWindow !== window, let content = captureWindow.contentView {
                    view = content
                }
                if checkingControls, let store = previewStore {
                    switch argument("--ui-state") {
                    case "checks-preview":
                        try await verifyChecksAndPreview(in: window, store: store)
                    case "dropdown-edge":
                        captureWindow = try await verifyEdge(in: window)
                    case "collection-actions":
                        captureWindow = try await verifyCollectionActions(in: window, store: store)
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
                try data.write(to: URL(fileURLWithPath: path), options: .atomic)
                if argument("--ui-state") == "fullscreen" {
                    window.toggleFullScreen(nil)
                    try await Task.sleep(for: .seconds(1))
                }
                finish(0)
            } catch {
                fputs("Visual QA failed: \(error)\n", stderr)
                finish(1)
            }
        #endif
    }
    #if DEBUG
        /// Exercise the same session, review action and receipt the sheet uses.
        private static func verifyChat(_ session: AgentChat, store: WorkbenchStore) async throws {
            func settle() async throws {
                for _ in 0..<300 {
                    if !session.busy { return }
                    try await Task.sleep(for: .milliseconds(20))
                }
                throw CocoaError(.coderInvalidValue)
            }
            var route = MockRoute()
            route.path = "/health"
            let server = MockServer()
            let origin = try await server.start(routes: [route]).absoluteString
            do {
                session.prompt = "Run \(origin)/health"
                session.submit(store)
                try await settle()
                guard session.plan?.total == 1, await server.requestCount() == 0 else {
                    throw CocoaError(.coderInvalidValue)
                }
                session.edit()
                session.prompt = "Load test 20 requests with concurrency 2"
                session.submit(store)
                try await settle()
                guard session.plan?.total == 20, await server.requestCount() == 0 else {
                    throw CocoaError(.coderInvalidValue)
                }
                session.approve()
                session.approve()
                try await settle()
                guard await server.requestCount() == 20, !session.locked,
                    let result = session.messages.last?.receipt, result.passed == 20,
                    result.failed == 0, result.statuses == [200: 20], !result.cancelled
                else { throw CocoaError(.coderInvalidValue) }
                print("RILL_AGENT_OK review edit approve receipt")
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
            var timer: Timer?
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
                        preconditionFailure("Menu dismissed before diagnostic action")
                    }
                    precondition(
                        menu.numberOfItems == 9 && menuView.diagnosticBuildCount == 1
                            && menu.item(withTag: RequestTabMenu.Action.duplicateDraft.rawValue)
                                != nil,
                        "Live state updates must not rebuild the active menu")
                    menu.performActionForItem(
                        at: menu.indexOfItem(withTag: RequestTabMenu.Action.all.rawValue))
                    menu.cancelTracking()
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
                if let split = view as? NSSplitView {
                    if split.isVertical == vertical {
                        return split
                    }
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
                    requestSections.send(requestTab)
                    try await Task.sleep(for: .milliseconds(60))
                    for target in targets {
                        split.setPosition(target, ofDividerAt: 0)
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
                                    "Divider shifted in \(requestTab)/\(responseTab): \(position()) vs \(target)\n",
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
            let context = ExecutionContext(request: request, environment: store.environment)
            var large = response(for: request, state: "response-passed")
            let row = #"{"id":12,"name":"sample"}"#
            large.body = Data(("[" + String(repeating: row + ",", count: 12000) + row + "]").utf8)
            store.recordResponse(large, context: context)
            responseSections.send("Body")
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
