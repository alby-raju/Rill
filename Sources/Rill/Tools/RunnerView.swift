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
    @ViewState private var activity: RunnerActivity?
    @ViewState<String?> private var error: String?
    @ViewState<Task<Void, Never>?> private var task: Task<Void, Never>?
    @ViewState<UUID> private var generation = UUID()
    // Keep the last report available when returning to its targets, without showing
    // or exporting another mode's results as if they belonged to this selection.
    private enum Target: Equatable {
        case collection(UUID?, UUID?, RunConfiguration)
        case matrix(UUID?, Set<UUID>, Int, RunConfiguration)
        case load(UUID?, UUID?, UUID?, Int, Int, Int)
    }
    @ViewState private var lastTarget: Target?
    @ViewState private var runNames: [UUID: String] = [:]
    @ViewState private var environmentNames: [UUID: String] = [:]
    private var target: Target {
        switch mode {
        case "Load test":
            .load(
                collectionID, requestID, store.workspace.selectedEnvironmentID,
                loadConfiguration.count, loadConfiguration.concurrency,
                loadConfiguration.rampMilliseconds)
        case "Environment matrix":
            .matrix(collectionID, environmentIDs, matrixConcurrency, configuration)
        default: .collection(collectionID, store.workspace.selectedEnvironmentID, configuration)
        }
    }
    private var hasResults: Bool {
        lastTarget == target && (report != nil || matrix != nil || load != nil)
    }
    private var previousRun: RunnerSession? {
        guard !running, !hasResults, error == nil, mode == "Collection" else { return nil }
        return store.lastCollectionRun
    }
    private var requests: [RequestDraft] {
        store.workspace.requests.filter { collectionID == nil || $0.collectionID == collectionID }
    }
    private var runAction: String {
        switch mode {
        case "Environment matrix": "Run matrix"
        case "Load test": "Run load test"
        default: "Run collection"
        }
    }
    private var guide: RillGuide {
        switch mode {
        case "Environment matrix": .matrixRun
        case "Load test": .loadTest
        default: .collectionRun
        }
    }

    private var setupIssue: String? {
        if requests.isEmpty { return "Add a request or choose another collection." }
        if mode == "Load test" {
            guard requests.contains(where: { $0.id == requestID }) else {
                return "Choose a request to run the load test."
            }
            do { try loadConfiguration.validate() } catch {
                return "Use 1–10,000 requests, 1–64 concurrent requests and a ramp of 0–60,000 ms."
            }
        } else {
            if mode == "Environment matrix" {
                guard !environmentIDs.isEmpty else {
                    return store.workspace.environments.isEmpty
                        ? "Open Environments to create your first environment."
                        : "Select at least one environment to run the matrix."
                }
                guard environmentIDs.isSubset(of: Set(store.workspace.environments.map(\.id)))
                else {
                    return "An environment was removed. Review the selected environments."
                }
            }
            do { try configuration.validate() } catch {
                return
                    "Use 1–10,000 iterations and executions, 0–5 retries and delays of 0–60,000 ms."
            }
        }
        return nil
    }

    private var targetSummary: String {
        let count = mode == "Load test" ? loadConfiguration.count : requests.count
        let volume = count == 1 ? "1 request" : "\(count) requests"
        if mode == "Environment matrix" {
            return
                "\(volume) · \(environmentIDs.count) of \(store.workspace.environments.count) environments selected"
        }
        let selected = store.workspace.environments.first {
            $0.id == store.workspace.selectedEnvironmentID
        }
        let context = selected.map { RunConsole.label($0.name) } ?? "No environment"
        return "\(volume) · \(context)"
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
                    icon: "play.rectangle", artwork: .runner, guide: guide)
                Spacer()
                RillDialogCloseButton {
                    task?.cancel()
                    dismiss()
                }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: RillSpacing.controls) {
                RillTabs(
                    titles: ["Collection", "Environment matrix", "Load test"], selection: $mode
                )
                .disabled(running).fixedSize(horizontal: true, vertical: false)
                Spacer()
                RillToolStatus(title: targetSummary, active: running).lineLimit(1).help(
                    targetSummary)
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: RillSpacing.controls) {
                    targets.disabled(running)
                    if running {
                        Button {
                            task?.cancel()
                        } label: {
                            // Keep the selectors in place while Cancel replaces Run.
                            ZStack {
                                Label(runAction, systemImage: "play.fill").hidden()
                                Label("Cancel", systemImage: "stop.fill")
                            }
                        }
                        .accessibilityLabel("Cancel")
                        .rillControlProbe("runner.cancel")
                    } else {
                        Button(runAction, systemImage: "play.fill") { start() }
                            .buttonStyle(RillButtonStyle(emphasis: .primary))
                            .disabled(setupIssue != nil)
                            .rillControlProbe("runner.run")
                    }
                }
                Divider()
                options.disabled(running)
                if let issue = setupIssue {
                    Label(issue, systemImage: "info.circle").font(.callout).foregroundStyle(
                        RillPalette.info)
                } else {
                    HStack {
                        Label(
                            "Variables stay local to this run. Cancel or close the window to stop it.",
                            systemImage: "lock"
                        )
                        Spacer()
                        ExplanationShortcut(article: "runner")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(RillSpacing.section).rillToolPanel()
            HStack {
                Label("Results", systemImage: "list.bullet.rectangle")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                if let previous = previousRun {
                    Label(
                        "Previous run · \(previous.started.formatted(date: .omitted, time: .shortened)) · Session only",
                        systemImage: "clock.arrow.circlepath"
                    )
                    .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    .rillControlProbe("runner.previous")
                }
                Spacer()
                if previousRun != nil {
                    Text("Run again to test the current settings.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if hasResults && !running {
                    RillMenu("Export results") {
                        if report != nil || matrix != nil {
                            ForEach(RunReportFormat.allCases, id: \.self) { format in
                                Button("Redacted " + format.rawValue) { export(format) }
                            }
                        }
                        if load != nil { Button("Load metrics") { exportLoad() } }
                    }.rillMenu(size: .compact).rillControlProbe("runner.export")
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
            .onChange(of: store.workspace.environments.map(\.id)) { _, ids in
                environmentIDs.formIntersection(ids)
            }
            .onDisappear {
                generation = UUID()
                task?.cancel()
            }
    }

    @ViewBuilder private var options: some View {
        if mode == "Load test" {
            HStack(spacing: RillSpacing.section) {
                RunnerNumber(
                    "Requests", value: $loadConfiguration.count, range: 1...10_000,
                    icon: "paperplane", hint: "How many times to send the selected request.")
                RunnerNumber(
                    "Concurrency", value: $loadConfiguration.concurrency, range: 1...64,
                    icon: "square.stack.3d.up", hint: "Maximum requests running at once.")
                RunnerNumber(
                    "Ramp", value: $loadConfiguration.rampMilliseconds, range: 0...60_000,
                    step: 100, unit: "ms", icon: "chart.line.uptrend.xyaxis",
                    hint: "Spread request starts over this interval. Capacity can delay starts.")
            }
            Text(
                "1–10,000 requests · 1–64 concurrent · ramp up to 60,000 ms. Each request starts with isolated variables. No implicit retries."
            ).font(.caption).foregroundStyle(.secondary)
        } else {
            HStack(spacing: RillSpacing.section) {
                RunnerNumber(
                    "Iterations", value: $configuration.iterations, range: 1...10_000,
                    icon: "repeat", hint: "How many times to run the collection.")
                RunnerNumber(
                    "Delay", value: $configuration.delayMilliseconds, range: 0...60_000,
                    step: 100, unit: "ms", icon: "timer",
                    hint: "Pause between requests, including between iterations.")
                RunnerNumber(
                    "Retries", value: $configuration.retries, range: 0...5,
                    icon: "arrow.clockwise", hint: "Extra attempts for a failed request.")
                RunnerNumber(
                    "Retry delay", value: $configuration.retryDelayMilliseconds, range: 0...60_000,
                    step: 100, unit: "ms", icon: "clock.arrow.circlepath",
                    hint: "Pause before repeating a failed request.")
                RunnerNumber(
                    "Execution limit", value: $configuration.executionLimit, range: 1...10_000,
                    step: 100, icon: "gauge.with.dots.needle.67percent",
                    hint: "Maximum attempts per environment, including retries and loops.")
            }
            HStack(spacing: RillSpacing.sheet) {
                Toggle("Stop on failure", isOn: $configuration.stopOnFailure)
                    .rillExplain("Stop on failure")
                Toggle(
                    "Use run-local cookies",
                    isOn: Binding(
                        get: { configuration.cookieSession ?? false },
                        set: { configuration.cookieSession = $0 })
                )
                .rillExplain("Use run-local cookies")
                #if DEBUG
                    .background {
                        if RillPreview.checkingTools {
                            ControlProbe(
                                name: "runner.cookies",
                                selected: configuration.cookieSession == true)
                        }
                    }
                #endif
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
        if !store.workspace.environments.isEmpty {
            HStack(spacing: RillSpacing.section) {
                Text("Environments").font(.callout.weight(.medium))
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
                                    })
                            )
                            .lineLimit(1).help(environment.name)
                            .rillControlProbe("runner.environment." + environment.name)
                            .disabled(
                                environmentIDs.count >= 16
                                    && !environmentIDs.contains(environment.id))
                        }
                    }
                }.frame(height: 30)
            }
            Text(
                "Each of up to 16 environments resolves its own parent values. Dynamic data can change body fingerprints."
            ).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var resultPanel: some View {
        if let activity {
            RunnerActivityView(activity: activity)
                .rillControlProbe("runner.activity")
        } else if running {
            Label("Waiting for TLS approval", systemImage: "certificate")
                .foregroundStyle(.secondary)
        } else if let previous = previousRun {
            // Resolve display labels only while this is still the recorded workspace.
            let names =
                previous.revision == store.syncGeneration
                ? Dictionary(
                    store.workspace.requests.map { ($0.id, RunConsole.label($0.name)) },
                    uniquingKeysWith: { first, _ in first }) : [:]
            RunnerResults(source: .session(previous), names: names)
        } else if !hasResults && error == nil {
            RillToolEmpty(
                title: "No run results",
                detail: setupIssue == nil
                    ? "Review the settings and choose “\(runAction)” to see results."
                    : "Finish setting up your run to see results here.",
                icon: "checklist")
        } else {
            VStack(alignment: .leading, spacing: RillSpacing.controls) {
                if let error { ToolProblem(message: error).padding(RillSpacing.section) }
                if hasResults, let report {
                    RunnerResults(source: .live(report), names: runNames)
                }
                if hasResults, let matrix {
                    RunnerMatrixResults(
                        matrix: matrix, names: runNames, environments: environmentNames)
                }
                if hasResults, let load {
                    RunnerLoadResults(report: load, comparison: loadComparison)
                }
            }
        }
    }

    private func start() {
        guard !running, setupIssue == nil else { return }
        let snapshot = store.workspace
        let revision = store.syncGeneration
        let secretRevision = store.secretRevision
        let selectedTarget = target
        let owner = NSApp.keyWindow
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
        let insecureIDs = Set(
            (snapshot.tlsProfiles ?? []).filter { $0.mode == .insecure }.map(\.id))
        let insecure = selectedRequests.contains { request in
            (selectedMode != "Load test" || request.id == targetID)
                && request.tlsProfileID.map(insecureIDs.contains) == true
        }
        task?.cancel()
        generation = UUID()
        let id = generation
        running = true
        task = Task {
            defer {
                if generation == id {
                    running = false
                    activity = nil
                    task = nil
                }
            }
            guard !Task.isCancelled, generation == id else { return }
            if insecure {
                guard
                    await confirmRillActionAsync(
                        "Run with insecure TLS?",
                        message:
                            "A selected TLS profile skips certificate and hostname checks for requests in this run.",
                        action: "Run with Insecure TLS", icon: "certificate", destructive: true,
                        detail: selectedMode, in: owner)
                else { return }
            }
            guard !Task.isCancelled, generation == id else { return }
            guard selectedTarget == target, revision == store.syncGeneration,
                secretRevision == store.secretRevision
            else {
                error = "The run targets or workspace changed. Review the setup and run again."
                return
            }
            lastTarget = selectedTarget
            runNames = Dictionary(
                selectedRequests.map { ($0.id, RunConsole.label($0.name)) },
                uniquingKeysWith: { first, _ in first })
            environmentNames = Dictionary(
                snapshot.environments.filter { ids.contains($0.id) }.map {
                    ($0.id, RunConsole.label($0.name))
                }, uniquingKeysWith: { first, _ in first })
            reproduction = RunReproduction(
                target: .collection(collectionID), configuration: config,
                environmentID: snapshot.selectedEnvironmentID, savedRequests: snapshot.requests)
            reproduction?.reviewTLS = insecure
            report = nil
            matrix = nil
            load = nil
            error = nil
            let counter = RunnerActivity(
                mode: selectedMode,
                sampleCount: selectedMode == "Load test" ? loadConfig.count : nil)
            activity = counter
            do {
                let activeID =
                    selectedMode == "Environment matrix" ? nil : snapshot.selectedEnvironmentID
                let environment = try activeID.map {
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
                        definitions: snapshot.apiDefinitions ?? [], progress: counter.record)
                    if generation == id { matrix = result }
                } else if selectedMode == "Load test",
                    let request = selectedRequests.first(where: { $0.id == targetID })
                {
                    let result = try await LoadRunner.run(
                        request: request, environment: environment, configuration: loadConfig,
                        profiles: profiles, secrets: secrets, tlsProfiles: tls,
                        definitions: snapshot.apiDefinitions ?? [], progress: counter.record)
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
                            progress: counter.record)
                    }
                    if generation == id {
                        report = result
                        if store.syncGeneration == revision {
                            store.lastCollectionRun = RunnerSession(result, revision: revision)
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
