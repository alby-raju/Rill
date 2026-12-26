import Foundation
import XCTest

@testable import RillCore

@MainActor final class TerminalSessionEditorTests: XCTestCase {
    private let origin = "https://api.example.test"
    private func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func put(_ text: String, in root: URL) throws -> URL {
        let file = root.appendingPathComponent(UUID().uuidString)
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return file
    }

    private func invoke(
        _ action: String, _ root: URL, file: URL? = nil, name: String? = nil,
        address: String? = nil, status: Int32 = 0
    ) async throws -> String {
        guard let executable = ProcessInfo.processInfo.environment["RILL_TEST_CLI_PATH"] else {
            throw XCTSkip("Built CLI required")
        }
        var args = [
            "httpie", "cli", "sessions", action, "--origin", address ?? origin, "--session",
            root.appendingPathComponent("saved.rill").path,
        ]
        if let file { args += ["--file", file.path] }
        if let name { args += ["--name", name] }
        let result = try await BoundedProcess.run(
            executable: URL(fileURLWithPath: executable),
            arguments: args, environment: ["RILL_HTTP_CONFIG_DIR": root.path])
        let response = String(decoding: result.output + result.diagnostics, as: UTF8.self)
        XCTAssertEqual(result.status, status, response)
        XCTAssertFalse(response.contains("PRIVATE"))
        for secret in [
            "PRIVATE_TOKEN", "PRIVATE_PASSWORD", "PRIVATE_COOKIE", "PRIVATE_HEADER", "PRIVATE_EDIT",
            "X-Bad: bad",
        ] {
            XCTAssertFalse(response.contains(secret))
        }
        XCTAssertFalse(response.contains(root.path))
        if status != 0 { XCTAssertTrue(result.output.isEmpty) }
        return response
    }

    private let document = #"""
        {"__meta__":{"httpie":"3.2.4","about":"HTTPie session file"},
         "auth":{"type":"bearer","raw_auth":"PRIVATE_TOKEN"},
         "headers":[{"name":"X-Demo","value":"PRIVATE_HEADER"}],
         "cookies":[{"name":"demo","value":"PRIVATE_COOKIE","secure":true,"path":"/","domain":null,"expires":null}]}
        """#

    func testNativeImportMasksAndReplaysChangesUnderTheSessionLock() async throws {
        let root = try directory()
        let source = try put(document, in: root)
        let result = try await invoke("import", root, file: source)
        XCTAssertTrue(result.contains("authorization"))
        XCTAssertTrue(result.contains("[redacted]"))
        let file = root.appendingPathComponent("saved.rill")
        let key = root.appendingPathComponent("sessions/session.key")
        let original = try Data(contentsOf: file)
        XCTAssertNil(original.range(of: Data("PRIVATE".utf8)))
        XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), document)
        let inspect = try await invoke("inspect", root)
        XCTAssertEqual(inspect, result)
        _ = try await invoke("import", root, file: source, status: 2)
        _ = try await invoke("inspect", root, address: "https://api.example.test:8443", status: 2)
        XCTAssertEqual(try Data(contentsOf: file), original)
        do {
            let locked = try PersistentCookieSession(file: file, keyFile: key)
            var probe = URLRequest(url: try XCTUnwrap(URL(string: origin + "/")))
            try locked.jar.prepare(&probe, insecure: false)
            XCTAssertEqual(probe.value(forHTTPHeaderField: "Authorization"), "Bearer PRIVATE_TOKEN")
            XCTAssertEqual(probe.value(forHTTPHeaderField: "X-Demo"), "PRIVATE_HEADER")
            XCTAssertEqual(probe.value(forHTTPHeaderField: "Cookie"), "demo=PRIVATE_COOKIE")
            _ = try await invoke("remove-cookie", root, name: "demo", status: 2)
            withExtendedLifetime(locked) {}
        }
        let secret = try put("PRIVATE_EDIT\r\n", in: root)
        _ = try await invoke("set-header", root, file: secret, name: "X-Demo")
        _ = try await invoke("set-cookie", root, file: secret, name: "added")
        _ = try await invoke("remove-header", root, name: "AUTHORIZATION")
        _ = try await invoke("remove-cookie", root, name: "demo")
        let saved = try PersistentCookieSession(file: file, keyFile: key)
        XCTAssertEqual(saved.editingHeaders, ["x-demo": "PRIVATE_EDIT"])
        XCTAssertEqual(saved.jar.cookies.map(\.value), ["PRIVATE_EDIT"])
        XCTAssertTrue(saved.jar.cookies.first?.isSecure == true)
    }

    func testDigestNeedsTheTerminalSenderAndCanBeClearedWithoutRevealingItsValue() async throws {
        let root = try directory()
        let digest = document.replacingOccurrences(of: "bearer", with: "digest")
            .replacingOccurrences(of: "PRIVATE_TOKEN", with: "user:PRIVATE_PASSWORD")
            .replacingOccurrences(of: "X-Demo", with: "Accept")
        let result = try await invoke("import", root, file: put(digest, in: root))
        XCTAssertTrue(result.contains("authorization"))
        let inspect = try await invoke("inspect", root)
        XCTAssertEqual(inspect, result)
        let session = root.appendingPathComponent("saved.rill")
        let key = root.appendingPathComponent("sessions/session.key")
        let original = try Data(contentsOf: session)
        XCTAssertNil(original.range(of: Data("PRIVATE".utf8)))
        XCTAssertThrowsError(try PersistentCookieSession(file: session, keyFile: key))
        do {
            let saved = try PersistentCookieSession(
                file: session, keyFile: key, persistHeaders: [], terminal: true, readOnly: true)
            XCTAssertEqual(saved.digest, "user:PRIVATE_PASSWORD")
            XCTAssertEqual(saved.editingHeaders, ["accept": "PRIVATE_HEADER"])
            XCTAssertThrowsError(try saved.save())
            XCTAssertEqual(try Data(contentsOf: session), original)
        }
        _ = try await invoke("remove-header", root, name: "Authorization")
        let saved = try PersistentCookieSession(file: session, keyFile: key)
        XCTAssertNil(saved.digest)
        XCTAssertEqual(saved.editingHeaders, ["accept": "PRIVATE_HEADER"])
    }

    func testImportedRepeatsKeepWireOrderAndReplaceTogether() async throws {
        let root = try directory()
        let repeated = document.replacingOccurrences(
            of: #"{"type":"bearer","raw_auth":"PRIVATE_TOKEN"}"#, with: "{}"
        )
        .replacingOccurrences(
            of: #""value":"PRIVATE_HEADER"}"#,
            with:
                #""value":"PRIVATE_HEADER"},{"name":"x-demo","value":"PRIVATE_EDIT"},{"name":"Authorization","value":"Bearer PRIVATE_TOKEN"}"#
        )
        let report = try await invoke("import", root, file: put(repeated, in: root))
        XCTAssertEqual(report.components(separatedBy: "x-demo").count, 3)
        let session = root.appendingPathComponent("saved.rill")
        let key = root.appendingPathComponent("sessions/session.key")
        do {
            let saved = try PersistentCookieSession(
                file: session, keyFile: key, persistHeaders: [], terminal: true, readOnly: true)
            XCTAssertEqual(saved.editingHeaders["x-demo"], "PRIVATE_HEADER")
            XCTAssertEqual(saved.extraValues, ["x-demo": ["PRIVATE_EDIT"]])
        }
        _ = try await invoke("set-header", root, file: put("replacement", in: root), name: "x-demo")
        let saved = try PersistentCookieSession(file: session, keyFile: key)
        XCTAssertEqual(saved.editingHeaders["x-demo"], "replacement")
        XCTAssertTrue(saved.extraValues.isEmpty)
    }

    func testBasicImportAndUnsupportedInputsFailWithoutWritingNewSession() async throws {
        let root = try directory()
        for invalid in [
            document.replacingOccurrences(of: "3.2.4", with: "3.0.0"),
            document.replacingOccurrences(of: "bearer", with: "digest"),
            document.replacingOccurrences(of: "bearer", with: "third-party"),
            document.replacingOccurrences(of: "X-Demo", with: "Cookie"),
            document.replacingOccurrences(of: "\"domain\":null", with: "\"domain\":\"other.test\""),
            document.replacingOccurrences(
                of: "\"domain\":null", with: "\"domain\":null,\"domain\":null"),
            document.replacingOccurrences(of: "\"secure\":true", with: "\"secure\":1"),
            document.replacingOccurrences(
                of: "\"secure\":true", with: "\"secure\":true,\"other\":false"),
        ] {
            let file = try put(invalid, in: root)
            _ = try await invoke("import", root, file: file, status: 2)
        }
        let basic = document.replacingOccurrences(of: "bearer", with: "basic")
            .replacingOccurrences(of: "PRIVATE_TOKEN", with: "user:PRIVATE_PASSWORD")
        let file = try put(basic, in: root)
        _ = try await invoke(
            "import", root, file: file, address: "http://api.example.test", status: 2)
        for unsafe in [
            "https://*.example.test", "https://user@example.test", "https://example.test/path",
            "https://example.test:/",
        ] {
            _ = try await invoke("import", root, file: file, address: unsafe, status: 2)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        _ = try await invoke("import", root, file: file, status: 2)
        let session = root.appendingPathComponent("saved.rill")
        XCTAssertFalse(FileManager.default.fileExists(atPath: session.path))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        _ = try await invoke("import", root, file: file)
        let original = try Data(contentsOf: session)
        let injection = try put("PRIVATE\r\nX-Bad: bad", in: root)
        _ = try await invoke("set-header", root, file: injection, name: "X-Demo", status: 2)
        _ = try await invoke("set-cookie", root, file: injection, name: "demo", status: 2)
        XCTAssertEqual(try Data(contentsOf: session), original)
        let saved = try PersistentCookieSession(
            file: session, keyFile: root.appendingPathComponent("sessions/session.key"))
        XCTAssertEqual(
            saved.editingHeaders["authorization"],
            "Basic " + Data("user:PRIVATE_PASSWORD".utf8).base64EncodedString())
    }
}
