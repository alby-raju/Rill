import RillCore
import XCTest

@testable import RillIntelligence

private struct FollowUpAdapter: TaskProvider {
    let response: String
    let profile: ModelProfile

    init(_ wire: String, external: Bool) {
        response = wire
        profile = ModelProfile(
            id: "follow-up", schema: 1, locales: ["en"], inputBytes: 8192,
            locality: external ? .external : .onDevice, supportsCancellation: true,
            features: Set(ModelProfile.Feature.allCases))
    }

    func infer(_ input: ModelInput) async throws -> ModelOutput { .complete(response) }
}

@MainActor final class ChatFollowUpTests: XCTestCase {
    private let run =
        #"{"action":"workspace","operation":"run","source":"previous","name":"","collection":""}"#
    private let change =
        #"{"action":"workspace","operation":"edit","source":"previous","name":"","collection":"","edit":{"kind":"method","value":"PATCH"}}"#
    private let status = AgentCapability(
        "setExpectedStatus", "Set expected HTTP status.", arguments: .targetAndValue,
        referenceKind: .request, valueFormat: .integer)
    private let inspect = AgentCapability(
        "inspectRequest", "Read request.", arguments: .target, effect: .inspect,
        referenceKind: .request)
    private let create = AgentCapability(
        "createRequest", "Create draft.", arguments: .targetAndValue,
        referenceKind: .collection, draftSource: .blank)

    private func verify(
        _ turn: AgentConversation, _ wire: String, _ expected: AgentReply,
        read: ToolReader? = nil, file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        for external in [false, true] {
            let adapter = FollowUpAdapter(wire, external: external)
            let selected = try ProviderSelection(
                provider: adapter, locale: "en", enabled: adapter.profile.features)
            let diagnostics = TurnDiagnostics()
            let reply = try await TaskAgent().respond(
                to: turn, using: selected,
                grant: external ? .init(turn: turn.id, provider: adapter.profile.id) : nil,
                diagnostics: diagnostics, read: read)
            XCTAssertEqual(reply, expected, file: file, line: line)
            XCTAssertEqual(diagnostics.snapshot().calls, 1, file: file, line: line)
            XCTAssertEqual(diagnostics.snapshot().reads, 0, file: file, line: line)
        }
    }

    func testTestFollowUpKeepsAnUnappliedVariantUntilApproval() async throws {
        let original = RequestDraft()
        let other = RequestDraft()
        let subject = AgentWorkspaceContext.Target.request(original.id)
        let role = TaskContext.Subject.saved(subject)
        var history = AgentConversation.History()
        let first = try AgentConversation(
            message: "Actually make it PATCH", current: other, previousRequest: original,
            task: TaskContext(focus: .request(other.id), discussed: role))
        let proposal = try first.interpret(change)
        try await verify(first, change, proposal)
        history.record(first, reply: proposal)

        let current = run.replacingOccurrences(of: "previous", with: "current")
        let load =
            #"{"action":"workspace","operation":"load","source":"previous","name":"","collection":"","count":2,"concurrency":1}"#
        let plan = #"{"action":"plan","steps":[\#(change),\#(run)]}"#
        for review: TaskContext.Review in [
            .edit(original.id, .method), .application(status, subject), .application(create, nil),
        ] {
            let pending = TaskContext(
                focus: .request(other.id), discussed: role, review: review)
            for (text, wire) in [
                ("Test the new version", run), ("Now test it", current),
                ("Test twice", load), ("Make it PATCH and run it", plan),
            ] {
                let turn = try AgentConversation(
                    message: text, history: history, current: other, previousRequest: original,
                    capabilities: [status, create], task: pending)
                try await verify(turn, wire, .reviewPending)
            }
        }

        history.recordAppliedEdit(for: first.id)
        var applied = original
        applied.method = .PATCH
        let ready = try AgentConversation(
            message: "Test the updated one", history: history, current: other,
            previousRequest: applied, task: .init(focus: .request(other.id), discussed: role))
        try await verify(ready, run, ready.interpret(run))
        let correction = try AgentConversation(
            message: "Twice instead", current: other, previousRequest: applied,
            task: .init(
                focus: .request(other.id), discussed: role,
                review: .traffic(role, .init(kind: .run))))
        try await verify(correction, load, correction.interpret(load))
    }

    func testExplicitTitleCannotSilentlyUseAnotherItemForAnEditOrLookup() async throws {
        var active = RequestDraft()
        active.name = "Cart"
        var invoice = RequestDraft()
        invoice.name = "Invoice"
        var workspace = Workspace()
        workspace.requests = [active, invoice]
        let turn = try AgentConversation(
            message: "Set Invoice to PATCH", current: active, workspace: workspace,
            capabilities: [inspect], task: .init(discussed: .saved(.request(active.id))))
        let direct = #"{"action":"edit","edit":{"kind":"method","value":"PATCH"}}"#
        let plan = #"{"action":"plan","steps":[\#(change),\#(run)]}"#
        for wire in [change, direct, plan] { try await verify(turn, wire, .clarifySubject) }
        let named =
            #"{"action":"workspace","operation":"edit","source":"request","name":"Invoice","collection":"","edit":{"kind":"method","value":"PATCH"}}"#
        try await verify(turn, named, turn.interpret(named))
        let statusTurn = try AgentConversation(
            message: "Have Invoice expect HTTP 201", current: active, workspace: workspace,
            capabilities: [status])
        let badStatus =
            #"{"action":"application","tool":"setExpectedStatus","target":"$current","value":"201"}"#
        try await verify(statusTurn, badStatus, .clarifySubject)
        let lookup = try AgentConversation(
            message: "Show me Invoice", current: active, workspace: workspace,
            capabilities: [inspect])
        let badRead =
            #"{"action":"application","tool":"inspectRequest","target":"$current","value":""}"#
        try await verify(lookup, badRead, .clarifySubject) { _ in
            XCTFail("The wrong inspection could set the next turn's target")
            throw ProposalFailure.response
        }
    }

    func testNamesUsedAsArgumentsAreDistinctFromSubjectChanges() async throws {
        var active = RequestDraft()
        active.name = "Cart"
        var workspace = Workspace()
        workspace.requests = [active]
        workspace.collections = [.init(name: "Archive")]
        let move = AgentCapability(
            "moveRequest", "Move.", arguments: .targetAndValue, referenceKind: .request)
        let turn = try AgentConversation(
            message: "Move this one to Archive", current: active, workspace: workspace,
            capabilities: [move])
        let wire =
            #"{"action":"application","tool":"moveRequest","target":"$current","value":"Archive"}"#
        try await verify(turn, wire, turn.interpret(wire))
    }

    func testMislabeledModelClaimsNeverBecomeRepliesOrEvidence() throws {
        let turn = try AgentConversation(message: "Did it work?", capabilities: [inspect])
        var history = AgentConversation.History()
        for claim in [
            "I've created your POST request.", "I successfully sent the request.",
            "The API returned HTTP 201.", "All tests passed.", "Your request has been saved.",
            "**Done!** I ran that collection.", "We’ve updated the checks.",
        ] {
            for label in ["advice", "social", "question"] {
                let wire =
                    #"{"action":"answer","purpose":"\#(label)","message":"\#(claim)"}"#
                let reply = try turn.interpret(wire)
                XCTAssertEqual(reply, .unverifiedAnswer)
                history.record(turn, reply: reply)
            }
        }
        let next = try AgentConversation(message: "What about the checks?", history: history)
        XCTAssertTrue(try next.input().contains(#""recent":[]"#))
        for text in [
            "HTTP 201 Created indicates success.", "If the API returned HTTP 404, check the path.",
            "Run the request and check the status.", "Which test should I run?",
        ] {
            let wire = #"{"action":"answer","purpose":"advice","message":"\#(text)"}"#
            XCTAssertEqual(try turn.interpret(wire), .answer(text))
        }
    }
}
