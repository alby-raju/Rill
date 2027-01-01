import Foundation

public enum RunReportFormat: String, CaseIterable, Sendable {
    case json = "JSON", markdown = "Markdown", junit = "JUnit XML", allure = "Allure results"
    case html = "Offline HTML", ndjson = "NDJSON events"
}
public enum RunReportExporter {
    private struct JSONReport: Encodable {
        let report: RunReport

        private enum Metadata: String, CodingKey {
            case kind, schemaVersion, passed
        }

        func encode(to encoder: Encoder) throws {
            try report.encode(to: encoder)
            var metadata = encoder.container(keyedBy: Metadata.self)
            try metadata.encode("rill.run-report", forKey: .kind)
            try metadata.encode(1, forKey: .schemaVersion)
            try metadata.encode(report.passed, forKey: .passed)
        }
    }

    /// Separate diagnostic contract. Old reports can still provide outcomes and counts,
    /// but no inference about the rules, captures or bindings that produced those counts.
    public static func evidence(_ report: RunReport) throws -> Data {
        try validate(report)
        struct Diagnostic: Encodable {
            let schemaVersion = 1
            let kind = "rill.run-evidence"
            let reference: RunReproduction.Reference
            let runID: UUID
            let firstSkippedCapture: CaptureImpact?
            let attempts: [AttemptEvidence]
            let findings: [RunFinding]
            let omittedAttempts: Int
            let cancelled: Bool
            let exhausted: Bool
            let timedOut: Bool
        }
        let trace = report.evidence
        let limit = trace?.attempts.count ?? min(2_000, report.outcomes.count)
        let diagnostic = Diagnostic(
            reference: RunReproduction.Reference(report: report), runID: report.id,
            firstSkippedCapture: trace?.firstSkippedCapture,
            attempts: trace?.attempts ?? [],
            findings: report.outcomes.prefix(limit).map(\.finding),
            omittedAttempts: report.outcomes.count - limit, cancelled: report.cancelled,
            exhausted: report.exhausted, timedOut: report.timedOut ?? false)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(diagnostic)
        guard data.count <= 8 * 1024 * 1024 else { throw WorkflowError.limit }
        return data
    }

    /// Allowlist only. Labels, URLs, checks' expected values, bodies, fingerprints and errors may contain secrets.
    static func sanitized(_ report: RunReport) -> RunReport {
        var copy = report
        copy.sourceFormat =
            ["postman-position-v1", "native-id-v1"].contains(report.sourceFormat ?? "")
            ? report.sourceFormat : nil
        copy.sources = report.sources?.filter {
            UUID(uuidString: $0.key) != nil && RunSources.valid($0.value)
        }
        copy.outcomes = report.outcomes.map(sanitizedAttempt)
        return copy
    }
    static func sanitizedAttempt(_ attempt: RunAttempt) -> RunAttempt {
        var copy = attempt
        copy.retainedBody = nil
        if let expected = copy.expectedStatus, !(100...599).contains(expected) {
            copy.expectedStatus = nil
        }
        copy.responseHeaders = nil
        copy.headersOmitted = true
        copy.bodyOmitted = true
        copy.fingerprint = nil
        copy.checkSignature = nil
        copy.checks = attempt.checks.enumerated().map {
            offset, check in CheckResult(title: "Check \(offset + 1)", passed: check.passed)
        }
        if copy.failure != nil {
            copy.failure = "Execution unsuccessful; runtime details omitted"
        }
        return copy
    }
    public static func write(_ data: Data, to url: URL) throws {
        guard data.count <= 32 * 1024 * 1024 else { throw WorkflowError.limit }
        try Task.checkCancellation()
        try WorkspaceFile.atomicWrite(data, to: url)
    }
    static func xml(_ text: String) -> String {
        let clean = String(
            text.unicodeScalars.filter {
                $0.value == 9 || $0.value == 10 || $0.value == 13
                    || $0.value >= 32 && $0.value <= 0xD7FF
                    || $0.value >= 0xE000 && $0.value <= 0xFFFD
                    || $0.value >= 0x10000 && $0.value <= 0x10FFFF
            })
        return clean.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(
            of: "<", with: "&lt;"
        ).replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
    static func validate(_ report: RunReport) throws {
        guard report.duration.isFinite, (0...1e12).contains(report.duration),
            report.started.timeIntervalSince1970.isFinite,
            (0...1e12).contains(report.started.timeIntervalSince1970),
            report.outcomes.count <= 20_000, (report.sources?.count ?? 0) <= 10000,
            report.outcomes.reduce(0, { $0 + $1.checks.count }) <= 100_000,
            report.outcomes.allSatisfy({
                $0.duration.isFinite && (0...1e12).contains($0.duration)
                    && ($0.started.map {
                        $0.timeIntervalSince1970.isFinite
                            && (0...1e12).contains($0.timeIntervalSince1970)
                    } ?? true)
            })
        else { throw WorkflowError.limit }
    }

    /// Share encoders with the desktop's in-memory exports. CLI files publish in a
    /// single atomic move, keeping just a small buffer and one encoded row at a time.
    public static func writeReport(
        _ report: RunReport, format: RunReportFormat, to url: URL, overwrite: Bool = false,
        reproduction: RunReproduction? = nil
    ) throws {
        try validate(report)
        try Task.checkCancellation()
        try WorkspaceFile.atomicWrite(to: url, replaceExisting: overwrite) { file in
            try stream(report, format: format, reproduction: reproduction) {
                try file.write(contentsOf: $0)
            }
            try Task.checkCancellation()
        }
    }
    static func stream(
        _ report: RunReport, format: RunReportFormat, reproduction: RunReproduction? = nil,
        write: (Data) throws -> Void
    )
        throws
    {
        var remaining = ResourceLimits.workspaceBytes
        var buffer = Data()
        func append(_ data: Data) throws {
            try Task.checkCancellation()
            guard data.count <= remaining else { throw WorkflowError.limit }
            remaining -= data.count
            if buffer.count + data.count > 65536 && !buffer.isEmpty {
                try write(buffer)
                buffer.removeAll(keepingCapacity: true)
            }
            if data.count >= 65536 { try write(data) } else { buffer.append(data) }
        }
        func text(_ value: String) throws { try append(Data(value.utf8)) }
        switch format {
        case .ndjson: try encodeNDJSON(report, write: append)
        case .html: try writeHTML(sanitized(report), reproduction: reproduction, write: text)
        case .json:
            var metadata = report
            metadata.outcomes = []
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            let encoded = try encoder.encode(JSONReport(report: sanitized(metadata)))
            guard var fields = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
            else { throw WorkflowError.invalidConfiguration }
            fields.removeValue(forKey: "outcomes")
            fields["passed"] = report.passed
            var header = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
            guard header.popLast() == 125 else { throw WorkflowError.invalidConfiguration }
            try append(header)
            try text(",\"outcomes\":[")
            for (index, outcome) in report.outcomes.enumerated() {
                if index > 0 { try text(",") }
                try append(encoder.encode(sanitizedAttempt(outcome)))
            }
            try text("]}")
        case .markdown:
            try text(
                "# Rill run\n\nResult: \(report.passed ? "passed" : "unsuccessful") · Cancelled: \(report.cancelled) · Budget exhausted: \(report.exhausted)\n\n| Request ID | Iteration | Attempt | State | Status | Seconds |\n|---|---:|---:|---|---:|---:|\n"
            )
            for row in report.outcomes {
                let tls = row.tlsFailure.map { " (TLS \($0.rawValue))" } ?? ""
                try text(
                    "| \(row.requestID) | \(row.iteration) | \(row.attempt) | \(row.state.rawValue)\(tls) | \(row.status.map(String.init) ?? "—") | \(row.duration) |\n"
                )
            }
        case .junit:
            let failures = report.outcomes.filter { $0.state == .failed }.count
            let skipped = report.outcomes.filter {
                $0.state == .notRun || $0.state == .cancelled || $0.state == .skipped
            }.count
            let extra = !report.passed && failures == 0 ? 1 : 0
            try text(
                "<?xml version=\"1.0\" encoding=\"UTF-8\"?><testsuite name=\"Rill\" tests=\"\(report.outcomes.count + extra)\" failures=\"\(failures + extra)\" skipped=\"\(skipped)\" time=\"\(report.duration)\">"
            )
            for row in report.outcomes {
                let tag =
                    row.state == .failed
                    ? "<failure message=\"\(xml(row.tlsFailure?.message ?? "Execution unsuccessful"))\"/>"
                    : row.state == .passed ? "" : "<skipped message=\"\(row.state.rawValue)\"/>"
                try text(
                    "<testcase classname=\"Rill\" name=\"\(row.requestID)-\(row.iteration)-\(row.attempt)\" time=\"\(row.duration)\">\(tag)</testcase>"
                )
            }
            if extra == 1 {
                try text(
                    "<testcase name=\"run-status\"><failure message=\"Empty, cancelled or exhausted runs cannot pass\"/></testcase>"
                )
            }
            try text("</testsuite>")
        case .allure: throw WorkflowError.invalidConfiguration
        }
        if !buffer.isEmpty { try write(buffer) }
    }
    public static func files(
        _ report: RunReport, format: RunReportFormat, reproduction: RunReproduction? = nil
    ) throws -> [String: Data] {
        try validate(report)
        let files: [String: Data]
        if format == .allure {
            var results: [String: Data] = [:]
            try forEachAllureResult(report) { name, data in results[name] = data }
            files = results
        } else {
            let names: [RunReportFormat: String] = [
                .json: "json", .ndjson: "ndjson", .html: "html", .junit: "xml", .markdown: "md",
            ]
            guard let suffix = names[format] else { throw WorkflowError.invalidConfiguration }
            var data = Data()
            try stream(report, format: format, reproduction: reproduction) { data.append($0) }
            files = ["rill-run." + suffix: data]
        }
        guard files.count <= 20_000, files.values.reduce(0, { $0 + $1.count }) <= 32 * 1024 * 1024
        else { throw WorkflowError.limit }
        return files
    }
}
