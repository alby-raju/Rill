import Foundation
import XCTest

@testable import RillCore

@MainActor final class ResponseVerificationTests: XCTestCase {
    private func okRule() -> ResponseAssertion {
        var rule = ResponseAssertion()
        rule.kind = .jsonEquals
        rule.selector = "$.ok"
        rule.expected = "true"
        return rule
    }

    private func verify(_ draft: RequestDraft, rule: ResponseAssertion? = nil) throws
        -> VerifiedResponseCheck
    {
        try ResponseRuleSuggestions.verify(
            rule ?? okRule(), for: draft,
            passing: RunnerTests.exchange(draft, body: #"{"ok":true,"ID":2}"#),
            failing: RunnerTests.exchange(draft, body: #"{"ID":1,"ok":false}"#))
    }

    func testV1V2V5RequiresTheRuleItselfToDistinguishExamples() throws {
        let draft = RequestDraft()
        let verified = try verify(draft)
        let edited = try verified.applying(to: draft)
        XCTAssertEqual(edited.expectedStatus, "200")
        XCTAssertEqual(edited.assertions, [verified.rule])
        for (body, expected) in [
            (#"{"id":10,"ok":true}"#, true), (#"{"ok":false,"id":300}"#, false),
            (#"{"ok":true,"id":1}"#, true),
        ] {
            let result = ResponseRules.evaluate(
                [verified.rule], response: RunnerTests.exchange(draft, body: body))
            XCTAssertEqual(result.map(\.passed), [expected])
        }
        XCTAssertThrowsError(try verify(draft, rule: ResponseAssertion())) {
            XCTAssertEqual($0 as? ResponseVerificationError, .negative)
        }
        XCTAssertThrowsError(try verified.applying(to: edited))
        var duplicate = okRule()
        duplicate.selector = "/ok"
        XCTAssertThrowsError(try verify(edited, rule: duplicate)) {
            XCTAssertEqual($0 as? ResponseVerificationError, .duplicate)
        }
    }

    func testB18CaptureSelectorRequiresCompleteResponseAndOnlyEditsReviewedDraft() throws {
        let draft = RequestDraft()
        var example = RunnerTests.exchange(
            draft,
            body:
                #"{"orders":[{"buyers":[{"id":1}]},{"buyers":[{"id":"private-buyer"},{"id":3}]}]}"#)
        var capture = ResponseExtraction()
        capture.selector = "$.orders[1].buyers[0].id"
        capture.variable = "buyerId"
        let validated = try ResponseRuleSuggestions.verifyCapture(
            capture, for: draft, example: example)
        XCTAssertNil(draft.extractions)
        let updated = try validated.applying(to: draft)
        XCTAssertEqual(
            try ResponseRules.extract(updated.extractions ?? [], response: example),
            ["buyerId": "private-buyer"])
        XCTAssertFalse(
            String(decoding: try JSONEncoder().encode(updated), as: UTF8.self).contains(
                "private-buyer"))
        XCTAssertThrowsError(try validated.applying(to: updated))
        XCTAssertThrowsError(
            try ResponseRuleSuggestions.verifyCapture(capture, for: updated, example: example))
        example.bodyWasTruncated = true
        XCTAssertThrowsError(
            try ResponseRuleSuggestions.verifyCapture(capture, for: draft, example: example))
    }

    func testConfiguredStatusIsNeverDroppedOrReplaced() throws {
        var draft = RequestDraft()
        draft.expectedStatus = "200"
        let verified = try verify(draft)
        XCTAssertNil(verified.addedStatus)
        XCTAssertEqual(try verified.applying(to: draft).expectedStatus, "200")
        draft.expectedStatus = "201"
        XCTAssertThrowsError(try verify(draft))
        draft.expectedStatus = ""
        draft.assertions = [ResponseAssertion()]
        XCTAssertNil(try verify(draft).addedStatus)
        draft.assertions?[0].enabled = false
        XCTAssertEqual(try verify(draft).addedStatus, 200)
        XCTAssertThrowsError(
            try ResponseRuleSuggestions.verify(
                okRule(), for: draft,
                passing: RunnerTests.exchange(draft, body: #"{"ok":true}"#, status: 500),
                failing: RunnerTests.exchange(draft, body: #"{"ok":false}"#)))
    }

    func testV4IncompleteMissingAndUnsupportedSelectorsNeverProduceAnEdit() throws {
        var draft = RequestDraft()
        var negative = RunnerTests.exchange(draft, body: #"{"ok":false}"#)
        let positive = RunnerTests.exchange(draft, body: #"{"ok":true}"#)
        func compare(_ rule: ResponseAssertion, _ failure: Exchange) throws -> VerifiedResponseCheck
        {
            try ResponseRuleSuggestions.verify(
                rule, for: draft, passing: positive, failing: failure)
        }
        negative.bodyWasTruncated = true
        XCTAssertThrowsError(try compare(okRule(), negative))
        negative.bodyWasTruncated = false
        negative.originalBodyBytes = 4_000
        XCTAssertThrowsError(try compare(okRule(), negative))
        for json in ["{}", "{", #"{"ok":true,"ok":false}"#] {
            XCTAssertThrowsError(try compare(okRule(), RunnerTests.exchange(draft, body: json)))
        }
        negative = RunnerTests.exchange(draft, body: #"{"ok":false}"#)
        var unsupported = okRule()
        unsupported.selector = "$.*"
        XCTAssertThrowsError(try compare(unsupported, negative))
        unsupported = okRule()
        unsupported.expected = ""
        XCTAssertThrowsError(try compare(unsupported, negative))
        var capture = ResponseExtraction()
        capture.variable = "healthy"
        capture.selector = "$.ok"
        draft.extractions = [capture]
        XCTAssertEqual(try compare(okRule(), negative).validatedCaptures, 1)
        draft.extractions?[0].selector = "$.missing"
        XCTAssertThrowsError(try compare(okRule(), negative)) {
            XCTAssertEqual($0 as? ResponseVerificationError, .capture)
        }
        XCTAssertNil(draft.assertions)
    }

    func testBodyHeaderAndStatusUseExistingNativeSemantics() throws {
        let draft = RequestDraft()
        let positive = ResponseRuleSuggestions.example(
            for: draft, status: 204, body: "active",
            headers: [Field(name: "X-Mode", value: "active")])
        for kind in [AssertionKind.status, .headerContains, .headerExists, .bodyContains] {
            var rule = ResponseAssertion()
            rule.kind = kind
            rule.expected = kind == .status ? "204" : "active"
            if kind == .headerContains || kind == .headerExists { rule.selector = "x-mode" }
            let negative = ResponseRuleSuggestions.example(
                for: draft, status: 400, body: "off",
                headers: kind == .headerExists ? [] : [Field(name: "X-Mode", value: "off")])
            let result = try ResponseRuleSuggestions.verify(
                rule, for: draft, passing: positive, failing: negative)
            XCTAssertEqual(result.rule, rule)
            XCTAssertEqual(result.addedStatus, kind == .status ? nil : 204)
        }
    }

    func testV6NewerDiskBytesSurviveAndRecoveryContainsOneRule() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let repository = WorkspaceRepository(url: file)
        let snapshot = try repository.load()
        var pending = snapshot.workspace
        let draft = pending.requests[0]
        let verified = try verify(draft)
        pending.requests[0] = try verified.applying(to: draft)
        let persistence = EditorSessionPersistence(
            url: directory.appendingPathComponent("drafts.json"),
            credentials: TestCredentials())
        var editor = try await persistence.open(in: snapshot.workspace)
        try editor.update(pending.requests[0], savedIn: snapshot.workspace)
        try await persistence.checkpoint(editor, workspace: snapshot.workspace)
        var newer = snapshot.workspace
        newer.requests[0].url = "https://example.test/new"
        _ = try repository.commit(newer, expecting: snapshot.revision)
        let bytes = try Data(contentsOf: file)
        XCTAssertThrowsError(try repository.commit(pending, expecting: snapshot.revision)) {
            XCTAssertEqual($0 as? WorkspaceError, .conflict)
        }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertThrowsError(try verified.applying(to: newer.requests[0]))
        let recovered = try await persistence.open(in: newer)
        let copy = try XCTUnwrap(recovered.drafts.first)
        XCTAssertEqual(copy.assertions?.map(\.id), [verified.rule.id])
        XCTAssertThrowsError(try verified.applying(to: copy))
    }

    func testV1V2V3RoundTripNativeArtifactThroughMacRunnerAndCLI() async throws {
        guard let executable = ProcessInfo.processInfo.environment["RILL_TEST_CLI_PATH"] else {
            throw XCTSkip("Built Mac CLI required")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        for (status, ok, passes) in [(200, true, true), (200, false, false), (500, true, false)] {
            var route = MockRoute()
            route.status = status
            route.body = #"{"ok":\#(ok),"value":"fixture-private-marker"}"#
            let server = MockServer()
            let url = try await server.start(routes: [route])
            addTeardownBlock { await server.stop() }
            var original = RequestDraft()
            original.url = url.absoluteString + "/"
            let check = try verify(original)
            var workspace = Workspace()
            workspace.requests = [try check.applying(to: original)]
            let source = directory.appendingPathComponent("workspace.json")
            try WorkspaceFile.save(workspace, to: source)
            let saved = try WorkspaceFile.load(from: source)
            XCTAssertEqual(saved.requests[0].assertions?.map(\.id), [check.rule.id])
            let native = try await WorkflowEngine.execute(saved.requests[0], variables: [:])
            XCTAssertEqual(native.passed, passes)
            XCTAssertEqual(native.exchange.checks.map(\.passed), [status == 200, ok])
            let report = directory.appendingPathComponent(UUID().uuidString + ".json")
            let cli = try await BoundedProcess.run(
                executable: URL(fileURLWithPath: executable),
                arguments: [
                    "run", source.path, "--format", "native", "--report", report.path, "--json",
                ])
            XCTAssertEqual(
                cli.status, passes ? 0 : 4, String(decoding: cli.diagnostics, as: UTF8.self))
            let output = try Data(contentsOf: report)
            XCTAssertFalse(
                String(decoding: output + cli.output + cli.diagnostics, as: UTF8.self).contains(
                    "fixture-private-marker"))
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let parsed = try decoder.decode(RunReport.self, from: output)
            XCTAssertEqual(
                parsed.outcomes.first?.checks.map(\.passed), native.exchange.checks.map(\.passed))
            let total = await server.requestCount()
            XCTAssertEqual(total, 2)
            await server.stop()
        }
    }
}
