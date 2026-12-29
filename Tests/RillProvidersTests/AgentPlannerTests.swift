import Foundation
import XCTest

@testable import RillCore
@testable import RillIntelligence
@testable import RillProviders

extension XCTestCase {
    fileprivate func fixture(_ body: String) throws -> URL {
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

    /// Capture each invocation separately so the test can compare the actual
    /// stdin with the hosted providers' POST bodies. Nothing invokes a real Bob.
    func scriptedBob(_ replies: [String]) throws -> (model: BobModel, home: URL) {
        let executable = try fixture(
            #"""
            for reply in "$HOME"/*.reply; do
              if [ ! -f "$reply.stdin" ]; then
                /bin/cat > "$reply.stdin"
                exec /bin/cat "$reply"
              fi
            done
            exit 7
            """#)
        let home = executable.deletingLastPathComponent()
        for (index, reply) in replies.enumerated() {
            let envelope: [String: Any] = [
                "type": "result", "status": "success", "stats": ["tool_calls": 0],
                "last_message": reply,
            ]
            try JSONSerialization.data(withJSONObject: envelope).write(
                to: home.appendingPathComponent("\(index).reply"))
        }
        return (BobModel(executable: executable, key: "demo", team: "", home: home), home)
    }
}

final class AgentPlannerTests: XCTestCase, @unchecked Sendable {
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
        let prompt = "Conversation data: load test 20 requests with concurrency 2"
        let reply = try await AgentPlanner.bob(
            prompt, executable: bob, key: "demo-private-key", team: "demo-123", home: home)
        XCTAssertEqual(reply, #"{"action":"load","count":20,"concurrency":2}"#)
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
                turn.input(limit: 12000), executable: program, key: "demo", team: "",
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
              *'selectEnvironment'*'Conversation data:'*'Use Staging'*)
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
        let provider = BobModel(
            executable: program, key: "demo", team: "", home: program.deletingLastPathComponent())
        let selected = try ProviderSelection(
            provider: provider, locale: "en", enabled: [.conversation, .edit])
        let grant = DisclosureGrant(turn: turn.id, provider: provider.profile.id)
        let reply = try await TaskAgent().respond(to: turn, using: selected, grant: grant)
        guard case .application(let call) = reply else {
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
            let adapter = BobModel(executable: bob, key: "demo", team: "", home: home)
            let turn = try AgentConversation(message: "What is HTTP?")
            let selected = try ProviderSelection(
                provider: adapter, locale: "en", enabled: [.conversation])
            do {
                _ = try await TaskAgent().respond(
                    to: turn, using: selected,
                    grant: DisclosureGrant(turn: turn.id, provider: adapter.profile.id))
                XCTFail("Rejected configuration reached the provider")
            } catch {
                XCTAssertEqual(error as? ProposalFailure, .unsafeConfiguration)
            }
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
