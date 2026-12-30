import Foundation
import Synchronization
import XCTest

@testable import RillCore

private final class EvidenceCredentialStore: CredentialStore {
    let reads = Mutex(0)
    func read(_ id: UUID) throws -> String {
        reads.withLock { $0 += 1 }
        return "PRIVATE_MARKER"
    }
    func write(_ value: String, id: UUID) throws { throw WorkflowError.invalidConfiguration }
}

@MainActor final class RunEvidenceTests: XCTestCase {
    private func base() throws -> String {
        guard let value = ProcessInfo.processInfo.environment["RILL_TEST_BASE_URL"] else {
            throw XCTSkip("HTTP fixture required")
        }
        return value
    }

    private func orders() throws -> ([RequestDraft], Environment, RunConfiguration) {
        let base = try base()
        var create = RequestDraft()
        create.name = "Create PRIVATE_MARKER"
        create.method = .POST
        create.url = base + "/evidence/orders"
        var status = ResponseAssertion()
        status.expected = "201"
        create.assertions = [status]
        var capture = ResponseExtraction()
        capture.variable = "PRIVATE_MARKER"
        capture.selector = "$.id"
        create.extractions = [capture]
        var fetch = RequestDraft()
        fetch.url = base + "/evidence/orders/{{PRIVATE_MARKER}}"
        fetch.expectedStatus = "200"
        var environment = Environment(name: "PRIVATE_MARKER")
        environment.variables = [Field(name: "PRIVATE_MARKER", value: "old")]
        var config = RunConfiguration()
        config.stopOnFailure = false
        return ([create, fetch], environment, config)
    }

    func testOrdersCorrelatesObservedReadsOnlyAndDoesNotChangeEffects() async throws {
        let (requests, environment, config) = try orders()
        for enabled in [false, true] {
            let dispatches = Mutex([UUID]())
            let exported = Mutex([String: String]())
            let report = try await HTTPDispatch.$observer.withValue({ id in
                dispatches.withLock { $0.append(id) }
            }) {
                try await RunEvidence.recording(enabled: enabled) {
                    try await CollectionRunner.run(
                        requests: requests, environment: environment, configuration: config,
                        exportEnvironment: { values in exported.withLock { $0 = values } })
                }
            }
            XCTAssertEqual(dispatches.withLock { $0 }, requests.map(\.id))
            XCTAssertEqual(exported.withLock { $0 }, ["PRIVATE_MARKER": "old"])
            XCTAssertFalse(report.passed)
            XCTAssertEqual(report.outcomes.map(\.status), [202, 404])
            XCTAssertEqual(report.outcomes.map(\.failedCheckCount), [1, 1])
            XCTAssertEqual(report.outcomes.first?.checks.first?.title, "Check 1")
            guard enabled else {
                XCTAssertNil(report.evidence)
                continue
            }
            let evidence = try XCTUnwrap(report.evidence)
            XCTAssertEqual(evidence.attempts.count, 2)
            XCTAssertEqual(evidence.omittedAttempts, 0)
            let first = evidence.attempts[0]
            let second = evidence.attempts[1]
            XCTAssertTrue(first.prepared && first.dispatched && !first.incomplete)
            XCTAssertEqual(first.id, report.outcomes.first?.id)
            XCTAssertEqual(first.runID, report.id)
            XCTAssertEqual(first.rules.first?.id, requests[0].assertions?.first?.id)
            XCTAssertEqual(first.rules.first?.expectedStatus, 201)
            XCTAssertEqual(first.finding.code, .statusMismatch)
            XCTAssertEqual(first.captures.first?.decision, .skippedAfterFailedCheck)
            XCTAssertEqual(first.captures.first?.id, requests[0].extractions?.first?.id)
            XCTAssertEqual(second.reads.first?.slot, first.captures.first?.slot)
            XCTAssertEqual(second.reads.first?.skippedCaptureAttemptID, first.id)
            XCTAssertEqual(second.reads.first?.origin, .environment)
            XCTAssertTrue(second.finding.summary.contains("reason is unknown"))
            XCTAssertTrue(second.finding.summary.contains(first.id.uuidString.prefix(8)))
            let diagnostic = String(decoding: try RunReportExporter.evidence(report), as: UTF8.self)
            for forbidden in ["PRIVATE_MARKER", "127.0.0.1", "/evidence/", "$.id", "old"] {
                XCTAssertFalse(diagnostic.contains(forbidden))
            }
            let ordinary = try XCTUnwrap(
                RunReportExporter.files(report, format: .json).values.first)
            let restored = try RunSnapshotFile.decode(ordinary)
            XCTAssertNil(restored.evidence)
            XCTAssertNil(restored.outcomes.first?.finding.ruleID)
            XCTAssertEqual(restored.outcomes.first?.finding.failedChecks, 1)
            XCTAssertFalse(String(decoding: ordinary, as: UTF8.self).contains("captures"))
            let snapshot = try RunSnapshotFile.decode(RunSnapshotFile.encode(report))
            XCTAssertNil(snapshot.evidence)
        }
    }

    func testOrdersWithoutReadDisabledCaptureAndEarlyStop() async throws {
        let (requests, environment, config) = try orders()
        for variant in 0...2 {
            var input = requests
            var settings = config
            if variant == 0 { input[1].url = try base() + "/evidence/orders/old" }
            if variant == 1 { input[0].extractions?[0].enabled = false }
            if variant == 2 { settings.stopOnFailure = true }
            let report = try await RunEvidence.recording {
                try await CollectionRunner.run(
                    requests: input, environment: environment, configuration: settings)
            }
            let attempts = try XCTUnwrap(report.evidence?.attempts)
            XCTAssertEqual(attempts.count, 2)
            XCTAssertNil(attempts[1].reads.first?.skippedCaptureAttemptID)
            XCTAssertEqual(attempts[0].captures.count, variant == 1 ? 0 : 1)
            XCTAssertEqual(attempts[1].reads.count, variant == 1 ? 1 : 0)
            XCTAssertEqual(attempts[1].dispatched, variant != 2)
            XCTAssertEqual(attempts[1].state, variant == 2 ? .notRun : .failed)
        }
    }

    func testSuccessfulRetrySupersedesSkippedCapture() async throws {
        var (requests, environment, config) = try orders()
        config.retries = 1
        let report = try await RunEvidence.recording {
            try await CollectionRunner.run(
                requests: requests, environment: environment, configuration: config,
                contextualExecutor: { input, variables, context in
                    var request = input
                    if context.attempt == 2 { request.url += "/accepted" }
                    return try await WorkflowEngine.execute(request, variables: variables)
                })
        }
        XCTAssertTrue(report.passed)
        let attempts = try XCTUnwrap(report.evidence?.attempts)
        XCTAssertEqual(attempts.map(\.status), [202, 201, 200])
        XCTAssertEqual(attempts.map(\.attempt), [1, 2, 1])
        XCTAssertEqual(attempts[1].captures.first?.decision, .committed)
        XCTAssertEqual(attempts[2].reads.first?.origin, .capture)
        XCTAssertNil(attempts[2].reads.first?.skippedCaptureAttemptID)
    }

    func testSingleExchangeRetainsExecutedRuleWithoutPersistingTrace() async throws {
        var request = RequestDraft()
        request.url = try base() + "/evidence/invoice"
        request.expectedStatus = "200"
        let invoice = try await WorkflowEngine.execute(
            request, variables: [:], recordEvidence: true
        ).exchange
        request.url = try base() + "/health"
        request.expectedStatus = "200"
        let health = try await WorkflowEngine.execute(
            request, variables: [:], recordEvidence: true
        ).exchange
        XCTAssertEqual(invoice.finding.code, .statusMismatch)
        XCTAssertEqual(invoice.finding.status, 401)
        XCTAssertEqual(health.finding.code, .passedChecks)
        XCTAssertEqual(health.finding.status, 200)
        XCTAssertNotEqual(invoice.finding.id, health.finding.id)
        let cached = ResponseInspection.snapshot(invoice, settings: .init())
        XCTAssertNil(cached.evidence)
        XCTAssertNotNil(invoice.evidence)
        let comparison = HistoryComparison(invoice, health, revision: UUID())
        XCTAssertTrue(comparison.summary.contains("HTTP 401"))
        XCTAssertTrue(comparison.summary.contains("HTTP 200"))
        XCTAssertFalse(comparison.summary.contains("/evidence/invoice"))
        let archived = try JSONDecoder().decode(Exchange.self, from: JSONEncoder().encode(invoice))
        XCTAssertNil(archived.evidence)
        XCTAssertTrue(archived.finding.summary.contains("trace unavailable"))
    }

    func testGraphQLErrorsRemainDistinctFromSuccessfulHTTP() async throws {
        var request = RequestDraft()
        request.url = try base() + "/evidence/graphql"
        request.method = .POST
        request.graphql = GraphQLConfiguration()
        request.expectedStatus = "200"
        let response = try await WorkflowEngine.execute(
            request, variables: [:], recordEvidence: true
        ).exchange
        XCTAssertEqual(response.status, 200)
        XCTAssertEqual(response.finding.code, .graphQLErrors)
        XCTAssertEqual(response.evidence?.rules.map(\.passed), [true, true, false])
        XCTAssertFalse(response.finding.summary.contains("PRIVATE_MARKER"))
    }

    func testCredentialReadsBodyAndChecksAreIdenticalWithTracing() async throws {
        var request = RequestDraft()
        request.method = .POST
        request.url = try base() + "/echo"
        request.headers = [Field(name: "X-Secret", value: "{{secret:PRIVATE_MARKER}}")]
        request.bodyMode = .text
        request.body = "{{value}}"
        request.expectedStatus = "200"
        let secret = NamedSecret(name: "PRIVATE_MARKER")
        var body: String?
        for enabled in [false, true] {
            let credentials = EvidenceCredentialStore()
            let resolver = NamedSecretResolver(
                catalog: [secret], credentials: credentials, processEnvironment: [:])
            let exchange = try await WorkflowEngine.execute(
                request, variables: ["value": "PRIVATE_MARKER"], secrets: resolver,
                recordEvidence: enabled
            ).exchange
            XCTAssertEqual(exchange.checks.map(\.passed), [true])
            XCTAssertEqual(credentials.reads.withLock { $0 }, 1)
            let echoed = try XCTUnwrap(
                JSONSerialization.jsonObject(with: exchange.body) as? [String: Any])
            let sentBody = try XCTUnwrap(echoed["body"] as? String)
            if let body { XCTAssertEqual(sentBody, body) }
            body = sentBody
            XCTAssertEqual(exchange.evidence?.reads.count, enabled ? 1 : nil)
            XCTAssertEqual(exchange.evidence?.usedSecretReference, enabled ? true : nil)
            let safe = try JSONEncoder().encode(exchange.evidence)
            XCTAssertFalse(String(decoding: safe, as: UTF8.self).contains("PRIVATE_MARKER"))
        }
    }

    func testTranslatedChecksNeverClaimNativeSemantics() async throws {
        let source = try JSONSerialization.data(withJSONObject: [
            "info": [
                "name": "Synthetic",
                "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json",
            ],
            "item": [
                [
                    "name": "Synthetic",
                    "request": ["method": "GET", "url": try base() + "/health"],
                    "event": [
                        [
                            "listen": "test",
                            "script": [
                                "exec": [
                                    "pm.test('PRIVATE_MARKER', () => { pm.response.to.have.status(201); });"
                                ]
                            ],
                        ]
                    ],
                ]
            ],
        ])
        let plan = try PostmanFileRun.prepare(collection: source, translateScripts: true)
        let report = try await RunEvidence.recording {
            try await plan.run(configuration: RunConfiguration())
        }
        XCTAssertEqual(report.evidence?.attempts.first?.rules.map(\.kind), [.translatedTest])
        XCTAssertFalse(report.passed)
        let diagnostic = String(decoding: try RunReportExporter.evidence(report), as: UTF8.self)
        XCTAssertFalse(diagnostic.contains("PRIVATE_MARKER"))
    }

    func testTracesHaveABoundedBudgetAndNeverChangeAttemptCount() async throws {
        var settings = RunConfiguration()
        settings.iterations = 2_002
        let report = try await RunEvidence.recording {
            try await CollectionRunner.run(
                requests: [RequestDraft()], environment: nil, configuration: settings,
                executor: { request, values in
                    let exchange = Exchange(
                        requestID: request.id, requestName: "", method: .GET, url: "", status: 200,
                        duration: 0, headers: [], body: Data(), checks: [])
                    return WorkflowStepResult(exchange: exchange, variables: values, stop: false)
                })
        }
        XCTAssertTrue(report.passed)
        XCTAssertEqual(report.outcomes.count, settings.iterations)
        XCTAssertEqual(report.evidence?.attempts.count, 2_000)
        XCTAssertEqual(report.evidence?.omittedAttempts, 2)
        XCTAssertTrue(report.evidence?.attempts.first?.incomplete == true)
        XCTAssertTrue(report.evidence?.attempts.first?.dispatched == false)
    }

    func testFileCLIExplicitDiagnosticLeavesStdoutAndExitContractUntouched() async throws {
        guard let executable = ProcessInfo.processInfo.environment["RILL_TEST_CLI_PATH"] else {
            throw XCTSkip("Built CLI required")
        }
        let (requests, environment, _) = try orders()
        var workspace = Workspace()
        workspace.requests = requests
        workspace.environments = [environment]
        workspace.selectedEnvironmentID = environment.id
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try WorkspaceFile.encode(workspace).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let arguments = ["run", file.path, "--format", "native", "--continue-on-failure", "--json"]
        let url = URL(fileURLWithPath: executable)
        let control = try await BoundedProcess.run(executable: url, arguments: arguments)
        let trace = try await BoundedProcess.run(
            executable: url, arguments: arguments + ["--evidence"])
        XCTAssertEqual(control.status, 4)
        XCTAssertEqual(trace.status, control.status)
        XCTAssertEqual(trace.output, control.output)
        XCTAssertTrue(control.diagnostics.isEmpty)
        let diagnostic = try XCTUnwrap(
            JSONSerialization.jsonObject(with: trace.diagnostics) as? [String: Any])
        XCTAssertEqual(diagnostic["kind"] as? String, "rill.run-evidence")
        let findings = try XCTUnwrap(diagnostic["findings"] as? [[String: Any]])
        XCTAssertEqual(findings.first?["code"] as? String, "statusMismatch")
        let attempts = try XCTUnwrap(diagnostic["attempts"] as? [[String: Any]])
        XCTAssertEqual(attempts.first?["id"] as? String, findings.first?["id"] as? String)
        XCTAssertFalse(
            String(decoding: trace.diagnostics, as: UTF8.self).contains("PRIVATE_MARKER"))
        for flags in [["--quiet"], ["--dry-run"], ["--progress", "always"]] {
            let invalid = try await BoundedProcess.run(
                executable: url, arguments: arguments + ["--evidence"] + flags)
            XCTAssertEqual(invalid.status, 2)
        }
    }

    func testDisconnectedAndForgedProtocolRecordsDoNotImplyAcknowledgment() {
        XCTAssertNil(BrokerSessionEvent.acknowledged("Publish acknowledged").observation)
        XCTAssertNil(
            StreamRecord(direction: .inbound, kind: .text, data: Data("gRPC status OK".utf8))
                .observation)
        XCTAssertEqual(StreamObservation.mqttPublishCompleted(qos: .atMostOnce), .localWrite)
        XCTAssertEqual(StreamObservation.mqttPublishCompleted(qos: .exactlyOnce), .brokerConfirmed)
        let delivery = AMQPDelivery(
            routingKey: "PRIVATE_MARKER", payload: Data("PRIVATE_MARKER".utf8),
            contentType: "PRIVATE_MARKER", redelivered: true)
        let fact = AMQPEvent.delivery(delivery).observation
        XCTAssertEqual(fact, .amqpDelivery(redelivered: true))
        XCTAssertFalse(fact?.summary.contains("PRIVATE_MARKER") == true)
        XCTAssertEqual(AMQPEvent.acknowledged.observation, .brokerConfirmed)
        XCTAssertTrue(StreamObservation.brokerConfirmed.summary.contains("processing is unknown"))
        XCTAssertTrue(
            StreamObservation.grpcStatus(code: nil, trailers: false).summary.contains("unknown"))
        XCTAssertTrue(
            StreamObservation.grpcStatus(code: 13, trailers: false).summary.contains("unavailable"))
        XCTAssertTrue(
            StreamObservation.subscriptionResult(data: true, errors: true).summary.contains(
                "data and errors"))
        XCTAssertEqual(BrokerSessionEvent.closed.observation, .disconnected)
        XCTAssertTrue(StreamObservation.gap.summary.contains("Partial"))
        XCTAssertTrue(StreamObservation.serverEvent.summary.contains("missing"))
    }

    func testIterationOverrideAndUnknownOutcomesDoNotCreateFalseLineage() async throws {
        let (requests, environment, config) = try orders()
        let row = try IterationData(rows: [["PRIVATE_MARKER": "new"]])
        for overridden in [false, true] {
            let report = try await RunEvidence.recording {
                try await CollectionRunner.run(
                    requests: [requests[1]], environment: environment, configuration: config,
                    iterationData: row,
                    iterationOverrides: overridden ? ["PRIVATE_MARKER": "old"] : [:])
            }
            XCTAssertEqual(
                report.evidence?.attempts.first?.reads.first?.origin,
                overridden ? .override : .iteration)
            XCTAssertEqual(report.outcomes.first?.status, overridden ? 404 : 200)
        }
        let report = try await RunEvidence.recording {
            try await CollectionRunner.run(
                requests: [requests[0]], environment: environment, configuration: config,
                executor: { request, _ in
                    try HTTPDispatch.begin(request.id)
                    throw URLError(.timedOut)
                })
        }
        let uncertain = try XCTUnwrap(report.outcomes.first?.finding)
        XCTAssertEqual(uncertain.code, .outcomeUnknown)
        XCTAssertTrue(uncertain.summary.contains("Server receipt and effects are unknown"))
        XCTAssertTrue(uncertain.summary.contains("before any retry"))
        XCTAssertNil(uncertain.loginPrerequisite)
        XCTAssertEqual(report.outcomes.count, 1)
        XCTAssertEqual(report.evidence?.attempts.first?.dispatched, true)
        var legacy = try XCTUnwrap(report.outcomes.first)
        legacy.evidence = nil
        legacy.status = 200
        legacy.state = .passed
        legacy.checksOmitted = true
        legacy.checkCount = nil
        legacy.failedCheckCount = nil
        XCTAssertEqual(legacy.finding.code, .incomplete)
    }

    func testMatchedLoadRequiresConsistentScopeAndCompletedSamples() {
        var request = RequestDraft()
        request.url = "https://example.test/health"
        let revision = UUID()
        let environmentID = UUID()
        var config = LoadConfiguration()
        config.count = 4
        let samples = (0..<4).map {
            LatencySample(index: $0, state: .passed, duration: Double($0 + 1) / 1000, status: 200)
        }
        let complete = LoadReport(samples: samples, duration: 0.01)
        let baseline = LoadObservation(
            complete, request: request, revision: revision, environmentID: environmentID,
            configuration: config)
        func compare(_ settings: LoadConfiguration, token: UUID? = nil, report: LoadReport? = nil)
            -> String
        {
            LoadObservation(
                report ?? complete, request: request, revision: token ?? revision,
                environmentID: environmentID, configuration: settings
            ).comparison(with: baseline)
        }
        XCTAssertTrue(compare(config).contains("median"))
        XCTAssertTrue(compare(config, token: UUID()).contains("unavailable"))
        let partial = LoadReport(samples: Array(samples.dropLast()), duration: 0.01)
        XCTAssertTrue(compare(config, report: partial).contains("incomplete"))
        config.concurrency = 2
        XCTAssertTrue(compare(config).contains("concurrency"))
        config.concurrency = 1
        config.rampMilliseconds = 100
        XCTAssertTrue(compare(config).contains("ramp"))
        config.rampMilliseconds = 0
        request.url = "{{dynamic}}"
        XCTAssertTrue(compare(config).contains("destination"))
    }

    func testEvidenceComparisonRefusesPositionalReferencesEvenForSameName() async throws {
        guard let executable = ProcessInfo.processInfo.environment["RILL_TEST_CLI_PATH"] else {
            throw XCTSkip("Built CLI required")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let base = try base()
        let first = folder.appendingPathComponent("before.json")
        let second = folder.appendingPathComponent("after.json")
        var settings = RunConfiguration()
        settings.stopOnFailure = false
        for (index, file) in [first, second].enumerated() {
            let paths =
                index == 0 ? ["/health", "/evidence/invoice"] : ["/evidence/invoice", "/health"]
            let data = try JSONSerialization.data(withJSONObject: [
                "info": [
                    "name": "PRIVATE_MARKER",
                    "schema":
                        "https://schema.getpostman.com/json/collection/v2.1.0/collection.json",
                ],
                "item": paths.map {
                    ["name": "PRIVATE_MARKER", "request": ["method": "GET", "url": base + $0]]
                },
            ])
            let plan = try PostmanFileRun.prepare(collection: data)
            let report = try await plan.run(configuration: settings)
            XCTAssertEqual(RunReproduction.Reference(report: report), .positionOnly)
            try XCTUnwrap(RunReportExporter.files(report, format: .json).values.first).write(
                to: file)
        }
        let comparison = [
            "report-diff", first.path, second.path, "--json", "--metadata-only", "--evidence",
        ]
        let cli = URL(fileURLWithPath: executable)
        let blocked = try await BoundedProcess.run(executable: cli, arguments: comparison)
        XCTAssertEqual(blocked.status, 2)
        XCTAssertTrue(blocked.output.isEmpty)
        XCTAssertTrue(String(decoding: blocked.diagnostics, as: UTF8.self).contains("Remap"))
        var workspace = Workspace()
        workspace.requests = [RequestDraft()]
        workspace.requests[0].url = base + "/health"
        let native = try NativeFileRun.prepare(workspace: WorkspaceFile.encode(workspace))
        let report = try await native.run(configuration: settings)
        let contents = try XCTUnwrap(RunReportExporter.files(report, format: .json).values.first)
        try contents.write(to: first)
        try contents.write(to: second)
        let matched = try await BoundedProcess.run(executable: cli, arguments: comparison)
        XCTAssertEqual(matched.status, 0)
        XCTAssertEqual(matched.diagnostics.split(separator: 10).count, 2)
    }
}
