import Foundation
import XCTest

@testable import RillCore

final class AgentPlannerTests: XCTestCase, @unchecked Sendable {
    func testTrafficValidationKeepCountsAndServerPlaceholders() async throws {
        for command in [
            "Run this collection", "Execute this JSON against the selected server",
            "Run this request", "Send the selected server",
            "Run this collection against the selected server.", "Please run it once!",
        ] {
            let intent = try AgentPlanner.traffic(command)
            XCTAssertEqual(intent, AgentIntent(kind: .run), command)
        }
        for command in [
            "Load test 20 requests with concurrency 2",
            "Load test this API 20 times with 2 at a time",
            "Load test the selected server 20 times, 2 in parallel",
            "Run a load-test against the selected server with 20 requests at concurrency 2",
        ] {
            let intent = try AgentPlanner.traffic(command)
            XCTAssertEqual(intent, AgentIntent(kind: .load, count: 20, concurrency: 2), command)
        }
        let simple = try AgentPlanner.traffic("load test")
        XCTAssertEqual(simple, AgentIntent(kind: .load, count: 10))
        let maximum = try AgentPlanner.traffic(
            "Load test 500 requests with concurrency 10")
        XCTAssertEqual(maximum, AgentIntent(kind: .load, count: 500, concurrency: 10))
    }

    func testSingleRunAndPerformanceLimits() async throws {
        for prompt in [
            "Hey, let's run this particular request", "Run request", "run this attached JSON file",
            "Could you please send my current request again?", "Hi Rill, let’s try this API",
            "I’d like to execute the attached Postman collection", "run it again",
            "GET the selected server", "Could you check if the service is up?",
            "Can you see whether my API responds?",
        ] {
            let intent = try AgentPlanner.traffic(prompt)
            XCTAssertEqual(intent, AgentIntent(kind: .run), prompt)
        }
        for prompt in [
            "Load test this", "Performance test this", "Do a performance test of this API",
            "Please run a perf test on this particular endpoint",
            "Let's benchmark this request again",
        ] {
            let intent = try AgentPlanner.traffic(prompt)
            XCTAssertEqual(intent, AgentIntent(kind: .load, count: 10), prompt)
        }
    }

    func testQuantitiesByRoleInsteadOfPosition() async throws {
        let expected = AgentIntent(kind: .load, count: 20, concurrency: 2)
        let json = #"{"action":"load","count":20,"concurrency":2}"#
        for prompt in [
            "With concurrency 2 run 20 iterations", "With concurrency two, run twenty iterations",
            "Perf test this with 20 reqs, 2 in parallel", "Run 20 iters with conc 2",
            "Two at a time, run this twenty times", "Please run this 20x with two workers",
            "Use two concurrent requests to load test this API for twenty iterations",
            "Please run a load-test with a concurrency of two and twenty requests",
            "Run twenty requests in groups of two",
            "Do a performance test of this API 20 times with 2 at once",
        ] {
            let intent = try AgentPlanner.traffic(prompt)
            XCTAssertEqual(intent, expected, prompt)
            XCTAssertEqual(try AgentPlanner.proposal(json, for: prompt), expected, prompt)
        }
        let parallel = try AgentPlanner.traffic(
            "Please test this 3 times in parallel")
        XCTAssertEqual(parallel, AgentIntent(kind: .load, count: 3, concurrency: 3))
        for (prompt, count) in [
            ("Run this request 20 times", 20), ("Run this request twice", 2),
            ("Repeat this twenty-five times", 25),
            ("Load test this one hundred and twenty three times", 123),
            ("Run five hundred iterations", 500),
        ] {
            let intent = try AgentPlanner.traffic(prompt)
            XCTAssertEqual(intent, AgentIntent(kind: .load, count: count), prompt)
        }
    }

    func testFlexibleProviderWordingCannotChangeRequestedTraffic() throws {
        let prompt =
            "Could you see whether the service responds by calling it five times, two at a time?"
        let valid = #"{"action":"load","count":5,"concurrency":2}"#
        XCTAssertEqual(
            try AgentPlanner.proposal(valid, for: prompt),
            AgentIntent(kind: .load, count: 5, concurrency: 2))
        for response in [
            #"{"action":"load","count":5,"concurrency":1}"#,
            #"{"action":"load","count":6,"concurrency":2}"#,
            #"{"action":"run","count":1,"concurrency":1}"#,
        ] {
            XCTAssertThrowsError(try AgentPlanner.proposal(response, for: prompt))
        }
        let single = #"{"action":"run","count":1,"concurrency":1}"#
        let load = #"{"action":"load","count":10,"concurrency":1}"#
        XCTAssertThrowsError(
            try AgentPlanner.proposal(load, for: "Can you see if this API is reachable?"))
        XCTAssertThrowsError(try AgentPlanner.proposal(single, for: "Performance test this"))
        XCTAssertThrowsError(try AgentPlanner.proposal(single, for: "Tell me a joke"))
        let natural = "Could you give the active endpoint a quick spin for me?"
        XCTAssertEqual(try AgentPlanner.proposal(single, for: natural), AgentIntent(kind: .run))
        XCTAssertThrowsError(try AgentPlanner.proposal(load, for: natural))
    }

    func testNoGuessingOnNegativesConflictsOrUnsupportedScheduling() async {
        for prompt in [
            "Don't run this", "Skip this request", "Would you mind NOT running it?",
            "Please never send it", "Can you not load test this?",
            "No, run it", "Run this or that", "Explain how to run this request",
            "Run this twice or three times", "run this once and then run it again",
            "Run this every two seconds", "Performance test this for two minutes",
            "Run 2 iterations with concurrency three", "Run 3 iterations with concurrency 0",
            "Load test six hundred times", "Load test five hundred and one requests",
            "run twenty times with eleven workers", "load test this with zero workers",
            "Run this with concurrency 2", "Run this with two or three workers",
            "load test this for twenty requests with concurrency two and concurrency three",
            "test this with concurrency", "run this -2 times", "Run this 1.5 times",
        ] {
            do {
                _ = try AgentPlanner.traffic(prompt)
                XCTFail("Accepted \(prompt)")
            } catch {}
            XCTAssertThrowsError(
                try AgentPlanner.proposal(
                    #"{"action":"run","count":1,"concurrency":1}"#, for: prompt), prompt)
        }
    }

    func testTrafficValidationRejectAmbiguityAndOutOfRangeCounts() async {
        for command in [
            "Do not run", "Run this request 20", "load test 501 requests",
            "load test 0 requests", "load test 2 requests with concurrency 3",
            "load test 60 requests with concurrency 11", "load test 1,000 requests",
            "load test 10000000000000000000000000 times", "load test 1.5 requests",
            "load test 20 requests with concurrency 0", "run and delete the collection",
        ] {
            do {
                _ = try AgentPlanner.traffic(command)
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
              *'Conversation data: load test 20 requests with concurrency 2') ;;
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

    func testBobConversesWithoutATargetThenUsesSanitizedContextForAnEdit() async throws {
        let program = try fixture(
            #"""
            text=$(/bin/cat)
            case "$text" in
              *hidden.test*|*hidden-key*|*@*) exit 8 ;;
              *'Can you draft one'*'Which payload'*|*'Which payload'*'Can you draft one'*)
                printf '%s\n' '{"type":"result","status":"success","stats":{"tool_calls":0},"last_message":"{\"action\":\"edit\",\"edit\":{\"kind\":\"json\",\"value\":\"{}\"}}"}' ;;
              *'What can you do?'*)
                printf '%s\n' '{"type":"result","status":"success","stats":{"tool_calls":0},"last_message":"{\"action\":\"answer\",\"message\":\"I can help with APIs. Which payload do you need?\"}"}' ;;
              *) exit 7 ;;
            esac
            """#)
        func ask(_ turn: AgentConversation) async throws -> AgentReply {
            let answer = try await AgentPlanner.bob(
                turn.input(for: .bob), executable: program, key: "demo", team: "",
                home: program.deletingLastPathComponent())
            return try turn.interpret(answer)
        }
        let first = try AgentConversation(message: "Hey! What can you do?")
        let reply = try await ask(first)
        XCTAssertEqual(reply, .answer("I can help with APIs. Which payload do you need?"))
        var history = AgentConversation.History()
        history.record(first, reply: reply)
        var draft = RequestDraft()
        draft.credential = "hidden-key"
        draft.url = "https://hidden.test/data"
        let second = try AgentConversation(
            message: "Can you draft one for me?", history: history, current: draft)
        guard case .edit(let proposal) = try await ask(second) else {
            return XCTFail("Expected an unsent draft proposal")
        }
        XCTAssertEqual(try proposal.applying(to: draft).body, "{}")
        XCTAssertEqual(draft.body, "")
    }

    func testBobReceivesActionCatalogWithoutWorkspaceContents() async throws {
        let program = try fixture(
            #"""
            text=$(/bin/cat)
            case "$text" in
              *HiddenProject*|*hidden.test*|*private-value*) exit 8 ;;
              *'selectEnvironment: Target environment.'*'Conversation data:'*'Use Staging'*)
                printf '%s\n' '{"type":"result","status":"success","stats":{"tool_calls":0},"last_message":"{\"action\":\"application\",\"tool\":\"selectEnvironment\",\"target\":\"Staging\",\"value\":\"\"}"}' ;;
              *) exit 7 ;;
            esac
            """#)
        var workspace = Workspace()
        var staging = Environment(name: "Staging")
        staging.variables = [Field(name: "token", value: "private-value")]
        workspace.environments = [staging]
        var draft = RequestDraft()
        draft.name = "HiddenProject"
        draft.url = "https://hidden.test/data"
        workspace.requests = [draft]
        let turn = try AgentConversation(
            message: "Use Staging", workspace: workspace,
            capabilities: [.init("selectEnvironment", "Target environment.", arguments: .target)])
        let response = try await AgentPlanner.bob(
            turn.input(for: .bob), executable: program, key: "demo", team: "",
            home: program.deletingLastPathComponent(), capabilities: turn.capabilities)
        guard case .application(let call) = try turn.interpret(response) else {
            return XCTFail("Expected one environment proposal")
        }
        XCTAssertEqual(call.tool, "selectEnvironment")
        XCTAssertEqual(call.target, "Staging")
        XCTAssertTrue(call.value.isEmpty)
        XCTAssertNil(workspace.selectedEnvironmentID)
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
