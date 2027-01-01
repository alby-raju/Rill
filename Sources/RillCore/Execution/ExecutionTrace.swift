import Foundation
import Synchronization

/// One observation per local request handoff. Redirects and retries inside the transport
/// are not counted as additional workflow attempts. The observer cannot change the request.
public enum HTTPDispatch {
    @TaskLocal public static var observer: (@Sendable (UUID) -> Void)?

    static func begin(_ requestID: UUID) throws {
        try Task.checkCancellation()
        AttemptTrace.current?.dispatch()
        observer?(requestID)
    }
}

/// Scoped to one attempt, including any deadline child task. Late callbacks retain their
/// own recorder, never the next attempt's. No file, credential or transport access here.
final class AttemptTrace: Sendable {
    @TaskLocal static var current: AttemptTrace?
    @TaskLocal static var readingRequest = false

    struct Record: Sendable {
        var prepared = false
        var dispatched = false
        var status: Int?
        var translated = false
        var merged = false
        var overrideNames = Set<String>()
        var usedSecretReference = false
        var usedDynamicInput = false
        var rules = [RuleObservation]()
        var reads = [String]()
        var skippedCaptures = false
        var extracted = false
        var incomplete = false
    }

    private let record = Mutex(Record())
    func snapshot() -> Record { record.withLock { $0 } }
    func standalone(_ exchange: Exchange, request: RequestDraft) -> AttemptEvidence? {
        var ledger = EvidenceLedger(runID: exchange.id)
        let failed = exchange.checks.filter { !$0.passed }.count
        return ledger.observe(
            self, request: request, id: exchange.id, iteration: 1, attempt: 1,
            state: failed == 0 ? .passed : .failed, status: exchange.status,
            checks: exchange.checks.count, failed: failed, committed: failed == 0)
    }

    func prepare() { record.withLock { $0.prepared = true } }
    func dispatch() { record.withLock { $0.dispatched = true } }
    func reply(_ status: Int) { record.withLock { $0.status = status } }
    func skipCaptures() { record.withLock { $0.skippedCaptures = true } }
    func extracted() { record.withLock { $0.extracted = true } }
    func translate() { record.withLock { $0.translated = true } }
    func inputLayers(overrides: Set<String>, merged: Bool) {
        record.withLock { state in
            state.overrideNames = overrides
            state.merged = merged
        }
    }
    func secretReference() { record.withLock { $0.usedSecretReference = true } }
    func dynamicInput() { record.withLock { $0.usedDynamicInput = true } }

    func read(_ key: String) {
        record.withLock { state in
            guard state.reads.count < 64, key.utf8.count <= 128 else {
                state.incomplete = true
                return
            }
            if !state.reads.contains(key) { state.reads.append(key) }
        }
    }

    func check(
        _ kind: RuleObservation.Kind, _ passed: Bool, assertion: ResponseAssertion? = nil,
        status: String? = nil, loginPrerequisite: RuleObservation.LoginPrerequisite? = nil,
        mismatch: APIContractContext.TypeMismatch? = nil
    ) {
        record.withLock { state in
            // The translated executor replaces the native list, including any default status.
            guard !state.translated || kind == .translatedTest || kind == .translatedDefault
            else { return }
            guard state.rules.count < 128 else {
                state.incomplete = true
                return
            }
            let expected = status.flatMap { $0.utf8.count <= 3 ? Int($0) : nil }
            state.rules.append(
                RuleObservation(
                    kind: kind, passed: passed, id: assertion?.id, assertion: assertion?.kind,
                    expectedStatus: expected.flatMap { (100...599).contains($0) ? $0 : nil },
                    loginPrerequisite: loginPrerequisite, mismatch: mismatch))
        }
    }
}

/// Synchronous reduction at the runner's existing commit boundary. All keys are temporary.
/// Bounds apply to the entire run as well as each attempt. On exhaustion drop observations,
/// preserving the original result and every execution decision.
struct EvidenceLedger {
    let runID: UUID
    private var slots = [String: Int]()
    private var sources = [String: BindingRead.Origin]()
    private var skipped = [String: UUID]()
    private var base: BindingRead.Origin = .environment
    private var budget = 16_384
    private var sequence = 0

    init(runID: UUID) { self.runID = runID }

    mutating func reset(row: [String: String], overrides: [String: String]) {
        guard budget > 0 else { return }
        sources.removeAll(keepingCapacity: true)
        skipped.removeAll(keepingCapacity: true)
        base = .environment
        for key in row.keys { sources[key] = .iteration }
        for key in overrides.keys { sources[key] = .override }
    }

    private mutating func slot(_ key: String) -> Int? {
        if let slot = slots[key] { return slot }
        guard slots.count < 1024 else { return nil }
        let slot = slots.count + 1
        slots[key] = slot
        return slot
    }

    var available: Bool { budget > 0 && sequence < 2_000 }

    mutating func observe(
        _ trace: AttemptTrace?, request: RequestDraft, id: UUID, iteration: Int, attempt: Int,
        state: RunState, status: Int?, checks: Int, failed: Int, committed: Bool
    ) -> AttemptEvidence? {
        guard available else { return nil }
        let record = trace?.snapshot() ?? AttemptTrace.Record()
        sequence += 1
        budget -= 1
        var incomplete = record.incomplete || record.rules.count != checks
        let rules = Array(record.rules.prefix(budget))
        budget -= rules.count
        if rules.count < record.rules.count { incomplete = true }

        let opaque = record.translated || request.preHook?.enabled == true
        var reads = [BindingRead]()
        for key in record.reads {
            guard budget > 0, let slot = slot(key) else {
                incomplete = true
                break
            }
            budget -= 1
            let initial: BindingRead.Origin =
                record.overrideNames.contains(key)
                ? .override : record.merged ? .merged : base
            let origin =
                opaque || (sources[key] == nil && base == .unknown)
                ? .unknown : sources[key] ?? initial
            reads.append(
                BindingRead(
                    slot: slot, origin: origin,
                    skippedCaptureAttemptID: origin == .unknown ? nil : skipped[key]))
        }
        // Hooks and translated programs have their own write semantics. Never infer a
        // binding from equality of values, nor attribute an opaque write to the environment.
        let opaqueWrites = opaque || request.postHook?.enabled == true
        if committed && opaqueWrites {
            base = .unknown
            sources.removeAll(keepingCapacity: true)
            skipped.removeAll(keepingCapacity: true)
        }
        if (record.translated || request.preHook?.enabled == true
            || request.postHook?.enabled == true)
            && state != .notRun
        {
            incomplete = true
        }

        var captures = [CaptureObservation]()
        if record.skippedCaptures || record.extracted || record.status != nil {
            for capture in (request.extractions ?? []) where capture.enabled {
                guard budget > 0, let slot = slot(capture.variable) else {
                    incomplete = true
                    break
                }
                budget -= 1
                let decision: CaptureObservation.Decision
                if record.skippedCaptures {
                    decision = .skippedAfterFailedCheck
                    skipped[capture.variable] = id
                } else if record.extracted && committed && !opaqueWrites {
                    decision = .committed
                    sources[capture.variable] = .capture
                    skipped[capture.variable] = nil
                } else if record.extracted && committed {
                    // A post-hook may overwrite or remove it before commit.
                    incomplete = true
                    continue
                } else {
                    decision = .notCommitted
                }
                captures.append(CaptureObservation(id: capture.id, slot: slot, decision: decision))
            }
        }
        if status != record.status || (status != nil && !record.dispatched) { incomplete = true }
        return AttemptEvidence(
            id: id, runID: runID, requestID: request.id, sequence: sequence,
            iteration: iteration, attempt: attempt, state: state, prepared: record.prepared,
            dispatched: record.dispatched, status: status ?? record.status, rules: rules,
            checkCount: checks, failedChecks: failed, captures: captures, reads: reads,
            usedSecretReference: record.usedSecretReference,
            usedDynamicInput: record.usedDynamicInput,
            incomplete: incomplete)
    }

    mutating func attach(
        to outcome: inout RunAttempt, request: RequestDraft, trace: AttemptTrace?,
        committed: Bool = false
    ) {
        outcome.evidence = observe(
            trace, request: request, id: outcome.id, iteration: outcome.iteration,
            attempt: outcome.attempt, state: outcome.state, status: outcome.status,
            checks: outcome.checkCount ?? outcome.checks.count,
            failed: outcome.failedCheckCount ?? outcome.checks.filter { !$0.passed }.count,
            committed: committed)
    }
}
