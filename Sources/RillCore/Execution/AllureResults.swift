import Foundation

extension RunReportExporter {
    /// Encode only opaque identities, status, fixed text and validated times.
    /// Keeping each file in its own autorelease pool bounds temporary Foundation
    /// objects during large CLI exports. The desktop can collect these same files.
    public static func forEachAllureResult(
        _ report: RunReport, write: (String, Data) throws -> Void
    ) throws {
        try validate(report)
        let failureMarker = !report.passed && !report.outcomes.contains { $0.state == .failed }
        guard report.outcomes.count + (failureMarker ? 1 : 0) <= 20_000 else {
            throw WorkflowError.limit
        }
        guard Set(report.outcomes.lazy.map(\.id)).count == report.outcomes.count else {
            throw WorkflowError.invalidConfiguration
        }
        var remaining = ResourceLimits.workspaceBytes
        func emit(_ id: String, _ object: [String: Any]) throws {
            let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            guard data.count <= remaining else { throw WorkflowError.limit }
            remaining -= data.count
            try write(id + "-result.json", data)
        }
        for outcome in report.outcomes {
            try Task.checkCancellation()
            try autoreleasepool {
                let status =
                    outcome.state == .passed
                    ? "passed" : outcome.state == .failed ? "failed" : "skipped"
                let start = Int64((outcome.started ?? report.started).timeIntervalSince1970 * 1000)
                let id = outcome.id.uuidString
                try emit(
                    id,
                    [
                        "uuid": id,
                        "name": "Request " + outcome.requestID.uuidString,
                        "fullName": "rill." + outcome.requestID.uuidString,
                        "status": status, "stage": "finished", "start": start,
                        "stop": start + Int64(outcome.duration * 1000),
                        "labels": [["name": "framework", "value": "Rill"]],
                        "statusDetails": [
                            "message": status == "passed"
                                ? ""
                                : outcome.tlsFailure?.message ?? "Execution unsuccessful or not run"
                        ],
                    ])
            }
        }
        if failureMarker {
            try Task.checkCancellation()
            let id = UUID().uuidString
            try emit(
                id,
                [
                    "uuid": id, "name": "Unsuccessful Rill run", "status": "failed",
                    "stage": "finished",
                    "statusDetails": [
                        "message": "Empty, cancelled or exhausted runs cannot pass"
                    ],
                ])
        }
    }
}
