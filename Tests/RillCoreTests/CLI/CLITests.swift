import XCTest

@testable import RillCore

@MainActor final class CLITests: XCTestCase {
    func cli(_ arguments: [String], timeout: Double = 10) async throws -> ProcessRunResult {
        guard let path = ProcessInfo.processInfo.environment["RILL_TEST_CLI_PATH"] else {
            throw XCTSkip("Built native CLI required")
        }
        return try await BoundedProcess.run(
            executable: URL(fileURLWithPath: path), arguments: arguments, timeout: timeout,
            outputLimit: 1024 * 1024)
    }
    func testHelpVersionInitAndInputFailuresFromFreshDirectory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rill-cli-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = directory.appendingPathComponent("workspace.json").path
        let help = try await cli(["--help"])
        XCTAssertEqual(help.status, 0)
        XCTAssertTrue(String(decoding: help.output, as: UTF8.self).contains("run-request"))
        let version = try await cli(["--version"])
        XCTAssertEqual(
            String(decoding: version.output, as: UTF8.self).trimmingCharacters(
                in: .whitespacesAndNewlines), RillVersion.number)
        let created = try await cli(["init", "--workspace", workspace])
        XCTAssertEqual(created.status, 0)
        let before = try Data(contentsOf: URL(fileURLWithPath: workspace))
        let duplicate = try await cli(["init", "--workspace", workspace])
        XCTAssertEqual(duplicate.status, 2)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: workspace)), before)
        let invalid = try await cli(["--unknown"])
        XCTAssertEqual(invalid.status, 2)
        let badColor = try await cli(["--color", "rainbow"])
        XCTAssertEqual(badColor.status, 2)
        let conflicting = try await cli(["--json", "--detail"])
        XCTAssertEqual(conflicting.status, 2)
        let quiet = try await cli(["list", "--workspace", workspace, "--quiet"])
        XCTAssertEqual(quiet.status, 0)
        XCTAssertTrue(quiet.output.isEmpty)
    }

    func testOpenAPIReviewReportsDefinitionAndWorkspaceImpactWithoutApplying() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspaceURL = directory.appendingPathComponent("workspace.json")
        let candidateURL = directory.appendingPathComponent("candidate.json")
        func source(_ paths: [String: String]) throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "openapi": "3.1.1", "info": ["title": "private-definition-title"],
                "paths": paths.mapValues { status in
                    ["get": ["responses": [status: ["description": "fixture"]]]]
                },
            ])
        }
        let baseline = try APIDefinitionLoader.parse(
            source(["/private-edit": "200", "/private-remove": "200", "/private-unlinked": "200"]),
            location: "https://offline.invalid/baseline.json")
        let empty = Workspace()
        var workspace = try APIImportPlan(baseline, current: empty).applying(to: empty)
        let editIndex = try XCTUnwrap(
            workspace.requests.firstIndex {
                $0.apiLink?.operationKey == "GET /private-edit"
            })
        workspace.requests[editIndex].bodyContains = "private-local-edit"
        let editedID = workspace.requests[editIndex].id.uuidString
        let removedID = try XCTUnwrap(
            workspace.requests.first {
                $0.apiLink?.operationKey == "GET /private-remove"
            }?.id.uuidString)
        workspace.requests.removeAll { $0.apiLink?.operationKey == "GET /private-unlinked" }
        try WorkspaceFile.save(workspace, to: workspaceURL)
        let workspaceBytes = try Data(contentsOf: workspaceURL)
        let candidateBytes = try source(["/private-edit": "201", "/private-add": "200"])
        try candidateBytes.write(to: candidateURL)
        let arguments = [
            "openapi-review", baseline.source.id.uuidString, "--workspace", workspaceURL.path,
            "--source", candidateURL.path, "--json",
        ]
        let result = try await cli(arguments)
        XCTAssertEqual(result.status, 0, String(decoding: result.diagnostics, as: UTF8.self))
        XCTAssertFalse(String(decoding: result.output, as: UTF8.self).contains("private-"))
        let report = try XCTUnwrap(
            JSONSerialization.jsonObject(with: result.output) as? [String: Any])
        let rows = try XCTUnwrap(report["operations"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(
            rows.map { $0["definitionState"] as? String },
            ["added", "changed", "removed", "removed"])
        XCTAssertEqual(
            rows.map { $0["workspaceState"] as? String },
            ["added", "locallyEdited", "removed", nil])
        XCTAssertEqual(
            rows.map { $0["linkedRequestID"] as? String }, [nil, editedID, removedID, nil])
        XCTAssertEqual(rows.map { $0["baselinePosition"] as? Int }, [nil, 1, 2, 3])
        XCTAssertEqual(rows.map { $0["candidatePosition"] as? Int }, [1, 2, nil, nil])
        let detailed = try await cli(arguments + ["--show-messages"])
        XCTAssertEqual(detailed.status, 0)
        XCTAssertTrue(String(decoding: detailed.output, as: UTF8.self).contains("private-edit"))
        let apply = try await cli(arguments + ["--apply"])
        XCTAssertEqual(apply.status, 2)
        XCTAssertEqual(try Data(contentsOf: workspaceURL), workspaceBytes)
        XCTAssertEqual(try Data(contentsOf: candidateURL), candidateBytes)
    }
    func testSharedRunnerReportsRawOutputAndStableFailureExitCodes() async throws {
        guard let base = ProcessInfo.processInfo.environment["RILL_TEST_BASE_URL"] else {
            throw XCTSkip("HTTP fixture required")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rill-cli-run-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let report = directory.appendingPathComponent("report.json")
        let raw = directory.appendingPathComponent("raw.json")
        var workspace = Workspace()
        var request = RequestDraft()
        request.name = "fixture"
        request.url = base + "/json"
        request.expectedStatus = "200"
        request.headers = [Field(name: "X-Secret", value: "seeded-cli-private")]
        workspace.requests = [request]
        try WorkspaceFile.save(workspace, to: file)
        let result = try await cli([
            "run-request", "fixture", "--workspace", file.path, "--report", report.path, "--output",
            raw.path,
        ])
        XCTAssertEqual(result.status, 0, String(decoding: result.diagnostics, as: UTF8.self))
        XCTAssertTrue(FileManager.default.fileExists(atPath: raw.path))
        XCTAssertFalse(
            String(decoding: result.output + result.diagnostics, as: UTF8.self).contains(
                "seeded-cli-private"))
        XCTAssertFalse(
            try String(contentsOf: report, encoding: .utf8).contains("seeded-cli-private"))
        let summary = String(decoding: result.output, as: UTF8.self)
        XCTAssertTrue(summary.contains("RILL / RUN"))
        XCTAssertTrue(summary.contains("REQUEST RESULTS"))
        XCTAssertFalse(summary.contains("\u{1B}"))
        let detailed = try await cli([
            "run-request", "fixture", "--workspace", file.path, "--detail", "--color", "never",
        ])
        XCTAssertEqual(detailed.status, 0)
        XCTAssertTrue(String(decoding: detailed.output, as: UTF8.self).contains("REQUEST DETAILS"))
        let machine = try await cli(["run-request", "fixture", "--workspace", file.path, "--json"])
        let object = try JSONSerialization.jsonObject(with: machine.output) as? [String: Bool]
        XCTAssertEqual(object?["passed"], true)
        let colored = try await cli([
            "run-request", "fixture", "--workspace", file.path, "--color", "always",
        ])
        XCTAssertTrue(String(decoding: colored.output, as: UTF8.self).contains("\u{1B}[32m"))
        let silent = try await cli([
            "run-request", "fixture", "--workspace", file.path, "--detail", "--quiet",
        ])
        XCTAssertEqual(silent.status, 0)
        XCTAssertTrue(silent.output.isEmpty)

        workspace.requests[0].expectedStatus = "201"
        try WorkspaceFile.save(workspace, to: file)
        let assertion = try await cli(["run-request", "fixture", "--workspace", file.path])
        XCTAssertEqual(assertion.status, 4)
        workspace.requests[0].url = "http://127.0.0.1:1/unavailable"
        try WorkspaceFile.save(workspace, to: file)
        let failure = try await cli(["run-request", "fixture", "--workspace", file.path])
        XCTAssertEqual(failure.status, 3)
    }

    func testMockGenerateWritesReproducibleProjectAndProtectsInput() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rill seeded mock " + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("definition.yaml")
        let first = directory.appendingPathComponent("first.json")
        let second = directory.appendingPathComponent("second.json")
        let input = Data(
            """
            openapi: 3.1.1
            info: {title: Private fixture title}
            paths:
              /generated:
                get:
                  responses:
                    '200':
                      content:
                        application/json:
                          schema: {type: string, format: uuid}
            """.utf8)
        try input.write(to: source)
        let command = ["mock-generate", source.path, "--seed", "42", "--json"]
        let result = try await cli(command + ["--output", first.path])
        XCTAssertEqual(result.status, 0, String(decoding: result.diagnostics, as: UTF8.self))
        XCTAssertFalse(
            String(decoding: result.output, as: UTF8.self).contains("Private fixture title"))
        let repeated = try await cli(command + ["--output", second.path])
        XCTAssertEqual(repeated.status, 0)
        let bytes = try Data(contentsOf: first)
        XCTAssertEqual(bytes, try Data(contentsOf: second))
        XCTAssertEqual(try MockProjectFile.decode(bytes).routes.first?.path, "/generated")
        let exists = try await cli(command + ["--output", first.path])
        XCTAssertEqual(exists.status, 2)
        let protected = try await cli(command + ["--output", source.path, "--overwrite"])
        XCTAssertEqual(protected.status, 2)
        XCTAssertEqual(try Data(contentsOf: source), input)
        XCTAssertEqual(try Data(contentsOf: first), bytes)
        let invalid = try await cli([
            "mock-generate", source.path, "--output", second.path, "--seed", "-1", "--overwrite",
        ])
        XCTAssertEqual(invalid.status, 2)
        XCTAssertEqual(try Data(contentsOf: second), bytes)
    }
    func testCLIBackupRestoreGraphQLAndImportPreview() async throws {
        guard let base = ProcessInfo.processInfo.environment["RILL_TEST_LIVE_URL"] else {
            throw XCTSkip("Live fixture required")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rill-cli-import-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let backup = directory.appendingPathComponent("snapshot.rillbackup")
        let incoming = directory.appendingPathComponent("incoming.json")
        try WorkspaceFile.save(Workspace(), to: file)
        let saved = try await cli(["backup", "--workspace", file.path, "--output", backup.path])
        XCTAssertEqual(saved.status, 0)
        let restored = try await cli(["restore", backup.path, "--workspace", file.path, "--apply"])
        XCTAssertEqual(restored.status, 0)
        var imported = Workspace()
        var request = RequestDraft()
        request.name = "new"
        imported.requests = [request]
        try WorkspaceFile.save(imported, to: incoming)
        let preview = try await cli(["collection-import", incoming.path, "--workspace", file.path])
        XCTAssertEqual(preview.status, 0)
        XCTAssertTrue(try WorkspaceFile.load(from: file).requests.isEmpty)
        let apply = try await cli([
            "collection-import", incoming.path, "--workspace", file.path, "--apply",
        ])
        XCTAssertEqual(apply.status, 0)
        XCTAssertEqual(try WorkspaceFile.load(from: file).requests.count, 1)
        let graphql = try await cli([
            "graphql", "--endpoint", base + "/graphql", "--query", "query { value }", "--variables",
            "{}", "--workspace", file.path,
        ])
        XCTAssertEqual(graphql.status, 0)
        let rejected = try await cli([
            "graphql", "--endpoint", base + "/graphql-errors", "--query", "query { value }",
            "--workspace", file.path,
        ])
        XCTAssertEqual(rejected.status, 4)
    }
    func testInterruptStopsHeadlessListenerWithCancellationExit() async throws {
        guard let executable = ProcessInfo.processInfo.environment["RILL_TEST_CLI_PATH"] else {
            throw XCTSkip("Built CLI required")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rill-cli-cancel-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let routes = directory.appendingPathComponent("routes.json")
        let output = directory.appendingPathComponent("out")
        try MockRouteFile.encode([MockRoute()]).write(to: routes)
        try Data().write(to: output)
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["mock-serve", "--routes", routes.path]
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        for _ in 0..<200 {
            if !(try Data(contentsOf: output)).isEmpty || !process.isRunning { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        let address = try String(contentsOf: output, encoding: .utf8).trimmingCharacters(
            in: .whitespacesAndNewlines)
        XCTAssertTrue(address.hasPrefix("http://127.0.0.1:"))
        guard process.isRunning else { return XCTFail("Listener exited before interrupt") }
        process.interrupt()
        for _ in 0..<200 {
            if !process.isRunning { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(process.isRunning)
        if !process.isRunning { XCTAssertEqual(process.terminationStatus, 130) }
        var request = RequestDraft()
        request.url = address
        do {
            _ = try await RequestEngine.execute(request, environment: nil)
            XCTFail("Listener survived cancellation")
        } catch {}
    }

    func testContractRunSelectsLinkedRequestsAndReportsSchemaFailures() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("workspace.json")
        let report = root.appendingPathComponent("report.json")
        let server = MockServer()
        let paths = ["/first", "/second", "/unselected"]
        let base = try await server.start(
            routes: paths.map { path in
                var route = MockRoute()
                route.path = path
                route.body = path == "/first" ? "42" : #""private-fixture-payload""#
                return route
            })
        defer { Task { await server.stop() } }
        let response = ["content": ["application/json": ["schema": ["type": "string"]]]]
        let definition = try APIDefinitionLoader.parse(
            JSONSerialization.data(withJSONObject: [
                "openapi": "3.1.1", "info": ["title": "private-definition"],
                "servers": [["url": base.absoluteString]],
                "paths": Dictionary(
                    uniqueKeysWithValues: paths.map {
                        (
                            $0,
                            [
                                "get": [
                                    "summary": "private-operation", "responses": ["200": response],
                                ]
                            ]
                        )
                    }),
            ]), location: "fixture.json")
        let empty = Workspace()
        var workspace = try APIImportPlan(definition, current: empty).applying(to: empty)
        let first = workspace.requests[0].id.uuidString
        let second = workspace.requests[1].id.uuidString
        let arguments = ["contract-run", definition.source.id.uuidString, "--workspace", file.path]
        let selection = ["--request-id", second, "--request-id", first]
        var hook = RequestHook()
        hook.enabled = true
        hook.source = #"[{"op":"if","value":"x","equals":"y","then":[{"op":"stop"}]}]"#
        workspace.requests[1].postHook = hook
        try WorkspaceFile.save(workspace, to: file)
        let blocked = try await cli(arguments + selection)
        XCTAssertEqual(blocked.status, 2)
        let before = await server.journal()
        XCTAssertTrue(before.isEmpty)

        hook.source = #"[{"op":"set","name":"linear","value":"ok"}]"#
        workspace.requests[1].postHook = hook
        workspace.requests[2].apiLink?.checkContract = false
        try WorkspaceFile.save(workspace, to: file)
        let workspaceBytes = try Data(contentsOf: file)
        let alias = root.appendingPathComponent("workspace-link.json")
        try FileManager.default.linkItem(at: file, to: alias)
        let collision = try await cli(
            arguments + selection + ["--report", alias.path, "--overwrite"])
        XCTAssertEqual(collision.status, 2)
        let unknown = try await cli(arguments + ["--request-id", UUID().uuidString])
        XCTAssertEqual(unknown.status, 2)
        let disabled = try await cli(arguments)
        XCTAssertEqual(disabled.status, 2)
        let afterInvalid = await server.journal()
        XCTAssertTrue(afterInvalid.isEmpty)

        let result = try await cli(
            arguments + selection + ["--report", report.path, "--continue-on-failure", "--json"])
        XCTAssertEqual(result.status, 4, String(decoding: result.diagnostics, as: UTF8.self))
        let visits = await server.journal()
        XCTAssertEqual(visits.map(\.path), ["/first", "/second"])
        let bytes = try Data(contentsOf: report)
        let decoded = try RunSnapshotFile.decode(bytes)
        XCTAssertEqual(decoded.outcomes.map { $0.requestID.uuidString }, [first, second])
        XCTAssertEqual(decoded.outcomes.map(\.state), [.failed, .passed])
        XCTAssertEqual(decoded.sources?[first], "/requests/0")
        XCTAssertFalse(String(decoding: result.output + bytes, as: UTF8.self).contains("private-"))
        let passing = try await cli(arguments + ["--request-id", second])
        XCTAssertEqual(passing.status, 0)
        let console = String(decoding: passing.output, as: UTF8.self)
        XCTAssertTrue(console.contains(second))
        XCTAssertFalse(console.contains("private-"))
        let html = root.appendingPathComponent("private-report.html")
        let failed = try await cli(
            arguments + selection + [
                "--report", html.path, "--report-format", "html", "--iterations", "2",
            ])
        XCTAssertEqual(failed.status, 4)
        let text = try String(contentsOf: html, encoding: .utf8)
        XCTAssertTrue(
            text.contains(
                "rill contract-run \(definition.source.id) --request-id \(first) --request-id \(second)"
            ))
        XCTAssertTrue(text.contains("--iterations 2"))
        XCTAssertFalse(text.contains(workspace.requests[2].id.uuidString))
        XCTAssertFalse(text.contains("private-"))
        XCTAssertFalse(text.contains(base.absoluteString))
        XCTAssertEqual(try Data(contentsOf: file), workspaceBytes)
        XCTAssertEqual(try Data(contentsOf: alias), workspaceBytes)
    }

    func testAPIRefreshAndHeadlessLiveCommandsUseSharedServices() async throws {
        guard let base = ProcessInfo.processInfo.environment["RILL_TEST_LIVE_URL"] else {
            throw XCTSkip("Live fixture required")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rill-cli-api-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = directory.appendingPathComponent("workspace.json")
        let source = directory.appendingPathComponent("api.json")
        try WorkspaceFile.save(Workspace(), to: workspace)
        let definition: [String: Any] = [
            "openapi": "3.1.1", "info": ["title": "Fixture"], "servers": [["url": base]],
            "paths": ["/health": ["get": ["responses": ["200": ["description": "ok"]]]]],
        ]
        try JSONSerialization.data(withJSONObject: definition).write(to: source)
        let preview = try await cli(["openapi-import", source.path, "--workspace", workspace.path])
        XCTAssertEqual(preview.status, 0)
        XCTAssertTrue(try WorkspaceFile.load(from: workspace).requests.isEmpty)
        let applied = try await cli([
            "openapi-import", source.path, "--workspace", workspace.path, "--apply",
        ])
        XCTAssertEqual(applied.status, 0)
        let imported = try WorkspaceFile.load(from: workspace)
        let id = try XCTUnwrap(imported.apiDefinitions?.first?.id)
        let refreshed = try await cli([
            "openapi-refresh", id.uuidString, "--workspace", workspace.path, "--apply",
        ])
        XCTAssertEqual(refreshed.status, 0)
        XCTAssertEqual(
            try WorkspaceFile.load(from: workspace).requests.first?.id, imported.requests.first?.id)
        let sse = try await cli(["sse", "--endpoint", base + "/sse", "--workspace", workspace.path])
        XCTAssertEqual(sse.status, 0)
        XCTAssertFalse(String(decoding: sse.output, as: UTF8.self).contains("first"))
        let socket = try await cli([
            "ws", "--endpoint", base.replacingOccurrences(of: "http://", with: "ws://") + "/echo",
            "--send", "private-stream-payload", "--wait", "0.1", "--workspace", workspace.path,
        ])
        XCTAssertEqual(socket.status, 0)
        XCTAssertFalse(
            String(decoding: socket.output, as: UTF8.self).contains("private-stream-payload"))
    }

    func testInvalidOpenAPIDocumentsHaveSpecificRedactedDiagnostics() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("api.html")
        let workspace = directory.appendingPathComponent("workspace.json")
        try WorkspaceFile.save(Workspace(), to: workspace)
        let original = try Data(contentsOf: workspace)
        for text in [
            "<html>private-document-marker</html>", "{\"private-document-marker\":true}",
            "openapi: 9.0.0\npaths: {}", "{\"private-document-marker\":",

        ] {
            try Data(text.utf8).write(to: source)
            let result = try await cli([
                "openapi-import", source.path, "--workspace", workspace.path, "--apply",
            ])
            XCTAssertEqual(result.status, 2)
            let output = String(decoding: result.diagnostics, as: UTF8.self)
            XCTAssertTrue(output.contains("OpenAPI/Swagger"), output)
            XCTAssertFalse(output.contains("private-document-marker"))
            XCTAssertEqual(try Data(contentsOf: workspace), original)
        }
    }

    func testOfflinePreflightDoesNotWriteWorkspaceAndRejectsMisappliedOptions() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rill-preflight-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("collection with spaces.json")
        let input = Data(
            #"{"info":{"name":"private-label","schema":"https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},"item":[{"name":"private-request","request":{"method":"GET","url":"http://127.0.0.1:1/{{missing}}"}}]}"#
                .utf8)
        try input.write(to: file)
        let failed = try await cli(["preflight", file.path, "--json"])
        XCTAssertEqual(failed.status, 2)
        let value = try XCTUnwrap(
            JSONSerialization.jsonObject(with: failed.output) as? [String: Any])
        XCTAssertEqual(value["passed"] as? Bool, false)
        XCTAssertEqual(value["sendsRequests"] as? Bool, false)
        let passed = try await cli([
            "preflight", file.path, "--env-var", "missing=private-value", "--env-var",
            "missing=override-value", "--json",
        ])
        XCTAssertEqual(passed.status, 0)
        for secret in [
            "private-label", "private-request", "private-value", "override-value", "127.0.0.1",
        ] {
            XCTAssertFalse(String(decoding: passed.output, as: UTF8.self).contains(secret))
        }
        XCTAssertEqual(try Data(contentsOf: file), input)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 1)
        let ignored = try await cli(["run-collection", "fake", "--env-var", "key=value"])
        XCTAssertEqual(ignored.status, 2)
        let incomplete = try await cli([
            "preflight", file.path, "--env-var", "missing=value", "--ssl-client-cert", file.path,
            "--json",
        ])
        XCTAssertEqual(incomplete.status, 2)
        XCTAssertTrue(
            String(decoding: incomplete.output, as: UTF8.self).contains(
                "tls.invalid_expired_or_mismatched_pem_pair"))
    }

    func testPreflightCertificateKeyPairAndMismatch() async throws {
        guard let folder = ProcessInfo.processInfo.environment["RILL_TEST_TLS_DIR"] else {
            throw XCTSkip("TLS fixture directory required")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "rill-pem-preflight-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("collection.json")
        try Data(
            #"{"info":{"name":"fixture","schema":"https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},"item":[{"name":"fixture","request":{"method":"GET","url":"https://127.0.0.1:1"}}]}"#
                .utf8
        ).write(to: file)
        let cert = URL(fileURLWithPath: folder).appendingPathComponent("server.pem").path
        let key = URL(fileURLWithPath: folder).appendingPathComponent("server.key").path
        let passed = try await cli(
            ["preflight", file.path, "--ssl-client-cert", cert, "--ssl-client-key", key, "--json"],
            timeout: 30)
        XCTAssertEqual(passed.status, 0)
        let bad = try await cli([
            "preflight", file.path, "--ssl-client-cert", cert, "--ssl-client-key", file.path,
            "--json",
        ])
        XCTAssertEqual(bad.status, 2)
        let mismatch = try await cli([
            "preflight", file.path, "--ssl-client-cert", cert, "--ssl-client-key",
            URL(fileURLWithPath: folder).appendingPathComponent("ca.key").path, "--json",
        ])
        XCTAssertEqual(mismatch.status, 2)
    }

}
