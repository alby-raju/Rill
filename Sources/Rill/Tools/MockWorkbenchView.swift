import RillCore
import SwiftUI
import UniformTypeIdentifiers

struct MockWorkbenchView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            HStack {
                RillToolHeading(
                    title: "Local mocks",
                    subtitle: "Save example responses and test requests on your Mac.",
                    icon: "server.rack",
                    artwork: store.workspace.mockProjects?.isEmpty != false ? nil : .mock,
                    guide: .mocks)
                Spacer()
                RillDialogCloseButton { dismiss() }.keyboardShortcut(.cancelAction)
            }
            MockWorkbenchContent()
        }.rillToolSheet(
            empty: store.workspace.mockProjects?.isEmpty != false, width: 1000, height: 740)
    }
}

struct MockWorkbenchContent: View {
    var initialProjectID: UUID?
    @EnvironmentObject private var store: WorkbenchStore
    @ViewState<UUID?> private var selection: UUID?
    @FocusState private var nameFocus: UUID?
    @ViewState<UUID?> private var routeSelection: UUID?
    @ViewState<String> private var tab = "Routes"
    @ViewState<MockSessionSnapshot?> private var sessionSnapshot: MockSessionSnapshot?
    private var session: MockSessionSnapshot? {
        sessionSnapshot?.project.id == selection ? sessionSnapshot : nil
    }
    @ViewState<Set<UUID>> private var runningIDs = []
    @ViewState<Bool> private var busy = false
    @ViewState<String?> private var error: String?
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var portDraft: MockPortDraft?
    @ViewState private var pendingDeletion: MockProject?
    @ViewState private var pendingRouteDeletion: MockRoute?
    @ViewState private var pendingDraftDiscard: MockProject?
    @ViewState private var showingNegativeExamples = false
    private var projects: [MockProject] { store.workspace.mockProjects ?? [] }
    private var project: MockProject? { projects.first { $0.id == selection } }
    var body: some View {
        HStack(alignment: .top, spacing: RillSpacing.section) {
            if !projects.isEmpty {
                VStack(spacing: 12) {
                    projectSidebar
                    HStack(spacing: RillSpacing.controls) {
                        projectActions
                        if let project {
                            RillMenu(width: 220, footer: true) {
                                Button("Export project", systemImage: "square.and.arrow.up") {
                                    exportProject(project)
                                }.rillControlProbe("mock.export")
                                Divider()
                                Button("Delete project", systemImage: "trash", role: .destructive) {
                                    pendingDeletion = project
                                }.rillControlProbe("mock.delete").disabled(!store.canEdit)
                            } label: {
                                Image(systemName: "ellipsis")
                            }.rillMenu(size: .icon)
                                .accessibilityLabel("Project actions").help("Project actions")
                                .rillControlProbe("mock.actions").disabled(busy)
                        }
                    }
                }.frame(width: 264)
            }
            VStack(alignment: .leading, spacing: 12) {
                if let project {
                    projectContent(project).id(project.id)
                } else if projects.isEmpty {
                    RillToolStart(
                        title: "Create a local mock",
                        detail:
                            "Create a project or import a response, HAR file or project. Once you choose Start, closing this window won’t stop the server.",
                        artwork: .mock
                    ) {
                        projectActions
                    }
                } else {
                    RillToolEmpty(
                        title: "Select a project",
                        detail: "Choose a project to edit its routes and review local calls.",
                        icon: "server.rack")
                }
                if let error {
                    ToolProblem(message: error)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear {
                selection =
                    projects.first(where: { $0.id == initialProjectID })?.id
                    ?? store.takeInitialMockProjectID()
            }
            .task(id: selection) {
                tab = "Routes"
                sessionSnapshot = nil
                routeSelection = nil
                portDraft = nil
                while !Task.isCancelled {
                    runningIDs = await store.mockSessions.runningIDs()
                    if let id = selection {
                        let snapshot = await store.mockSessions.snapshot(id)
                        if !Task.isCancelled && selection == id { sessionSnapshot = snapshot }
                    }
                    do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                }
            }
            .onChange(of: projects.map(\.id)) { _, ids in
                if let selection, !ids.contains(selection) { self.selection = ids.first }
            }
            .sheet(item: $pendingDeletion) { project in
                RillDeleteConfirmation(
                    title: "Stop and delete “\(project.name)”?",
                    message:
                        "This removes the mock project, its saved routes and its unapplied JSON draft.",
                    actionTitle: "Stop and delete"
                ) {
                    guard store.canEdit, projects.contains(project) else { return }
                    store.workspace.mockProjects?.removeAll { $0.id == project.id }
                    if selection == project.id { selection = projects.first?.id }
                }
            }
            .sheet(item: $pendingRouteDeletion) { route in
                RillDeleteConfirmation(
                    title: "Delete route?",
                    message:
                        "This removes the selected route from the saved project. A running listener keeps its previous routes until you restart it.",
                    actionTitle: "Delete Route"
                ) {
                    guard store.canEdit, let project, project.routes.contains(route) else { return }
                    let value = binding(project)
                    value.wrappedValue.routes.removeAll { $0.id == route.id }
                    routeSelection = nil
                }
            }
            .sheet(item: $pendingDraftDiscard) { project in
                RillDeleteConfirmation(
                    title: "Discard JSON draft?",
                    message:
                        "This removes the unapplied JSON from the project. Applied routes stay unchanged.",
                    actionTitle: "Discard Draft"
                ) {
                    guard store.canEdit, projects.contains(project) else { return }
                    binding(project).wrappedValue.jsonDraft = nil
                }
            }
    }
    private var projectSidebar: some View {
        ToolSidebar(
            title: "Projects", items: projects, selection: selection, name: \.name, limit: 16
        ) { item in
            SelectionRow(
                title: item.name,
                detail: (item.routes.count == 1 ? "1 route" : "\(item.routes.count) routes")
                    + (runningIDs.contains(item.id) ? " · Listening" : ""),
                icon: "server.rack", selected: selection == item.id
            ) {
                error = nil
                selection = item.id
            }
            .renamable(item.id, focus: $nameFocus)
        }
    }

    @ViewBuilder private var projectActions: some View {
        Button("New project", systemImage: "plus") { add(MockProject()) }
            .buttonStyle(RillButtonStyle(emphasis: projects.isEmpty ? .primary : .secondary))
            .rillControlProbe("mock.new")
            .disabled(busy || projects.count >= 16)

        RillMenu(width: 196, footer: !projects.isEmpty) {
            Button("From a failing check", systemImage: "checkmark.seal") {
                showingNegativeExamples = true
            }.disabled(store.selected == nil)
            Button("From response", systemImage: "arrow.turn.down.right") { responseFixture() }
                .disabled(store.response == nil)
            Button("From HAR", systemImage: "doc.text") { importProject(recording: true) }
            Button("Import project", systemImage: "square.and.arrow.down") { importProject() }
        } label: {
            Text("Import")
        }
        .rillControlProbe("mock.import")
        .disabled(busy || projects.count >= 16)
        .sheet(isPresented: $showingNegativeExamples) {
            if let request = store.selected {
                NegativeMockReview(request: request) { example in
                    guard store.canEdit, store.selected == request else { return }
                    showingNegativeExamples = false
                    add(MockProject(name: "Failing check", routes: [example.route]))
                }
            }
        }
    }

    private func binding(_ original: MockProject) -> Binding<MockProject> {
        Binding(
            get: { projects.first { $0.id == original.id } ?? original },
            set: { value in
                guard
                    let index = store.workspace.mockProjects?.firstIndex(where: {
                        $0.id == original.id
                    })
                else { return }
                var updated = projects
                updated[index] = value
                do {
                    try MockProject.validateStorage(updated)
                    store.workspace.mockProjects = updated
                } catch {
                    self.error =
                        "Project storage limit reached. Shorten this draft or remove unused fixtures."
                }
            })
    }
    private func projectContent(_ original: MockProject) -> some View {
        let value = binding(original)
        let active = session?.baseURL != nil
        let changed =
            active
            && (session?.project.routes != original.routes
                || session?.project.port != original.port)
        return VStack(alignment: .leading, spacing: 12) {
            serverBar(original, value: value, changed: changed)
            HStack(spacing: RillSpacing.controls) {
                if tab == "Routes",
                    let route = original.routes.first(where: { $0.id == routeSelection })
                {
                    Button("Routes", systemImage: "chevron.left") { routeSelection = nil }
                        .rillControlProbe("mock.backToRoutes")
                    Spacer()
                    routeActions(route, project: value, examples: active && !changed)
                } else {
                    RillTabs(
                        titles: ["Routes", "Calls", "JSON"], selection: $tab,
                        badges: [
                            "Routes": original.routes.count, "Calls": session?.records.count ?? 0,
                        ]
                    )
                    .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    if tab == "Routes" {
                        Button("Add route", systemImage: "plus") {
                            var route = MockRoute()
                            let paths = Set(original.routes.map(\.path))
                            var index = original.routes.count + 1
                            while paths.contains("/route-\(index)") { index += 1 }
                            route.path = "/route-\(index)"
                            value.wrappedValue.routes.append(route)
                            routeSelection = route.id
                        }
                        .rillControlProbe("mock.addRoute")
                        .disabled(
                            !store.canEdit || projects.reduce(0) { $0 + $1.routes.count } >= 1000)
                    }
                }
            }
            Group {
                switch tab {
                case "JSON": jsonEditor(original, value: value)
                case "Calls": journal(original)
                default: routes(original, value: value)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func serverBar(
        _ original: MockProject, value: Binding<MockProject>, changed: Bool
    ) -> some View {
        let active = session?.baseURL != nil
        let starting = session?.starting == true
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                // Keep the rename affordance beside a short title and expand the field on focus.
                Text(verbatim: original.name.isEmpty ? "Project name" : original.name)
                    .lineLimit(1).hidden().padding(.trailing, 4)
                    .frame(maxWidth: nameFocus == original.id ? .infinity : nil)
                    .overlay {
                        TextField("Project name", text: value.name)
                            .textFieldStyle(.plain)
                            .accessibilityLabel("Mock project name")
                            .focused($nameFocus, equals: original.id)
                    }
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .overlay(alignment: .bottom) {
                        if nameFocus == original.id { RillPalette.accent.frame(height: 1) }
                    }
                Button {
                    nameFocus = original.id
                } label: {
                    Image(systemName: "pencil")
                }.buttonStyle(RillInlineButtonStyle())
                    .accessibilityLabel("Rename project").help("Rename project")
                Spacer(minLength: 0)
                RillToolStatus(
                    title: starting ? "Starting" : active ? "Listening" : "Stopped",
                    active: active)
                if busy { ProgressView().controlSize(.small) }
                if !starting {
                    Button(
                        active ? "Restart" : "Start",
                        systemImage: active ? "arrow.clockwise" : "play.fill"
                    ) {
                        start(original)
                    }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .disabled(busy || portDraft != nil)
                }
                if active || starting {
                    Button("Stop", systemImage: "stop.fill") {
                        let id = original.id
                        store.mockListenerWillChange(id)
                        Task {
                            await store.mockSessions.stop(id)
                            if selection == id { sessionSnapshot = nil }
                        }
                    }
                }
            }
            MockPortEditor(port: value.port, draft: $portDraft)
                .disabled(busy || starting || !store.canEdit)
                .onChange(of: original.port) { portDraft = nil }
            if let url = session?.baseURL {
                HStack(spacing: RillSpacing.controls) {
                    Text(url.absoluteString).font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled).fixedSize()
                    CopyButton("Copy URL", systemImage: "doc.on.doc") {
                        MessageClipboard.copy(url.absoluteString)
                    }.buttonStyle(RillButtonStyle(size: .compact))
                }
            }
            if changed {
                Label(
                    "Restart to serve the edited routes and port.", systemImage: "arrow.clockwise"
                )
                .font(.callout).foregroundStyle(RillPalette.accent)
            } else if active {
                Text("Only on this Mac. Runs until you stop it or quit Rill.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Divider()
        }.animation(
            RillMotion.transition(reduceMotion), value: portDraft?.automatic ?? (original.port == 0)
        )
    }

    @ViewBuilder private func routeActions(
        _ route: MockRoute, project: Binding<MockProject>, examples: Bool
    ) -> some View {
        if examples {
            CopyButton("Copy cURL") {
                do {
                    if let base = session?.baseURL {
                        MessageClipboard.copy(try MockExamples.curl(base: base, route: route))
                    }
                } catch { self.error = "Validate this route before copying an example." }
            }.help("Copy an example request.")
        }
        RillMenu("Route actions") {
            Button("Move up", systemImage: "arrow.up") {
                move(route.id, in: project, offset: -1)
            }.disabled(project.wrappedValue.routes.first?.id == route.id)
            Button("Move down", systemImage: "arrow.down") {
                move(route.id, in: project, offset: 1)
            }.disabled(project.wrappedValue.routes.last?.id == route.id)
            Divider()
            Button("Delete route", systemImage: "trash", role: .destructive) {
                pendingRouteDeletion = route
            }
        }
    }

    @ViewBuilder private func routes(_ original: MockProject, value: Binding<MockProject>)
        -> some View
    {
        if let route = original.routes.first(where: { $0.id == routeSelection }) {
            MockRouteEditor(route: value.routes.element(route)).id(route.id)
        } else if original.routes.isEmpty {
            RillToolEmpty(
                title: "No routes yet",
                detail: "Choose Add route to match a request and return a sample response.",
                icon: "arrow.triangle.branch")
        } else {
            RillScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(original.routes) { route in
                        Button {
                            routeSelection = route.id
                        } label: {
                            HStack(spacing: 14) {
                                RequestMethodBadge(method: route.method.rawValue)
                                    .allowsHitTesting(false).frame(width: 76, alignment: .leading)
                                Text(verbatim: route.path).font(.body.monospaced())
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                                Text(route.fault == nil ? String(route.status) : "Drop")
                                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                                    .accessibilityLabel(
                                        route.fault == nil ? "HTTP \(route.status)" : "Disconnect")
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }.padding(.horizontal, 6).contentShape(Rectangle())
                        }
                        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .row))
                        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                        .help(route.method.rawValue + " " + route.path)
                        .rillControlProbe("mock.route." + route.id.uuidString)
                    }
                    Text("Choose a route to edit its response. The first matching route wins.")
                        .foregroundStyle(.secondary).padding(.top, 6)
                }
            }
        }
    }

    private func move(_ id: UUID, in project: Binding<MockProject>, offset: Int) {
        guard let index = project.wrappedValue.routes.firstIndex(where: { $0.id == id }),
            project.wrappedValue.routes.indices.contains(index + offset)
        else { return }
        project.wrappedValue.routes.swapAt(index, index + offset)
    }
    private func jsonEditor(_ original: MockProject, value: Binding<MockProject>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(
                "Rill saves this draft with the project. Apply replaces the routes. Restart the server to use them. Exports include only applied routes."
            ).font(.caption).foregroundStyle(.secondary).fixedSize(
                horizontal: false, vertical: true)
            CodeEditor(
                text: Binding(
                    get: { value.wrappedValue.jsonDraft ?? "" },
                    set: { value.wrappedValue.jsonDraft = $0 }), contentType: "application/json",
                completions: [], label: "Mock routes JSON draft")
            HStack(spacing: RillSpacing.controls) {
                Button("Load applied routes") {
                    do {
                        value.wrappedValue.jsonDraft = String(
                            decoding: try MockRouteFile.encode(original.routes), as: UTF8.self)
                    } catch {
                        self.error =
                            "Routes are invalid. Fix their method, path, status, headers, conditions or limits first."
                    }
                }.disabled(original.jsonDraft?.isEmpty == false)
                Button("Apply JSON", systemImage: "checkmark") {
                    do {
                        let routes = try MockRouteFile.decode(Data((original.jsonDraft ?? "").utf8))
                        // Validate the replacement and clearing the draft in one write. A failed
                        // storage check must leave both the old routes and the draft intact.
                        var replacement = value.wrappedValue
                        replacement.routes = routes
                        replacement.jsonDraft = nil
                        error = nil
                        value.wrappedValue = replacement
                        if error == nil { routeSelection = nil }
                    } catch {
                        self.error =
                            "Invalid route JSON. Check supported fields and limits; the applied routes are preserved."
                    }
                }.disabled(original.jsonDraft?.isEmpty != false)
                Spacer()
                Button("Discard draft", systemImage: "trash", role: .destructive) {
                    pendingDraftDiscard = original
                }.disabled(original.jsonDraft?.isEmpty != false)
            }
        }
    }
    private func journal(_ project: MockProject) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(
                "\(session?.requestCount ?? 0) calls · The latest 1,000 stay in memory until you stop the server. Rill omits queries, headers and payloads. Paths may contain identifiers."
            ).font(.caption).foregroundStyle(.secondary).fixedSize(
                horizontal: false, vertical: true)
            HStack(spacing: RillSpacing.controls) {
                Button("Reset scenarios and calls") {
                    Task { await store.mockSessions.reset(project.id) }
                }
                Spacer()
                Button("Clear calls", systemImage: "trash", role: .destructive) {
                    Task { await store.mockSessions.clearJournal(project.id) }
                }.disabled(session?.records.isEmpty != false)
            }.disabled(session == nil)
            RillScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if session?.records.isEmpty != false {
                        RillToolEmpty(
                            title: "No calls recorded",
                            detail: session?.baseURL == nil
                                ? "Start the listener and send a request to its local URL."
                                : "Send a request to the local URL above to see it here.",
                            icon: "tray")
                    }
                    ForEach((session?.records ?? []).reversed()) { record in
                        HStack {
                            Text(record.date, style: .time).monospacedDigit()
                            RequestMethodBadge(method: record.method.rawValue)
                            Text(verbatim: record.path).lineLimit(2).help(record.path)
                            Spacer()
                            Text(record.responseStatus.map(String.init) ?? "Disconnected")
                        }.font(.caption).textSelection(.enabled)
                    }
                }.padding(10)
            }.defaultScrollAnchor(
                session?.records.isEmpty != false ? .center : .topLeading, for: .alignment
            ).frame(maxWidth: .infinity, maxHeight: .infinity).rillToolPanel()
        }
    }
    private func start(_ project: MockProject) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                guard store.canEdit, projects.contains(where: { $0.id == project.id }) else {
                    return
                }
                store.mockListenerWillChange(project.id)
                try await store.mockSessions.start(project)
                let snapshot = await store.mockSessions.snapshot(project.id)
                if selection == project.id { sessionSnapshot = snapshot }
            } catch is CancellationError {} catch {
                self.error =
                    "Could not start. Check route validation, duplicate matches, the 4-listener limit and whether the port is already in use."
            }
        }
    }
    private func add(_ project: MockProject) {
        do {
            var all = projects
            all.append(project)
            try MockProject.validateStorage(all)
            store.workspace.mockProjects = all
            selection = project.id
            error = nil
        } catch { self.error = "Project storage limits reached (16 projects, 1,000 total routes)." }
    }
    private func responseFixture() {
        guard !busy, let response = store.response else { return }
        let revision = store.syncGeneration
        let owner = NSApp.keyWindow
        busy = true
        Task {
            defer { busy = false }
            guard
                await confirmRillActionAsync(
                    "Create a sanitized response template?",
                    message:
                        "Rill replaces payload values and omits the original headers and URL. Review the remaining JSON keys before sharing.",
                    action: "Create Template", icon: "doc.badge.plus", detail: "/recorded-response",
                    in: owner),
                !Task.isCancelled, store.canEdit, store.response?.id == response.id,
                revision == store.syncGeneration
            else { return }
            do {
                let route = try await Task.detached { try MockResponseFixture.route(response) }
                    .value
                guard !Task.isCancelled, store.canEdit, revision == store.syncGeneration else {
                    return
                }
                add(MockProject(name: "Response template", routes: [route]))
            } catch { self.error = "Response must be complete and within the 1 MiB fixture limit." }
        }
    }
    private func importProject(recording: Bool = false) {
        let owner = NSApp.keyWindow
        let panel = NSOpenPanel()
        panel.allowedContentTypes =
            recording ? [.json, UTType(filenameExtension: "har") ?? .data] : [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let revision = store.syncGeneration
        busy = true
        Task {
            defer { busy = false }
            do {
                let project = try await Task.detached {
                    if recording {
                        return try MockResponseFixture.recording(
                            BoundedFileInput.read(url, limit: 8 * 1024 * 1024))
                    }
                    return try MockProjectFile.decode(
                        BoundedFileInput.read(url, limit: MockProjectFile.maximumBytes))
                }.value
                if recording {
                    guard
                        await confirmRillActionAsync(
                            "Add \(project.routes.count) sanitized routes?",
                            message:
                                "Replay at /recordings/1, /recordings/2 and so on. Only HTTP methods, status codes and anonymized JSON shapes are kept. Review the routes before starting the server.",
                            action: "Add Mock Project", icon: "square.and.arrow.down", in: owner)
                    else { return }
                }
                guard !Task.isCancelled, store.canEdit, revision == store.syncGeneration else {
                    return
                }
                add(project)
            } catch { self.error = "Invalid mock project file. Existing projects were preserved." }
        }
    }
    private func exportProject(_ project: MockProject) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "mock-project.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await Task.detached {
                    try MockProjectFile.encode(project).write(to: url, options: .atomic)
                }.value
            } catch {
                self.error =
                    "Could not export. Check route validation, file size and destination permissions."
            }
        }
    }
}

private struct MockRouteEditor: View {
    @Binding var route: MockRoute
    @ViewState private var section = "Response"
    @PayloadTextSize private var payloadSize
    @FocusState private var editingExpectedBody: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: RillSpacing.controls) {
                RillSelect(
                    title: "Method", value: route.method.rawValue, selection: $route.method,
                    options: HTTPMethod.allCases.map { ($0, $0.rawValue) }, optionColor: methodColor
                ).frame(width: 108)
                TextField("/path/{id}", text: $route.path).accessibilityLabel("Route path")
                    .font(.system(.body, design: .monospaced))
            }
            RillSegments(
                title: "Route settings", selection: $section,
                options: [
                    ("Request", "Request"), ("Response", "Response"), ("Scenario", "Scenario"),
                ],
                icons: [
                    "Request": "line.3.horizontal.decrease.circle",
                    "Response": "arrow.turn.down.right", "Scenario": "arrow.triangle.branch",
                ])
            RillScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    switch section {
                    case "Response": response
                    case "Scenario": scenario
                    default: request
                    }
                    if let origin = route.origin {
                        Text(
                            "Fixture source · \(origin.kind.rawValue) · \(origin.sourceID.uuidString) · \(origin.operation)"
                        )
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 4)
            }.id(section)
        }.padding(12).rillToolPanel()
    }

    @ViewBuilder private var request: some View {
        Text(
            "The first matching route wins. Requests can include extra query parameters and headers."
        )
        .font(.callout).foregroundStyle(.secondary)
        MockRouteFields(
            title: "Query parameters", noun: "query parameter", headers: false,
            fields: Binding(get: { route.query ?? [] }, set: { route.query = $0 }))
        Divider()
        MockRouteFields(
            title: "Request headers", noun: "request header",
            fields: Binding(get: { route.requestHeaders ?? [] }, set: { route.requestHeaders = $0 })
        )
        Divider()
        HStack {
            Toggle(
                "Match exact UTF-8 request body",
                isOn: Binding(
                    get: { route.expectedBody != nil },
                    set: { route.expectedBody = $0 ? "" : nil })
            ).rillExplain("Match exact UTF-8 request body")
            if route.expectedBody != nil {
                Spacer()
                PayloadZoom()
            }
        }
        if route.expectedBody != nil {
            TextEditor(
                text: Binding(get: { route.expectedBody ?? "" }, set: { route.expectedBody = $0 })
            ).font(.system(size: payloadSize, design: .monospaced))
                .focused($editingExpectedBody)
                .scrollContentBackground(.hidden).padding(8).frame(height: 90)
                .modifier(RillFieldSurface(focused: editingExpectedBody))
                .accessibilityLabel("Expected request body")
        }
    }

    @ViewBuilder private var response: some View {
        HStack(spacing: RillSpacing.controls) {
            Text("Status")
            TextField("200", value: $route.status, format: .number.grouping(.never))
                .frame(width: 56).accessibilityLabel("Response status")
            Text("Delay (ms)")
            TextField(
                "0",
                value: Binding(
                    get: { route.delayMilliseconds ?? 0 },
                    set: { route.delayMilliseconds = $0 }), format: .number
            ).frame(width: 74).accessibilityLabel("Response delay in milliseconds")
            Spacer(minLength: 0)
            Toggle(
                "Disconnect",
                isOn: Binding(
                    get: { route.fault != nil },
                    set: { route.fault = $0 ? .disconnect : nil })
            )
            .help("Disconnect without sending a response.")
            .accessibilityLabel("Disconnect without a response")
        }.font(.callout.weight(.medium)).rillControls(size: .compact)
        if route.fault != nil {
            Label(
                "Rill will close the connection without sending this response.",
                systemImage: "bolt.slash"
            )
            .font(.caption).foregroundStyle(.secondary)
        }
        CodeEditor(
            text: $route.body, contentType: "application/json", completions: [],
            label: "Mock response body",
            requestHeader: .init(title: "Response body", icon: "curlybraces")
        ).frame(height: 134)
        MockRouteFields(title: "Response headers", noun: "response header", fields: $route.headers)
        Text("Use Schema to validate a response example.").font(.caption).foregroundStyle(
            .secondary)
    }

    @ViewBuilder private var scenario: some View {
        Toggle(
            "Use scenario state",
            isOn: Binding(
                get: { route.scenario != nil },
                set: { route.scenario = $0 ? MockScenario(name: "scenario") : nil })
        ).rillExplain("Use scenario state")
        Text(
            "Each scenario begins in “start”. A matching request changes its state before the response delay."
        )
        .font(.callout).foregroundStyle(.secondary)
        if let current = route.scenario {
            let scenario = Binding(
                get: { route.scenario ?? current },
                set: { if route.scenario != nil { route.scenario = $0 } })
            LabeledContent("Scenario name") {
                TextField("Scenario name", text: scenario.name)
            }
            LabeledContent("Required state") {
                TextField("Required state", text: scenario.requiredState)
            }
            LabeledContent("Next state") {
                TextField(
                    "Leave blank to keep the state",
                    text: Binding(
                        get: { route.scenario?.nextState ?? "" },
                        set: { route.scenario?.nextState = $0.isEmpty ? nil : $0 }))
            }
        }
    }
}

/// Rows flow with the route so empty conditions need no dedicated scrolling region.
private struct MockRouteFields: View {
    let title: String
    let noun: String
    var headers = true
    @Binding var fields: [Field]
    @EnvironmentObject private var store: WorkbenchStore
    @FocusState private var editingKey: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.controls) {
            HStack {
                Text(title).font(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if !fields.isEmpty {
                    Text("\(fields.count)").font(.caption.monospacedDigit()).foregroundStyle(
                        .secondary)
                }
                Spacer()
                Button("Add", systemImage: "plus") {
                    let field = Field()
                    fields.append(field)
                    editingKey = field.id
                }
                .accessibilityLabel("Add \(noun)").help("Add \(noun)")
                .disabled(fields.count >= 100)
            }
            if !fields.isEmpty {
                let keys = InputSuggestions.keys(
                    prefix: "", headers: headers, workspace: store.workspace)
                let variables = InputSuggestions.variables(in: store.environment)
                ForEach(fields) { field in
                    let value = $fields.element(field)
                    let values =
                        headers ? InputSuggestions.headerValues(for: field.name, prefix: "") : []
                    HStack(spacing: 4) {
                        Toggle("Enable \(noun)", isOn: value.enabled)
                            .toggleStyle(RillCheckboxStyle(iconOnly: true))
                        SuggestedField(
                            placeholder: "Key", text: value.name, items: keys, headers: headers
                        )
                        .focused($editingKey, equals: field.id)
                        .accessibilityLabel("\(title) key")
                        FieldSuggestions(
                            title: headers ? "Header names" : "Key suggestions",
                            icon: "chevron.down", selection: value.name, items: keys,
                            headerNames: headers
                        )
                        .help(headers ? "Browse headers and their uses" : "Key suggestions")
                        Divider().frame(height: 18).padding(.trailing, 6)
                        if field.isMasked == true {
                            SecureField("Masked value", text: value.value)
                        } else {
                            SuggestedField(
                                placeholder: "Value", text: value.value, items: values,
                                variables: variables, headers: headers
                            ).accessibilityLabel("\(title) value")
                            FieldSuggestions(
                                title: "Value suggestions", icon: "curlybraces",
                                selection: value.value, items: values,
                                variables: variables
                            )
                            .help("Value suggestions and environment variables")
                            MessageToolsButton(
                                text: value.value, kind: .text, baseURL: store.editorLinkBase)
                        }
                        Button("Remove \(noun)", systemImage: "minus.circle") {
                            fields.removeAll { $0.id == field.id }
                        }
                        .labelStyle(.iconOnly).help("Remove \(noun)")
                        .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
                    }.modifier(RequestFieldRow(grouped: true, enabled: field.enabled))
                }
            }
        }.rillControls(size: .compact)
    }
}

private struct NegativeMockReview: View {
    @SwiftUI.Environment(\.dismiss) private var dismiss
    let request: RequestDraft
    let create: (MockResponseFixture.NegativeExample) -> Void
    @ViewState private var examples: [MockResponseFixture.NegativeExample]?
    @ViewState private var selectedID: UUID?
    private var selected: MockResponseFixture.NegativeExample? {
        examples?.first { $0.id == selectedID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillToolHeading(
                title: "Preview a failing response",
                subtitle:
                    "Each synthetic example fails the named assertion in \(RunConsole.label(request.name)). Other checks are outside this preview.",
                icon: "checkmark.seal", guide: .mocks)
            if let examples {
                if let selected {
                    RillSelect(
                        title: "Assertion",
                        value: "Assertion \(selected.ordinal) · \(selected.path)",
                        selection: $selectedID,
                        options: examples.map {
                            (Optional($0.id), "Assertion \($0.ordinal) · \($0.path)")
                        })
                    VStack(alignment: .leading, spacing: RillSpacing.controls) {
                        HStack {
                            RequestMethodBadge(method: selected.route.method.rawValue)
                            Text(verbatim: selected.route.path).monospaced()
                            Spacer()
                            Text("HTTP \(selected.route.status)").monospacedDigit()
                        }
                        Text(verbatim: selected.route.body).monospaced().textSelection(.enabled)
                    }.padding(14).rillToolPanel()
                } else {
                    Text(
                        "Choose a request with an enabled Boolean JSON equality check on ok, healthy or success."
                    )
                }
            } else {
                ProgressView().controlSize(.small)
            }
            Text(
                "Creating a project saves one synthetic route. Start the server separately to use it."
            )
            .font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            RillToolFooter {
                if let selected {
                    Button("Create Mock Project") { create(selected) }
                        .buttonStyle(RillButtonStyle(emphasis: .primary))
                }
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .rillDialogFrame(selected == nil ? .decision : .editor)
        .task {
            let result = await Task.detached { [request] in
                MockResponseFixture.negativeExamples(for: request)
            }.value
            if !Task.isCancelled {
                selectedID = result.first?.id
                examples = result
            }
        }
        .onChange(of: request) { dismiss() }
    }
}

private struct MockPortDraft: Equatable {
    var automatic: Bool
    var number: String

    init(_ port: UInt16) {
        automatic = port == 0
        number = automatic ? "" : String(port)
    }

    var proposed: UInt16? {
        if automatic { return 0 }
        guard number.utf8.allSatisfy({ (48...57).contains($0) }),
            let value = UInt16(number), value > 0
        else { return nil }
        return value
    }
}

private struct MockPortEditor: View {
    @Binding var port: UInt16
    @Binding var draft: MockPortDraft?
    @FocusState private var focused: Bool

    private var choice: Binding<MockPortDraft> {
        Binding(
            get: { draft ?? MockPortDraft(port) },
            set: { draft = $0.proposed == port ? nil : $0 }
        )
    }

    var body: some View {
        let automatic = choice.wrappedValue.automatic
        let invalid = !choice.wrappedValue.number.isEmpty && choice.wrappedValue.proposed == nil
        HStack(spacing: 10) {
            Text("Port").font(.headline).rillExplain("Port")
            RillGuideButton(.mockPort)
            RillSegments(
                title: "Port assignment", selection: choice.automatic,
                options: [(true, "Automatic"), (false, "Custom")]
            )
            .frame(width: 190)
            .help("Choose a free port on this Mac automatically or enter a fixed number.")
            .rillControlProbe("mock.assignment")
            if automatic {
                ViewThatFits(in: .horizontal) {
                    Text("Choose a free port at each start.")
                    Text("Free port at startup")
                }.font(.callout).foregroundStyle(.secondary).lineLimit(1)
            } else {
                TextField("8080", text: choice.number).monospacedDigit().frame(width: 86)
                    .accessibilityLabel("Custom port").focused($focused)
                    .accessibilityHint("Enter a port from 1 to 65535.")
                    .onAppear { focused = draft != nil }.onSubmit(apply)
                    .help("Enter a port from 1 to 65535.")
                    .rillControlProbe("mock.number")
                HStack(spacing: 4) {
                    if invalid { Image(systemName: "exclamationmark.circle.fill") }
                    Text("1–65535").monospacedDigit()
                }
                .font(.caption.weight(.medium)).fixedSize()
                .foregroundStyle(invalid ? RillPalette.destructive : Color.secondary)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    invalid ? "Invalid port. Enter 1 to 65535." : "Port range 1 to 65535"
                )
                .help("Choose a whole number from 1 to 65535 for this Mac.")
                .rillControlProbe("mock.range")
            }
            Spacer(minLength: 0)
            if draft != nil {
                Button("Apply", action: apply)
                    .buttonStyle(RillButtonStyle(emphasis: .primary, size: .compact))
                    .disabled(draft?.proposed == nil)
                    .help("Save the port for the next start or restart.")
                    .rillControlProbe("mock.applyPort")
                Button("Cancel") { draft = nil }
                    .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                    .rillControlProbe("mock.cancelPort")
            }
        }
        .padding(12).background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
    }

    private func apply() {
        guard let proposed = draft?.proposed else { return }
        port = proposed
        if port == proposed { draft = nil }
    }
}
