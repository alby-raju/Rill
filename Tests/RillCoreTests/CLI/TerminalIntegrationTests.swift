import Foundation
import XCTest

@testable import RillCore

@MainActor final class TerminalIntegrationTests: XCTestCase {
    private func run(
        _ arguments: [String], input: Data = Data(), environment: [String: String] = [:]
    ) async throws -> ProcessRunResult {
        guard let path = ProcessInfo.processInfo.environment["RILL_TEST_CLI_PATH"] else {
            throw XCTSkip("CLI fixture required")
        }
        return try await BoundedProcess.run(
            executable: URL(fileURLWithPath: path), arguments: ["httpie"] + arguments,
            input: input, environment: environment)
    }
    private func fixture() throws -> URL {
        // macOS keeps /var as a symlink even after URL resolution. Use the
        // physical path so this fixture passes the same checks as a runtime.
        let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent(UUID().uuidString)
        let directory = root.appendingPathComponent("trusted bin")
        try FileManager.default.createDirectory(
            at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        let executable = directory.appendingPathComponent("http")
        let fixture = #"""
            #!/bin/sh
            if [ "$1" = "terminate" ]; then
                kill -TERM $$
                exit 98
            fi
            printf '%s\n' "$@" "$HTTPIE_CONFIG_DIR" "${PYTHONPATH-unset}"
            /bin/cat
            printf 'diagnostics' >&2
            exit 41
            """#
        try Data(fixture.utf8).write(to: executable)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return directory
    }

    func testExplicitRuntimePreservesLiteralArgumentsInputAndStatus() async throws {
        let directory = try fixture()
        let result = try await run(
            [
                "--runtime-dir", directory.path, "http", "--flag", "two words", "$(echo changed)",
                "x;y",
            ],
            input: Data([0, 255, 9]),
            environment: ["HTTPIE_CONFIG_DIR": "fixture-profile", "PYTHONPATH": "unwanted"])
        XCTAssertEqual(result.status, 41)
        let expected = "--flag\ntwo words\n$(echo changed)\nx;y\nfixture-profile\nunset\n"
        XCTAssertEqual(result.output, Data(expected.utf8) + Data([0, 255, 9]))
        XCTAssertEqual(String(decoding: result.diagnostics, as: UTF8.self), "diagnostics")
    }

    func testExternalExecutorRestoresSignalHandling() async throws {
        let directory = try fixture()
        let result = try await run(["--runtime-dir", directory.path, "http", "terminate"])
        XCTAssertEqual(result.status, SIGTERM)
    }

    func testNoAutomaticRuntimeLookupAndUnsafePathsFailClosed() async throws {
        let directory = try fixture()
        let parent = directory.deletingLastPathComponent()
        let alias = parent.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: directory)
        let executable = directory.appendingPathComponent("http")
        try FileManager.default.createSymbolicLink(
            at: directory.appendingPathComponent("httpie"), withDestinationURL: executable)
        let rejected = [
            ["plugins", "list"], ["--runtime-dir", ".", "http"],
            ["--runtime-dir", directory.path, "sh"],
            ["--runtime-dir", alias.path, "http"],
            ["--runtime-dir", directory.path, "httpie"],
            ["--runtime-dir", directory.path, "../http"],
            ["cli", "check-updates", "--unexpected"],
        ]
        for arguments in rejected {
            let result = try await run(
                arguments + ["PRIVATE_INPUT"], environment: ["PATH": directory.path])
            XCTAssertEqual(result.status, 2, "\(arguments)")
            XCTAssertTrue(result.output.isEmpty)
            XCTAssertFalse(
                String(decoding: result.diagnostics, as: UTF8.self).contains("PRIVATE_INPUT"))
        }
        for url in [executable, directory, parent] {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o772], ofItemAtPath: url.path)
            let result = try await run(["--runtime-dir", directory.path, "http"])
            XCTAssertEqual(result.status, 2)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
    }
}
