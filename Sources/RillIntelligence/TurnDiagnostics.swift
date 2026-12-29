import Foundation
import Synchronization

/// Single-turn measurements. Neither the diagnostic nor the public observation contains
/// input, output, provider errors, model-supplied identifiers, addresses or workspace data.
public final class TurnDiagnostics: Sendable {
    public enum Phase: String, Sendable {
        case input = "Privacy check"
        case context = "Context"
        case model = "Provider"
        case inspection = "Local lookup"
        case validation = "Response validation"
        case presentation = "Local action"
        case completed = "Reply ready"
    }

    /// Closed categories only. Never store provider-supplied names, arguments or prose.
    public enum Decision: String, Sendable {
        case conversation = "Conversation"
        case outsideScope = "Out of scope"
        case lookup = "Local inspection"
        case help = "Help"
        case explain = "Explain configuration"
        case evidence = "Review results"
        case navigation = "Open controls"
        case change = "Review change"
        case confirmation = "Native confirmation"
        case run = "Review run"
        case load = "Review load test"
        case plan = "Ordered steps"
        case withdraw = "Withdraw review"
        case resume = "Supply server"
    }

    public struct Snapshot: Sendable, Equatable {
        public let phase: Phase
        public let decision: Decision?
        public let calls: Int
        public let reads: Int
        public let inputBytes: Int
        public let elapsedMilliseconds: Int
        public let failure: ProposalFailure?
        public let cancelled: Bool
    }

    private struct State {
        var phase: Phase = .input
        var decision: Decision?
        var calls = 0
        var reads = 0
        var bytes = 0
    }
    private let state = Mutex(State())
    private let start = ContinuousClock.now

    public init() {}

    public func enter(_ phase: Phase) {
        state.withLock { $0.phase = phase }
    }

    func selected(_ reply: AgentReply, tools: [AgentCapability]) {
        let decision: Decision
        switch reply {
        case .details: return
        case .observed: decision = .lookup
        case .answer, .clarifySubject, .offer, .reviewPending, .unverifiedAnswer:
            decision = .conversation
        case .outsideScope: decision = .outsideScope
        case .help: decision = .help
        case .withdraw: decision = .withdraw
        case .resume: decision = .resume
        case .plan: decision = .plan
        case .evidence: decision = .evidence
        case .review: decision = .run
        case .edit: decision = .change
        case .application(let call):
            guard let action = tools.first(where: { $0.id == call.tool }) else { return }
            switch action.effect {
            case .inspect: decision = .lookup
            case .navigate: decision = .navigation
            case .change: decision = action.confirmationPurpose == nil ? .change : .confirmation
            }
        case .workspace(let action):
            switch action.operation {
            case .run: decision = .run
            case .load: decision = .load
            case .edit: decision = .change
            case .results: decision = .evidence
            case .explain: decision = .explain
            }
        }
        state.withLock { $0.decision = decision }
    }

    func reading() {
        state.withLock {
            $0.decision = .lookup
            $0.phase = .inspection
            $0.reads += 1
        }
    }

    func sending(_ request: ModelInput) {
        sending(
            bytes: request.data.utf8.count + request.catalog.utf8.count + request.details.utf8.count
        )
    }

    func sending(bytes: Int) {
        state.withLock {
            $0.phase = .model
            $0.calls += 1
            $0.bytes += max(0, min(bytes, 65536))
        }
    }

    public func snapshot(failure: ProposalFailure? = nil, cancelled: Bool = false) -> Snapshot {
        let elapsed = start.duration(to: .now).components
        let milliseconds = elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000
        return state.withLock {
            Snapshot(
                phase: $0.phase, decision: $0.decision, calls: $0.calls, reads: $0.reads,
                inputBytes: $0.bytes,
                elapsedMilliseconds: Int(milliseconds), failure: failure, cancelled: cancelled)
        }
    }
}
