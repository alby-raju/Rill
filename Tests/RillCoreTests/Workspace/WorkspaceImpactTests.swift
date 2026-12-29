import Foundation
import XCTest

@testable import RillCore

@MainActor final class WorkspaceImpactTests: XCTestCase {
    private func workspace() -> Workspace {
        var parent = Environment(name: "Defaults")
        parent.variables = [
            Field(name: "service", value: "https://old.example.test"),
            Field(name: "root", value: "{{service}}/private-marker"),
        ]
        var child = Environment(name: "Local")
        child.parentID = parent.id
        var workspace = Workspace.starter
        workspace.requests[0].url = "{{root}}?apiKey=private-marker"
        workspace.selectedEnvironmentID = child.id
        workspace.environments = [parent, child]
        return workspace
    }

    func testI1ParentUsesEffectiveNestedValuesAndChildOverride() async throws {
        var before = workspace()
        var after = before
        after.environments[0].variables[0].value = "https://new.example.test"
        var report = try await WorkspaceImpact.compare(from: before, to: after, showOrigins: true)
        XCTAssertEqual(report.rows.first?.findings, [.originChanged, .bindingChanged])
        XCTAssertEqual(
            report.rows.first?.localOriginChange,
            "https://old.example.test:443 → https://new.example.test:443")
        XCTAssertFalse(report.partial)
        let override = Field(name: "service", value: "https://child.example.test")
        before.environments[1].variables = [override]
        after.environments[1].variables = [override]
        report = try await WorkspaceImpact.compare(from: before, to: after, showOrigins: true)
        XCTAssertEqual(report.rows.first?.findings, [.overrideRetained])
        XCTAssertNil(report.rows.first?.localOriginChange)
        after.environments[1].variables.removeAll()
        report = try await WorkspaceImpact.compare(from: before, to: after)
        XCTAssertEqual(report.rows.first?.findings, [.originChanged, .bindingChanged])
        XCTAssertNil(report.rows.first?.localOriginChange)
    }

    func testI2MoveOnlyChangesAnInheritedProfile() async throws {
        let profiles = [AuthenticationProfile(), AuthenticationProfile()]
        var before = workspace()
        before.authProfiles = profiles.map {
            var profile = $0
            profile.credentialVariable = "service"
            return profile
        }
        before.collections[0].authProfileID = profiles[0].id
        var second = RequestCollection(name: "Second")
        second.authProfileID = profiles[1].id
        before.collections.append(second)
        before.requests[0].updateInheritedProfile(profiles[0].id)
        let id = before.requests[0].id
        for inherits in [true, false] {
            before.requests[0].inheritsCollectionAuth = inherits
            var after = before
            try WorkspaceOperations.relocate(id, to: second.id, in: &after)
            let report = try await WorkspaceImpact.compare(from: before, to: after)
            XCTAssertEqual(
                report.rows.first?.findings,
                [inherits ? .inheritedAuthChanged : .authOverrideRetained])
            XCTAssertEqual(after.requests[0].authProfileID, profiles[inherits ? 1 : 0].id)
        }
    }

    func testI3HistoricalReadNeverResolvesFutureCaptureOrMaskedOrigin() async throws {
        var snapshot = workspace()
        snapshot.environments[0].variables[0].isMasked = true
        var prior = RequestDraft()
        prior.url = "https://example.test"
        var capture = ResponseExtraction()
        capture.variable = "captured"
        prior.extractions = [capture]
        snapshot.requests.append(prior)
        snapshot.requests[0].headers = [
            Field(name: "X-Request", value: "{{captured}}"),
            Field(name: "X-Key", value: "{{secret:test}}"),
        ]
        let observation = AttemptEvidence(
            id: UUID(), runID: UUID(), requestID: snapshot.requests[0].id, sequence: 1,
            iteration: 1,
            attempt: 1, state: .passed, prepared: true, dispatched: true, status: 200,
            rules: [], checkCount: 0, failedChecks: 0, captures: [],
            reads: [BindingRead(slot: 1, origin: .capture, skippedCaptureAttemptID: nil)],
            usedSecretReference: false, usedDynamicInput: false, incomplete: false)
        let report = try await WorkspaceImpact.compare(
            from: snapshot, to: snapshot, showOrigins: true, historical: observation)
        XCTAssertTrue(report.partial)
        XCTAssertEqual(report.rows.count, 1)
        XCTAssertEqual(report.rows.first?.historicalReads, [.capture])
        XCTAssertEqual(report.rows.first?.findings, [.originUnknown, .runtime, .unresolved])
        XCTAssertNil(report.rows.first?.localOriginChange)
        XCTAssertFalse(String(describing: report).contains("private-marker"))
    }

    func testI4ConcurrentDraftCheckpointInvalidatesReviewedTransfer() async throws {
        let workspace = workspace()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("drafts.json")
        let credentials = TestCredentials()
        let first = EditorSessionPersistence(url: url, credentials: credentials)
        let second = EditorSessionPersistence(url: url, credentials: credentials)
        var initial = try await first.open(in: workspace)
        var concurrent = try await second.open(in: workspace)
        var planned = workspace
        planned.selectedEnvironmentID = nil
        let impact = try await WorkspaceImpact.compare(from: workspace, to: planned)
        XCTAssertTrue(impact.partial)
        var newer = workspace.requests[0]
        newer.url = "https://newer.example.test"
        try concurrent.update(newer, savedIn: workspace)
        try await second.checkpoint(concurrent, workspace: workspace)
        let bytes = try Data(contentsOf: url)
        var older = workspace.requests[0]
        older.url = "https://stale.example.test"
        try initial.update(older, savedIn: planned)
        do {
            try await first.checkpoint(initial, workspace: planned)
            XCTFail("An older checkpoint overwrote a concurrent draft")
        } catch { XCTAssertEqual(error as? WorkspaceError, .conflict) }
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        let current = try await first.open(in: workspace)
        XCTAssertEqual(current.drafts.first, newer)
    }

    func testDisabledEscapedMissingDynamicAndLimitedInputs() async throws {
        var before = workspace()
        before.requests[0].url = "https://constant.example.test"
        var disabled = Field(name: "X-Test", value: "{{service}}")
        disabled.enabled = false
        before.requests[0].headers = [disabled, Field(name: "X-Escaped", value: #"\{{service}}"#)]
        var after = before
        after.environments[0].variables[0].value = "https://new.example.test"
        let ignored = try await WorkspaceImpact.compare(from: before, to: after)
        XCTAssertTrue(ignored.rows.isEmpty)
        after.requests[0].headers[0].enabled = true
        let active = try await WorkspaceImpact.compare(from: before, to: after)
        XCTAssertEqual(active.rows.first?.findings, [.bindingChanged])
        after.requests[0].url = "https://{{$randomUUID}}.example.test"
        let dynamic = try await WorkspaceImpact.compare(from: before, to: after)
        XCTAssertTrue(dynamic.rows.first?.findings.contains(.runtime) == true)
        after.requests[0].url = String(repeating: "{{service}}", count: 2_001)
        let capped = try await WorkspaceImpact.compare(from: before, to: after)
        XCTAssertEqual(capped.rows.first?.findings, [.limit])
        XCTAssertTrue(capped.partial)
    }

    func testNativeCLIReportsOnlyPositionsAndCodes() async throws {
        guard let executable = ProcessInfo.processInfo.environment["RILL_TEST_CLI_PATH"] else {
            throw XCTSkip("Built Mac CLI required")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let old = directory.appendingPathComponent("private-marker-before.json")
        let new = directory.appendingPathComponent("private-marker-after.json")
        let before = workspace()
        var after = before
        after.environments[0].variables[0].value = "https://new.example.test"
        try WorkspaceFile.save(before, to: old)
        try WorkspaceFile.save(after, to: new)
        let args = ["preflight", old.path, "--compare-workspace", new.path, "--json"]
        let binary = URL(fileURLWithPath: executable)
        let result = try await BoundedProcess.run(executable: binary, arguments: args)
        XCTAssertEqual(result.status, 0)
        let text = String(decoding: result.output + result.diagnostics, as: UTF8.self)
        XCTAssertTrue(text.contains("originChanged"))
        XCTAssertFalse(text.contains("private-marker"))
        XCTAssertFalse(text.contains("example.test"))
        XCTAssertFalse(text.contains(before.requests[0].id.uuidString))
        XCTAssertEqual(try WorkspaceFile.load(from: old), before)
        XCTAssertEqual(try WorkspaceFile.load(from: new), after)
        after.environments[0].variables[0].isMasked = true
        try WorkspaceFile.save(after, to: new)
        let partial = try await BoundedProcess.run(executable: binary, arguments: args)
        XCTAssertEqual(partial.status, 2)
        XCTAssertTrue(String(decoding: partial.output, as: UTF8.self).contains("originUnknown"))
        let invalid = try await BoundedProcess.run(
            executable: binary, arguments: args + ["--env-var", "key=secret"])
        XCTAssertEqual(invalid.status, 2)
        XCTAssertFalse(String(decoding: invalid.diagnostics, as: UTF8.self).contains("key=secret"))
    }
}
