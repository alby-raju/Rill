import RillCore
import SwiftUI
import UniformTypeIdentifiers

struct GraphQLComposer: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var request: RequestDraft
    @ViewState<GraphQLSchema?> private var schema = nil
    @ViewState private var revision = UUID()
    @ViewState private var outcome: CheckOutcome = .checking
    @ViewState private var details = false
    @ViewState private var showingSchema = false
    @ViewState private var legacy = false
    @ViewState private var formatting: Task<Void, Never>?
    private struct Check: Equatable {
        var revision: UUID
        var query: Data
        var variables: Data
        var operation: Data
        var endpoint: Data
        var environment: RillCore.Environment?
    }
    private enum CheckOutcome {
        case checking
        case passed(withSchema: Bool)
        case problem(String)

        var message: String {
            switch self {
            case .checking: "Checking…"
            case .passed(true): "No local query or schema issues found."
            case .passed(false): "Query syntax and JSON variables passed local checks."
            case .problem(let message): message
            }
        }

        var hasProblem: Bool {
            if case .problem = self { return true }
            return false
        }
    }
    @ViewState private var loadedFor: GraphQLSchemaContext?
    @ViewState private var mismatch = false
    private var context: GraphQLSchemaContext {
        GraphQLSchemaContext(
            request, environment: store.environment, profiles: store.workspace.authProfiles ?? [],
            tls: store.workspace.tlsProfiles ?? [], secretRevision: store.secretRevision)
    }
    private var names: [String] { activeSchema?.names ?? [] }
    private var activeSchema: GraphQLSchema? {
        loadedFor == context ? schema : nil
    }
    @ViewState<Int> private var typeCount = 0
    @ViewState<String> private var status = "No schema loaded"
    @ViewState<String> private var schemaSearch = ""
    @ViewState<Bool> private var loading = false
    @ViewState<UUID> private var generation = UUID()
    @ViewState<Task<Void, Never>?> private var schemaTask: Task<Void, Never>?
    @ViewState<Task<Void, Never>?> private var task: Task<Void, Never>?
    // A draft may be edited and checked locally without enabling GraphQL for Send.
    private var configuration: GraphQLConfiguration {
        get { request.graphql ?? request.inactiveGraphQL ?? GraphQLConfiguration() }
        nonmutating set {
            if request.graphql == nil {
                request.inactiveGraphQL = newValue
            } else {
                request.graphql = newValue
            }
        }
    }
    private var automaticIntrospection: Bool {
        request.graphql?.introspectOnEndpointChange == true
    }
    var body: some View {
        GeometryReader { viewport in
            RillScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    requestMode
                    document(narrow: viewport.size.width < 540)
                }
                .padding(RillSpacing.section)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .topLeading)
            }
        }.rillControls(size: .compact)
            .sheet(isPresented: $details) {
                if showingSchema { schemaSheet } else { checks }
            }
            .onAppear { readSaved(refreshMismatch: true) }
            .onDisappear {
                cancel()
                formatting?.cancel()
                schemaTask?.cancel()
                schemaTask = nil
            }
            .onChange(of: context) { _, _ in
                cancel()
                readSaved()
                if automaticIntrospection { scheduleRefresh() }
            }
            .onChange(of: automaticIntrospection) { _, enabled in
                cancel()
                if enabled { scheduleRefresh() }
            }
            .onChange(of: configuration.schemaSnapshot) { _, _ in readSaved() }
            .onChange(of: configuration.schemaEndpoint) { _, _ in readSaved() }
    }

    private var requestMode: some View {
        HStack(spacing: RillSpacing.controls) {
            Image(systemName: "network").foregroundStyle(RillPalette.info).accessibilityHidden(true)
            Text("GraphQL").font(.headline).accessibilityAddTraits(.isHeader)
            Toggle(
                "Use GraphQL JSON POST",
                isOn: Binding(
                    get: { request.graphql != nil },
                    set: { value in
                        var draft = request
                        if value {
                            draft.graphql = configuration
                            draft.inactiveGraphQL = nil
                            draft.method = .POST
                        } else {
                            cancel()
                            draft.inactiveGraphQL = draft.graphql
                            draft.graphql = nil
                        }
                        request = draft
                    })
            ).toggleStyle(RillSwitchStyle(iconOnly: true)).labelsHidden().help(
                "Use GraphQL JSON POST")
            let post = Text("POST").foregroundStyle(methodColor(.POST))
            ViewThatFits(in: .horizontal) {
                Text("Use GraphQL JSON \(post)").fixedSize().rillExplain("Use GraphQL JSON POST")
                post.fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }.font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button {
                showingSchema = false
                details = true
            } label: {
                ViewThatFits(in: .horizontal) {
                    Label("Checks", systemImage: "checklist").fixedSize()
                    Image(systemName: "checklist")
                }
            }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                .accessibilityLabel("GraphQL checks").help("GraphQL checks")
                .rillControlProbe("graphql.checks")
            Button("Schema", systemImage: "cylinder.split.1x2") {
                showingSchema = true
                details = true
            }
            .fixedSize()
        }
    }
    @ViewBuilder private func document(narrow: Bool) -> some View {
        if narrow {
            VStack(alignment: .leading, spacing: 12) { editors }
        } else {
            HSplitView { editors }.frame(minHeight: 162, maxHeight: .infinity)
        }
        let layout =
            narrow ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(
                    request.graphql == nil
                        ? "The query stays in the editor until you enable GraphQL JSON POST."
                        : "GraphQL supplies the JSON body and Content-Type for this POST."
                )
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                if request.graphql != nil || outcome.hasProblem {
                    Text(outcome.message).font(.caption)
                        .foregroundStyle(outcome.hasProblem ? Color.orange : Color.secondary)
                        .lineLimit(2).help(outcome.message).textSelection(.enabled)
                }
                if configuration.introspectOnEndpointChange {
                    Text(
                        automaticIntrospection
                            ? "Automatic schema requests can send credentials when connection settings change."
                            : "Enabling GraphQL will resume automatic schema requests with this request’s credentials."
                    )
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if automaticIntrospection || loading || mismatch {
                    Text(loading ? "Loading schema…" : status)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            TextField("Operation name (optional)", text: binding(\.operationName))
                .frame(maxWidth: narrow ? .infinity : RillControlWidth.search)
        }
        .task(
            id: Check(
                revision: revision, query: Data(configuration.query.utf8),
                variables: Data(configuration.variables.utf8),
                operation: Data(configuration.operationName.utf8),
                endpoint: Data(request.url.utf8), environment: store.environment)
        ) { await validate() }
    }

    @ViewBuilder private var editors: some View {
        CodeEditor(
            text: binding(\.query), contentType: "application/graphql",
            completions: [], baseURL: store.editorLinkBase,
            label: "GraphQL query editor",
            graphQLSchema: activeSchema,
            requestHeader: .init(
                title: "Query", icon: "chevron.left.forwardslash.chevron.right",
                format: ("Format query", { format(query: true) }))
        ).frame(minWidth: 244, minHeight: 160, maxHeight: .infinity)
        CodeEditor(
            text: binding(\.variables), contentType: "application/json",
            completions: [], baseURL: store.editorLinkBase,
            label: "GraphQL variables editor",
            requestHeader: .init(
                title: "Variables", icon: "curlybraces",
                format: ("Format JSON", { format(query: false) }))
        ).frame(minWidth: 244, minHeight: 160, maxHeight: .infinity)
    }

    private var schemaSheet: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillToolHeading(
                title: "GraphQL schema",
                subtitle: "Load a schema for field checks and suggestions.",
                icon: "cylinder.split.1x2", guide: .graphql)
            RillScrollView { schemaTools }
            RillToolFooter {
                Button("Local query checks", systemImage: "checklist") { showingSchema = false }
                    .rillControlProbe("graphql.schema.checks")
                Spacer()
                if loading {
                    Button("Cancel loading") { cancel() }
                }
                Button("Done") { details = false }.keyboardShortcut(.cancelAction)
            }
        }.rillDialogFrame(.form, scrolling: true, onClose: { details = false })
    }

    private var schemaTools: some View {
        VStack(alignment: .leading, spacing: RillSpacing.controls) {
            HStack(spacing: RillSpacing.controls) {
                Button(loading ? "Loading…" : "Introspect endpoint") {
                    introspect(automatic: false)
                }.disabled(loading || request.graphql == nil)
                Button("Load JSON…", systemImage: "folder") { loadOffline() }
                    .help("Load schema JSON offline").disabled(loading)
            }
            Toggle(
                "Introspect on endpoint changes",
                isOn: binding(\.introspectOnEndpointChange)
            )
            .rillExplain("Introspect on endpoint changes")
            .disabled(request.graphql == nil && !configuration.introspectOnEndpointChange)
            if request.graphql == nil {
                Text("Enable GraphQL JSON POST to introspect this endpoint.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text(
                "Automatic introspection can send credentials when the URL, environment, headers or auth change while this editor is visible. Imports disable this option. Use ⌃Space for suggestions and Checks for details."
            ).font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(status).font(.callout).fixedSize(horizontal: false, vertical: true)
                if !names.isEmpty {
                    Spacer()
                    RillSearchField("Find schema name", text: $schemaSearch, size: .compact).frame(
                        maxWidth: RillControlWidth.search)
                }
            }
            if !names.isEmpty {
                ScrollView(.horizontal) {
                    Text(
                        names.filter {
                            schemaSearch.isEmpty
                                || $0.localizedCaseInsensitiveContains(schemaSearch)
                        }.prefix(100).joined(separator: " · ")
                    ).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }.frame(height: 35)
            }
            if mismatch && configuration.schemaSnapshot != nil {
                Button("Use saved schema with current settings") {
                    cancel()
                    readSaved(rebind: true)
                }
                .disabled(loading)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12).rillToolPanel()
    }

    private func scheduleRefresh() {
        let id = generation
        task = Task {
            do {
                try await Task.sleep(for: .milliseconds(600))
                if generation == id && automaticIntrospection {
                    introspect(automatic: true)
                }
            } catch {}
        }
    }
    @ViewBuilder private var outcomeIcon: some View {
        switch outcome {
        case .checking: Image(systemName: "clock").foregroundStyle(.secondary)
        case .passed: Image(systemName: "checkmark.circle.fill").foregroundStyle(RillPalette.accent)
        case .problem: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    private var schemaHint: String {
        if loading { return "Loading schema…" }
        if activeSchema != nil {
            return "\(typeCount) types available. Press ⌃Space in the query editor for suggestions."
        }
        if mismatch || configuration.schemaSnapshot != nil { return status }
        return "Load schema JSON or query the endpoint to check field names and types."
    }

    private var checks: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            RillToolHeading(
                title: "Local query checks",
                subtitle: "Check your draft without sending the query.",
                icon: "checkmark.seal", guide: .graphql)
            RillScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 10) {
                        outcomeIcon.frame(width: 18).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Query and variables").font(.headline)
                            Text(outcome.message).font(.callout).textSelection(.enabled)
                                .foregroundStyle(
                                    outcome.hasProblem ? Color.primary : Color.secondary
                                )
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Divider()
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "cylinder.split.1x2").frame(width: 18)
                            .foregroundStyle(RillPalette.info).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Schema validation").font(.headline)
                            Text(schemaHint).font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Button("Open schema") { showingSchema = true }
                            .buttonStyle(RillButtonStyle(size: .compact)).fixedSize()
                            .rillControlProbe("graphql.checks.schema")
                    }
                    Divider()
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "clock.arrow.circlepath").frame(width: 18)
                            .foregroundStyle(RillPalette.info).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Use legacy introspection").font(.headline).rillExplain(
                                "Use legacy introspection")
                            Text(
                                "For older servers, skip scalar URLs, OneOf and directive repeatability when requesting the schema."
                            ).font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Toggle("Use legacy introspection", isOn: $legacy)
                            .toggleStyle(RillSwitchStyle(iconOnly: true)).labelsHidden()
                            .rillControlProbe("graphql.checks.legacy")
                    }
                    if let activeSchema, !activeSchema.customScalars.isEmpty {
                        Divider()
                        Text("Custom scalar inputs").font(.headline)
                        Text(
                            "Local rules apply to literals and variables until the schema reloads. Specification links are never fetched."
                        ).font(.caption)
                        ForEach(activeSchema.customScalars, id: \.self) { name in
                            HStack {
                                Text(name).font(.system(.callout, design: .monospaced))
                                Spacer()
                                RillSelect(
                                    title: name, value: activeSchema.scalarRule(name).rawValue,
                                    selection: Binding(
                                        get: { self.schema?.scalarRule(name) ?? .server },
                                        set: { rule in
                                            self.schema?.setScalarRule(rule, for: name)
                                            revision = UUID()
                                        }
                                    ), size: .compact,
                                    options: GraphQLScalarRule.allCases.map { ($0, $0.rawValue) }
                                ).frame(width: RillControlWidth.selector)
                            }
                            if let url = activeSchema.scalarSpecification(name) {
                                Text(String(url.prefix(512))).textSelection(.enabled).font(.caption)
                            }
                        }
                    }
                }.padding(RillSpacing.section)
            }
            .rillToolPanel()
            RillToolFooter {
                Spacer()
                Button("Done") { details = false }.keyboardShortcut(.cancelAction)
            }
        }.rillDialogFrame(.form, scrolling: true, onClose: { details = false })
    }
    private func binding<T>(_ key: WritableKeyPath<GraphQLConfiguration, T>) -> Binding<T> {
        Binding(
            get: { configuration[keyPath: key] },
            set: { value in
                var copy = configuration
                copy[keyPath: key] = value
                configuration = copy
            })
    }
    private func cancel() {
        generation = UUID()
        task?.cancel()
        task = nil
        loading = false
    }
    private func format(query: Bool) {
        formatting?.cancel()
        let snapshot = configuration
        let id = request.id
        formatting = Task {
            let worker = Task.detached {
                if query { return try GraphQL.formatted(snapshot.query) }
                return try JSONTextFormatter.pretty(snapshot.variables)
            }
            do {
                let result = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled, id == request.id, snapshot == configuration else {
                    return
                }
                if query {
                    configuration.query = result
                } else {
                    configuration.variables = result
                }
            } catch {
                if !Task.isCancelled && id == request.id && snapshot == configuration {
                    outcome = .problem(error.localizedDescription)
                }
            }
        }
    }
    private func validate() async {
        let snapshot = configuration
        let environment = store.environment
        let current = activeSchema
        outcome = .checking
        do {
            try await Task.sleep(for: .milliseconds(240))
            let worker = Task.detached {
                let values = VariableExpansion.previewValues(environment)
                var input = snapshot
                input.query = try VariableExpansion.resolve(input.query, values: values)
                input.variables = try VariableExpansion.resolve(input.variables, values: values)
                return try GraphQL.check(input, schema: current)
            }
            let issues = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            try Task.checkCancellation()
            outcome =
                issues.isEmpty
                ? .passed(withSchema: current != nil)
                : .problem(issues.map(\.localizedDescription).joined(separator: "\n"))
        } catch {
            if !Task.isCancelled {
                outcome = .problem(error.localizedDescription)
            }
        }
    }
    private func readSaved(rebind: Bool = false, refreshMismatch: Bool = false) {
        schemaTask?.cancel()
        schema = nil
        loadedFor = nil
        mismatch = false
        typeCount = 0
        revision = UUID()
        guard let snapshot = configuration.schemaSnapshot else {
            status = "No schema loaded"
            if refreshMismatch && automaticIntrospection {
                scheduleRefresh()
            }
            return
        }
        let identity = context
        let previous = configuration.schemaEndpoint
        let worker = Task.detached { () throws -> (String, GraphQLSchema?) in
            let tag = try identity.tag()
            guard rebind || previous == tag else { return (tag, nil) }
            return (tag, try GraphQLSchema(snapshot))
        }
        schemaTask = Task {
            do {
                let (tag, loaded) = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                if configuration.schemaSnapshot == snapshot && context == identity {
                    guard let schema = loaded else {
                        mismatch = true
                        status =
                            "Saved schema needs confirmation for the current endpoint and credentials."
                        if refreshMismatch && automaticIntrospection {
                            scheduleRefresh()
                        }
                        return
                    }
                    if rebind { configuration.schemaEndpoint = tag }
                    loadedFor = identity
                    self.schema = schema
                    revision = UUID()
                    typeCount = schema.typeCount
                    status = "\(typeCount) types · \(names.count) completion names (saved schema)"
                }
            } catch {
                if !Task.isCancelled { status = "Saved schema is invalid; reload explicitly" }
            }
        }
    }
    private func introspect(automatic: Bool) {
        guard request.graphql != nil else { return }
        let snapshot = request
        let identity = context
        let environment = store.environment
        let profiles = store.workspace.authProfiles ?? []
        let tls = store.workspace.tlsProfiles ?? []
        let secrets = NamedSecretResolver(catalog: store.workspace.namedSecrets ?? [])
        if automatic,
            tls.contains(where: { $0.id == snapshot.tlsProfileID && $0.mode == .insecure })
        {
            status = "Automatic introspection skipped for insecure TLS. Run it manually."
            return
        }
        cancel()
        let id = generation
        let revision = store.syncGeneration
        let useLegacy = legacy
        let owner = NSApp.keyWindow
        loading = true
        task = Task {
            defer {
                if generation == id {
                    loading = false
                    task = nil
                }
            }
            do {
                guard !Task.isCancelled, generation == id,
                    await confirmStreamTLS(snapshot, profiles: tls, in: owner),
                    !Task.isCancelled, generation == id, request.id == snapshot.id,
                    request.graphql != nil, identity == context, revision == store.syncGeneration,
                    useLegacy == legacy
                else { return }
                let data = try await GraphQL.introspect(
                    snapshot, environment: environment, profiles: profiles, secrets: secrets,
                    tlsProfiles: tls, legacy: useLegacy)
                try Task.checkCancellation()
                let key = try await Task.detached { try identity.tag() }.value
                guard generation == id, identity == context, request.id == snapshot.id,
                    request.graphql != nil, store.environment == environment,
                    (store.workspace.authProfiles ?? []) == profiles,
                    (store.workspace.tlsProfiles ?? []) == tls,
                    (store.workspace.namedSecrets ?? []) == secrets.catalog
                else { return }
                var result = configuration
                result.schemaEndpoint = key
                result.schemaSnapshot = data
                request.graphql = result
                status = "Schema loaded for offline use with this request"
            } catch {
                if generation == id && !Task.isCancelled { status = error.localizedDescription }
            }
        }
    }
    private func loadOffline() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        cancel()
        let id = generation
        let identity = context
        loading = true
        task = Task {
            defer {
                if generation == id {
                    loading = false
                    task = nil
                }
            }
            let worker = Task.detached {
                let data = try BoundedFileInput.read(url, limit: 8 * 1024 * 1024)
                _ = try GraphQLSchema(data)
                return data
            }
            do {
                let data = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                let key = try await Task.detached { try identity.tag() }.value
                if generation == id && identity == context {
                    var result = configuration
                    result.schemaSnapshot = data
                    result.schemaEndpoint = key
                    configuration = result
                }
            } catch {
                if generation == id && !Task.isCancelled { status = error.localizedDescription }
            }
        }
    }
}
@MainActor func confirmStreamTLS(
    _ request: RequestDraft, profiles: [TLSProfile], in owner: NSWindow?
) async -> Bool {
    guard let profile = profiles.first(where: { $0.id == request.tlsProfileID }),
        profile.mode == .insecure
    else { return true }
    return await confirmRillActionAsync(
        "Connect with insecure TLS?",
        message:
            "This profile skips certificate and hostname checks. Rill can’t confirm who will receive this connection.",
        action: "Connect with Insecure TLS", icon: "certificate", destructive: true,
        detail: "TLS profile · " + RunConsole.label(profile.name), in: owner)
}
