import Foundation
import XCTest

@testable import RillCore
@testable import RillIntelligence

final class HelpGuideTests: XCTestCase {
    private func guide() throws -> HelpGuide {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try HelpGuide(
            data: Data(contentsOf: root.appendingPathComponent("Sources/Rill/Resources/Help.json")))
    }

    func testExplicitOfflineHelpSearch() throws {
        let guide = try guide()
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
            }
        }
    }

    func testMCPHelpSearchDistinguishesClientsFromChatProviders() throws {
        let guide = try guide()
        // The sidebar creates a heading whenever the category changes.
        let rows = guide.sections.indices.filter { guide.sections[$0].category == "MCP" }
        let first = try XCTUnwrap(rows.first)
        XCTAssertEqual(rows, Array(first..<(first + rows.count)))
        let queries = [
            ("MCP", "mcp"),
            ("Model Context Protocol", "mcp"),
            ("IBM Bob MCP", "mcp-bob"),
            ("Bob MCP", "mcp-bob"),
            ("ChatGPT desktop", "mcp-desktop"),
            ("MCP approvals", "mcp-approvals"),
            ("MCP workflows", "mcp-workflows"),
            ("MCP troubleshooting", "mcp-troubleshooting"),
        ]
        for (query, id) in queries {
            let result = try XCTUnwrap(guide.search(query).first, query)
            XCTAssertEqual(result.id, id, query)
            XCTAssertEqual(result.category, "MCP", query)
        }
        for query in ["IBM Bob", "Bob provider"] {
            XCTAssertEqual(guide.search(query).first?.id, "bob", query)
        }
    }

    func testRejectBrokenReferencesAndOversizedGuide() throws {
        let topic = try XCTUnwrap(guide().section("welcome"))
        XCTAssertThrowsError(try HelpGuide(data: JSONEncoder().encode([topic])))
        XCTAssertThrowsError(try HelpGuide(data: Data(repeating: 0, count: 512 * 1024 + 1)))
    }

    func testProviderMayExplainOnlyTheSelectedGuide() throws {
        let topic = try XCTUnwrap(guide().section("workspace"))
        let turn = try AgentConversation(question: "Explain step 2", about: topic)
        for limit in [3200, 12000] {
            let input = try turn.input(limit: limit)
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
