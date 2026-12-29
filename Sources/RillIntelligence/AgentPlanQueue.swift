/// Ordered proposals only. The host resolves the next step against current state, reviews
/// each effect separately and stops on cancellation, failed validation or an unknown result.
public struct AgentPlanQueue: Sendable {
    static let bounds = 2...4
    private var pending: ArraySlice<AgentReply>

    static func validate(_ steps: [AgentReply]) throws {
        guard bounds.contains(steps.count) else { throw ProposalFailure.response }
        var lastRun: AgentWorkspaceAction?
        for step in steps {
            switch step {
            case .workspace(let action):
                // Repetition belongs in a single reviewed count. A duplicate
                // step can multiply traffic while every individual count looks valid.
                if let intent = action.intent, let lastRun,
                    lastRun.intent?.count == intent.count,
                    lastRun.intent?.concurrency == intent.concurrency,
                    action.source == .previous
                        || (action.source == lastRun.source
                            && action.name.lowercased() == lastRun.name.lowercased()
                            && action.collection.lowercased() == lastRun.collection.lowercased())
                {
                    throw ProposalFailure.response
                }
                lastRun = action.intent == nil ? nil : action
            case .application, .edit, .evidence, .help: lastRun = nil
            case .observed, .plan, .details, .withdraw, .resume, .answer, .outsideScope, .review,
                .clarifySubject, .offer, .reviewPending, .unverifiedAnswer:
                throw ProposalFailure.response
            }
        }
    }

    public init(_ steps: [AgentReply]) throws {
        try Self.validate(steps)
        pending = steps[...]
    }

    public var remaining: Int { pending.count }

    /// Call once to begin, then only after observing success for the preceding step.
    /// Removing a proposal confers no permission to execute it.
    public mutating func next() -> AgentReply? {
        pending.popFirst()
    }

    public mutating func stop() {
        pending = []
    }
}
