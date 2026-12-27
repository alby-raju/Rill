import XCTest

@testable import RillCore

@MainActor final class OAuthCLITests: XCTestCase {
    private func cli(
        _ args: [String], secret: String? = "fixture-oauth-secret", status: Int32 = 0,
        expectedDiagnostic: String? = nil
    ) async throws -> Data {
        guard let path = ProcessInfo.processInfo.environment["RILL_TEST_CLI_PATH"] else {
            throw XCTSkip("CLI fixture required")
        }
        let result = try await BoundedProcess.run(
            executable: URL(fileURLWithPath: path), arguments: args,
            environment: secret.map { ["RILL_OAUTH_SECRET_ORDERS_CI": $0] } ?? [:])
        let log = String(decoding: result.output + result.diagnostics, as: UTF8.self)
        XCTAssertEqual(result.status, status, log)
        if let expectedDiagnostic {
            XCTAssertTrue(
                String(decoding: result.diagnostics, as: UTF8.self).contains(expectedDiagnostic),
                log)
        }
        for marker in ["fixture-oauth-secret", "fixture-issued-token", "fixture-private-error"] {
            XCTAssertFalse(log.contains(marker))
        }
        return result.output
    }

    private func options(_ origin: String, path: String = "/oauth/token") -> [String] {
        [
            "--oauth-endpoint", origin + path, "--oauth-client-id", "fixture-oauth-client",
            "--oauth-origin", origin, "--oauth-client-secret-name", "orders-ci",
            "--oauth-scope", "orders.read", "--json",
        ]
    }

    private func fixture() throws -> (String, String) {
        let env = ProcessInfo.processInfo.environment
        let root = try XCTUnwrap(env["RILL_TEST_TLS_DIR"])
        return (try XCTUnwrap(env["RILL_TEST_TLS_URL"]), root + "/ca.pem")
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testVerifiedClientCredentialsInHeaderAndBodyAndIndependentIssuerTrust() async throws {
        let (origin, ca) = try fixture()
        let request = ["request", origin + "/oauth/protected"]
        let base = request + options(origin)
        let trust = ["--ca-cert", ca, "--oauth-ca-cert", ca]
        for method in ["basic", "body"] {
            let output = try await cli(base + trust + ["--oauth-client-auth", method])
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? [String: Any])
            XCTAssertEqual(json["status"] as? Int, 200)
        }
        _ = try await cli(base + trust, secret: "wrong", status: 3)
        _ = try await cli(
            base + ["--ca-cert", ca], status: 3, expectedDiagnostic: "--oauth-ca-cert")
        let wrongCA = URL(fileURLWithPath: ca).deletingLastPathComponent().appendingPathComponent(
            "client.pem")
        _ = try await cli(
            base + ["--ca-cert", ca, "--oauth-ca-cert", wrongCA.path],
            status: 3, expectedDiagnostic: "--oauth-ca-cert")
        _ = try await cli(base + ["--oauth-ca-cert", ca], status: 3)
        _ = try await cli(request + options(origin, path: "/oauth/redirect") + trust, status: 3)
        _ = try await cli(
            ["request", origin + "/redirect-cross"] + options(origin) + trust, status: 3)
    }

    func testOfflineAndInvalidFlagsNeverRequireARealSecretOrWorkspace() async throws {
        let origin = "https://api.example.test"
        let base = ["request", origin + "/me"] + options(origin)
        let output = try await cli(
            base + ["--offline", "--oauth-ca-cert", "/missing/file"], secret: nil)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? [String: Any])
        XCTAssertEqual(json["deferredCredentials"] as? Bool, true)
        _ = try await cli(base, secret: nil, status: 2)
        _ = try await cli(
            ["request", "https://other.example.test/me"] + options(origin), status: 2)
        for conflict in [
            ["--insecure"], ["--session", "unused"], ["--oauth-client-auth", "unknown"],
            ["--header", "Authorization: Bearer other"], ["--header", "Host: other.test"],
            ["--offline", "--raw-preview"], ["--save-test", "unused"],
        ] {
            _ = try await cli(base + conflict, status: 2)
        }
        _ = try await cli(["doctor"] + options(origin), status: 2)
        _ = try await cli(
            [
                "oauth-client", "--client-id", "example", "--client-secret-name", "same",
                "--save-secret", "same", "--endpoint", origin + "/token",
                "--workspace", "/missing/workspace.json",
            ], status: 2)
    }

    func testNativeRunRenewsAnExpiredGrantBetweenIterations() async throws {
        let (origin, ca) = try fixture()
        let source = try temporaryDirectory().appendingPathComponent("renew.json")
        var workspace = Workspace()
        var draft = RequestDraft()
        draft.url = origin + "/oauth/consume"
        workspace.requests = [draft]
        try WorkspaceFile.encode(workspace).write(to: source)
        // The fixture issues unique single-use grants with a three-second lifetime.
        // The second visit must present a different token from the same invocation.
        let args =
            [
                "run", source.path, "--format", "native", "--ca-cert", ca, "--oauth-ca-cert", ca,
                "--iterations", "2", "--delay", "3100",
            ] + options(origin, path: "/oauth/short-token")
        let output = try await cli(args)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? [String: Any])
        XCTAssertEqual(json["attempts"] as? Int, 2)
        XCTAssertEqual(json["passed"] as? Bool, true)
    }

    func testFileRunsUseFinalOriginAndNeverExportOAuthMaterial() async throws {
        let (origin, ca) = try fixture()
        let folder = try temporaryDirectory()
        let source = folder.appendingPathComponent("input.json")
        let original = "https://api.example.test/oauth/protected"
        for format in ["postman", "native"] {
            if format == "postman" {
                try JSONSerialization.data(withJSONObject: [
                    "info": [
                        "schema":
                            "https://schema.getpostman.com/json/collection/v2.1.0/collection.json",
                        "name": "OAuth",
                    ],
                    "item": [
                        ["name": "protected", "request": ["method": "GET", "url": original]]
                    ],
                ]).write(to: source)
            } else {
                var workspace = Workspace()
                var draft = RequestDraft()
                draft.url = original
                workspace.requests = [draft]
                try WorkspaceFile.encode(workspace).write(to: source)
            }
            let base = ["run", source.path, "--format", format] + options(origin)
            let args = base + ["--server", origin, "--ca-cert", ca, "--oauth-ca-cert", ca]
            _ = try await cli(base + ["--dry-run"], secret: nil, status: 2)
            // Even without a server override, a statically mismatched target must fail
            // at preparation, before attempting the untrusted issuer or opening a report.
            _ = try await cli(base, status: 2, expectedDiagnostic: "No requests sent")
            let plan = try await cli(args + ["--dry-run"], secret: nil)
            let offline = try XCTUnwrap(JSONSerialization.jsonObject(with: plan) as? [String: Any])
            let steps = try XCTUnwrap(offline["steps"] as? [[String: Any]])
            XCTAssertEqual(steps.first?["runtimeValidationDeferred"] as? Bool, true)
            let report = folder.appendingPathComponent(format + ".html")
            let variables = folder.appendingPathComponent(format + ".json")
            let result = try await cli(
                args + [
                    "--iterations", "2", "--report", report.path, "--report-format", "html",
                    "--export-environment", variables.path,
                ])
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: result) as? [String: Any])
            XCTAssertEqual(json["attempts"] as? Int, 2)
            for file in [source, report, variables] {
                let exported = try String(contentsOf: file, encoding: .utf8)
                XCTAssertFalse(exported.contains("fixture-oauth-secret"))
                XCTAssertFalse(exported.contains("fixture-issued-token"))
            }
        }
    }
}
