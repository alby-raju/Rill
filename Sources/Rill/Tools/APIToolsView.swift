import RillCore
import SwiftUI
import UniformTypeIdentifiers

struct APIToolsView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState<String> private var section: String
    @ViewState private var specStatus: String?
    @ViewState private var sample = false
    @ViewState private var download: APIDownloadAccess?
    @ViewState private var denied: String?
    @ViewState private var showDownloadAccess = false
    @ViewState<UUID?> private var refreshID: UUID?
    @ViewState<APIDefinition?> private var preview: APIDefinition?
    @ViewState<APIOperationTest?> private var operationReport: APIOperationTest?
    @ViewState<UUID?> private var checkedResponseID: UUID?
    @ViewState<UUID?> private var generatedProjectID: UUID?
    @ViewState<Bool?> private var schemaPassed: Bool?
    @ViewState<String> private var schema = #"{"type":"object"}"#
    @ViewState<String> private var instance = "{}"
    @ViewState<String> private var result = ""
    @ViewState<String?> private var error: String?
    @ViewState<Bool> private var busy = false
    @ViewState<Task<Void, Never>?> private var task: Task<Void, Never>?
    @ViewState<UUID> private var generation = UUID()
    @ViewState<ActiveProbeKind> private var probe = .reflection
    @ViewState<String> private var probeURL = ""
    @ViewState<String> private var queryName = ""
    @ViewState<HTTPMethod> private var probeMethod = .GET
    @ViewState<Int> private var sampleCount = 1

    private let savedSourceID: UUID?

    init(
        initialSection: String = "Definitions", definition: APIDefinition? = nil,
        savedSourceID: UUID? = nil
    ) {
        self.savedSourceID = savedSourceID
        _section = ViewState(initialValue: initialSection)
        _preview = ViewState(initialValue: definition)
    }

    private var source: APIDefinitionSource? {
        store.workspace.apiDefinitions?.first { $0.id == refreshID }
    }
    private func sourceTitle(_ source: APIDefinitionSource) -> String {
        source.title + " · " + String(source.id.uuidString.prefix(8))
    }

    private var guide: RillGuide {
        switch section {
        case "Schema": .schema
        case "Mocks": .apiMocks
        case "Inspection": .inspection
        default: .api
        }
    }

    private var starting: Bool { section == "Definitions" && preview == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: RillSpacing.controls) {
                if section == "Definitions" || section == "Mocks" {
                    Text(section == "Mocks" ? "Local mocks" : "Test an API spec")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                    RillGuideButton(guide)
                    Spacer()
                    if !busy {
                        ForEach(
                            ["Definitions", "Schema", "Mocks", "Inspection"].filter {
                                $0 != section
                            }, id: \.self
                        ) { tool in
                            Button(tool) { section = tool }
                                .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                                .rillControlProbe("tab." + tool)
                        }
                        Divider().frame(height: 18)
                    }
                } else {
                    RillToolHeading(
                        title: "API definitions and tools",
                        subtitle:
                            "Test OpenAPI operations, validate JSON and inspect HTTP responses.",
                        icon: "doc.text.magnifyingglass", artwork: .specification, guide: guide)
                    Spacer()
                }
                if busy {
                    ProgressView().controlSize(.small).accessibilityLabel("Working")
                    Button("Cancel") { task?.cancel() }
                }
                RillDialogCloseButton { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if section == "Definitions", let receipt = store.apiImportStatus {
                Label(receipt, systemImage: "checkmark.circle").font(.callout)
            }
            if section != "Definitions" && section != "Mocks" {
                RillTabs(
                    titles: ["Definitions", "Schema", "Mocks", "Inspection"], selection: $section,
                    badges: [
                        "Definitions": store.workspace.apiDefinitions?.count ?? 0,
                        "Mocks": store.workspace.mockProjects?.count ?? 0,
                    ]
                ).disabled(busy)
            }
            Group {
                switch section {
                case "Definitions": definitions
                case "Schema": schemas
                case "Mocks": mocks
                default: inspection
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let error { ToolProblem(message: error) }
        }.padding(RillSpacing.sheet).rillSheetFrame(width: 1000, height: starting ? 640 : 740)
            .rillToolControls()
            .onAppear {
                probeURL = store.selected?.url ?? ""
                if let savedSourceID, preview == nil,
                    let saved = store.workspace.apiDefinitions?.first(where: {
                        $0.id == savedSourceID
                    })
                {
                    refreshID = savedSourceID
                    openSnapshot(saved)
                }
                #if DEBUG
                    if RillPreview.isRendering && CommandLine.arguments.contains("api-schema") {
                        section = "Schema"
                    }
                #endif
            }
            .onDisappear {
                generation = UUID()
                task?.cancel()
            }
            .onChange(of: section) { _, next in
                clearValidation()
                if next != "Mocks" { generatedProjectID = nil }
            }
            .onChange(of: schema) { _, _ in clearValidation() }
            .onChange(of: instance) { _, _ in clearValidation() }
            .onChange(of: store.response?.id) { _, id in
                if checkedResponseID != nil && checkedResponseID != id { clearValidation() }
            }
    }
    @ViewBuilder private var definitions: some View {
        if let preview {
            APIOperationBrowser(
                definition: preview, sample: sample, refreshing: refreshID, report: operationReport,
                download: download,
                changeSource: {
                    self.preview = nil
                    sample = false
                    download = nil
                    operationReport = nil
                    error = nil
                },
                clearReport: { operationReport = nil },
                check: { configured, key, response in
                    operationReport = nil
                    perform {
                        operationReport = try await detached {
                            try configured.checkOperation(key, response: response)
                        }
                    }
                },
                review: { configured, single, access in
                    perform {
                        guard
                            await store.applyAPIDefinition(
                                configured, refreshing: nil,
                                singleRequest: single, access: access)
                        else {
                            if let issue = store.error {
                                error = issue
                                store.error = nil
                            }
                            return
                        }
                        if let op = configured.operations.first(where: { op in
                            store.workspace.requests.contains {
                                $0.id == op.request.id && $0.authProfileID != nil
                            }
                        }) ?? configured.operations.first,
                            let request = store.workspace.requests.first(where: {
                                $0.id == op.request.id
                            })
                        {
                            let needsSignIn = op.needsAuthentication && request.authProfileID == nil
                            store.importedRequestFocus = (
                                request.id,
                                needsSignIn ? "Auth" : op.bodySource == nil ? "Parameters" : "Body"
                            )
                            store.selection = request.id
                        }
                        dismiss()
                    }
                },
                reviewAll: {
                    let id = refreshID
                    perform {
                        if await store.applyAPIDefinition(preview, refreshing: id) {
                            refreshID = id ?? preview.source.id
                        }
                    }
                },
                createMocks: { generateMocks(preview) }
            ).disabled(busy).modifier(RillArrival())
        } else {
            HStack(alignment: .top, spacing: 28) {
                SpecWalkthrough(status: specStatus, sampleEnabled: !busy && refreshID == nil) {
                    readSpec(SpecWalkthrough.sample, name: "Example orders.yaml", sample: true)
                }
                RillScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let source {
                            Label(
                                "Refreshing " + sourceTitle(source),
                                systemImage: "arrow.triangle.2.circlepath"
                            )
                            .foregroundStyle(RillPalette.accent).lineLimit(1).truncationMode(
                                .middle)
                        }
                        APISpecSource(
                            showAccess: $showDownloadAccess, denied: $denied,
                            choose: {
                                let panel = NSOpenPanel()
                                panel.allowedContentTypes = [.json, .yaml]
                                guard panel.runModal() == .OK, let url = panel.url else { return }
                                loadFile(url)
                            },
                            drop: loadFile,
                            parse: { readSpec($0, name: "Pasted spec") }, fetch: fetch)
                        if let sources = store.workspace.apiDefinitions, !sources.isEmpty {
                            RillSection(
                                title: "Saved definitions",
                                subtitle:
                                    "Open a snapshot offline or choose it as the source to refresh with a file or URL above.",
                                icon: "square.stack"
                            ) {
                                HStack(spacing: RillSpacing.controls) {
                                    RillSelect(
                                        title: "Import or refresh",
                                        value: source.map { sourceTitle($0) }
                                            ?? "Import as a new source",
                                        selection: $refreshID,
                                        options: [(nil, "Import as a new source")]
                                            + sources.map { (Optional($0.id), sourceTitle($0)) })
                                    Button("Open saved snapshot") {
                                        guard let source else { return }
                                        openSnapshot(source)
                                    }.disabled(source == nil)
                                }
                            }
                        }
                    }
                    .padding(.trailing, 12).padding(.vertical, 4)
                    .rillControlProbe("api.sourceForm")
                }.disabled(busy)
            }
        }
    }

    private func readSpec(_ input: String, name: String, sample: Bool = false) {
        perform {
            specStatus = sample ? "Opening the sample…" : "Reading pasted text…"
            preview = try await detached {
                try APIDefinitionLoader.parse(Data(input.utf8), location: name)
            }
            self.sample = sample
        }
    }

    private func generateMocks(_ definition: APIDefinition) {
        let revision = store.syncGeneration
        let owner = NSApp.keyWindow
        perform {
            let routes = try await detached { try DefinitionMocks.routes(definition) }
            guard !routes.isEmpty else {
                error = "No routes were generated. Document at least one concrete 2xx response."
                return
            }
            guard
                await confirmRillActionAsync(
                    "Create a mock project?",
                    message:
                        "Save \(routes.count) routes from \(definition.operations.count) operations. Sample bodies and headers may contain secrets. No listener starts.",
                    action: "Create Mock Project", icon: "server.rack", in: owner),
                !Task.isCancelled, store.canEdit, revision == store.syncGeneration
            else { return }
            let project = MockProject(name: definition.source.title, routes: routes)
            var projects = store.workspace.mockProjects ?? []
            projects.append(project)
            try MockProject.validateStorage(projects)
            store.workspace.mockProjects = projects
            generatedProjectID = project.id
            section = "Mocks"
        }
    }

    private func jsonEditor(_ title: String, icon: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: RillSpacing.controls) {
            HStack(spacing: RillSpacing.controls) {
                Image(systemName: icon).foregroundStyle(RillPalette.accent)
                    .accessibilityHidden(true)
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Load file", systemImage: "folder") {
                    loadJSON(into: text, title: title)
                }.disabled(busy).accessibilityLabel("Load " + title)
            }
            CodeEditor(
                text: text, contentType: "application/json", completions: [],
                label: "\(title) editor"
            ).disabled(busy)
        }.frame(minWidth: 220)
    }

    private var schemas: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(
                "Only supported JSON Schema rules can pass. External references are unsupported. Findings omit instance values. Inputs are limited to 8 MiB and validation to 64 levels."
            ).font(.callout).foregroundStyle(.secondary)
            HSplitView {
                jsonEditor("Schema JSON", icon: "curlybraces", text: $schema)
                    .padding(.trailing, RillSpacing.controls)
                jsonEditor("Instance JSON", icon: "doc.text", text: $instance)
                    .padding(.leading, RillSpacing.controls)
            }
            HStack(spacing: RillSpacing.controls) {
                Button("Validate instance", systemImage: "checkmark.seal") {
                    validate(schema, instance: instance)
                }.buttonStyle(RillButtonStyle(emphasis: .primary))
                Button("Validate current response", systemImage: "arrow.turn.down.left") {
                    guard let response = store.response else { return }
                    validate(schema, response: response)
                }.disabled(store.response == nil)
                Text(
                    store.response == nil
                        ? "Select a response in the Workbench to validate it here."
                        : "Checks the complete response without replacing your instance."
                )
                .font(.callout).foregroundStyle(.secondary)
            }.disabled(busy)
            RillScrollView {
                if let schemaPassed {
                    Label {
                        Text(verbatim: result).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } icon: {
                        Image(
                            systemName: schemaPassed ? "checkmark.circle.fill" : "xmark.circle.fill"
                        )
                        .foregroundStyle(
                            schemaPassed ? RillPalette.accent : RillPalette.destructive)
                    }.padding(14)
                } else {
                    RillToolEmpty(
                        title: "No validation results",
                        detail:
                            "Validate an instance or a response against the schema above. Both checks run offline.",
                        icon: "checkmark.seal")
                }
            }.defaultScrollAnchor(schemaPassed == nil ? .center : .topLeading, for: .alignment)
                .frame(minHeight: 85, idealHeight: 115, maxHeight: 130).rillToolPanel()
        }
    }
    private func loadJSON(into text: Binding<String>, title: String) {
        let owner = NSApp.keyWindow
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let previous = text.wrappedValue
        perform {
            let value = try await detached {
                var data = try BoundedFileInput.read(url, limit: 8 * 1024 * 1024)
                if data.starts(with: [0xEF, 0xBB, 0xBF]) { data.removeFirst(3) }
                guard let string = String(data: data, encoding: .utf8) else {
                    throw SchemaError.invalid
                }
                return string
            }
            if !previous.isEmpty, previous != "{}", previous != #"{"type":"object"}"# {
                guard
                    await confirmRillActionAsync(
                        "Replace " + title + "?",
                        message: "This replaces the text in this editor only.",
                        action: "Replace Text",
                        icon: "arrow.triangle.2.circlepath", destructive: true, in: owner)
                else { return }
            }
            guard !Task.isCancelled, previous == text.wrappedValue else { return }
            text.wrappedValue = value
        }
    }

    private func clearValidation() {
        schemaPassed = nil
        checkedResponseID = nil
        result = ""
        error = nil
    }

    private func validate(_ schema: String, instance: String = "", response: Exchange? = nil) {
        clearValidation()
        perform {
            let validation = try await detached {
                guard response?.bodyWasTruncated != true else { throw ComparisonError.incomplete }
                return try JSONSchema.validate(
                    instance: response?.body ?? Data(instance.utf8), schema: Data(schema.utf8))
            }
            if let response, store.response?.id != response.id {
                error = "The response changed. Check the current one again."
                return
            }
            checkedResponseID = response?.id
            schemaPassed = validation.valid
            let subject = response.map { "HTTP \($0.status) response" } ?? "Instance"
            if validation.valid {
                result = subject + " matches the supported schema rules."
            } else {
                let findings = validation.findings.map { finding in
                    let path = finding.path.isEmpty ? "/" : finding.path
                    return "\(finding.keyword) at \(path) · \(finding.message)"
                }
                let unsupported = validation.unsupported.map { "Unsupported rule · " + $0 }
                result = ([subject + " did not pass."] + findings + unsupported)
                    .joined(separator: "\n")
            }
        }
    }

    private var mocks: some View {
        MockWorkbenchContent(initialProjectID: generatedProjectID).environmentObject(store)
    }
    private var inspection: some View {
        VStack(alignment: .leading, spacing: 10) {
            RillSection(
                title: "Passive header review",
                subtitle: "Inspect a response already in the Workbench.", icon: "shield"
            ) {
                Button("Inspect current response headers (no traffic)") {
                    guard let response = store.response else {
                        error = "Send or select a response first."
                        return
                    }
                    error = nil
                    let findings = SecurityInspection.passive(response)
                    result =
                        findings.isEmpty
                        ? "No indicators in this limited header check; this is not security certification."
                        : findings.map { $0.rule + ": " + $0.evidence + "\n" + $0.guidance }.joined(
                            separator: "\n\n")
                }.disabled(busy)
            }
            RillSection(
                title: "Active probes",
                subtitle: "Send a bounded set of requests to an explicit target.",
                icon: "scope"
            ) {
                Text(
                    "Active probes send additional unauthenticated requests to the exact URL below. They do not use selected request auth, headers or hooks. Query probes modify one existing query value and may re-encode the query; rate samples send at most ten sequential requests. Use targets you are authorized to test."
                ).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("Explicit target URL", text: $probeURL)
                    .font(.system(.body, design: .monospaced)).disabled(busy)
                HStack(spacing: RillSpacing.controls) {
                    RillSelect(
                        title: "Method", value: probeMethod.rawValue, selection: $probeMethod,
                        size: .compact,
                        options: [(.GET, "GET"), (.HEAD, "HEAD")], optionColor: methodColor
                    ).frame(width: RillControlWidth.method)
                    RillSelect(
                        title: "Probe", value: probe.rawValue, selection: $probe,
                        size: .compact,
                        options: ActiveProbeKind.allCases.map { ($0, $0.rawValue) }
                    ).frame(width: RillControlWidth.selector)
                    if probe == .rate {
                        RillStepper(title: "Samples", value: $sampleCount, range: 1...10)
                            .frame(width: RillControlWidth.selector)
                    } else {
                        TextField("One existing query name", text: $queryName)
                    }
                }.rillControls(size: .compact).disabled(busy)
                Button("Send explicit probe requests") {
                    let url = probeURL
                    let method = probeMethod
                    let kind = probe
                    let name = queryName
                    let count = probe == .rate ? sampleCount : 1
                    perform {
                        let report = try await ActiveProbes.run(
                            url: url, method: method, kind: kind, queryName: name, count: count)
                        result =
                            "Statuses: " + report.statuses.map(String.init).joined(separator: ", ")
                            + " · Cancelled: \(report.cancelled)\n\n"
                            + report.findings.map { $0.evidence + "\n" + $0.guidance }.joined(
                                separator: "\n\n")
                    }
                }.disabled(busy || probeURL.isEmpty)
            }
            Label("Inspection results", systemImage: "list.bullet.rectangle").font(.headline)
            RillScrollView {
                Text(result.isEmpty ? "Results will appear here." : result)
                    .foregroundStyle(result.isEmpty ? Color.secondary : Color.primary)
                    .textSelection(.enabled).padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.rillToolPanel()
        }
    }
    private func openSnapshot(_ source: APIDefinitionSource) {
        perform {
            preview = try await detached {
                try APIDefinitionLoader.parse(
                    source.snapshot, location: source.location, sourceID: source.id)
            }
        }
    }

    private func loadFile(_ url: URL) {
        perform {
            specStatus = "Reading the file…"
            preview = try await detached { try APIDefinitionLoader.load(url) }
        }
    }
    private func fetch(_ plan: APISpecLocation, access: APIDownloadAccess) {
        let window = NSApp.keyWindow
        perform {
            let authID = access.savedID
            let tlsID = access.trust.savedID
            let direct = authID == nil && access.signIn.kind != .none ? access.signIn : nil
            let auth = store.workspace.authProfiles?.first { $0.id == authID }
            var tls = store.workspace.tlsProfiles?.first { $0.id == tlsID }
            guard auth?.id == authID, tls?.id == tlsID else {
                throw APISpecLocation.Problem.permission
            }
            if let ca = access.trust.certificate {
                var temporary = TLSProfile()
                temporary.mode = .custom
                temporary.anchors = [ca]
                tls = temporary
            }
            let catalog = store.workspace.namedSecrets ?? []
            if auth != nil || direct != nil || tls?.requiresClientIdentity == true
                || tls?.identityReference != nil
            {
                guard
                    await confirmRillActionAsync(
                        "Use these credentials to download the spec?",
                        message: plan.urls[0], action: "Download spec",
                        detail: [auth?.name ?? direct?.kind.rawValue, tls?.name].compactMap { $0 }
                            .joined(separator: " · "),
                        in: window)
                else { return }
            }
            try Task.checkCancellation()
            specStatus = plan.searches ? "Looking for a spec…" : "Loading the spec…"
            let definition = try await plan.fetch(
                profile: auth, tls: tls,
                secrets: auth == nil ? nil : NamedSecretResolver(catalog: catalog), signIn: direct)
            try Task.checkCancellation()
            download = access
            preview = definition
        }
    }
    private func detached<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws
        -> T
    {
        let worker = Task.detached {
            try Task.checkCancellation()
            return try operation()
        }
        let result = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
        try Task.checkCancellation()
        return result
    }
    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        task?.cancel()
        generation = UUID()
        let id = generation
        busy = true
        error = nil
        task = Task {
            defer {
                if generation == id {
                    busy = false
                    specStatus = nil
                    task = nil
                }
            }
            do { try await operation() } catch is CancellationError {} catch {
                if generation == id {
                    switch error {
                    case APISpecLocation.Problem.protectedDocument(let url):
                        denied = url
                        self.error = error.localizedDescription
                    case APISpecLocation.Problem.trust, APISpecLocation.Problem.identity:
                        showDownloadAccess = true
                        self.error = error.localizedDescription
                    case SchemaError.invalid:
                        self.error = APISpecLocation.Problem.invalidSpec.localizedDescription
                    case SchemaError.unsupported:
                        self.error = APISpecLocation.Problem.unsupported.localizedDescription
                    default: self.error = error.localizedDescription
                    }
                }
            }
        }
    }
}
