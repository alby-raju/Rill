import Foundation
import XCTest

@testable import RillCore

final class AllureResultTests: XCTestCase {
    private func attempt(_ state: RunState) -> RunAttempt {
        let secret = "private-sentinel"
        return RunAttempt(
            requestID: UUID(), iteration: 1, attempt: 1,
            state: state, status: 500, duration: 0.25,
            checks: [CheckResult(title: secret, passed: false)],
            failure: secret, fingerprint: secret, retainedBody: Data(secret.utf8),
            responseHeaders: [Field(name: secret, value: secret)],
            bodyBytes: secret.utf8.count, bodyOmitted: false)
    }

    func testAllureStreamsOnlySafeFieldsAndStopsAtFirstWriteFailure() throws {
        var report = RunReport(requestedSteps: 3)
        report.outcomes = [attempt(.passed), attempt(.failed), attempt(.notRun)]
        let collected = try RunReportExporter.files(report, format: .allure)
        var statuses: [String] = []
        try RunReportExporter.forEachAllureResult(report) { name, data in
            XCTAssertEqual(collected[name], data)
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("private-sentinel"))
            let item = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            statuses.append(try XCTUnwrap(item["status"] as? String))
        }
        XCTAssertEqual(statuses, ["passed", "failed", "skipped"])
        var writes = 0
        XCTAssertThrowsError(
            try RunReportExporter.forEachAllureResult(report) { _, _ in
                writes += 1
                throw CocoaError(.fileWriteOutOfSpace)
            })
        XCTAssertEqual(writes, 1)
    }

    func testCancelledMarkerAndDuplicateAndFileLimitsAreEnforcedBeforeWriting() throws {
        var report = RunReport(requestedSteps: 1)
        report.outcomes = [attempt(.passed)]
        report.cancelled = true
        var statuses: [String] = []
        try RunReportExporter.forEachAllureResult(report) { _, bytes in
            let item = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            statuses.append(try XCTUnwrap(item["status"] as? String))
        }
        XCTAssertEqual(statuses, ["passed", "failed"])
        let original = report.outcomes[0]
        report.outcomes.append(original)
        XCTAssertThrowsError(
            try RunReportExporter.forEachAllureResult(report) { _, _ in
                XCTFail("Duplicate attempt identifier would overwrite a result")
            }
        ) { XCTAssertEqual($0 as? WorkflowError, .invalidConfiguration) }
        report.outcomes = Array(repeating: original, count: 20_000)
        XCTAssertThrowsError(
            try RunReportExporter.forEachAllureResult(report) { _, _ in
                XCTFail("The extra cancellation result exceeds the file budget")
            }
        ) { XCTAssertEqual($0 as? WorkflowError, .limit) }
    }
}
