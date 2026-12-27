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
    private var configuration: GraphQLConfiguration { request.graphql ?? GraphQLConfiguration() }
    var body: some View {
        GeometryReader { viewport in
            RillScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    requestMode
                    if request.graphql != nil {
                        document(narrow: viewport.size.width < 540)
                        schemaTools
                    }
                }
                .padding(RillSpacing.section)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .topLeading)
            }
        }.rillControls(size: .compact)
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
                if configuration.introspectOnEndpointChange { scheduleRefresh() }
            }
            .onChange(of: configuration.introspectOnEndpointChange) { _, enabled in
                cancel()
                if enabled { scheduleRefresh() }
            }
            .onChange(of: request.graphql?.schemaSnapshot) { _, _ in readSaved() }
            .onChange(of: request.graphql?.schemaEndpoint) { _, _ in readSaved() }
    }

    private var requestMode: some View {
        VStack(alignment: .leading, spacing: RillSpacing.controls) {
            Toggle(
                "Use GraphQL JSON POST",
                isOn: Binding(
                    get: { request.graphql != nil },
                    set: { value in
                        if value {
                            request.graphql = request.inactiveGraphQL ?? GraphQLConfiguration()
                            request.inactiveGraphQL = nil
                            request.method = .POST
                        } else {
                            cancel()
                            request.inactiveGraphQL = request.graphql
                            request.graphql = nil
                            schema = nil
                            typeCount = 0
                        }
                    })
            ).font(.headline)
            Text(
                "GraphQL uses this request’s URL, headers, authentication and TLS settings. It supplies the JSON body and Content-Type until you turn it off. GraphQL errors appear separately from HTTP status."
            ).font(.callout).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).rillToolPanel()
    }
    @ViewBuilder private func document(narrow: Bool) -> some View {
        let layout =
            narrow ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        layout {
            TextField("Operation name (optional)", text: binding(\.operationName))
            HStack(spacing: RillSpacing.controls) {
                Button("Format query") { format(query: true) }
                Button("Format JSON") { format(query: false) }
                Button("Checks…") { details = true }.sheet(isPresented: $details) { checks }
            }.fixedSize(horizontal: true, vertical: false)
        }
        Text(diagnostics).font(.caption)
            .foregroundStyle(problem ? Color.orange : Color.secondary)
            .lineLimit(2).help(diagnostics).textSelection(.enabled)
            .task(
                id: Check(
                    revision: revision, query: Data(configuration.query.utf8),
                    variables: Data(configuration.variables.utf8),
                    operation: Data(configuration.operationName.utf8),
                    endpoint: Data(request.url.utf8), environment: store.environment)
            ) { await validate() }
        if narrow {
            VStack(alignment: .leading, spacing: RillSpacing.section) { editors }
        } else {
            HSplitView { editors }.frame(minHeight: 225, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var editors: some View {
        VStack(alignment: .leading) {
            Text("Query").font(.headline)
            CodeEditor(
                text: binding(\.query), contentType: "application/graphql",
                completions: [], baseURL: store.editorLinkBase,
                label: "GraphQL query editor",
                graphQLSchema: activeSchema)
        }.frame(minWidth: 220, minHeight: 205, maxHeight: .infinity)
        VStack(alignment: .leading) {
            Text("Variables (JSON object)").font(.headline)
            CodeEditor(
                text: binding(\.variables), contentType: "application/json",
                completions: [], baseURL: store.editorLinkBase,
                label: "GraphQL variables editor"
            )
        }.frame(minWidth: 220, minHeight: 205, maxHeight: .infinity)
    }

    private var schemaTools: some View {
        VStack(alignment: .leading, spacing: RillSpacing.controls) {
            HStack(spacing: RillSpacing.controls) {
                Button(loading ? "Loading…" : "Introspect endpoint") {
                    introspect(automatic: false)
                }.disabled(loading)
                Button("Load JSON…", systemImage: "folder") { loadOffline() }
                    .help("Load schema JSON offline").disabled(loading)
                if loading { Button("Cancel") { cancel() } }
            }
            Toggle(
                "Introspect on endpoint changes",
                isOn: binding(\.introspectOnEndpointChange))
            Text(
                "Automatic introspection can send credentials when the URL, environment, headers or auth change while this editor is visible. Imports disable this option. Use ⌃Space for suggestions and Checks for details."
            ).font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(status).font(.callout).fixedSize(horizontal: false, vertical: true)
                if !names.isEmpty {
                    Spacer()
                    TextField("Find schema name", text: $schemaSearch).frame(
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
                if generation == id && configuration.introspectOnEndpointChange {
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
        }.padding(RillSpacing.sheet).frame(width: 510, height: 390).rillToolControls()
    }
    private func binding<T>(_ key: WritableKeyPath<GraphQLConfiguration, T>) -> Binding<T> {
        Binding(
            get: { configuration[keyPath: key] },
            set: { value in
                var copy = configuration
                copy[keyPath: key] = value
                request.graphql = copy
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
                guard !Task.isCancelled, id == request.id, snapshot == request.graphql else {
                    return
                }
                if query {
                    request.graphql?.query = result
                } else {
                    request.graphql?.variables = result
                }
            } catch {
                if !Task.isCancelled && id == request.id && snapshot == request.graphql {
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
            if refreshMismatch && configuration.introspectOnEndpointChange {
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
                if request.graphql?.schemaSnapshot == snapshot && context == identity {
                    guard let schema = loaded else {
                        mismatch = true
                        status =
                            "Saved schema needs confirmation for the current endpoint and credentials."
                        if refreshMismatch && configuration.introspectOnEndpointChange {
                            scheduleRefresh()
                        }
                        return
                    }
                    if rebind { request.graphql?.schemaEndpoint = tag }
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
                status = "Schema loaded; save this request to retain it offline"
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
                if generation == id && request.graphql != nil && identity == context {
                    var result = configuration
                    result.schemaSnapshot = data
                    result.schemaEndpoint = key
                    request.graphql = result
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
    let alert = NSAlert()
    alert.messageText = "Connect with insecure TLS?"
    alert.informativeText =
        "The selected profile disables certificate and hostname verification for this connection."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Connect with Insecure TLS")
    return alert.runModal() == .alertSecondButtonReturn
}
