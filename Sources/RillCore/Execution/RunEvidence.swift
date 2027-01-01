import Foundation

/// One decision, captured before the runner replaces user-facing check titles with ordinals.
/// Never include arbitrary selectors, labels or values. Allow HTTP status and bounded schema hints.
public struct RuleObservation: Encodable, Equatable, Sendable {
    public enum Kind: String, Encodable, Sendable {
        case expectedStatus, bodyContains, assertion, graphQLEnvelope, graphQLErrors
        case contract, hook, extractionOrHook, loginPrerequisite, defaultStatus, translatedTest,
            translatedDefault
    }
    public enum LoginPrerequisite: String, Encodable, Sendable {
        case http2xx, sessionCookie, bearerToken

        var label: String {
            switch self {
            case .http2xx: "Login requires HTTP 2xx"
            case .sessionCookie: "Login requires a usable session cookie"
            case .bearerToken: "Login requires a usable Bearer token"
            }
        }
    }
    public let kind: Kind
    public let passed: Bool
    public var id: UUID?
    public var assertion: AssertionKind?
    public var expectedStatus: Int?
    public var loginPrerequisite: LoginPrerequisite?
    var mismatch: APIContractContext.TypeMismatch?
    public var label: String {
        switch kind {
        case .expectedStatus: "Expected HTTP status"
        case .bodyContains: "Body contains text"
        case .assertion:
            switch assertion {
            case .status: "HTTP status"
            case .headerExists: "Header present"
            case .headerContains: "Header contains text"
            case .bodyContains: "Body contains text"
            case .jsonEquals: "JSON equality"
            case nil: "Response assertion"
            }
        case .graphQLEnvelope: "GraphQL envelope"
        case .graphQLErrors: "GraphQL errors"
        case .contract: "API contract"
        case .hook: "Native hook"
        case .extractionOrHook: "Capture or post-hook"
        case .loginPrerequisite: loginPrerequisite?.label ?? "Login prerequisite"
        case .defaultStatus: "Default HTTP 2xx"
        case .translatedTest: "Translated test"
        case .translatedDefault: "Default HTTP 2xx for translated scripts"
        }
    }
}

public struct BindingRead: Encodable, Equatable, Sendable {
    public enum Origin: String, Encodable, Sendable {
        case environment, iteration, override, capture, merged, unknown
    }
    /// Opaque, scoped to this recording. No names, values, hashes or global identity.
    public let slot: Int
    public let origin: Origin
    public let skippedCaptureAttemptID: UUID?
}

public struct CaptureObservation: Encodable, Equatable, Sendable {
    public enum Decision: String, Encodable, Sendable {
        case skippedAfterFailedCheck, committed, notCommitted
    }
    public let id: UUID
    public let slot: Int
    public let decision: Decision
}

public struct AttemptEvidence: Encodable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let runID: UUID
    public let requestID: UUID
    public let sequence: Int
    public let iteration: Int
    public let attempt: Int
    public let state: RunState
    public let prepared: Bool
    /// Local handoff to the transport, never proof that the server received the request.
    public let dispatched: Bool
    public let status: Int?
    public let rules: [RuleObservation]
    public let checkCount: Int
    public let failedChecks: Int
    public let captures: [CaptureObservation]
    public let reads: [BindingRead]
    public let usedSecretReference: Bool
    public let usedDynamicInput: Bool
    public let incomplete: Bool

    public var finding: RunFinding {
        RunFinding(
            id: id, state: state, status: status, checks: checkCount, failedChecks: failedChecks,
            evidence: self)
    }
}

/// An optional reference keeps an untraced attempt or exchange one pointer larger, even for
/// large matrices. The immutable receipt can be shared by the runner, chat and response views.
final class EvidenceBox: Sendable, Equatable {
    let value: AttemptEvidence
    init(_ value: AttemptEvidence) { self.value = value }
    static func == (lhs: EvidenceBox, rhs: EvidenceBox) -> Bool {
        lhs === rhs || lhs.value == rhs.value
    }
}

/// Session-only. Explicitly encoded by diagnostics, excluded from reports and saved snapshots.
public struct RunEvidence: Sendable {
    @TaskLocal static var enabled = false
    public nonisolated(nonsending) static func recording<T: Sendable>(
        enabled: Bool = true,
        _ operation: () async throws -> T
    ) async rethrows -> T {
        try await $enabled.withValue(enabled) { try await operation() }
    }

    public let runID: UUID
    public let attempts: [AttemptEvidence]
    public let omittedAttempts: Int
    public var findings: [RunFinding] { attempts.map(\.finding) }
}

/// A later binding read is observable. Whether it caused the later verdict is not.
public struct CaptureImpact: Encodable, Sendable {
    public let attemptID: UUID
    public let skippedSlots: [Int]
    public let observedReaderIDs: [UUID]
    public let incomplete: Bool
    public let guidance =
        "These later attempts read a binding after its capture was skipped. A changed verdict is a possible effect. Repeat the same selection with the producing check fixed and compare again."
}

extension RunEvidence {
    public func impact(of id: UUID) -> CaptureImpact? {
        guard let index = attempts.firstIndex(where: { $0.id == id }) else { return nil }
        let slots = Set(
            attempts[index].captures.filter { $0.decision == .skippedAfterFailedCheck }.map(\.slot))
        guard !slots.isEmpty else { return nil }
        let readers = attempts.dropFirst(index + 1).filter {
            $0.reads.contains { $0.skippedCaptureAttemptID == id && slots.contains($0.slot) }
        }
        return CaptureImpact(
            attemptID: id, skippedSlots: slots.sorted(), observedReaderIDs: readers.map(\.id),
            incomplete: omittedAttempts > 0 || attempts[index...].contains(where: \.incomplete))
    }

    var firstSkippedCapture: CaptureImpact? {
        attempts.first { $0.captures.contains { $0.decision == .skippedAfterFailedCheck } }.flatMap
        { impact(of: $0.id) }
    }
}

extension RunReport {
    public var evidence: RunEvidence? {
        guard outcomes.first?.evidence != nil else { return nil }
        let attempts = outcomes.prefix(while: { $0.evidence != nil }).compactMap(\.evidence)
        return RunEvidence(
            runID: id, attempts: attempts, omittedAttempts: outcomes.count - attempts.count)
    }
}

extension RunAttempt {
    public var finding: RunFinding {
        evidence?.finding
            ?? RunFinding(
                id: id, state: state, status: status, checks: checkCount ?? checks.count,
                failedChecks: failedCheckCount ?? checks.filter { !$0.passed }.count,
                evidence: nil,
                missingChecks: checksOmitted == true
                    && (checkCount == nil || failedCheckCount == nil))
    }
}

extension Exchange {
    public var finding: RunFinding {
        if let evidence { return evidence.finding }
        let failed = checks.filter { !$0.passed }.count
        return RunFinding(
            id: id, state: failed == 0 ? .passed : .failed, status: status, checks: checks.count,
            failedChecks: failed, evidence: nil)
    }
}

/// Deterministic local explanation. Never interpret a current draft as the executed rule.
public struct RunFinding: Encodable, Equatable, Identifiable, Sendable {
    public enum Code: String, Encodable, Sendable {
        case notRun, skipped, cancelled, outcomeUnknown, noResponse, statusMismatch
        case graphQLErrors, failedCheck, failed, unchecked, passedChecks, incomplete
    }
    public let id: UUID
    public let code: Code
    public let status: Int?
    public let failedChecks: Int
    public let ruleID: UUID?
    public let loginPrerequisite: RuleObservation.LoginPrerequisite?
    public let summary: String

    fileprivate init(
        id: UUID, state: RunState, status: Int?, checks: Int, failedChecks: Int,
        evidence: AttemptEvidence?, missingChecks: Bool = false
    ) {
        self.id = id
        self.status = status
        self.failedChecks = failedChecks
        let rule = evidence?.rules.first { !$0.passed }
        ruleID = rule?.id
        loginPrerequisite =
            evidence?.rules.first {
                !$0.passed && $0.kind == .loginPrerequisite
            }?.loginPrerequisite
        var messages: [String] = []
        if let status { messages.append("HTTP \(status).") }
        if state == .notRun {
            code = .notRun
            messages.append("This step did not run.")
        } else if state == .skipped {
            code = .skipped
            messages.append("The workflow skipped this step.")
        } else if evidence?.dispatched == true && status == nil {
            code = .outcomeUnknown
            messages.append(
                "No reply recorded after local dispatch. Server receipt and effects are unknown. Check server state before any retry."
            )
        } else if state == .cancelled {
            code = .cancelled
            messages.append("Cancelled. Server completion is unknown.")
        } else if status == nil {
            code = .noResponse
            messages.append("No HTTP response recorded.")
        } else if missingChecks {
            code = .incomplete
            messages.append("The report omitted checks. Their outcome is unknown.")
        } else if failedChecks > 0 {
            if rule?.kind == .loginPrerequisite {
                code = .failedCheck
            } else if let expected = rule?.expectedStatus {
                code = .statusMismatch
                messages.append("The status check expected \(expected).")
            } else if rule?.kind == .graphQLErrors {
                code = .graphQLErrors
                messages.append("GraphQL returned application errors.")
            } else {
                code = .failedCheck
                if let rule {
                    messages.append("First failing rule · \(rule.label).")
                    if rule.kind == .contract, let mismatch = rule.mismatch {
                        messages.append("Response type mismatch: \(mismatch.hint).")
                    }
                }
            }
            if let loginPrerequisite {
                messages.append(
                    "\(failedChecks) of \(checks) checks failed in one login step, including Rill’s safeguard. \(loginPrerequisite.label)."
                )
                if status == 401 {
                    messages.append(
                        "The status alone cannot identify which credentials the service evaluated.")
                }
            } else {
                messages.append("\(failedChecks) of \(checks) checks failed.")
            }
        } else if state == .failed {
            code = .failed
            messages.append("Execution failed. No failed assertion recorded.")
        } else if checks == 0 {
            code = .unchecked
            messages.append("No checks ran.")
        } else {
            code = .passedChecks
            messages.append(checks == 1 ? "One check passed." : "\(checks) checks passed.")
        }
        if let evidence {
            if evidence.captures.contains(where: { $0.decision == .skippedAfterFailedCheck }) {
                messages.append("A failed check prevented capture.")
            } else if evidence.captures.contains(where: { $0.decision == .notCommitted }) {
                messages.append("Capture changes were not committed.")
            }
            if let read = evidence.reads.first(where: { $0.skippedCaptureAttemptID != nil }),
                let previous = read.skippedCaptureAttemptID
            {
                messages.append(
                    "Read binding \(read.slot) from \(read.origin.rawValue) after a skipped capture in attempt \(previous.uuidString.prefix(8))."
                )
            } else if !evidence.reads.isEmpty {
                let sources = Set(evidence.reads.map { $0.origin.rawValue }).sorted()
                messages.append("Template inputs · " + sources.joined(separator: ", ") + ".")
            }
            if evidence.usedSecretReference { messages.append("A secret reference was resolved.") }
            if let status, [401, 403, 407].contains(status),
                !evidence.reads.isEmpty || evidence.usedSecretReference
            {
                messages.append("These reads do not establish the credential source.")
            }
            if evidence.usedDynamicInput { messages.append("A dynamic input was generated.") }
            if evidence.incomplete { messages.append("Partial trace.") }
        } else if checks > 0 {
            messages.append("Rule trace unavailable.")
        }
        if let status, status >= 400 { messages.append("The server’s reason is unknown.") }
        summary = messages.joined(separator: " ")
    }
}
