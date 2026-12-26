import Foundation

extension RunComparator {
    /// Explicit raw export only. Ordinary comparisons never encode keys, field values or bodies.
    public static func rawHTML(
        _ before: RunReport, _ after: RunReport, options: RunComparisonOptions = .init()
    ) throws -> (RunComparisonReport, Data) {
        guard !options.metadataOnly else { throw WorkflowError.invalidConfiguration }
        var fragments = [String: String]()
        var remaining = 1000
        var clipped = false
        func escape(_ value: String) -> String {
            let prefix = String(decoding: value.utf8.prefix(512), as: UTF8.self)
            return RunReportExporter.xml(prefix) + (value.utf8.count > 512 ? "…" : "")
        }
        func key(_ id: UUID, _ iteration: Int, _ visit: Int) -> String {
            "\(id)/\(iteration)/\(visit)"
        }
        let comparison = try compare(before, after, options: options) {
            id, iteration, visit, result in
            if result.limited || result.differences.count > remaining { clipped = true }
            guard remaining > 0 else { return }
            var rows = ""
            for diff in result.differences.prefix(remaining) {
                rows +=
                    "<tr><th><code>\(escape(diff.path.isEmpty ? "(root)" : diff.path))</code></th><td><del>\(escape(diff.before))</del></td><td><ins>\(escape(diff.after))</ins></td></tr>"
                remaining -= 1
            }
            fragments[key(id, iteration, visit)] = rows
        }
        func flag(_ changed: Bool?) -> String {
            changed.map { $0 ? "changed" : "same" } ?? "unknown"
        }
        var sections = ""
        var count = 0
        for change in comparison.changes where change.changed {
            try Task.checkCancellation()
            if count == 1000 {
                clipped = true
                break
            }
            count += 1
            let k = key(change.requestID, change.iteration, change.visit)
            let rows = fragments[k] ?? ""
            let location = change.sourceLocation.map(escape) ?? change.requestID.uuidString
            func status(_ code: Int?, _ state: RunState?) -> String {
                (state?.rawValue ?? "absent") + (code.map { " · HTTP \($0)" } ?? "")
            }
            sections += """
                <section><h2>\(location)</h2><p>Iteration \(change.iteration) · visit \(change.visit) · \(change.requestID)</p>
                <p>\(status(change.beforeStatus,change.beforeState)) → \(status(change.afterStatus,change.afterState))</p>
                <p>Body \(flag(change.bodyChanged)) · schema \(flag(change.schemaChanged)) · headers \(flag(change.headersChanged)) · checks \(flag(change.assertionsChanged)) · retries \(flag(change.retriesChanged))\(change.latencyRegression ? " · slower" : "")</p>
                """
            if !rows.isEmpty {
                sections +=
                    "<table><thead><tr><th>JSON Pointer</th><th>Before</th><th>After</th></tr></thead><tbody>\(rows)</tbody></table>"
            }
            sections += "</section>"
        }
        let document = """
            <!doctype html><html lang="en"><head><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
            <title>Rill · Response comparison</title>
            <style>
            :root{font:16px system-ui;color-scheme:light dark}body{margin:auto;max-width:70rem;padding:2rem}
            section{border-top:1px solid #8888;margin-top:2rem}h2,td,th{overflow-wrap:anywhere}h2{font-size:1rem}
            table{border-collapse:collapse;width:100%;table-layout:fixed}td,th{text-align:left;padding:.6rem;border:1px solid #8886}
            del,ins{font:14px monospace;white-space:pre-wrap}del{background:#dd404022}ins{background:#00b68022}
            </style></head><body><h1>Response comparison</h1>
            <p>Private export. JSON paths and values may include sensitive data. Values are abbreviated.</p>
            <p>Before \(comparison.beforePassed ? "passed" : "unsuccessful") · after \(comparison.afterPassed ? "passed" : "unsuccessful") · \(comparison.changed ? "changes detected" : "no changes observed")</p>
            <p>\(comparison.complete ? "Complete comparison" : "Incomplete comparison. Missing or limited data cannot prove equality.") \(clipped ? "Display limited to 1,000 changes and 1,000 JSON differences." : "")</p>
            \(sections)</body></html>
            """
        let data = Data(document.utf8)
        guard data.count <= ResourceLimits.workspaceBytes else { throw WorkflowError.limit }
        return (comparison, data)
    }
}
