import RillCore
import XCTest

@testable import RillIntelligence

private struct VolumeProvider: TaskProvider {
    let reply: String
    let profile = ModelProfile(
        id: "quantity-fixture", schema: 1, locales: ["en"], inputBytes: 8192, locality: .onDevice,
        supportsCancellation: true, features: Set(ModelProfile.Feature.allCases))

    func infer(_ input: ModelInput) async throws -> ModelOutput { .complete(reply) }
}

@MainActor final class AgentRunQuantitiesTests: XCTestCase {
    private let single =
        #"{"action":"workspace","operation":"run","source":"current","name":"","collection":""}"#

    private func load(
        _ count: Int, _ concurrency: Int, source: String = "current",
        name: String = "", parent: String = ""
    ) -> String {
        #"{"action":"workspace","operation":"load","source":"\#(source)","name":"\#(name)","collection":"\#(parent)","count":\#(count),"concurrency":\#(concurrency)}"#
    }

    private func check(
        _ turn: AgentConversation, _ wire: String, accepted: Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        // These are all well-formed in-range proposals. Rejection must be due
        // to the mismatch with this turn, not an invalid wire representation.
        let decoded = try turn.interpret(wire)
        let provider = VolumeProvider(reply: wire)
        let selection = try ProviderSelection(
            provider: provider, locale: "en", enabled: provider.profile.features)
        do {
            let result = try await TaskAgent().respond(to: turn, using: selection)
            XCTAssertTrue(accepted, file: file, line: line)
            XCTAssertEqual(result, decoded, file: file, line: line)
        } catch ProposalFailure.response where !accepted {}
    }

    func testRunCannotDropAnExplicitNumberOrConfuseTotalAndConcurrency() async throws {
        for text in [
            "I want 36 samples, with six in flight at most.",
            "Six concurrent requests, thirty-six calls overall.",
            "Up to 6 simultaneous calls. Repeat ×36.",
        ] {
            let turn = try AgentConversation(message: text, current: RequestDraft())
            try await check(turn, load(36, 6), accepted: true)
            try await check(turn, load(6, 6), accepted: false)
            try await check(turn, load(36, 1), accepted: false)
            try await check(turn, load(216, 6), accepted: false)
            try await check(turn, load(36, 8), accepted: false)
            try await check(turn, single, accepted: false)
        }
        let change = try AgentConversation(
            message: "Set the current request's expected code to 202.", current: RequestDraft())
        try await check(change, single, accepted: false)
    }

    func testRunQuantitiesExcludeNamesIdentifiersAndURLs() async throws {
        let named = try AgentConversation(
            message: "Run «Flight 85» from Terminal three 17 times, one at a time.")
        let correct = load(17, 1, source: "request", name: "Flight 85", parent: "Terminal three")
        try await check(named, correct, accepted: true)
        let wrong = load(85, 1, source: "request", name: "Flight 85", parent: "Terminal three")
        try await check(named, wrong, accepted: false)
        let onlyName = try AgentConversation(message: "Invoke «Flight 85» from Terminal three.")
        try await check(onlyName, wrong, accepted: false)
        let date = try AgentConversation(
            message: "For the 2026-05-04 review, run the selected v2 request once.",
            current: RequestDraft())
        try await check(date, single, accepted: true)
        let server = try AgentConversation(message: "Send https://example.invalid:8000/75 once")
        try await check(
            server, single.replacingOccurrences(of: "current", with: "address"), accepted: true)
    }

    func testRunLiteralsAreWholeNumbersOutsideIdentifiers() {
        XCTAssertEqual(
            AgentConversation.runLiterals(
                in: "1 item (one API). FOUR hundred twenty-five calls with 7 in flight."
            ), [1, 425, 7])
        XCTAssertEqual(
            AgentConversation.runLiterals(in: "IDs x5x, 8th, v2. 12x or ×14. Zero left."),
            [12, 14, 0])
    }

    func testExplicitSingleAndCompoundCountsCannotBeExpandedOrTruncated() async throws {
        let once = try AgentConversation(message: "Run this 1 time.", current: RequestDraft())
        try await check(once, single, accepted: true)
        try await check(once, load(500, 10), accepted: false)
        for text in ["six hundred", "five hundred and one", "six thousand"] {
            let turn = try AgentConversation(
                message: "Send \(text) requests.", current: RequestDraft())
            try await check(turn, load(6, 1), accepted: false)
            try await check(turn, load(500, 1), accepted: false)
        }
        let compound = try AgentConversation(
            message: "One hundred and five calls.", current: RequestDraft())
        try await check(compound, load(105, 1), accepted: true)
        try await check(compound, load(100, 5), accepted: false)
    }

    func testRevisingTheDiscussedRunCanReferenceItsOldControls() async throws {
        let target = TaskContext.Subject.saved(.request(UUID()))
        let review = TaskContext.Review.traffic(
            target, .init(kind: .load, count: 40, concurrency: 4))
        let message = "Change the total from 40 to 25, keeping the same parallelism."
        let turn = try AgentConversation(
            message: message, task: TaskContext(discussed: target, review: review))
        let correct = load(25, 4, source: "previous")
        try await check(turn, correct, accepted: true)
        try await check(turn, load(40, 4, source: "previous"), accepted: false)
        let onlyTotal = try AgentConversation(
            message: "Actually, 25 total instead.", task: turn.task)
        try await check(onlyTotal, correct, accepted: true)
        try await check(onlyTotal, load(25, 6, source: "previous"), accepted: false)
        let unrelated = try AgentConversation(
            message: message, task: TaskContext(discussed: .address, review: review))
        try await check(unrelated, correct, accepted: false)
    }

    func testWorkspacePassCannotBorrowAnUnrequestedRepetitionCount() async throws {
        let once = try AgentConversation(message: "Run every saved group in sequence.")
        try await check(once, load(8, 1, source: "allCollections"), accepted: false)
        let repeatAll = try AgentConversation(message: "Repeat every group eight times.")
        try await check(repeatAll, load(8, 1, source: "allCollections"), accepted: true)
        let twice = try AgentConversation(message: "Run each group twice.")
        try await check(twice, load(2, 1, source: "allCollections"), accepted: true)
        try await check(twice, load(4, 1, source: "allCollections"), accepted: false)
    }

    func testChangingThePlanSubjectOrServerCannotTransferAPendingLoad() async throws {
        let subject = TaskContext.Subject.saved(.request(UUID()))
        let task = TaskContext(
            discussed: subject,
            review: .traffic(subject, .init(kind: .load, count: 42, concurrency: 3)))
        let original = load(42, 3, source: "previous")
        let lookup =
            #"{"action":"workspace","operation":"explain","source":"request","name":"Reports","collection":""}"#
        let plan = #"{"action":"plan","steps":[\#(lookup),\#(original)]}"#
        let implicit = try AgentConversation(message: "Explain Reports and run it.", task: task)
        try await check(implicit, plan, accepted: false)
        let explicit = try AgentConversation(
            message: "Explain Reports and sample it 42 times, 3 at a time.", task: task)
        try await check(explicit, plan, accepted: true)
        let replacement = try AgentConversation(
            message: "Run that against https://other.invalid instead.", task: task)
        try await check(replacement, original, accepted: false)
        let revision = try AgentConversation(
            message: "Use the same total but serially.", task: task)
        try await check(revision, load(42, 1, source: "previous"), accepted: true)
        try await check(revision, load(42, 8, source: "previous"), accepted: false)
    }

    func testPlanAccountsForValuesBelongingToOtherSteps() async throws {
        let turn = try AgentConversation(
            message:
                "Set expected status 204 and header Accept to 123, then sample 15 times in groups of 5.",
            current: RequestDraft(),
            capabilities: [
                .init(
                    "setExpectedStatus", "Set expected HTTP status.", arguments: .targetAndValue,
                    referenceKind: .request, valueFormat: .integer)
            ])
        let status =
            #"{"action":"application","tool":"setExpectedStatus","target":"$current","value":"204"}"#
        let header =
            #"{"action":"edit","edit":{"kind":"setHeader","name":"Accept","value":"123"}}"#
        func plan(_ step: String) -> String {
            #"{"action":"plan","steps":[\#(status),\#(header),\#(step)]}"#
        }
        try await check(turn, plan(load(15, 5)), accepted: true)
        try await check(turn, plan(load(5, 5)), accepted: false)
    }
}
