import RillCore
import SwiftUI
import UniformTypeIdentifiers

struct GraphQLComposer: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var request: RequestDraft
    @ViewState<GraphQLSchema?> private var schema = nil
    @ViewState private var revision = UUID()
    @ViewState private var diagnostics = ""
    @ViewState private var problem = false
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
            .sheet(isPresented: $details) { checks }
            .sheet(isPresented: $showingSchema) { schemaSheet }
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
            ).toggleStyle(.switch).labelsHidden().help("Use GraphQL JSON POST")
            let post = Text("POST").foregroundStyle(methodColor(.POST))
            ViewThatFits(in: .horizontal) {
                Text("Use GraphQL JSON \(post)").fixedSize()
                post.fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }.font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button {
                details = true
            } label: {
                ViewThatFits(in: .horizontal) {
                    Label("Checks", systemImage: "checklist").fixedSize()
                    Image(systemName: "checklist")
                }
            }.buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compact))
                .accessibilityLabel("GraphQL checks").help("GraphQL checks")
            Button("Schema", systemImage: "cylinder.split.1x2") { showingSchema = true }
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
                if request.graphql != nil || problem {
                    Text(diagnostics).font(.caption)
                        .foregroundStyle(problem ? Color.orange : Color.secondary)
                        .lineLimit(2).help(diagnostics).textSelection(.enabled)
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
            HStack {
                RillToolHeading(
                    title: "GraphQL schema",
                    subtitle: "Load a schema for field checks and suggestions.",
                    icon: "cylinder.split.1x2")
                Spacer()
                Button("Done") { showingSchema = false }.keyboardShortcut(.cancelAction)
            }
            RillScrollView { schemaTools }
        }.rillDialogFrame(.form, scrolling: true)
    }

    private var schemaTools: some View {
        VStack(alignment: .leading, spacing: RillSpacing.controls) {
            HStack(spacing: RillSpacing.controls) {
                Button(loading ? "Loading…" : "Introspect endpoint") {
                    introspect(automatic: false)
                }.disabled(loading || request.graphql == nil)
                Button("Load JSON…", systemImage: "folder") { loadOffline() }
                    .help("Load schema JSON offline").disabled(loading)
                if loading { Button("Cancel") { cancel() } }
            }
            Toggle(
                "Introspect on endpoint changes",
                isOn: binding(\.introspectOnEndpointChange)
            )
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
    private var checks: some View {
        VStack(alignment: .leading, spacing: RillSpacing.section) {
            HStack {
                RillToolHeading(
                    title: "Local query checks", subtitle: "Review diagnostics and scalar rules.",
                    icon: "checkmark.seal")
                Spacer()
                Button("Done") { details = false }.keyboardShortcut(.cancelAction)
            }
            RillScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    Text(diagnostics).textSelection(.enabled).frame(
                        maxWidth: .infinity, alignment: .leading)
                    Divider()
                    Toggle("Use legacy introspection", isOn: $legacy)
                    Text(
                        "Omits scalar URLs, OneOf and directive repeatability on the next schema request."
                    ).font(.caption)
                    if let activeSchema, !activeSchema.customScalars.isEmpty {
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
        }.rillDialogFrame(.form, scrolling: true)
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
                    problem = true
                    diagnostics = error.localizedDescription
                }
            }
        }
    }
    private func validate() async {
        let snapshot = configuration
        let environment = store.environment
        let current = activeSchema
        diagnostics = "Checking…"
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
            problem = !issues.isEmpty
            diagnostics =
                issues.isEmpty
                ? (current == nil
                    ? "Syntax checked · Load a schema to check field types"
                    : "No local query or schema issues found")
                : issues.map(\.localizedDescription).joined(separator: "\n")
        } catch {
            if !Task.isCancelled {
                problem = true
                diagnostics = error.localizedDescription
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
        if let profile = tls.first(where: { $0.id == snapshot.tlsProfileID }),
            profile.mode == .insecure
        {
            if automatic {
                status = "Automatic introspection skipped for insecure TLS; run manually"
                return
            }
            guard confirmStreamTLS(snapshot, profiles: tls) else { return }
        }
        cancel()
        let id = generation
        loading = true
        task = Task {
            defer {
                if generation == id {
                    loading = false
                    task = nil
                }
            }
            do {
                let data = try await GraphQL.introspect(
                    snapshot, environment: environment, profiles: profiles, secrets: secrets,
                    tlsProfiles: tls, legacy: legacy)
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
@MainActor func confirmStreamTLS(_ request: RequestDraft, profiles: [TLSProfile]) -> Bool {
    guard let profile = profiles.first(where: { $0.id == request.tlsProfileID }),
        profile.mode == .insecure
    else { return true }
    return confirmRillAction(
        "Connect with insecure TLS?",
        message:
            "The selected profile disables certificate and hostname verification for this connection.",
        action: "Connect with Insecure TLS", icon: "exclamationmark.shield", destructive: true)
}
