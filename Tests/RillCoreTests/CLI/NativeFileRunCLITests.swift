import XCTest

@testable import RillCore

@MainActor final class NativeFileRunCLITests: XCTestCase {
    private func cli(_ arguments: [String], environment: [String: String] = [:]) async throws
        -> ProcessRunResult
    {
        guard let executable = ProcessInfo.processInfo.environment["RILL_TEST_CLI_PATH"] else {
            throw XCTSkip("Built CLI required")
        }
        return try await BoundedProcess.run(
            executable: URL(fileURLWithPath: executable), arguments: arguments,
            environment: environment)
    }
    private func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
    private func request(_ url: String, collection: UUID? = nil) -> RequestDraft {
        var request = RequestDraft(collectionID: collection)
        request.method = .POST
        request.url = url
        return request
    }
    func testNativeFileRunUsesExplicitProcessSecretsAndPreservesInputs() async throws {
        guard let base = ProcessInfo.processInfo.environment["RILL_TEST_BASE_URL"] else {
            throw XCTSkip("Fixture required")
        }
        let root = try directory()
        let collection = RequestCollection(name: "Selected")
        let source = root.appendingPathComponent("native workspace with spaces.json")
        let report = root.appendingPathComponent("report.json")
        let output = root.appendingPathComponent("raw.json")
        var environment = Environment(name: "CI")
        environment.variables = [Field(name: "tag", value: "environment")]
        let secret = NamedSecret(name: "service-token")
        var profile = AuthenticationProfile()
        profile.secretName = secret.name
        var request = request(base + "/echo", collection: collection.id)
        request.authProfileID = profile.id
        request.bodyMode = .text
        request.body = "{{tag}}/{{empty}}"
        request.expectedStatus = "200"
        var workspace = Workspace()
        workspace.collections = [collection]
        workspace.requests = [request]
        workspace.authProfiles = [profile]
        workspace.namedSecrets = [secret]
        workspace.environments = [environment]
        let input = try WorkspaceFile.encode(workspace)
        try input.write(to: source)
        let result = try await cli(
            [
                "run", source.path, "--format", "native", "--collection", "Selected",
                "--environment", "CI",
                "--env-var", "tag=override", "--env-var", "empty=", "--report", report.path,
                "--output", output.path,
                "--json",
            ], environment: ["RILL_SECRET_SERVICE_TOKEN": "fixture-native-private-secret"])
        XCTAssertEqual(result.status, 0, String(decoding: result.diagnostics, as: UTF8.self))
        let summary = try XCTUnwrap(
            JSONSerialization.jsonObject(with: result.output) as? [String: Any])
        XCTAssertEqual(summary["inputFormat"] as? String, "native")
        XCTAssertEqual(summary["collectionSelected"] as? Bool, true)
        XCTAssertEqual(summary["attempts"] as? Int, 1)
        let raw = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: output)) as? [String: Any])
        XCTAssertEqual(raw["body"] as? String, Data("override/".utf8).base64EncodedString())
        let headers = try XCTUnwrap(raw["headers"] as? [String: String])
        XCTAssertEqual(
            headers.first { $0.key.lowercased() == "authorization" }?.value,
            "Bearer fixture-native-private-secret")
        let ordinary = try result.output + result.diagnostics + Data(contentsOf: report)
        XCTAssertFalse(
            String(decoding: ordinary, as: UTF8.self).contains("fixture-native-private-secret"))
        XCTAssertEqual(try Data(contentsOf: source), input)
    }
    func testNativeDryRunReportsWorkspaceSelectionWithoutResolvingProcessSecrets() async throws {
        let root = try directory()
        let source = root.appendingPathComponent("private-native.json")
        var workspace = Workspace()
        let environment = Environment(name: "private-env")
        workspace.environments = [environment]
        workspace.selectedEnvironmentID = environment.id
        var concrete = request("http://127.0.0.1:1/private-path")
        concrete.name = "private-request"
        var dependent = request("http://127.0.0.1:1/private-path")
        dependent.headers = [Field(name: "X-Token", value: "{{secret:private-token}}")]
        workspace.requests = [concrete, dependent]
        try WorkspaceFile.encode(workspace).write(to: source)
        let result = try await cli([
            "run", source.path, "--format", "native", "--dry-run", "--json",
        ])
        XCTAssertEqual(result.status, 0, String(decoding: result.diagnostics, as: UTF8.self))
        let plan = try XCTUnwrap(
            JSONSerialization.jsonObject(with: result.output) as? [String: Any])
        XCTAssertEqual(plan["environmentSource"] as? String, "workspaceSelection")
        let steps = try XCTUnwrap(plan["steps"] as? [[String: Any]])
        XCTAssertEqual(
            steps.compactMap { $0["source"] as? String }, ["/requests/0", "/requests/1"])
        XCTAssertEqual(
            steps.compactMap { $0["runtimeValidationDeferred"] as? Bool }, [false, true])
        XCTAssertFalse(
            String(decoding: result.output + result.diagnostics, as: UTF8.self).contains("private-")
        )
        workspace.requests = [request("invalid://private-invalid")]
        try WorkspaceFile.encode(workspace).write(to: source)
        let invalid = try await cli([
            "run", source.path, "--format", "native", "--dry-run", "--json",
        ])
        XCTAssertEqual(invalid.status, 2)
    }

    func testHTMLPreservesNativeAndSavedSelectionsByIDAndDesktopRunSettings() async throws {
        guard let base = ProcessInfo.processInfo.environment["RILL_TEST_BASE_URL"] else {
            throw XCTSkip("Fixture required")
        }
        let root = try directory()
        let source = root.appendingPathComponent("private-source.json")
        let selected = RequestCollection(name: "private-collection")
        let environment = Environment(name: "private-env")
        var first = request(base + "/echo", collection: selected.id)
        first.name = "private-label"
        let second = request(base + "/echo")
        var workspace = Workspace()
        workspace.collections = [selected]
        workspace.environments = [environment]
        workspace.selectedEnvironmentID = environment.id
        workspace.requests = [first, second]
        try WorkspaceFile.encode(workspace).write(to: source)
        let saved = ["--workspace", source.path]
        let cases: [([String], String, Bool)] = [
            (
                ["run", source.path, "--format", "native", "--collection", selected.name],
                "--format native --collection \(selected.id)", false
            ),
            (["run-request", first.name] + saved, "rill run-request \(first.id)", false),
            (["run-folder", selected.name] + saved, "rill run-folder \(selected.id)", false),
            (
                ["run-collection", selected.name] + saved, "rill run-collection \(selected.id)",
                false
            ),
            (
                ["run-collection", "--all-saved", "--execution-limit", "2"] + saved,
                "rill run-collection --all-saved", true
            ),
        ]
        for (arguments, command, all) in cases {
            let html = root.appendingPathComponent(UUID().uuidString + ".html")
            let run = try await cli(
                arguments + ["--report", html.path, "--report-format", "html", "--cookies"])
            XCTAssertEqual(run.status, 0, String(decoding: run.diagnostics, as: UTF8.self))
            let text = try String(contentsOf: html, encoding: .utf8)
            XCTAssertTrue(text.contains(command), command)
            XCTAssertTrue(text.contains("--environment \(environment.id)"))
            XCTAssertTrue(text.contains("--cookies"))
            XCTAssertTrue(text.contains("/requests/0"))
            XCTAssertEqual(text.contains("/requests/1"), all)
            XCTAssertEqual(text.contains(second.id.uuidString), all)
            XCTAssertEqual(text.contains("--execution-limit 2"), all)
            XCTAssertFalse(text.contains("private-"))
            XCTAssertFalse(text.contains(base))
        }
        for invalid in [
            ["run-collection", "--all-saved"],
            ["run-collection", selected.name, "--all-saved"] + saved,
            ["run-request", first.name, "--all-saved"] + saved,
            ["run-collection", "--all-saved", "--execution-limit", "0"] + saved,
            ["run", source.path, "--format", "native", "--folder-pointer", "/item/1"],
        ] {
            let result = try await cli(invalid)
            XCTAssertEqual(result.status, 2)
        }
    }

    func testNativeFailureExitCodesAndMissingSecrets() async throws {
        guard let base = ProcessInfo.processInfo.environment["RILL_TEST_BASE_URL"] else {
            throw XCTSkip("Fixture required")
        }
        let root = try directory()
        let source = root.appendingPathComponent("native.json")
        var workspace = Workspace()
        var selected = request(base + "/echo")
        selected.expectedStatus = "201"
        workspace.requests = [selected]
        try WorkspaceFile.encode(workspace).write(to: source)
        let assertion = try await cli(["run", source.path, "--format", "native", "--json"])
        XCTAssertEqual(assertion.status, 4)
        selected.expectedStatus = ""
        selected.url = "http://127.0.0.1:1"
        workspace.requests = [selected]
        try WorkspaceFile.encode(workspace).write(to: source)
        let transport = try await cli(["run", source.path, "--format", "native", "--json"])
        XCTAssertEqual(transport.status, 3)
        selected.url = base + "/echo"
        selected.auth = .bearer
        selected.credential = "{{secret:missing-fixture}}"
        workspace.requests = [selected]
        try WorkspaceFile.encode(workspace).write(to: source)
        let missing = try await cli(["run", source.path, "--format", "native", "--json"])
        XCTAssertEqual(missing.status, 2)
        XCTAssertFalse(
            String(decoding: missing.output + missing.diagnostics, as: UTF8.self).contains(
                "missing-fixture"))
    }
    func testNativeFormatOptionsAndOfflineBlockersNeverWriteArtifacts() async throws {
        let root = try directory()
        let source = root.appendingPathComponent("native.json")
        let report = root.appendingPathComponent("report.json")
        var workspace = Workspace()
        workspace.requests = [request("http://127.0.0.1:1")]
        let input = try WorkspaceFile.encode(workspace)
        try input.write(to: source)
        for options in [
            [], ["--format", "unknown"], ["--format", "native", "--folder", "/private-folder"],
            ["--format", "native", "--environment-file", "private-file"],
            ["--format", "native", "--collection", "private-missing"],
            ["--format", "native", "--report", source.path, "--overwrite"],
        ] {
            let result = try await cli(["run", source.path] + options)
            XCTAssertEqual(result.status, 2)
            XCTAssertEqual(try Data(contentsOf: source), input)
        }
        var hook = RequestHook()
        hook.enabled = true
        hook.source = #"[{"op":"private-invalid"}]"#
        var later = request("http://127.0.0.1:1")
        later.postHook = hook
        workspace.requests.append(later)
        try WorkspaceFile.encode(workspace).write(to: source)
        let blocked = try await cli([
            "run", source.path, "--format", "native", "--report", report.path, "--json",
        ])
        XCTAssertEqual(blocked.status, 2)
        XCTAssertTrue(blocked.output.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: report.path))
        XCTAssertFalse(
            String(decoding: blocked.diagnostics, as: UTF8.self).contains("private-invalid"))
        var tls = TLSProfile()
        tls.mode = .insecure
        workspace.requests = [request("http://127.0.0.1:1")]
        workspace.requests[0].tlsProfileID = tls.id
        workspace.tlsProfiles = [tls]
        try WorkspaceFile.encode(workspace).write(to: source)
        let insecure = try await cli([
            "run", source.path, "--format", "native", "--report", report.path,
        ])
        XCTAssertEqual(insecure.status, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: report.path))
        let optedIn = try await cli([
            "run", source.path, "--format", "native", "--allow-insecure", "--report", report.path,
        ])
        XCTAssertEqual(optedIn.status, 3)
        XCTAssertTrue(FileManager.default.fileExists(atPath: report.path))
    }
}
