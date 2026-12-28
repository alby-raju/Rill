import XCTest

@testable import RillCore
@testable import RillIntelligence

@MainActor final class AgentSubjectScopeTests: XCTestCase {
    private let tools: [AgentCapability] = [
        .init(
            "members", "Inspect", arguments: .target, effect: .inspect, referenceKind: .collection),
        .init(
            "duration", "Set timeout", arguments: .targetAndValue, referenceKind: .request,
            valueFormat: .integer),
        .init("move", "Move", arguments: .targetAndValue, referenceKind: .request),
    ]

    private func turn(_ message: String) throws -> AgentConversation {
        let group = RequestCollection(name: "Ledger")
        var item = RequestDraft(collectionID: group.id)
        item.name = "Invoice preview"
        var other = RequestDraft()
        other.name = item.name
        var workspace = Workspace()
        workspace.collections = [group]
        workspace.requests = [item, other]
        return try AgentConversation(
            message: message, current: other, workspace: workspace, capabilities: tools,
            task: TaskContext(focus: .request(other.id), discussed: .saved(.collection(group.id))))
    }

    private let group =
        #"{"action":"workspace","operation":"run","source":"collection","name":"Ledger","collection":""}"#
    private let request =
        #"{"action":"workspace","operation":"run","source":"request","name":"Invoice preview","collection":"Ledger"}"#

    func testCandidateRequiresDistinctLiteralTitlesAndPreservesUserSpelling() throws {
        for message in ["‘INVOICE preview’ in Ledger", "Ledger / INVOICE preview"] {
            let pair = try XCTUnwrap(
                ModelInput.Mention.requestAndCollection(in: turn(message).mentions))
            XCTAssertEqual(pair.request.name, "INVOICE preview")
            XCTAssertEqual(pair.collection.name, "Ledger")
        }
        var workspace = Workspace()
        var item = RequestDraft()
        item.name = "Request"
        workspace.requests = [item]
        workspace.collections = [RequestCollection(name: "Ledger")]
        func candidate(_ message: String) throws -> Bool {
            let hints = try AgentConversation(message: message, workspace: workspace).mentions
            return ModelInput.Mention.requestAndCollection(in: hints) != nil
        }
        XCTAssertFalse(try candidate("List a request in Ledger"))
        XCTAssertTrue(try candidate("Show ‘Request’ in Ledger"))
        var member = RequestDraft()
        member.name = "Summary"
        workspace.requests.append(member)
        XCTAssertTrue(try candidate("Explain the Summary request in Ledger"))
        workspace.requests[0].name = "Ledger"
        XCTAssertFalse(try candidate("Read Ledger"))
        workspace.requests[0].name = "Ledger report"
        XCTAssertFalse(try candidate("Read Ledger report"))
    }

    func testNeitherParentInspectionNorRunCanDropTheRequest() async throws {
        let input = try turn("Please review Invoice preview in Ledger.")
        let proposals = [
            group,
            #"{"action":"application","tool":"members","target":"Ledger","value":""}"#,
            #"{"action":"workspace","operation":"run","source":"current","name":"","collection":""}"#,
            #"{"action":"workspace","operation":"run","source":"previous","name":"","collection":""}"#,
            #"{"action":"workspace","operation":"run","source":"allCollections","name":"","collection":""}"#,
            #"{"action":"workspace","operation":"explain","source":"collection","name":"Ledger","collection":""}"#,
        ]
        for external in [false, true] {
            for wire in proposals {
                let adapter = ScopeAdapter(wire, external: external)
                let diagnostics = TurnDiagnostics()
                let result = try await TaskAgent().respond(
                    to: input,
                    using: ProviderSelection(
                        provider: adapter, locale: "en", enabled: adapter.profile.features),
                    grant: external
                        ? DisclosureGrant(turn: input.id, provider: adapter.profile.id) : nil,
                    diagnostics: diagnostics,
                    read: { _ in
                        XCTFail("An unresolved group must not become the discussed item")
                        throw ProposalFailure.localContext
                    })
                XCTAssertEqual(result, .clarifySubject)
                XCTAssertEqual(diagnostics.snapshot().reads, 0)
                XCTAssertEqual(diagnostics.snapshot().decision, .conversation)
            }
        }
        XCTAssertThrowsError(try input.interpret(#"{"action":"clarifySubject"}"#))
        XCTAssertThrowsError(try AgentPlanQueue([.help("checks"), .clarifySubject]))
    }

    func testQualifiedEditNeedsBothTitlesAndAnIndependentValue() throws {
        let input = try turn("In Ledger use 40 seconds for Invoice preview")
        let qualified =
            #"{"action":"application","tool":"duration","target":"Invoice preview","value":"40","collection":"Ledger"}"#
        let omitted =
            #"{"action":"application","tool":"duration","target":"Invoice preview","value":"40"}"#
        let unrelated =
            #"{"action":"application","tool":"duration","target":"$previous","value":"40"}"#
        for wire in [qualified, omitted, unrelated] {
            let result = try input.interpret(wire)
            XCTAssertEqual(
                result.needsSubjectClarification(mentions: input.mentions, tools: tools),
                wire != qualified)
        }
        let numeric = [
            ModelInput.Mention(kind: .request, name: "Invoice preview"),
            ModelInput.Mention(kind: .collection, name: "40"),
        ]
        XCTAssertTrue(
            try input.interpret(omitted).needsSubjectClarification(mentions: numeric, tools: tools))
    }

    func testClarificationReplacesPriorLookupWithoutRepeatingTitles() throws {
        var history = AgentConversation.History()
        history.recordExplanation(for: try AgentConversation(message: "Explain this one"))
        history.record(try turn("Invoice preview in Ledger"), reply: .clarifySubject)
        let followup = try AgentConversation(message: "Run it", history: history)
        let data = try followup.input()
        XCTAssertFalse(data.contains("Invoice preview"))
        XCTAssertFalse(data.contains("Ledger"))
        let input = try JSONDecoder().decode(AgentConversation.Input.self, from: Data(data.utf8))
        XCTAssertFalse(input.followsExplanation)
        XCTAssertEqual(input.recent.count, 2)
        XCTAssertFalse(try followup.input(includeHistory: false).contains("Unresolved target"))
    }

    func testPlanCannotBorrowAnEarlierQualifierForABroaderRun() throws {
        let input = try turn("Explain Invoice preview in Ledger and send it.")
        let lookup = request.replacingOccurrences(of: "\"run\"", with: "\"explain\"")
        let previous =
            #"{"action":"workspace","operation":"run","source":"previous","name":"","collection":""}"#
        for step in [group, previous, request] {
            let plan = #"{"action":"plan","steps":[\#(lookup),\#(step)]}"#
            let result = try input.interpret(plan)
            XCTAssertEqual(
                result.needsSubjectClarification(mentions: input.mentions, tools: tools),
                step == group)
        }
        let override = try turn("Run Invoice preview in Ledger on https://example.invalid")
        let bare =
            #"{"action":"workspace","operation":"run","source":"address","name":"","collection":""}"#
        XCTAssertTrue(
            try override.interpret(bare).needsSubjectClarification(
                mentions: override.mentions, tools: tools))
    }

    func testSeparatePlanSubjectsAndDestinationAreNotMissingQualifiers() throws {
        let input = try turn("Move Invoice preview to Ledger")
        let move =
            #"{"action":"application","tool":"move","target":"Invoice preview","value":"Ledger"}"#
        let other =
            #"{"action":"workspace","operation":"explain","source":"request","name":"Invoice preview","collection":""}"#
        let plan = #"{"action":"plan","steps":[\#(other),\#(group)]}"#
        let payload =
            #"{"action":"workspace","operation":"edit","source":"request","name":"Invoice preview","collection":"","edit":{"kind":"text","value":"Ledger"}}"#
        for wire in [request, move, plan, payload] {
            let result = try input.interpret(wire)
            XCTAssertFalse(result.needsSubjectClarification(mentions: input.mentions, tools: tools))
        }
    }
}

private struct ScopeAdapter: TaskProvider {
    let profile: ModelProfile
    let proposal: String

    init(_ proposal: String, external: Bool) {
        self.proposal = proposal
        profile = ModelProfile(
            id: "scope", schema: 1, locales: ["en"], inputBytes: 8192,
            locality: external ? .external : .onDevice, supportsCancellation: true,
            features: Set(ModelProfile.Feature.allCases))
    }

    func infer(_ input: ModelInput) async throws -> ModelOutput {
        XCTAssertEqual(input.requestAndCollection == nil, profile.locality == .external)
        return .complete(proposal)
    }
}
