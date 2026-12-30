import RillCore
import SwiftUI

/// Keep the same bounded, redacted trace across sheet presentations. Timings and counts
/// are numeric only. Do not retain the full report, draft names, errors or responses.
struct RunnerSession {
    let revision: UUID
    let started: Date
    fileprivate let summary: ResultSummary
    let evidence: RunEvidence
    fileprivate let durations: [Double]

    init?(_ report: RunReport, revision: UUID) {
        guard let evidence = report.evidence else { return nil }
        self.revision = revision
        started = report.started
        summary = ResultSummary(report)
        self.evidence = evidence
        durations = report.outcomes.prefix(evidence.attempts.count).map(\.duration)
    }
}

struct RunnerMatrixResults: View {
    let matrix: MatrixReport
    let names: [UUID: String]
    let environments: [UUID: String]
    @ViewState private var selection: UUID?

    private func label(_ run: MatrixRun) -> String {
        let name = environments[run.environmentID] ?? String(run.environmentID.uuidString.prefix(8))
        return name + (run.report.passed ? " · Passed" : " · Failed")
    }

    var body: some View {
        let selected = matrix.runs.first { $0.environmentID == selection }
        let count = matrix.runs.filter { $0.report.passed }.count
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ResultBadge(
                    title: matrix.passed ? "Matrix passed" : "Matrix unsuccessful",
                    passed: matrix.passed)
                Text(
                    "\(count) of \(matrix.runs.count) \(matrix.runs.count == 1 ? "environment" : "environments") passed"
                )
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                if matrix.runs.count == 1, let run = matrix.runs.first {
                    Label(label(run), systemImage: "square.3.layers.3d")
                        .lineLimit(1).help(run.environmentID.uuidString)
                } else {
                    RillSelect(
                        title: "Show results",
                        value: selected.map(label) ?? "Environment comparison",
                        selection: $selection, size: .compact,
                        options: [(nil, "Environment comparison")]
                            + matrix.runs.map { (Optional($0.environmentID), label($0)) }
                    ).frame(width: 245)
                }
            }.padding(.horizontal, RillSpacing.section).padding(.vertical, 10)
            Divider()
            if let run = selected {
                RunnerResults(source: .live(run.report), names: names).id(run.environmentID)
            } else if matrix.runs.count == 1, let run = matrix.runs.first {
                RunnerResults(source: .live(run.report), names: names)
            } else {
                RillScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(matrix.comparisons, id: \.requestID) { value in
                            HStack(spacing: 16) {
                                let name = displayName(value.requestID, in: names)
                                Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                                    .help(name + " · " + value.requestID.uuidString)
                                Spacer()
                                if value.comparable {
                                    comparison("Result", differs: value.statesDiffer)
                                    comparison("Checks", differs: value.checksDiffer)
                                    comparison("Body", differs: value.bodiesDiffer)
                                } else {
                                    Text(
                                        value.includesNotRun
                                            ? "Not run in every environment"
                                            : "No matching responses or visits"
                                    )
                                    .foregroundStyle(.secondary)
                                }
                            }.font(.callout).frame(height: 36)
                            Divider()
                        }
                        Text(
                            "Body comparison uses fingerprints. Dynamic data can change the result."
                        )
                        .font(.caption).foregroundStyle(.secondary).padding(.vertical, 10)
                    }.padding(.horizontal, RillSpacing.section)
                }
            }
        }.rillControlProbe("runner.matrix.results")
    }

    private func comparison(_ title: String, differs: Bool) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Label(
                differs ? "Different" : "Match",
                systemImage: differs ? "arrow.left.arrow.right" : "checkmark"
            )
            .foregroundStyle(differs ? Color.primary : RillPalette.accent)
        }.frame(width: 152, alignment: .leading)
    }
}

struct RunnerLoadResults: View {
    let report: LoadReport
    let comparison: String?

    var body: some View {
        let remaining = report.samples.count - report.successes - report.failures
        RillScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    ResultBadge(
                        title: report.passed
                            ? "Load test passed"
                            : report.cancelled ? "Interrupted" : "Load test failed",
                        passed: report.passed)
                    Text("\(report.successes) passed")
                    Text("\(report.failures) failed")
                    if remaining > 0 { Text("\(remaining) cancelled or skipped") }
                    Spacer()
                    Label(timeLabel(report.duration), systemImage: "timer")
                }.font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    metric("Requests / s", value: String(format: "%.2f", report.throughput))
                        .help("Completed requests per second, including failures.")
                    ForEach([50, 95, 99], id: \.self) { percentile in
                        metric(
                            "P\(percentile)",
                            value: report.percentile(Double(percentile) / 100).map(timeLabel) ?? "—"
                        )
                        .help(
                            "At least \(percentile)% of completed requests finished in this time or less."
                        )
                    }
                    metric("Fastest", value: report.minimum.map(timeLabel) ?? "—")
                    metric("Slowest", value: report.maximum.map(timeLabel) ?? "—")
                }
                if let comparison { Text(comparison).font(.callout) }
                Text(
                    "Times include completed requests that failed. Cancelled and skipped requests are excluded."
                )
                .font(.caption).foregroundStyle(.secondary)
            }.padding(RillSpacing.section)
        }.rillControlProbe("runner.load.results")
    }

    private func metric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary).rillExplain(title)
            Text(value).font(.system(.title3, design: .rounded, weight: .semibold))
                .monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(RillPalette.info.opacity(0.065), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct ResultSummary {
    let title: String
    let passed: Bool
    let duration: Double
    var counts = [RunState: Int]()
    var checks = 0

    init(_ report: RunReport) {
        duration = report.duration
        passed = report.passed
        for entry in report.outcomes {
            counts[entry.state, default: 0] += 1
            checks += entry.checkCount ?? entry.checks.count
        }
        if report.cancelled {
            title = "Cancelled"
        } else if report.exhausted {
            title = "Execution limit reached"
        } else if report.timedOut == true {
            title = "Timed out"
        } else if passed && counts[.failed] != nil {
            title = "Passed after retries"
        } else {
            title = passed ? "Passed" : "Failed"
        }
    }
}

enum RunnerResultSource {
    case live(RunReport)
    case session(RunnerSession)

    fileprivate var summary: ResultSummary {
        switch self {
        case .live(let run): ResultSummary(run)
        case .session(let run): run.summary
        }
    }

    fileprivate var indices: Range<Int> {
        switch self {
        case .live(let run): run.outcomes.indices
        case .session(let run): run.evidence.attempts.indices
        }
    }

    fileprivate func failed(_ index: Int) -> Bool {
        switch self {
        case .live(let run): run.outcomes[index].state == .failed
        case .session(let run): run.evidence.attempts[index].state == .failed
        }
    }

    fileprivate subscript(index: Int) -> Step {
        switch self {
        case .live(let run):
            let entry = run.outcomes[index]
            return Step(
                requestID: entry.requestID, iteration: entry.iteration, attempt: entry.attempt,
                state: entry.state, duration: entry.duration,
                checks: entry.checkCount ?? entry.checks.count, bodyOmitted: entry.bodyOmitted,
                finding: entry.finding, evidence: entry.evidence)
        case .session(let run):
            let entry = run.evidence.attempts[index]
            return Step(
                requestID: entry.requestID, iteration: entry.iteration, attempt: entry.attempt,
                state: entry.state, duration: run.durations[index], checks: entry.checkCount,
                bodyOmitted: false, finding: entry.finding, evidence: entry)
        }
    }
}

/// A row is built lazily only for visible steps, even for a long run with retries.
private struct Step {
    let requestID: UUID
    let iteration: Int
    let attempt: Int
    let state: RunState
    let duration: Double
    let checks: Int
    let bodyOmitted: Bool
    let finding: RunFinding
    let evidence: AttemptEvidence?

    var checksLabel: String {
        guard checks > 0, finding.code != .incomplete else { return "—" }
        return "\(checks - finding.failedChecks) / \(checks)"
    }
}

private func displayName(_ id: UUID, in names: [UUID: String]) -> String {
    if let name = names[id], !name.isEmpty { return name }
    return "Request \(id.uuidString.prefix(8))"
}

private func timeLabel(_ time: Double) -> String {
    if time > 0 && time < 0.001 { return "<1 ms" }
    if time < 1 { return String(format: "%.0f ms", time * 1000) }
    return String(format: "%.2f s", time)
}

private struct ResultBadge: View {
    let title: String
    let passed: Bool
    var body: some View {
        let tint = passed ? RillPalette.accent : RillPalette.destructive
        Label(title, systemImage: passed ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
            .font(.callout.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10).frame(height: 26)
            .background(tint.opacity(0.11), in: Capsule())
    }
}

struct RunnerResults: View {
    let source: RunnerResultSource
    let names: [UUID: String]
    @ViewState private var failuresOnly = false

    var body: some View {
        let summary = source.summary
        RillScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    ResultBadge(title: summary.title, passed: summary.passed)
                    if summary.counts.count == 1, let count = summary.counts[.passed] {
                        Text(count == 1 ? "1 attempt" : "\(count.formatted()) attempts")
                            .foregroundStyle(.secondary)
                        Text(
                            summary.checks == 1 ? "1 check" : "\(summary.checks.formatted()) checks"
                        )
                        .foregroundStyle(.secondary)
                    } else {
                        ForEach(
                            [RunState.passed, .failed, .cancelled, .skipped, .notRun], id: \.self
                        ) {
                            state in
                            if let count = summary.counts[state] {
                                Text("\(count) \(state == .notRun ? "not run" : state.rawValue)")
                                    .foregroundStyle(
                                        state == .failed ? RillPalette.destructive : Color.secondary
                                    )
                            }
                        }
                    }
                    Spacer(minLength: 2)
                    if summary.counts[.failed] != nil
                        && source.indices.contains(where: source.failed)
                    {
                        Button(failuresOnly ? "Show all" : "Failed only") {
                            failuresOnly.toggle()
                        }.buttonStyle(RillButtonStyle(size: .compact))
                            .rillControlProbe("runner.failures")
                    }
                    Label(timeLabel(summary.duration), systemImage: "timer")
                        .foregroundStyle(.secondary).help("Elapsed time for the whole run")
                }.font(.callout.monospacedDigit()).lineLimit(1).padding(.bottom, 10)
                if case .session(let run) = source, run.evidence.omittedAttempts > 0 {
                    Text(
                        "Totals cover the entire run. \(run.evidence.omittedAttempts) outcomes exceeded the trace limit."
                    )
                    .font(.caption).foregroundStyle(.secondary).padding(.bottom, 8)
                }
                AttemptColumns()
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    .frame(height: 26)
                    .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                if failuresOnly {
                    ForEach(source.indices.filter(source.failed), id: \.self) { index in
                        row(index)
                    }
                } else {
                    ForEach(source.indices, id: \.self) { index in
                        row(index)
                    }
                }
            }.padding(.horizontal, RillSpacing.section).padding(.vertical, 12)
        }.rillControlProbe("runner.results")
    }

    private func row(_ index: Int) -> some View {
        let step = source[index]
        return AttemptRow(step: step, title: displayName(step.requestID, in: names))
    }
}

/// Column geometry is shared by the header and every row. Only the request name flexes.
private struct AttemptColumns: View {
    var step: Step?
    var title = "Request"
    var expanded = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary).frame(width: 12).opacity(step == nil ? 0 : 1)
                .accessibilityHidden(true)
            Text(verbatim: title).fontWeight(.medium).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if let step { stateLabel(step.state) } else { Text("Result") }
            }.frame(width: 106, alignment: .leading)
            Text(step.map { String($0.iteration) } ?? "Iteration").frame(width: 62).rillExplain(
                step == nil ? "Iteration" : "")
            Text(step.map { $0.attempt > 0 ? String($0.attempt) : "—" } ?? "Attempt")
                .frame(width: 58).rillExplain(step == nil ? "Attempt" : "")
            Text(step.map { $0.finding.status.map(String.init) ?? "—" } ?? "HTTP")
                .frame(width: 50).rillExplain(step == nil ? "HTTP status" : "")
            Text(step?.checksLabel ?? "Checks")
                .foregroundStyle(
                    (step?.finding.failedChecks ?? 0) > 0
                        ? RillPalette.destructive : Color.secondary
                )
                .frame(width: 80).help("Checks passed out of all checks for the attempt")
                .rillExplain(step == nil ? "Checks" : "")
            Text(
                step.map {
                    $0.state == .notRun || $0.state == .skipped ? "—" : timeLabel($0.duration)
                } ?? "Time"
            )
            .frame(width: 84, alignment: .trailing)
        }.padding(.horizontal, 10).lineLimit(1)
    }

    private func stateLabel(_ state: RunState) -> some View {
        let icon =
            switch state {
            case .passed: "checkmark.circle"
            case .failed: "xmark.circle"
            case .cancelled: "stop.circle"
            case .skipped: "forward.end"
            case .notRun: "minus.circle"
            }
        return Label(state == .notRun ? "Not run" : state.rawValue.capitalized, systemImage: icon)
            .fontWeight(.medium)
            .foregroundStyle(
                state == .passed
                    ? RillPalette.accent
                    : state == .failed ? RillPalette.destructive : Color.secondary)
    }
}

private struct AttemptRow: View {
    let step: Step
    let title: String
    @ViewState private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                expanded.toggle()
            } label: {
                AttemptColumns(step: step, title: title, expanded: expanded)
                    .font(.callout.monospacedDigit()).frame(height: 37)
                    .contentShape(Rectangle())
            }
            .buttonStyle(RillInlineButtonStyle(radius: 7))
            .accessibilityLabel(
                "\(title), \(step.state == .notRun ? "Not run" : step.state.rawValue), iteration \(step.iteration), attempt \(step.attempt). \(step.finding.summary) \(timeLabel(step.duration))"
            )
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .help(
                "\(title) · \(step.requestID.uuidString)\n\(expanded ? "Hide" : "Show") attempt details"
            )
            .rillControlProbe("runner.step")
            if expanded {
                VStack(alignment: .leading, spacing: 2) {
                    RunFindingView(finding: step.finding, evidence: step.evidence, inline: true)
                    Text(
                        "Request \(step.requestID.uuidString.prefix(8)) · Attempt \(step.finding.id.uuidString.prefix(8))\(step.bodyOmitted ? " · Body omitted" : "")"
                    )
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                    .textSelection(.enabled)
                }
                .padding(.leading, 34).padding(.trailing, 12).padding(.bottom, 10)
                .rillControlProbe("runner.details")
            }
            Divider()
        }.background(
            expanded ? RillPalette.accent.opacity(0.045) : Color.clear,
            in: RoundedRectangle(cornerRadius: 8))
    }
}
