import Foundation
import XCTest

@testable import RillCore

final class AgentPlannerTests: XCTestCase, @unchecked Sendable {
    func testQuickCommandsKeepCountsAndServerPlaceholders() async throws {
        for command in [
            "Run this collection", "Execute this JSON against the selected server",
            "Run this request", "Send the selected server",
            "Run this collection against the selected server.", "Please run it once!",
        ] {
            let intent = try await AgentPlanner.plan(command, provider: .local)
            XCTAssertEqual(intent, AgentIntent(kind: .run), command)
        }
        for command in [
            "Load test 20 requests with concurrency 2",
            "Load test this API 20 times with 2 at a time",
            "Load test the selected server 20 times, 2 in parallel",
            "Run a load-test against the selected server with 20 requests at concurrency 2",
        ] {
            let intent = try await AgentPlanner.plan(command, provider: .local)
            XCTAssertEqual(intent, AgentIntent(kind: .load, count: 20, concurrency: 2), command)
        }
        let simple = try await AgentPlanner.plan("load test", provider: .local)
        XCTAssertEqual(simple, AgentIntent(kind: .load, count: 10))
        let maximum = try await AgentPlanner.plan(
            "Load test 500 requests with concurrency 10", provider: .local)
        XCTAssertEqual(maximum, AgentIntent(kind: .load, count: 500, concurrency: 10))
    }

    func testQuickCommandsRejectAmbiguityAndOutOfRangeCounts() async {
        for command in [
            "Do not run", "Run this request 20 times", "load test 501 requests",
            "load test 0 requests", "load test 2 requests with concurrency 3",
            "load test 60 requests with concurrency 11", "load test 1,000 requests",
            "load test 10000000000000000000000000 times", "load test 1.5 requests",
            "load test 20 requests with concurrency 0", "run and delete the collection",
        ] {
            do {
                _ = try await AgentPlanner.plan(command, provider: .local)
                XCTFail(command)
            } catch {}
        }
    }

    func testProposalsRejectAlteredCountsExtraFieldsAndProviderInstructions() throws {
        let prompt = "load test 20 requests with concurrency 2"
        let valid = #"{"action":"load","count":20,"concurrency":2}"#
        XCTAssertEqual(
            try AgentPlanner.proposal(valid, for: prompt),
            AgentIntent(kind: .load, count: 20, concurrency: 2))
        XCTAssertThrowsError(try AgentPlanner.proposal(valid, for: "run this request"))
        XCTAssertThrowsError(try AgentPlanner.proposal(valid, for: "repeat my get 10 times"))
        for value in [
            #"{"action":"load","count":20,"concurrency":2,"url":"https://other.test"}"#,
            #"{"action":"load","count":20,"concurrency":2,"file":"unsafe"}"#,
            #"{"action":"load","count":20,"concurrency":2,"status":"passed"}"#,
            #"{"action":"load","count":20,"count":20,"concurrency":2}"#,
            #"{"action":"load","count":20.0,"concurrency":2}"#,
            #"{"action":"load","count":2e1,"concurrency":2}"#,
            #"{"action":"load","count":"20","concurrency":2}"#,
            #"{"action":"load","count":20,"concurrency":true}"#,
            #"{"action":"load","count":40,"concurrency":2}"#,
            #"{"action":"load","count":20,"concurrency":4}"#,
            #"{"action":"run","count":20,"concurrency":2}"#,
            #"{"action":"exec","count":20,"concurrency":2}"#,
            #"{"action":"load","count":20}"#, "{}",
            valid + " finished successfully", valid + valid,
        ] {
            XCTAssertThrowsError(try AgentPlanner.proposal(value, for: prompt), value)
        }
    }

    func testOllamaUsesIsolatedLocalGenerateRequest() throws {
        let request = try AgentPlanner.ollamaRequest("run this request", model: "demo:1")
        XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:11434/api/generate")
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(request.httpMethod, "POST")
        let body = try XCTUnwrap(
            JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(body.keys), ["system", "model", "prompt", "format", "stream"])
        XCTAssertEqual(body["prompt"] as? String, "run this request")
        XCTAssertEqual(body["format"] as? String, "json")
        XCTAssertEqual(body["stream"] as? Bool, false)
        XCTAssertThrowsError(try AgentPlanner.ollamaRequest("run this request", model: ""))
    }

    private func fixture(_ body: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "Agent fixture " + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("bob")
        try ("#!/bin/sh\nset -eu\n" + body + "\n").write(
            to: url, atomically: false, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }

    func testBobUsesOneTurnIsolatedDirectoryDisabledToolsAndStdin() async throws {
        let bob = try fixture(
            #"""
            [ "$#" -eq 15 ]
            [ "$1 $2 $3 $4 $5" = "run --format json --mode ask" ]
            [ "$6" = "--disable-tool-groups" ]
            [ "$7" = "read,edit,execute,browser,mcp,skill,todo,subagent,mode" ]
            [ "$8 $9 ${10} ${11}" = "--disable-mcp --disable-subagents --max-turns 1" ]
            [ "${12}" = "--config-dir" ]
            [ "${13}" -ef . ]
            [ "${14} ${15}" = "--team-id demo-123" ]
            [ -z "$(/bin/ls -A)" ]
            [ "$BOB_API_KEY" = "demo-private-key" ]
            [ -z "${USER-}" ]
            [ -z "${NODE_OPTIONS-}" ]
            text=$(/bin/cat)
            case "$text" in
              *'User text: load test 20 requests with concurrency 2') ;;
              *) exit 7 ;;
            esac
            printf '%s' "$PWD" > "$HOME/cwd"
            printf '%s\n' '{"type":"result","timestamp":"2026-12-01T16:00:00Z","status":"success","stats":{"task_id":"fixture","total_tokens":100,"tool_calls":0},"last_message":"{\"action\":\"load\",\"count\":20,\"concurrency\":2}"}'
            """#)
        let home = bob.deletingLastPathComponent()
        let prompt = "load test 20 requests with concurrency 2"
        let reply = try await AgentPlanner.bob(
            prompt, executable: bob, key: "demo-private-key", team: "demo-123", home: home)
        XCTAssertEqual(
            try AgentPlanner.proposal(reply, for: prompt),
            AgentIntent(kind: .load, count: 20, concurrency: 2))
        let directory = try String(contentsOf: home.appendingPathComponent("cwd"), encoding: .utf8)
        XCTAssertTrue(directory.contains("rill-bob-"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory))
    }

    func testFileReferencesShellSyntaxAndURLsNeverReachBob() async throws {
        let bob = try fixture("touch \"$0.invoked\"")
        for input in [
            "@private.txt", "Run @/etc/private", "/command", "Run $(whoami)",
            "Run | cat", "run\n/command", "Run https://example.test",
            "Run this; exit", "run --trust", "run {{secret:test}}", "Bearer hidden",
            String(repeating: "a", count: 1025),
        ] {
            do {
                _ = try await AgentPlanner.plan(
                    input, provider: .bob, executable: bob, bobKey: "demo-private-key")
                XCTFail("Unsafe input reached Bob")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("short instruction"))
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: bob.path + ".invoked"))
    }

    func testBobRefusesHooksAndInvalidSettingsBeforeStarting() async throws {
        let bob = try fixture("touch \"$0.invoked\"")
        let home = bob.deletingLastPathComponent()
        let settings = home.appendingPathComponent(".bob/settings/settings.json")
        try FileManager.default.createDirectory(
            at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        for content in [#"{"hooks":{"SessionStart":[]}}"#, "not-json"] {
            try content.write(to: settings, atomically: false, encoding: .utf8)
            do {
                _ = try await AgentPlanner.bob(
                    "run", executable: bob, key: "demo-private-key", team: "", home: home)
                XCTFail("Global hooks accepted")
            } catch { XCTAssertTrue(error.localizedDescription.contains("global hooks")) }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: bob.path + ".invoked"))
    }

    func testBobRejectsToolCallsMalformedOutputAndPrivateDiagnostics() async throws {
        for script in [
            #"echo '{"type":"result","status":"error","stats":{"tool_calls":0},"last_message":"private"}'"#,
            #"echo '{"type":"result","status":"success","stats":{"tool_calls":1},"last_message":"private"}'"#,
            #"echo '{"type":"result","status":"success","last_message":"private"}'"#,
            "echo private", "echo private >&2; exit 5",
        ] {
            let bob = try fixture("/bin/cat >/dev/null\n" + script)
            do {
                _ = try await AgentPlanner.bob(
                    "run", executable: bob, key: "demo-private-key", team: "",
                    home: bob.deletingLastPathComponent())
                XCTFail("Invalid output accepted")
            } catch {
                XCTAssertFalse(error.localizedDescription.contains("private"))
            }
        }
    }

    func testBobCancellationStopsRunningChild() async throws {
        let bob = try fixture("/bin/cat >/dev/null\ntouch \"$HOME/started\"\nexec /bin/sleep 15")
        let home = bob.deletingLastPathComponent()
        let task = Task {
            try await AgentPlanner.bob(
                "run", executable: bob, key: "demo-private-key", team: "", home: home)
        }
        defer { task.cancel() }
        let marker = home.appendingPathComponent("started").path
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: marker) {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancellation should interrupt Bob")
        } catch { XCTAssertTrue(error is CancellationError) }
    }
}
