import Foundation

/// A proposal only. The caller chooses the source and origin and reviews the resolved traffic.
public struct AgentIntent: Sendable, Equatable {
    public enum Kind: String, Sendable { case run, load }
    public let kind: Kind
    public let count: Int
    public let concurrency: Int

    public var valid: Bool {
        AgentCapabilityCatalog.reviewedCount.contains(count)
            && AgentCapabilityCatalog.reviewedConcurrency.contains(concurrency)
            && concurrency <= count
            && (kind == .load || count == 1 && concurrency == 1)
    }

    /// The host resolves a target before choosing the operation to review.
    /// A collection with only one member still has collection semantics.
    public func operation(isCollection: Bool) -> AgentCapabilityCatalog.Operation {
        switch kind {
        case .load: .load
        case .run: isCollection ? .collection : .request
        }
    }

    public init(kind: Kind, count: Int = 1, concurrency: Int = 1) {
        self.kind = kind
        self.count = count
        self.concurrency = concurrency
    }
}
