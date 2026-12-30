import Foundation
import Synchronization

/// Copies of a reviewed run must compete for the same single dispatch permit.
package final class AgentExecutionPermit: Sendable {
    private let consumed = Mutex(false)
    package init() {}
    package func claim() -> Bool {
        consumed.withLock { used in
            guard !used else { return false }
            used = true
            return true
        }
    }
}

/// Recheck the fully expanded HTTP request at dispatch. Task-local scope carries
/// the same budget into concurrent load samples without affecting unrelated runs.
package final class ReviewedTraffic: Sendable {
    @TaskLocal package static var current: ReviewedTraffic?
    private struct Destination: Sendable {
        let method: String
        let origin: CookieSessionOrigin
    }
    private let destinations: [UUID: Destination]
    private let remaining: Mutex<Int>

    package init(steps: [(UUID, String, String)], limit: Int, load: Bool) throws {
        guard AgentCapabilityCatalog.reviewedCount.contains(limit),
            AgentCapabilityCatalog.reviewedCount.contains(steps.count),
            !load || steps.count == 1
        else { throw WorkflowError.invalidConfiguration }
        var targets: [UUID: Destination] = [:]
        for (id, method, text) in steps {
            guard targets[id] == nil, !load || ["GET", "HEAD"].contains(method),
                let url = URL(string: text), let origin = CookieSessionOrigin(url), origin.isValid,
                origin.scheme == "https"
                    || ["localhost", "127.0.0.1", "[::1]", "::1"].contains(origin.host),
                text.utf8.allSatisfy({ (33...126).contains($0) })
            else { throw WorkflowError.invalidConfiguration }
            _ = try RunServer(text)
            targets[id] = Destination(method: method, origin: origin)
        }
        destinations = targets
        remaining = Mutex(limit)
    }

    package static let blockedHeaders: Set<String> = [
        "host", "x-http-method-override", "x-http-method", "x-method-override",
    ]

    static func allowsHeaders(_ request: URLRequest) -> Bool {
        blockedHeaders.allSatisfy { request.value(forHTTPHeaderField: $0) == nil }
    }

    func authorize(_ request: URLRequest, id: UUID) throws {
        try Task.checkCancellation()
        guard let target = destinations[id], request.httpMethod == target.method,
            request.url.flatMap(CookieSessionOrigin.init) == target.origin,
            Self.allowsHeaders(request)
        else { throw WorkflowError.invalidConfiguration }
        try remaining.withLock { attempts in
            guard attempts > 0 else { throw WorkflowError.limit }
            attempts -= 1
        }
    }
}
