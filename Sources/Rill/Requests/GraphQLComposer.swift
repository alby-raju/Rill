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
    private var names: [String] { schema?.names ?? [] }
    private var activeSchema: GraphQLSchema? {
        if let endpoint = configuration.schemaEndpoint, endpoint != request.url { return nil }
        return schema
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
        VStack(alignment: .leading, spacing: 10) {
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
                    }))
            Text(
                "Uses the endpoint and auth/header/TLS settings above. GraphQL owns the outgoing JSON body and Content-Type while enabled. Server GraphQL errors appear separately from HTTP status. Raw body settings remain available when disabled."
            ).font(.caption).foregroundStyle(.secondary)
            if request.graphql != nil {
                HStack {
                    TextField("Operation name (optional)", text: binding(\.operationName))
                    Button("Format query") { format(query: true) }
                    Button("Format JSON") { format(query: false) }
                    Button("Checks…") { details.toggle() }.popover(isPresented: $details) { checks }
                }.controlSize(.small)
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
                HSplitView {
                    VStack(alignment: .leading) {
                        Text("Query")
                        CodeEditor(
                            text: binding(\.query), contentType: "application/graphql",
                            completions: [], baseURL: request.url, label: "GraphQL query editor",
                            graphQLSchema: activeSchema)
                    }
                    VStack(alignment: .leading) {
                        Text("Variables (JSON object)")
                        CodeEditor(
                            text: binding(\.variables), contentType: "application/json",
                            completions: [], baseURL: request.url, label: "GraphQL variables editor"
                        )
                    }
                }
                HStack {
                    Button(loading ? "Loading…" : "Introspect endpoint") {
                        introspect(automatic: false)
                    }.disabled(loading)
                    Button("Load schema JSON offline…") { loadOffline() }.disabled(loading)
                    if loading { Button("Cancel") { cancel() } }
                    Toggle(
                        "Introspect on endpoint changes",
                        isOn: binding(\.introspectOnEndpointChange))
                }.font(.caption)
                Text(
                    "Opt-in automatic introspection may send the selected auth to each edited endpoint. It runs only while this editor is visible; imports disable it. Failed/disabled introspection never retries automatically. Suggestions use the cursor’s schema type (⌃Space). Local checks cover operations, fields, inputs and variables. Use Checks for details, custom scalar rules and older servers."
                ).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text(status).font(.caption)
                    Spacer()
                    TextField("Find schema name", text: $schemaSearch).frame(
                        width: RillControlWidth.search)
                }
                ScrollView(.horizontal) {
                    Text(
                        names.filter {
                            schemaSearch.isEmpty
                                || $0.localizedCaseInsensitiveContains(schemaSearch)
                        }.prefix(100).joined(separator: " · ")
                    ).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }.frame(height: 35)
                if configuration.schemaEndpoint != nil
                    && configuration.schemaEndpoint != request.url
                {
                    Text(
                        "The saved schema is from another endpoint; reload explicitly or enable endpoint-change introspection."
                    ).font(.caption).foregroundStyle(.orange)
                }
            }
        }.padding(18)
            .onAppear { readSaved() }
            .onDisappear {
                cancel()
                formatting?.cancel()
                schemaTask?.cancel()
                schemaTask = nil
            }
            .onChange(of: request.url) { _, _ in
                guard configuration.introspectOnEndpointChange else { return }
                cancel()
                let id = generation
                task = Task {
                    do {
                        try await Task.sleep(for: .milliseconds(600))
                        if generation == id { introspect(automatic: true) }
                    } catch {}
                }
            }
            .onChange(of: request.graphql?.schemaSnapshot) { _, _ in readSaved() }
    }
    private var checks: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Local query checks").font(.headline)
            ScrollView {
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
                            Picker(
                                name,
                                selection: Binding(
                                    get: { self.schema?.scalarRule(name) ?? .server },
                                    set: { rule in
                                        self.schema?.setScalarRule(rule, for: name)
                                        revision = UUID()
                                    }
                                )
                            ) {
                                ForEach(GraphQLScalarRule.allCases, id: \.self) { rule in
                                    Text(rule.rawValue).tag(rule)
                                }
                            }
                            if let url = activeSchema.scalarSpecification(name) {
                                Text(String(url.prefix(512))).textSelection(.enabled).font(.caption)
                            }
                        }
                    }
                }
            }
            Button("Done") { details = false }
        }.padding().frame(width: 440, height: 350)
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
    private func readSaved() {
        schemaTask?.cancel()
        schema = nil
        revision = UUID()
        guard let snapshot = configuration.schemaSnapshot else {
            status = "No schema loaded"
            typeCount = 0
            return
        }
        let worker = Task.detached { try GraphQLSchema(snapshot) }
        schemaTask = Task {
            do {
                let schema = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                if request.graphql?.schemaSnapshot == snapshot {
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
                guard generation == id, request == snapshot, store.environment == environment,
                    (store.workspace.authProfiles ?? []) == profiles,
                    (store.workspace.tlsProfiles ?? []) == tls,
                    (store.workspace.namedSecrets ?? []) == secrets.catalog
                else { return }
                request.graphql?.schemaEndpoint = snapshot.url
                request.graphql?.schemaSnapshot = data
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
                if generation == id && request.graphql != nil {
                    request.graphql?.schemaSnapshot = data
                    request.graphql?.schemaEndpoint = request.url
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
