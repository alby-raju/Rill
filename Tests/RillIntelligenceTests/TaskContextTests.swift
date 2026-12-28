import Foundation
import XCTest

@testable import RillCore
@testable import RillIntelligence

final class TaskContextTests: XCTestCase {
    func testCachedWorkbenchResponseCannotOutliveItsScopedReceipt() {
        let request = UUID()
        let revision = UUID()
        func response(_ status: Int) -> Exchange {
            Exchange(
                requestID: request, requestName: "Private", method: .GET,
                url: "https://example.invalid", status: status, duration: 0.2,
                headers: [], body: Data(), checks: [])
        }
        let first = response(410)
        let receipt = TaskReceipt(first, revision: revision)
        let current = TaskContext(receipts: [receipt])
        XCTAssertEqual(current.currentResponse(first, revision: revision)?.id, first.id)
        XCTAssertNil(current.currentResponse(first, revision: UUID()))
        XCTAssertNil(TaskContext().currentResponse(first, revision: revision))
        let second = TaskReceipt(response(200), revision: revision)
        let next = TaskContext(receipts: [receipt, second])
        XCTAssertNil(next.currentResponse(first, revision: revision))
    }

    func testRunParametersExcludeInventorySizes() {
        let subject = AgentWorkspaceContext.Target.request(UUID())
        let context = TaskContext(
            focus: subject, discussed: .saved(subject),
            review: .traffic(.saved(subject), .init(kind: .load, count: 8, concurrency: 2)),
            visibleCount: 41, lastObservation: .init(tool: "listRequests", count: 137))
        XCTAssertTrue(context.canReviseRun)
        let detached = TaskContext(
            focus: subject, discussed: .allCollections,
            review: .traffic(.saved(subject), .init(kind: .run)))
        XCTAssertFalse(detached.canReviseRun)
        XCTAssertFalse(TaskContext(discussed: .saved(subject)).canReviseRun)
        XCTAssertTrue(context.runContext.contains("8 per request, concurrency 2"))
        XCTAssertTrue(context.runContext.contains("Active tab: request"))
        XCTAssertFalse(context.runContext.contains("137"))
        XCTAssertFalse(context.runContext.contains("41"))
        XCTAssertTrue(context.summary.contains("137"))
        XCTAssertTrue(context.summary.contains("41"))
    }

    func testCorrectionStateSurvivesHistoryOptOutWithoutDisclosingTheEarlierTurn() throws {
        var history = AgentConversation.History()
        let first = try AgentConversation(message: "Run every collection for PRIVATE_PROJECT")
        let intent = AgentIntent(kind: .load, count: 12, concurrency: 3)
        history.record(first, reply: .review(intent))
        let task = TaskContext(
            discussed: .allCollections, review: .traffic(.allCollections, intent))
        let turn = try AgentConversation(
            message: "Just twice this time", history: history, task: task)
        let data = try turn.input(includeHistory: false)
        XCTAssertTrue(task.canWithdraw)
        XCTAssertTrue(task.hasPrevious)
        for text in [task.orientation, data] {
            XCTAssertTrue(text.contains("Unapproved review: load on all saved collections"))
            XCTAssertTrue(text.contains("12 per request, concurrency 3"))
            XCTAssertFalse(text.contains("PRIVATE_PROJECT"))
        }
        let restricted = try turn.input(includeHistory: false, includeEvidence: false)
        XCTAssertFalse(restricted.contains("Unapproved review"))
        XCTAssertFalse(restricted.contains("collections"))
    }

    func testActiveTabDiscussedSubjectAndPendingReviewHaveIndependentRoles() {
        let shared = UUID()
        let tool = AgentCapability("setTimeout", "PRIVATE_DETAIL", referenceKind: .request)
        let task = TaskContext(
            focus: .collection(shared), discussed: .saved(.request(shared)),
            review: .application(tool, .request(UUID())))
        for text in [task.orientation, task.summary] {
            XCTAssertTrue(text.contains("Active tab: collection"))
            XCTAssertTrue(text.contains("Discussed item: request (different from active tab)"))
            XCTAssertTrue(text.contains("setTimeout on request (separate target)"))
            XCTAssertFalse(text.contains(shared.uuidString))
            XCTAssertFalse(text.contains("PRIVATE_DETAIL"))
        }
        let same = TaskContext(focus: .request(shared), discussed: .saved(.request(shared)))
        XCTAssertTrue(same.orientation.contains("Discussed item: request (active tab)"))
        let changed = TaskContext(
            focus: .request(shared), discussed: .saved(.request(shared), serverOverride: true))
        XCTAssertTrue(changed.orientation.contains("server override (different from active tab)"))
        XCTAssertFalse(changed.canWithdraw)
    }

    func testPendingEditKeepsOnlyTheFieldAndLocalSubjectRole() throws {
        let request = RequestDraft()
        let first = try AgentConversation(message: "Change the body", current: request)
        guard
            case .edit(let edit) = try first.interpret(
                #"{"action":"edit","edit":{"kind":"text","value":"PRIVATE_BODY"}}"#)
        else { return XCTFail("Expected a validated edit") }
        let task = TaskContext(
            focus: .request(request.id), discussed: .saved(.collection(UUID())),
            review: .edit(request.id, .init(edit)))
        XCTAssertTrue(task.canWithdraw)
        XCTAssertTrue(task.orientation.contains("edit body on request (active tab)"))
        XCTAssertFalse(task.summary.contains("PRIVATE_BODY"))
        XCTAssertFalse(task.summary.contains(request.id.uuidString))
    }

    func testUnresolvedChoicesAndStepsAreCancellableWithoutInventingAReview() {
        for context in [
            TaskContext(choice: .workspace(2, .collection, .run)),
            TaskContext(choice: .attachment(.explain), fileOperations: 3),
            TaskContext(missing: "server"), TaskContext(awaitingStep: true),
        ] {
            XCTAssertTrue(context.canWithdraw)
            XCTAssertFalse(context.hasPrevious)
            XCTAssertNil(context.review)
            XCTAssertFalse(context.orientation.isEmpty)
            XCTAssertFalse(context.references.keys.contains { context.orientation.contains($0) })
        }
        XCTAssertFalse(TaskContext().canWithdraw)
    }

    func testWithdrawingAnEarlierProposalPreservesTheInterveningAnswer() throws {
        var history = AgentConversation.History()
        let first = try AgentConversation(message: "Run a load test")
        history.record(first, reply: .review(.init(kind: .load, count: 7, concurrency: 2)))
        let other = try AgentConversation(message: "What does a timeout mean?")
        history.record(other, reply: .answer("Waiting for a response took too long."))
        history.recordWithdrawal(for: first.id)
        let next = try AgentConversation(message: "What remains?", history: history)
        let data = try next.input()
        XCTAssertTrue(data.contains("Proposal withdrawn"))
        XCTAssertTrue(data.contains("Waiting for a response"))
        XCTAssertFalse(data.contains("Proposed 7"))
        XCTAssertFalse(next.task.canWithdraw)
    }
}
