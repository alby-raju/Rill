import Foundation
import XCTest

@testable import RillCore

final class HelpGuideTests: XCTestCase {
    private func guide() throws -> HelpGuide {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try HelpGuide(
            data: Data(contentsOf: root.appendingPathComponent("Sources/Rill/Resources/Help.json")))
    }

    func testTaskAndSetupQuestionsFindTheRightGuideWithoutAModel() throws {
        let guide = try guide()
        let topics = [
            "How do I get started?": "welcome", "What can you do?": "ask-rill",
            "How do I create a workspace?": "workspace",
            "What is Rill?": "basics",
            "How do I set up Rill?": "install",
            "How do I run my collection?": "runner",
            "How can I create a collection?": "collection",
            "How do I set up IBM Bob?": "bob",
            "How do I set up Apple Intelligence?": "apple",
            "How do I install the CLI?": "cli",
            "How do I import a Postman collection?": "import",
            "How do I export a collection?": "export",
            "How do I send feedback?": "contact",
            "How do I add a request header?": "headers",
            "How do I send a JSON body?": "payload",
            "How do I create an environment?": "environment",
            "How can I create a new request?": "request",
            "How do I rename a request?": "sidebar",
            "How do I send a GraphQL request?": "graphql",
            "What is a request?": "request",
            "Why did my test fail?": "checks",
            "How do I add a status check?": "checks",
            "How do I set up a local mock?": "mocks",
            "Where is the Save button?": "saving",
            "How do I run a collection?": "runner",
            "How can I compare responses?": "history",
            "How do I contact the maintainer?": "contact",
            "How do I fix a TLS certificate error?": "tls",
            "What does OAuth mean?": "oauth",
            "How do I back up a workspace?": "backup",
            "How do I turn off chat history?": "chat-history",
            "How do I set an environment variable?": "environment",
            "How do I preview a CLI run?": "cli-run",
            "Where do I add a bearer token?": "auth",
            "What changed in Rill?": "changes",
        ]
        for (question, id) in topics {
            let turn = try AgentConversation(message: question)
            XCTAssertEqual(guide.guidance(for: turn.instruction)?.id, id, question)
            XCTAssertNil(GuideCreation(turn))
        }
        XCTAssertEqual(guide.guidance(for: "What next?", following: "workspace")?.id, "collection")
        XCTAssertEqual(guide.search("POSTman").first?.id, "import")
        XCTAssertEqual(guide.search("grapHq").first?.id, "graphql")
        XCTAssertTrue(guide.search("zzzunknowntopic").isEmpty)
        for topic in guide.sections {
            XCTAssertEqual(guide.search(topic.title).first?.id, topic.id)
            for alias in topic.aliases ?? [] {
                XCTAssertEqual(guide.search(alias).first?.id, topic.id, alias)
            }
            if let prompt = topic.prompt {
                XCTAssertNoThrow(try AgentConversation(message: prompt), topic.id)
                if prompt.hasSuffix("?") {
                    XCTAssertNotNil(guide.guidance(for: prompt), prompt)
                }
            }
        }
    }

    func testNoInterceptionOfTargetsAndOperationalCommands() throws {
        let guide = try guide()
        for message in [
            "Performance test this", "Please run a collection", "Run the Practice collection",
            "Run all collections", "Show my collections",
            "What does this request do?", "What happened with my last run?",
            "What happened with the Checkout collection?", "Explain the Orders collection",
            "How did my last API call do?", "Open Settings", "Rename my collection to QA",
            "Don't create a workspace", "Delete my workspace", "Run https://example.test",
        ] {
            XCTAssertNil(guide.guidance(for: message), message)
            XCTAssertNil(GuideCreation(try AgentConversation(message: message)), message)
        }
    }

    func testExplicitLocalCreationAndFollowUp() throws {
        for kind in ["workspace", "collection"] {
            let unnamed = try AgentConversation(message: "Hey, can you just create me a \(kind)?")
            XCTAssertEqual(GuideCreation(unnamed)?.kind, kind)
            XCTAssertNil(GuideCreation(unnamed)?.name)
            let named = try AgentConversation(message: "Create a \(kind) called “Team QA”")
            XCTAssertEqual(GuideCreation(named)?.name, "Team QA")
            XCTAssertNil(
                GuideCreation(
                    try AgentConversation(message: "How do I create a \(kind) called QA?")))
        }
        XCTAssertEqual(GuideCreation.followUpName("Call it Café QA"), "Café QA")
        XCTAssertNil(GuideCreation.followUpName("https://example.org"))
        XCTAssertNil(GuideCreation.followUpName("How do I use Rill?"))
        XCTAssertThrowsError(try AgentConversation(message: "Create a workspace called {{token}}"))
    }

    func testCreationNamesWithAndStayLocal() throws {
        for kind in ["workspace", "collection"] {
            for name in ["“Research and Development”", #""Research and Development""#] {
                let turn = try AgentConversation(message: "Create a \(kind) named \(name).")
                let creation = try XCTUnwrap(GuideCreation(turn))
                XCTAssertEqual(creation.kind, kind)
                XCTAssertEqual(creation.name, "Research and Development")
            }
            for name in ["Orders and Receipts", "Testing and run it", "“One” and “Two”", "“”"] {
                let turn = try AgentConversation(message: "Create a \(kind) called \(name)")
                let creation = try XCTUnwrap(GuideCreation(turn))
                XCTAssertEqual(creation.kind, kind)
                XCTAssertNil(creation.name)
            }
        }
        XCTAssertEqual(GuideCreation.followUpName("Orders and Receipts"), "Orders and Receipts")
    }

    func testRejectBrokenReferencesAndOversizedGuide() throws {
        let topic = try XCTUnwrap(guide().section("welcome"))
        XCTAssertThrowsError(try HelpGuide(data: JSONEncoder().encode([topic])))
        XCTAssertThrowsError(try HelpGuide(data: Data(repeating: 0, count: 512 * 1024 + 1)))
    }

    func testProviderMayExplainOnlyTheSelectedGuide() throws {
        let topic = try XCTUnwrap(guide().section("workspace"))
        XCTAssertTrue(HelpGuide.isFollowUp("Explain step 2"))
        XCTAssertFalse(HelpGuide.isFollowUp("Create a workspace"))
        let turn = try AgentConversation(question: "Explain step 2", about: topic)
        for provider in [AgentPlanner.Provider.bob, .device] {
            let input = try turn.input(for: provider)
            XCTAssertTrue(input.contains(topic.steps[1]))
            XCTAssertFalse(input.contains("createWorkspace"))
            XCTAssertTrue(turn.capabilities.isEmpty)
        }
        XCTAssertEqual(
            try turn.interpret(#"{"action":"answer","message":"Click the workspace name."}"#),
            .answer("Click the workspace name."))
        for response in [
            #"{"action":"run"}"#,
            #"{"action":"application","tool":"createWorkspace","target":"","value":"Sandbox"}"#,
            #"{"action":"workspace","operation":"run","source":"current","name":"","collection":""}"#,
        ] {
            XCTAssertThrowsError(try turn.interpret(response))
        }
        XCTAssertThrowsError(
            try AgentConversation(question: "Explain https://example.test", about: topic))
    }
}
