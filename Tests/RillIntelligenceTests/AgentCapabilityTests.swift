import XCTest

@testable import RillCore
@testable import RillIntelligence

final class AgentCapabilityTests: XCTestCase {
    private func action(_ turn: AgentConversation, _ reply: String) throws -> AgentWorkspaceAction {
        guard case .workspace(let proposal) = try turn.interpret(reply) else {
            throw ProposalFailure.response
        }
        return proposal
    }

    func testProviderDistinguishesOneCollectionByContextOrTitleFromAllCollections() throws {
        let workspace = Workspace.starter
        let examples: [(String, AgentWorkspaceAction.Source, String)] = [
            ("lets run the collection", .collection, ""),
            ("Run all requests in this collection", .collection, ""),
            ("Run the Store API collection", .collection, "Store API"),
            ("Run every saved collection", .allCollections, ""),
            ("Send", .unspecified, ""),
        ]
        for (text, source, title) in examples {
            let turn = try AgentConversation(
                message: text, workspace: workspace, openCollectionID: workspace.collections[0].id)
            let proposal = try action(
                turn,
                #"{"action":"workspace","operation":"run","source":"\#(source.rawValue)","name":"\#(title)","collection":""}"#
            )
            XCTAssertEqual(proposal.source, source, text)
            XCTAssertEqual(proposal.name, title, text)
            XCTAssertEqual(proposal.hasGroundedName(in: turn.instruction), !title.isEmpty, text)
            XCTAssertEqual(proposal.intent, AgentIntent(kind: .run), text)
            XCTAssertNil(proposal.edit)
        }
    }

    func testAllCollectionsCannotAlsoNameOneItemOrInventRepetitions() throws {
        let load =
            #"{"action":"workspace","operation":"load","source":"allCollections","name":"","collection":""}"#
        let repeated = try AgentConversation(message: "Run all saved collections twice")
        XCTAssertThrowsError(try action(repeated, load))
        let explicit =
            #"{"action":"workspace","operation":"load","source":"allCollections","name":"","collection":"","count":2,"concurrency":1}"#
        XCTAssertEqual(try action(repeated, explicit).intent, AgentIntent(kind: .load, count: 2))
        let turn = try AgentConversation(message: "Run all saved collections")
        for invalid in [
            load,
            #"{"action":"workspace","operation":"run","source":"allCollections","name":"Store","collection":""}"#,
            #"{"action":"workspace","operation":"run","source":"allCollections","name":"","collection":"Store"}"#,
            #"{"action":"workspace","operation":"run","source":"allCollections","name":"","collection":"","approve":true}"#,
        ] { XCTAssertThrowsError(try turn.interpret(invalid)) }
    }

    func testWorkspaceEditCanIdentifyAClosedRequestButCannotAlsoRunIt() throws {
        let turn = try AgentConversation(message: "Change Checkout in Store API to POST")
        let reply =
            #"{"action":"workspace","operation":"edit","source":"request","name":"Checkout","collection":"Store API","edit":{"kind":"method","value":"POST"}}"#
        let edit = try action(turn, reply)
        XCTAssertEqual(edit.operation, .edit)
        XCTAssertTrue(edit.hasGroundedName(in: turn.instruction))
        XCTAssertEqual(edit.edit?.change, .method(.POST))
        XCTAssertNil(edit.intent)
        let override = try AgentConversation(
            message: "Change Checkout in Store API to POST at https://example.test")
        XCTAssertThrowsError(try override.interpret(reply))
        for source in ["collection", "allCollections", "attachment", "address"] {
            XCTAssertThrowsError(
                try turn.interpret(
                    #"{"action":"workspace","operation":"edit","source":"\#(source)","name":"","collection":"","edit":{"kind":"removeBody"}}"#
                ))
        }
        for invalid in [
            #"{"action":"workspace","operation":"edit","source":"current","name":"","collection":""}"#,
            #"{"action":"workspace","operation":"run","source":"current","name":"","collection":"","edit":{"kind":"removeBody"}}"#,
            #"{"action":"workspace","operation":"edit","source":"current","name":"","collection":"","edit":{"kind":"removeBody"},"approve":true}"#,
        ] { XCTAssertThrowsError(try turn.interpret(invalid)) }
    }

    func testMethodEditsRequireTheExactVerbInThisTurnAcrossAllRoutes() throws {
        func proposals(_ method: String) -> [String] {
            let edit = #"{"kind":"method","value":"\#(method)"}"#
            let direct = #"{"action":"edit","edit":\#(edit)}"#
            let workspace =
                #"{"action":"workspace","operation":"edit","source":"previous","name":"","collection":"","edit":\#(edit)}"#
            let help = #"{"action":"help","topic":"checks"}"#
            return [
                direct, workspace,
                #"{"action":"plan","steps":[\#(help),\#(direct)]}"#,
                #"{"action":"plan","steps":[\#(help),\#(workspace)]}"#,
            ]
        }
        var request = RequestDraft()
        request.method = .DELETE
        let previous = try AgentConversation(message: "Set DELETE", current: request)
        var history = AgentConversation.History()
        history.record(previous, reply: try previous.interpret(proposals("DELETE")[0]))
        for message in [
            "Use PATCH instead", "Expect status 204", "Change the method", "Use DELETED",
            "Use X-DELETE-Mode", "Use DELETE_backup",
        ] {
            let turn = try AgentConversation(message: message, history: history, current: request)
            for wire in proposals("DELETE") {
                XCTAssertThrowsError(try turn.interpret(wire), message) {
                    XCTAssertEqual($0 as? ProposalFailure, .response)
                }
            }
        }
        for method in HTTPMethod.allCases {
            let turn = try AgentConversation(
                message: "Use \(method.rawValue.lowercased()), please.", current: request)
            for wire in proposals(method.rawValue) {
                XCTAssertNoThrow(try turn.interpret(wire))
            }
        }
    }

    func testWorkspaceTitleCannotAlsoSupplyTheMethod() throws {
        let wire =
            #"{"action":"workspace","operation":"edit","source":"request","name":"POST","collection":"DELETE jobs","edit":{"kind":"method","value":"DELETE"}}"#
        let change = try AgentConversation(message: "Switch “POST” in “DELETE jobs” to PATCH")
        XCTAssertThrowsError(try change.interpret(wire))
        let other = wire.replacingOccurrences(of: #""value":"DELETE""#, with: #""value":"POST""#)
        XCTAssertThrowsError(try change.interpret(other))
        let explicit = try AgentConversation(message: "Switch “POST” in “DELETE jobs” to delete")
        XCTAssertEqual(try action(explicit, wire).edit?.change, .method(.DELETE))
    }

    func testTLSProfileMustBeQuotedFromLatestMessageOrChosenLocally() throws {
        let named =
            #"{"action":"workspace","operation":"edit","source":"current","name":"","collection":"","edit":{"kind":"setTLSProfile","name":"Client QA"}}"#
        let legacy = #"{"action":"edit","edit":{"kind":"setTLSProfile","name":"Client QA"}}"#
        let chooser =
            #"{"action":"workspace","operation":"edit","source":"current","name":"","collection":"","edit":{"kind":"chooseTLSProfile"}}"#
        let request = RequestDraft()
        let turn = try AgentConversation(
            message: "Use “Client QA” for this request", current: request)
        XCTAssertEqual(try action(turn, named).edit?.change, .tlsProfile("Client QA"))
        var history = AgentConversation.History()
        history.record(turn, reply: try turn.interpret(legacy))
        for text in ["Change the TLS profile", "Use Client QA-backup instead"] {
            let next = try AgentConversation(message: text, history: history, current: request)
            XCTAssertThrowsError(try next.interpret(named))
            XCTAssertThrowsError(try next.interpret(legacy))
            XCTAssertEqual(try action(next, chooser).edit?.change, .chooseTLSProfile)
        }
    }

    func testApplicationReferencesMustComeFromThisTurnAndStayOutOfHistory() throws {
        let tools = [
            AgentCapability(
                "renameCollection", "Target collection, value new name.", arguments: .targetAndValue
            )
        ]
        let turn = try AgentConversation(
            message: "Rename “Store API” to Checkout", capabilities: tools)
        let rename =
            #"{"action":"application","tool":"renameCollection","target":"Store API","value":"Checkout"}"#
        let proposal = try turn.interpret(rename)
        guard case .application(let call) = proposal else { return XCTFail() }
        XCTAssertEqual(call.tool, "renameCollection")
        XCTAssertEqual(call.target, "Store API")
        XCTAssertEqual(call.value, "Checkout")
        XCTAssertTrue(call.valueIsGrounded)
        var history = AgentConversation.History()
        history.record(turn, reply: proposal)
        let followUp = try AgentConversation(
            message: "Rename it", history: history, capabilities: tools)
        XCTAssertThrowsError(try followUp.interpret(rename))
        for limit in [3200, 12000] {
            let input = try followUp.input(limit: limit)
            XCTAssertFalse(input.contains("Store API"))
            XCTAssertFalse(input.contains("Checkout"))
        }
        let partial = try AgentConversation(message: "Rename Store API-v2", capabilities: tools)
        XCTAssertThrowsError(try partial.interpret(rename))
        let unnamed = try AgentConversation(message: "Rename Store API", capabilities: tools)
        guard case .application(let suggestion) = try unnamed.interpret(rename) else {
            return XCTFail()
        }
        XCTAssertFalse(suggestion.valueIsGrounded)
    }

    func testTargetAndValueRequireDistinctMentions() throws {
        let tool = AgentCapability("setTimeout", "Request and seconds", arguments: .targetAndValue)
        let reply =
            #"{"action":"application","tool":"setTimeout","target":"Endpoint 10","value":"10"}"#
        for (text, expected) in [
            ("Set the timeout for Endpoint 10", false),
            ("Set the timeout for Endpoint 10 to 10 seconds", true),
            ("Set a 10 second timeout for Endpoint 10", true),
        ] {
            let turn = try AgentConversation(message: text, capabilities: [tool])
            guard case .application(let call) = try turn.interpret(reply) else { return XCTFail() }
            XCTAssertEqual(call.valueIsGrounded, expected, text)
        }
    }

    func testWholeSecondsCanCarryAnAttachedUnitOnlyInTheUserMessage() throws {
        func read(
            _ text: String, unit: AgentCapability.IntegerUnit? = .seconds,
            value: String = "15"
        ) throws -> AgentToolCall {
            let tool = AgentCapability(
                "duration", "Set duration", arguments: .targetAndValue, referenceKind: .request,
                valueFormat: .integer, integerUnit: unit)
            // Exercise argument validation independently of the privacy preflight.
            let user = "For Route 15s in Group 8s, " + text
            let reply =
                #"{"action":"application","tool":"duration","target":"Route 15s","collection":"Group 8s","value":"\#(value)"}"#
            let object = try JSONValueParser(Data(reply.utf8)).parse()
            return try AgentToolCall(object, user: user, capabilities: [tool])
        }
        XCTAssertEqual(try read("allow 15s.").valueLiteral, "15s")
        XCTAssertEqual(try read("use a 15-second limit").valueLiteral, "15-second")
        XCTAssertFalse(try read("use a 15-millisecond limit").valueIsGrounded)
        XCTAssertFalse(try read("use a 1.15-second limit").valueIsGrounded)
        XCTAssertEqual(try read("allow 15 seconds").valueLiteral, "15")
        XCTAssertFalse(try read("allow 15s", unit: nil).valueIsGrounded)
        XCTAssertThrowsError(try read("allow 15s", value: "15s"))
        XCTAssertFalse(try read("change the timeout", value: "8").valueIsGrounded)
        for token in ["", "115s", "1.15s", "15.5s", "15ms", "15m", "15sec", "tag15s"] {
            XCTAssertFalse(try read("allow " + token).valueIsGrounded, token)
        }
    }

    func testOnlyAdvertisedBoundedApplicationProposalsAreAccepted() throws {
        let tool = AgentCapability(
            "setAppearance", "Value light, dark or system.", arguments: .value)
        let turn = try AgentConversation(message: "Use dark mode", capabilities: [tool])
        let accepted =
            #"{"action":"application","tool":"setAppearance","target":"","value":"dark"}"#
        XCTAssertNoThrow(try turn.interpret(accepted))
        XCTAssertThrowsError(try AgentConversation(message: "Use dark mode").interpret(accepted))
        let long = String(repeating: "é", count: 129)
        for invalid in [
            #"{"action":"application","tool":"openLibrary","target":"","value":""}"#,
            #"{"action":"application","tool":"setAppearance","target":"","value":"dark","approve":true}"#,
            #"{"action":"application","tool":"setAppearance","target":""}"#,
            #"{"action":"application","tool":"setAppearance","target":"","value":"dark\nother"}"#,
            #"{"action":"application","tool":"setAppearance","target":"","value":"\#(long)"}"#,
        ] { XCTAssertThrowsError(try turn.interpret(invalid)) }
    }

    func testCapabilityLimitsBoundBothCountAndEncodedCatalogBytes() throws {
        let tools = (0..<96).map { AgentCapability("open\($0)", "Browse.") }
        XCTAssertNoThrow(try AgentConversation(message: "Help", capabilities: tools))
        XCTAssertThrowsError(
            try AgentConversation(message: "Help", capabilities: tools + [.init("more", "")]))
        XCTAssertThrowsError(
            try AgentConversation(
                message: "Help", capabilities: [tools[0], .init("open0", "Other")]))
        let detail = String(repeating: "é", count: 4094)
        XCTAssertNoThrow(
            try AgentConversation(message: "Help", capabilities: [.init("go", detail)]))
        XCTAssertThrowsError(
            try AgentConversation(message: "Help", capabilities: [.init("go", detail + "!")]))
    }

    func testActiveCollectionAndApplicationSummaryOnlyExposeBoundedMetadata() throws {
        var workspace = Workspace()
        let active = RequestCollection(name: "PRIVATE active")
        let other = RequestCollection(name: "PRIVATE other")
        workspace.collections = [active, other]
        let memberships: [UUID?] = [active.id, active.id, other.id, nil]
        workspace.requests = memberships.map { id in
            var item = RequestDraft(collectionID: id)
            item.name = "PRIVATE request"
            item.url = "https://private.example.test"
            return item
        }
        let summary = "Appearance dark. " + String(repeating: "x", count: 400) + "PRIVATE tail"
        var history = AgentConversation.History()
        for index in 1...4 {
            let earlier = try AgentConversation(message: "Question \(index)")
            history.record(earlier, reply: .answer(String(repeating: "é", count: 1000)))
        }
        let turn = try AgentConversation(
            message: "Run this collection", history: history, workspace: workspace,
            openCollectionID: active.id, previousAllCollections: true, applicationSummary: summary)
        let stale = try AgentConversation(
            message: "Run this collection", workspace: workspace, openCollectionID: UUID())
        for limit in [3200, 12000] {
            let input = try turn.input(limit: limit)
            XCTAssertLessThanOrEqual(input.utf8.count, limit)
            XCTAssertTrue(input.contains("Run this collection"))
            XCTAssertTrue(input.contains("Question 4"))
            XCTAssertTrue(input.contains("one saved collection containing 2 requests"))
            XCTAssertTrue(input.contains("2 saved collections, 4 requests (1 unfiled)"))
            XCTAssertTrue(input.contains("previous chat target was all saved collections"))
            XCTAssertTrue(input.contains("Appearance dark"))
            XCTAssertFalse(input.localizedCaseInsensitiveContains("PRIVATE"))
            XCTAssertFalse(input.contains(active.id.uuidString))
            XCTAssertFalse(try stale.input(limit: limit).contains("one saved collection"))
        }
    }
}
