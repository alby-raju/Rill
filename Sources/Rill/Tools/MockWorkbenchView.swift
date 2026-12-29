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
                    icon: "server.rack")
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            MockWorkbenchContent()
        }.rillToolSheet(
            empty: store.workspace.mockProjects?.isEmpty != false, width: 1000, height: 740)
    }
}

struct MockWorkbenchContent: View {
    @PayloadTextSize private var payloadSize
    @EnvironmentObject private var store: WorkbenchStore
    @ViewState<UUID?> private var selection: UUID?
    @FocusState private var nameFocus: UUID?
    @ViewState<UUID?> private var routeSelection: UUID?
    @ViewState<String> private var tab = "Routes"
    @ViewState<MockSessionSnapshot?> private var session: MockSessionSnapshot?
    @ViewState<Set<UUID>> private var runningIDs = []
    @ViewState<Bool> private var busy = false
    @ViewState<String?> private var error: String?
    @ViewState private var pendingDeletion: MockProject?
    @ViewState private var showingNegativeExamples = false
    @FocusState private var editingExpectedBody: Bool
    private var projects: [MockProject] { store.workspace.mockProjects ?? [] }
    private var project: MockProject? { projects.first { $0.id == selection } }
    var body: some View {
        VStack(spacing: RillSpacing.section) {
            editor
            if !projects.isEmpty {
                RillToolFooter {
                    projectActions
                    if let project {
                        Button("Export project…", systemImage: "square.and.arrow.up") {
                            exportProject(project)
                        }.rillControlProbe("mock.export")
                        Spacer()
                        Button("Delete project", systemImage: "trash", role: .destructive) {
                            pendingDeletion = project
                        }.rillControlProbe("mock.delete")
                    } else {
                        Spacer()
                    }
                }
            }
        }
    }
    private var editor: some View {
        HStack(alignment: .top, spacing: RillSpacing.section) {
            if !projects.isEmpty { projectSidebar }
            VStack(alignment: .leading, spacing: 12) {
                if let project {
                    projectContent(project).id(project.id)
                } else if projects.isEmpty {
                    RillToolStart(
                        title: "Create a local mock",
                        detail:
                            "Start a new project or import a response, HAR file or saved project. The server runs only after you choose Start and stays on when you close this window.",
                        icon: "server.rack"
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
                    Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .onAppear { selection = store.takeInitialMockProjectID() }
            .task(id: selection) {
                tab = "Routes"
                session = nil
                routeSelection = project?.routes.first?.id
                while !Task.isCancelled {
                    runningIDs = await store.mockSessions.runningIDs()
                    if let id = selection {
                        let snapshot = await store.mockSessions.snapshot(id)
                        if !Task.isCancelled && selection == id { session = snapshot }
                    }
                    do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                }
            }
            .sheet(item: $pendingDeletion) { project in
                RillDeleteConfirmation(
                    title: "Stop and delete “\(project.name)”?",
                    message:
                        "This removes the mock project, its saved routes and its unapplied JSON draft.",
                    actionTitle: "Stop and delete"
                ) {
                    store.workspace.mockProjects?.removeAll { $0.id == project.id }
                    if selection == project.id { selection = projects.first?.id }
                }
            }
    }
    private var projectSidebar: some View {
        VStack(alignment: .leading, spacing: RillSpacing.controls) {
            Text("PROJECTS · \(projects.count)/16").font(.caption.weight(.semibold))
                .foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            ScrollViewReader { reader in
                RillScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(projects) { item in
                            SelectionRow(
                                title: item.name,
                                detail: (item.routes.count == 1
                                    ? "1 route" : "\(item.routes.count) routes")
                                    + (runningIDs.contains(item.id) ? " · Listening" : ""),
                                icon: "server.rack", selected: selection == item.id
                            ) { selection = item.id }
                            .renamable(item.id, focus: $nameFocus)
                        }
                    }
                }.onChange(of: selection) { _, next in
                    if let next { reader.scrollTo(next) }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.padding(12).frame(width: 244).frame(maxHeight: .infinity).rillToolPanel()
    }

    @ViewBuilder private var projectActions: some View {
        Button("New project", systemImage: "plus") { add(MockProject()) }
            .buttonStyle(RillButtonStyle(emphasis: .primary))
            .rillControlProbe("mock.new")
            .disabled(busy || projects.count >= 16)

        RillMenu {
            Button("From a failing check…", systemImage: "checkmark.seal") {
                showingNegativeExamples = true
            }.disabled(store.selected == nil)
            Button("From response…", systemImage: "arrow.turn.down.right") { responseFixture() }
                .disabled(store.response == nil)
            Button("From HAR…", systemImage: "doc.text") { importProject(recording: true) }
            Button("Import project…", systemImage: "square.and.arrow.down") { importProject() }
        } label: {
            Label("Import", systemImage: "square.and.arrow.down")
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
            TextField("Project name", text: value.name).accessibilityLabel("Mock project name")
                .focused($nameFocus, equals: original.id)
            HStack(spacing: RillSpacing.controls) {
                Text("Port")
                TextField("0", value: value.port, format: .number).frame(
                    width: RillControlWidth.number
                ).accessibilityLabel("Mock port, zero chooses a free port")
                Button(active ? "Restart" : "Start", systemImage: "play.fill") { start(original) }
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .disabled(busy || session?.starting == true)
                Button("Stop", systemImage: "stop.fill") {
                    let id = original.id
                    store.mockListenerWillChange(id)
                    Task {
                        await store.mockSessions.stop(id)
                        if selection == id { session = nil }
                    }
                }.disabled(!active && session?.starting != true)
                Spacer()
                RillToolStatus(
                    title: session?.starting == true
                        ? "Starting" : active ? "Listening" : "Stopped", active: active)
            }
            if let url = session?.baseURL {
                HStack {
                    Text(url.absoluteString).font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                    CopyButton("Copy URL", systemImage: "doc.on.doc") {
                        MessageClipboard.copy(url.absoluteString)
                    }
                    .buttonStyle(RillButtonStyle(size: .compact))
                }
            }
            Text(
                changed
                    ? "Restart to apply edited routes or port. The listener still serves its previous snapshot."
                    : "Loopback only · Up to 4 listeners · Closing this editor keeps servers running until Stop or Quit."
            )
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: RillSpacing.controls) {
                RillTabs(titles: ["Routes", "JSON", "Calls"], selection: $tab)
                if tab == "Routes" {
                    Button("Add route", systemImage: "plus") {
                        var route = MockRoute()
                        route.path = "/route-\(original.routes.count + 1)"
                        value.wrappedValue.routes.append(route)
                        routeSelection = route.id
                    }
                    .rillControlProbe("mock.addRoute")
                    .disabled(projects.reduce(0) { $0 + $1.routes.count } >= 1000)
                }
            }
            Group {
                switch tab {
                case "JSON": jsonEditor(original, value: value)
                case "Calls": journal(original)
                default: routes(original, value: value, examples: active && !changed)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
    private func routes(_ original: MockProject, value: Binding<MockProject>, examples: Bool)
        -> some View
    {
        HStack(alignment: .top, spacing: 12) {
            if !original.routes.isEmpty {
                RillScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(original.routes.enumerated()), id: \.element.id) {
                            index, route in
                            let selected = routeSelection == route.id
                            Button {
                                routeSelection = route.id
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 4) {
                                        Text("\(index + 1).").foregroundStyle(.secondary)
                                        Text(route.method.rawValue).bold()
                                            .foregroundStyle(methodColor(route.method))
                                    }
                                    Text(route.path).truncationMode(.middle)
                                }
                                .font(.system(.callout, design: .monospaced)).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(
                                RillButtonStyle(emphasis: .quiet, size: .row)
                            )
                            .background(
                                RillPalette.accent.opacity(selected ? 0.14 : 0),
                                in: RoundedRectangle(cornerRadius: 12)
                            )
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .help(route.method.rawValue + " " + route.path)
                        }
                    }
                }.frame(width: 155).frame(maxHeight: .infinity)
            }
            if let route = original.routes.first(where: { $0.id == routeSelection }) {
                routeForm(route, project: value, examples: examples).id(route.id)
            } else {
                RillToolEmpty(
                    title: original.routes.isEmpty ? "No routes yet" : "Select a route",
                    detail:
                        "Add a route to match a request and return a sample response. Routes match in list order.",
                    icon: "arrow.triangle.branch")
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func routeForm(_ original: MockRoute, project: Binding<MockProject>, examples: Bool)
        -> some View
    {
        let route = Binding(
            get: { project.wrappedValue.routes.first { $0.id == original.id } ?? original },
            set: { updated in
                guard
                    let index = project.wrappedValue.routes.firstIndex(where: {
                        $0.id == original.id
                    })
                else { return }
                project.wrappedValue.routes[index] = updated
            })
        return RillScrollView {
            VStack(alignment: .leading, spacing: 14) {
                RillSection(
                    title: "Request match",
                    subtitle:
                        "Required predicates; extra query parameters and headers are allowed.",
                    icon: "line.3.horizontal.decrease.circle"
                ) {
                    HStack {
                        RillSelect(
                            title: "Method", value: route.wrappedValue.method.rawValue,
                            selection: route.method,
                            options: HTTPMethod.allCases.map { ($0, $0.rawValue) },
                            optionColor: methodColor
                        ).frame(width: 120)
                        TextField("/path/{id}", text: route.path).accessibilityLabel("Route path")
                            .font(.system(.body, design: .monospaced))
                    }
                    routeFields(
                        "Query parameters", noun: "query parameter",
                        fields: Binding(
                            get: { route.wrappedValue.query ?? [] },
                            set: { route.wrappedValue.query = $0 }))
                    routeFields(
                        "Request headers", noun: "request header",
                        fields: Binding(
                            get: { route.wrappedValue.requestHeaders ?? [] },
                            set: { route.wrappedValue.requestHeaders = $0 })
                    )
                    HStack {
                        Toggle(
                            "Match exact UTF-8 request body",
                            isOn: Binding(
                                get: { route.wrappedValue.expectedBody != nil },
                                set: { route.wrappedValue.expectedBody = $0 ? "" : nil }))
                        if route.wrappedValue.expectedBody != nil {
                            Spacer()
                            PayloadZoom()
                        }
                    }
                    if route.wrappedValue.expectedBody != nil {
                        TextEditor(
                            text: Binding(
                                get: { route.wrappedValue.expectedBody ?? "" },
                                set: { route.wrappedValue.expectedBody = $0 })
                        ).font(.system(size: payloadSize, design: .monospaced))
                            .focused($editingExpectedBody)
                            .scrollContentBackground(.hidden).padding(8).frame(height: 90)
                            .modifier(RillFieldSurface(focused: editingExpectedBody))
                            .accessibilityLabel("Expected request body")
                    }
                }
                RillSection(
                    title: "Response",
                    subtitle: "Examples are editable fixtures, not schema conformance evidence.",
                    icon: "arrow.turn.down.right"
                ) {
                    HStack {
                        Text("Status").foregroundStyle(.secondary)
                        TextField("200", value: route.status, format: .number).frame(
                            width: RillControlWidth.number)
                        Text("Delay (ms)").foregroundStyle(.secondary)
                        TextField(
                            "0",
                            value: Binding(
                                get: { route.wrappedValue.delayMilliseconds ?? 0 },
                                set: { route.wrappedValue.delayMilliseconds = $0 }), format: .number
                        ).frame(width: RillControlWidth.number)
                    }
                    Toggle(
                        "Disconnect without a response",
                        isOn: Binding(
                            get: { route.wrappedValue.fault != nil },
                            set: { route.wrappedValue.fault = $0 ? .disconnect : nil }))
                    routeFields("Response headers", noun: "response header", fields: route.headers)
                    CodeEditor(text: route.body, contentType: "application/json", completions: [])
                        .frame(height: 160)
                }
                RillSection(
                    title: "Scenario",
                    subtitle:
                        "States start at ‘start’. A matched request advances state before its response delay.",
                    icon: "arrow.triangle.branch"
                ) {
                    Toggle(
                        "Use scenario state",
                        isOn: Binding(
                            get: { route.wrappedValue.scenario != nil },
                            set: {
                                route.wrappedValue.scenario =
                                    $0 ? MockScenario(name: "scenario") : nil
                            }))
                    if let scenario = route.wrappedValue.scenario {
                        TextField(
                            "Scenario name",
                            text: Binding(
                                get: { route.wrappedValue.scenario?.name ?? scenario.name },
                                set: { route.wrappedValue.scenario?.name = $0 }))
                        TextField(
                            "Required state",
                            text: Binding(
                                get: {
                                    route.wrappedValue.scenario?.requiredState
                                        ?? scenario.requiredState
                                }, set: { route.wrappedValue.scenario?.requiredState = $0 }))
                        TextField(
                            "Next state (empty keeps state)",
                            text: Binding(
                                get: { route.wrappedValue.scenario?.nextState ?? "" },
                                set: {
                                    route.wrappedValue.scenario?.nextState = $0.isEmpty ? nil : $0
                                }))
                    }
                }
                if let origin = original.origin {
                    Text(
                        "Fixture source: \(origin.kind.rawValue) · \(origin.sourceID.uuidString) · \(origin.operation)"
                    ).font(.caption).textSelection(.enabled)
                }
                HStack(spacing: RillSpacing.controls) {
                    CopyButton("Copy cURL") {
                        do {
                            if let base = session?.baseURL {
                                MessageClipboard.copy(
                                    try MockExamples.curl(base: base, route: original))
                            }
                        } catch { self.error = "Validate this route before copying an example." }
                    }.disabled(!examples)
                    Spacer()
                    Button("Move up") { move(original.id, in: project, offset: -1) }.disabled(
                        project.wrappedValue.routes.first?.id == original.id)
                    Button("Move down") { move(original.id, in: project, offset: 1) }.disabled(
                        project.wrappedValue.routes.last?.id == original.id)
                    Button("Delete route", systemImage: "trash", role: .destructive) {
                        project.wrappedValue.routes.removeAll { $0.id == original.id }
                        routeSelection = project.wrappedValue.routes.first?.id
                    }
                }.rillControls(size: .compact)
            }.padding(.trailing, 4)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func routeFields(_ title: String, noun: String, fields: Binding<[Field]>) -> some View {
        VStack(alignment: .leading, spacing: RillSpacing.controls) {
            Text(title).font(.callout.weight(.medium))
            // The surrounding form scrolls independently of the field list.
            FieldEditor(fields: fields, noun: noun).frame(height: 200).rillToolPanel()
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
                "Unapplied JSON is saved with this project. Apply replaces its routes; restart a running listener separately. Portable exports contain applied routes only."
            ).font(.caption).foregroundStyle(.secondary).fixedSize(
                horizontal: false, vertical: true)
            CodeEditor(
                text: Binding(
                    get: { value.wrappedValue.jsonDraft ?? "" },
                    set: { value.wrappedValue.jsonDraft = $0 }), contentType: "application/json",
                completions: [])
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
                        value.wrappedValue.routes = routes
                        value.wrappedValue.jsonDraft = nil
                        routeSelection = routes.first?.id
                        error = nil
                    } catch {
                        self.error =
                            "Invalid route JSON. Check supported fields and limits; the applied routes are preserved."
                    }
                }.disabled(original.jsonDraft?.isEmpty != false)
                Spacer()
                Button("Discard draft", systemImage: "trash", role: .destructive) {
                    value.wrappedValue.jsonDraft = nil
                }
            }
        }
    }
    private func journal(_ project: MockProject) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(
                "\(session?.requestCount ?? 0) calls · Latest 1,000 retained in memory. Query, headers and payloads are omitted; paths may contain identifiers. Stop discards this session."
            ).font(.caption).foregroundStyle(.secondary).fixedSize(
                horizontal: false, vertical: true)
            HStack(spacing: RillSpacing.controls) {
                Button("Reset scenarios and calls") {
                    Task { await store.mockSessions.reset(project.id) }
                }
                Spacer()
                Button("Clear calls", systemImage: "trash", role: .destructive) {
                    Task { await store.mockSessions.clearJournal(project.id) }
                }
            }.disabled(session == nil)
            RillScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach((session?.records ?? []).reversed()) { record in
                        HStack {
                            Text(record.date, style: .time).monospacedDigit()
                            RequestMethodBadge(method: record.method.rawValue)
                            Text(record.path).lineLimit(2)
                            Spacer()
                            Text(record.responseStatus.map(String.init) ?? "Disconnected")
                        }.font(.caption).textSelection(.enabled)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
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
                if selection == project.id {
                    session = await store.mockSessions.snapshot(project.id)
                }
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
        guard let response = store.response else { return }
        guard
            confirmRillAction(
                "Create a sanitized response template?",
                message:
                    "All payload scalar values are replaced. JSON key names remain: review them before sharing. Original headers and URL are omitted. The route uses /recorded-response; edit it to suit your test.",
                action: "Create template", icon: "doc.badge.plus")
        else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let route = try await Task.detached { try MockResponseFixture.route(response) }
                    .value
                add(MockProject(name: "Response template", routes: [route]))
            } catch { self.error = "Response must be complete and within the 1 MiB fixture limit." }
        }
    }
    private func importProject(recording: Bool = false) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes =
            recording ? [.json, UTType(filenameExtension: "har") ?? .data] : [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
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
                        confirmRillAction(
                            "Add \(project.routes.count) sanitized routes?",
                            message:
                                "Replay at /recordings/1, /recordings/2 and so on. Only HTTP methods, status codes and anonymized JSON shapes are kept. Review the routes before starting the server.",
                            action: "Add Project", icon: "square.and.arrow.down")
                    else { return }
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

private struct NegativeMockReview: View {
    @SwiftUI.Environment(\.dismiss) private var dismiss
    let request: RequestDraft
    let create: (MockResponseFixture.NegativeExample) -> Void
    @ViewState private var examples: [MockResponseFixture.NegativeExample]?

    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillToolHeading(
                title: "Preview a failing response",
                subtitle:
                    "Each synthetic example fails the named assertion in \(RunConsole.label(request.name)). Other checks are outside this preview.",
                icon: "checkmark.seal")
            if let examples {
                if examples.isEmpty {
                    Text(
                        "Choose a request with an enabled Boolean JSON equality check on ok, healthy or success."
                    )
                }
                ForEach(examples) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Assertion \(item.ordinal) · \(item.path)").font(.headline)
                        Text(
                            "GET \(item.route.path) · HTTP \(item.route.status) · \(item.route.body)"
                        ).monospaced()
                        Button("Create mock project") { create(item) }
                    }
                }
            } else {
                ProgressView().controlSize(.small)
            }
            Text(
                "Creating a project saves one synthetic route. Start the server separately to use it."
            )
            .font(.caption).foregroundStyle(.secondary)
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .rillDialogFrame(.review, scrolling: true)
        .task {
            let result = await Task.detached { [request] in
                MockResponseFixture.negativeExamples(for: request)
            }.value
            if !Task.isCancelled { examples = result }
        }
        .onChange(of: request) { dismiss() }
    }
}
