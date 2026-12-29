import RillCore
import SwiftUI

struct RunnerView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState<String> private var mode = "Collection"
    @ViewState<UUID?> private var collectionID: UUID?
    @ViewState<UUID?> private var requestID: UUID?
    @ViewState<Set<UUID>> private var environmentIDs = []
    @ViewState<RunConfiguration> private var configuration = RunConfiguration()
    @ViewState<LoadConfiguration> private var loadConfiguration = LoadConfiguration()
    @ViewState<Int> private var matrixConcurrency = 1
    @ViewState<RunReport?> private var report: RunReport?
    @ViewState<RunReproduction?> private var reproduction: RunReproduction?
    @ViewState<MatrixReport?> private var matrix: MatrixReport?
    @ViewState<LoadReport?> private var load: LoadReport?
    @ViewState<LoadObservation?> private var previousLoad: LoadObservation?
    @ViewState<String?> private var loadComparison: String?
    @ViewState<Bool> private var running = false
    @ViewState<Int> private var completed = 0
    @ViewState<String?> private var error: String?
    @ViewState<Task<Void, Never>?> private var task: Task<Void, Never>?
    @ViewState<UUID> private var generation = UUID()
    // Keep the last report available when returning to its targets, without showing
    // or exporting another mode's results as if they belonged to this selection.
    private enum Target: Equatable {
        case collection(UUID?), matrix(UUID?, Set<UUID>), load(UUID?, UUID?)
    }
    @ViewState private var lastTarget: Target?
    private var target: Target {
        switch mode {
        case "Load test": .load(collectionID, requestID)
        case "Environment matrix": .matrix(collectionID, environmentIDs)
        default: .collection(collectionID)
        }
    }
    private var hasResults: Bool {
        lastTarget == target && (report != nil || matrix != nil || load != nil)
    }
    private var requests: [RequestDraft] {
        store.workspace.requests.filter { collectionID == nil || $0.collectionID == collectionID }
    }
    private var targets: some View {
        HStack(spacing: RillSpacing.section) {
            HStack {
                Text("Collection").font(.callout.weight(.medium)).fixedSize()
                RillSelect(
                    title: "Collection",
                    value: store.workspace.collections.first { $0.id == collectionID }?.name
                        ?? "All requests",
                    selection: $collectionID,
                    options: [(nil, "All requests")]
                        + store.workspace.collections.map { (Optional($0.id), $0.name) }
                )
            }
            if mode == "Load test" {
                HStack {
                    Text("Request").font(.callout.weight(.medium)).fixedSize()
                    RillSelect(
                        title: "Request",
                        value: requests.first { $0.id == requestID }?.name ?? "Choose request",
                        selection: $requestID,
                        options: [(nil, "Choose request")]
                            + requests.map { (Optional($0.id), $0.name) }
                    )
                }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                RillToolHeading(
                    title: "Run and compare",
                    subtitle:
                        "Runs send real requests using a snapshot of the current workspace.",
                    icon: "play.rectangle")
                Spacer()
                Button("Done") {
                    task?.cancel()
                    dismiss()
                }.keyboardShortcut(.cancelAction)
            }
            RillTabs(titles: ["Collection", "Environment matrix", "Load test"], selection: $mode)
                .disabled(running)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: RillSpacing.controls) {
                    targets.disabled(running)
                    if running {
                        Button("Cancel", systemImage: "stop.fill") { task?.cancel() }
                    } else {
                        Button("Run selected targets", systemImage: "play.fill") { start() }
                            .buttonStyle(RillButtonStyle(emphasis: .primary))
                            .disabled(requests.isEmpty)
                    }
                }
                Divider()
                options.disabled(running)
                Text("Variables stay local to the run. Cancel or close this window to stop it.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(RillSpacing.section).rillToolPanel()
            HStack {
                Label("Results", systemImage: "list.bullet.rectangle")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if hasResults {
                    RillMenu("Export results") {
                        if report != nil || matrix != nil {
                            ForEach(RunReportFormat.allCases, id: \.self) { format in
                                Button("Redacted " + format.rawValue) { export(format) }
                            }
                        }
                        if load != nil { Button("Load metrics") { exportLoad() } }
                    }.rillMenu(size: .compact)
                }
            }.frame(minHeight: RillControlSize.compact.height)
            resultPanel.frame(maxWidth: .infinity, maxHeight: .infinity).rillToolPanel()
        }.padding(RillSpacing.sheet).rillSheetFrame(width: 980, height: 720).rillToolControls()
            .onAppear {
                collectionID = store.focusedCollectionID
                environmentIDs = Set(store.workspace.selectedEnvironmentID.map { [$0] } ?? [])
            }
            .onChange(of: collectionID) {
                if !requests.contains(where: { $0.id == requestID }) { requestID = nil }
            }
            .onChange(of: target) { error = nil }
            .onDisappear {
                generation = UUID()
                task?.cancel()
            }
    }

    @ViewBuilder private var options: some View {
        if mode == "Load test" {
            HStack(spacing: RillSpacing.section) {
                number("Requests", $loadConfiguration.count)
                number("Concurrency", $loadConfiguration.concurrency)
                number("Ramp (ms)", $loadConfiguration.rampMilliseconds)
            }
            Text(
                "1–10,000 requests · 1–64 concurrent · ramp up to 60,000 ms. Each request starts with isolated variables. No implicit retries."
            ).font(.caption).foregroundStyle(.secondary)
        } else {
            HStack(spacing: RillSpacing.section) {
                number("Iterations", $configuration.iterations)
                number("Delay (ms)", $configuration.delayMilliseconds)
                number("Retries", $configuration.retries)
                number("Retry delay (ms)", $configuration.retryDelayMilliseconds)
                number("Execution limit", $configuration.executionLimit)
            }
            HStack(spacing: RillSpacing.sheet) {
                Toggle("Stop on failure", isOn: $configuration.stopOnFailure)
                Toggle(
                    "Use run-local cookies",
                    isOn: Binding(
                        get: { configuration.cookieSession ?? false },
                        set: { configuration.cookieSession = $0 })
                )
                .help(
                    "Share a private cookie jar across requests and iterations in each run or environment."
                )
                if mode == "Environment matrix" {
                    Spacer()
                    RillStepper(
                        title: "Concurrent environments", value: $matrixConcurrency,
                        range: 1...4
                    ).fixedSize()
                }
            }
            if mode == "Environment matrix" {
                environmentChoices
            }
        }
    }

    @ViewBuilder private var environmentChoices: some View {
        if store.workspace.environments.isEmpty {
            Text("Create an environment in Workspace tools to run a comparison.")
                .font(.callout).foregroundStyle(.secondary)
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: RillSpacing.section) {
                    ForEach(store.workspace.environments) { environment in
                        Toggle(
                            environment.name,
                            isOn: Binding(
                                get: { environmentIDs.contains(environment.id) },
                                set: {
                                    if $0 {
                                        environmentIDs.insert(environment.id)
                                    } else {
                                        environmentIDs.remove(environment.id)
                                    }
                                }))
                    }
                }
            }.frame(height: 30)
            Text(
                "Choose 1–16 environments. Each resolves its own parent values. Dynamic data can change body fingerprints."
            ).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var resultPanel: some View {
        if running {
            VStack(spacing: RillSpacing.controls) {
                ProgressView().controlSize(.small)
                Text(mode == "Collection" ? "\(completed) completed attempts" : "Running…")
            }
        } else if !hasResults, error == nil, mode == "Collection",
            let previous = store.lastRunEvidence
        {
            RillScrollView {
                LazyVStack(alignment: .leading, spacing: RillSpacing.controls) {
                    Text("Previous collection run · session only").font(.headline)
                    Text("These results belong to the earlier selection. New targets have not run.")
                        .foregroundStyle(.secondary).font(.caption)
                    ForEach(previous.attempts) { attempt in
                        Text(
                            "Request \(attempt.requestID.uuidString.prefix(8)) · iteration \(attempt.iteration), attempt \(attempt.attempt)"
                        )
                        .font(.caption.monospaced())
                        RunFindingView(finding: attempt.finding, evidence: attempt)
                    }
                    if previous.omittedAttempts > 0 {
                        Text("\(previous.omittedAttempts) outcomes exceeded the trace limit.")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(RillSpacing.section)
            }
        } else if !hasResults && error == nil {
            RillToolEmpty(
                title: "No run results",
                detail: requests.isEmpty
                    ? "Add a request or choose another collection."
                    : "Select your targets and run them to see results.",
                icon: "checklist")
        } else {
            RillScrollView {
                LazyVStack(alignment: .leading, spacing: RillSpacing.controls) {
                    if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                    if hasResults, let report { results(report) }
                    if hasResults, let matrix {
                        Text(matrix.passed ? "Matrix passed" : "Matrix unsuccessful").font(
                            .headline)
                        ForEach(matrix.runs, id: \.environmentID) { run in
                            Text("Environment \(run.environmentID.uuidString)").font(.headline)
                            results(run.report)
                        }
                        ForEach(matrix.comparisons, id: \.requestID) { comparison in
                            if !comparison.comparable {
                                Text(
                                    "\(comparison.requestID.uuidString.prefix(8)) · No matched response pair across environments and visits."
                                )
                                .font(.caption)
                            } else {
                                Text(
                                    "\(String(comparison.requestID.uuidString.prefix(8))): states \(comparison.statesDiffer ? "differ" : "match"), checks \(comparison.checksDiffer ? "differ" : "match"), body fingerprints \(comparison.bodiesDiffer ? "differ (possibly dynamic values)" : "match"), not run: \(comparison.includesNotRun ? "yes" : "no")"
                                ).font(.caption)
                            }
                        }
                    }
                    if hasResults, let load {
                        if let loadComparison { Text(loadComparison).font(.callout) }
                        Text(load.passed ? "Load run passed" : "Load run unsuccessful").font(
                            .headline)
                        Text(
                            "Success: \(load.successes) · Failure: \(load.failures) · Cancelled/not run: \(load.cancelled ? "yes" : "no") · \(load.throughput, specifier: "%.2f") requests/sec"
                        )
                        Text(
                            "Seconds: min \(metric(load.minimum)), p50 \(metric(load.percentile(0.5))), p95 \(metric(load.percentile(0.95))), p99 \(metric(load.percentile(0.99))), max \(metric(load.maximum))"
                        )
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(RillSpacing.section)
            }.id(error)
        }
    }
    private func number(_ label: String, _ binding: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.callout.weight(.medium))
            TextField(label, value: binding, format: .number).monospacedDigit()
                .accessibilityLabel(label)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func metric(_ value: Double?) -> String {
        value.map { String(format: "%.4f", $0) } ?? "—"
    }
    @ViewBuilder private func results(_ report: RunReport) -> some View {
        Text(
            "\(report.passed ? "Passed" : "Unsuccessful") · \(report.outcomes.count) outcomes · \(report.duration, specifier: "%.3f") s · Cancelled: \(report.cancelled ? "yes" : "no") · Budget exhausted: \(report.exhausted ? "yes" : "no")"
        ).font(.headline)
        ForEach(report.outcomes) { outcome in
            Text(
                "\(String(outcome.requestID.uuidString.prefix(8))) · iteration \(outcome.iteration), attempt \(outcome.attempt) · \(outcome.state.rawValue) · HTTP \(outcome.status.map(String.init) ?? "—") · \(outcome.duration, specifier: "%.3f") s\(outcome.bodyOmitted ? " · body omitted" : "")"
            ).font(.system(.caption, design: .monospaced))
            if outcome.state == .failed || outcome.state == .cancelled {
                RunFindingView(finding: outcome.finding, evidence: outcome.evidence)
            }
        }
    }
    private func start() {
        let snapshot = store.workspace
        let revision = store.syncGeneration
        let selectedRequests = requests
        let selectedMode = mode
        let config = configuration
        let loadConfig = loadConfiguration
        let ids = environmentIDs
        let parallel = matrixConcurrency
        let targetID = requestID
        if selectedMode == "Load test" && !selectedRequests.contains(where: { $0.id == targetID }) {
            error = "Choose one request."
            return
        }
        let insecure = (snapshot.tlsProfiles ?? []).contains(where: { profile in
            profile.mode == .insecure && selectedRequests.contains { $0.tlsProfileID == profile.id }
        })
        if insecure {
            guard
                confirmRillAction(
                    "Run with insecure TLS?",
                    message:
                        "Selected targets include a profile that disables certificate and hostname verification.",
                    action: "Run with Insecure TLS", icon: "exclamationmark.shield",
                    destructive: true)
            else { return }
        }
        task?.cancel()
        generation = UUID()
        let id = generation
        lastTarget = target
        reproduction = RunReproduction(
            target: .collection(collectionID), configuration: config,
            environmentID: snapshot.selectedEnvironmentID, savedRequests: snapshot.requests)
        reproduction?.reviewTLS = insecure
        report = nil
        matrix = nil
        load = nil
        error = nil
        completed = 0
        running = true
        task = Task {
            defer {
                if generation == id {
                    running = false
                    task = nil
                }
            }
            do {
                let environment = try snapshot.selectedEnvironmentID.map {
                    try EnvironmentResolver.resolve($0, in: snapshot.environments)
                }
                let profiles = snapshot.authProfiles ?? []
                let secrets = NamedSecretResolver(catalog: snapshot.namedSecrets ?? [])
                let tls = snapshot.tlsProfiles ?? []
                if selectedMode == "Environment matrix" {
                    let environments = try snapshot.environments.filter { ids.contains($0.id) }.map
                    { try EnvironmentResolver.resolve($0.id, in: snapshot.environments) }
                    let result = try await MatrixRunner.run(
                        requests: selectedRequests, environments: environments,
                        concurrency: parallel, configuration: config, profiles: profiles,
                        secrets: secrets, tlsProfiles: tls,
                        definitions: snapshot.apiDefinitions ?? [])
                    if generation == id { matrix = result }
                } else if selectedMode == "Load test",
                    let request = selectedRequests.first(where: { $0.id == targetID })
                {
                    let result = try await LoadRunner.run(
                        request: request, environment: environment, configuration: loadConfig,
                        profiles: profiles, secrets: secrets, tlsProfiles: tls,
                        definitions: snapshot.apiDefinitions ?? [])
                    let observation = await Task.detached {
                        LoadObservation(
                            result, request: request, revision: revision,
                            environmentID: snapshot.selectedEnvironmentID, configuration: loadConfig
                        )
                    }.value
                    if generation == id {
                        load = result
                        loadComparison = previousLoad.map { observation.comparison(with: $0) }
                        previousLoad = observation
                    }
                } else {
                    let result = try await RunEvidence.recording {
                        try await CollectionRunner.run(
                            requests: selectedRequests, environment: environment,
                            configuration: config,
                            profiles: profiles, secrets: secrets, tlsProfiles: tls,
                            definitions: snapshot.apiDefinitions ?? [],
                            progress: { progress in
                                await MainActor.run {
                                    if generation == id { completed = progress.completed }
                                }
                            })
                    }
                    if generation == id {
                        report = result
                        if store.syncGeneration == revision {
                            store.lastRunEvidence = result.evidence
                        }
                    }
                }
            } catch { if generation == id { self.error = error.localizedDescription } }
        }
    }
    private func export(_ format: RunReportFormat) {
        do {
            let reports = report.map { [$0] } ?? matrix?.runs.map(\.report) ?? []
            var files: [String: Data] = [:]
            for (index, report) in reports.enumerated() {
                var instructions = reproduction
                if let matrix { instructions?.environmentID = matrix.runs[index].environmentID }
                for (name, data) in try RunReportExporter.files(
                    report, format: format, reproduction: instructions)
                {
                    files[reports.count == 1 ? name : "environment-\(index + 1)-" + name] = data
                }
            }
            guard !files.isEmpty, files.values.reduce(0, { $0 + $1.count }) <= 32 * 1024 * 1024
            else { throw WorkflowError.limit }
            if files.count == 1, let file = files.first {
                let panel = NSSavePanel()
                panel.nameFieldStringValue = file.key
                if panel.runModal() == .OK, let url = panel.url {
                    try RunReportExporter.write(file.value, to: url)
                }
            } else {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.prompt = "Export here"
                guard panel.runModal() == .OK, let parent = panel.url else { return }
                let stage = parent.appendingPathComponent(".rill-report-" + UUID().uuidString)
                try FileManager.default.createDirectory(
                    at: stage, withIntermediateDirectories: false,
                    attributes: [.posixPermissions: 0o700])
                defer { try? FileManager.default.removeItem(at: stage) }
                for (name, data) in files {
                    try RunReportExporter.write(data, to: stage.appendingPathComponent(name))
                }
                try FileManager.default.moveItem(
                    at: stage, to: parent.appendingPathComponent("Rill-report-" + UUID().uuidString)
                )
            }
        } catch { self.error = error.localizedDescription }
    }
    private func exportLoad() {
        guard let load else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(load)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "rill-load.json"
            if panel.runModal() == .OK, let url = panel.url {
                try RunReportExporter.write(data, to: url)
            }
        } catch { self.error = error.localizedDescription }
    }
}
