import Foundation

/// A proposal only. The caller chooses the source and origin and reviews the resolved traffic.
public struct AgentIntent: Sendable, Equatable {
    public enum Kind: String, Sendable { case run, load }
    public let kind: Kind
    public let count: Int
    public let concurrency: Int

    public var valid: Bool {
        (1...500).contains(count) && (1...10).contains(concurrency) && concurrency <= count
            && (kind == .load || count == 1 && concurrency == 1)
    }

    public init(kind: Kind, count: Int = 1, concurrency: Int = 1) {
        self.kind = kind
        self.count = count
        self.concurrency = concurrency
    }
}
