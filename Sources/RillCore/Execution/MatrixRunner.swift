import Foundation

public struct MatrixRun: Sendable {
    public let environmentID: UUID
    public let report: RunReport
}
public struct MatrixComparison: Sendable {
    public let requestID: UUID
    public let statesDiffer: Bool
    public let checksDiffer: Bool
    public let bodiesDiffer: Bool
    public let includesNotRun: Bool
    public let comparable: Bool
}
public struct MatrixReport: Sendable {
    public let runs: [MatrixRun]
    public let comparisons: [MatrixComparison]
    public var passed: Bool { !runs.isEmpty && runs.allSatisfy { $0.report.passed } }
}
public enum MatrixRunner {
    /// Each environment reports attempts independently, potentially concurrently.
    /// RunProgress.completed belongs to that environment, not the entire matrix.
    public static func run(
        requests: [RequestDraft], environments: [Environment], concurrency: Int,
        configuration: RunConfiguration,
        profiles: [AuthenticationProfile] = [], secrets: NamedSecretResolver? = nil,
        tlsProfiles: [TLSProfile] = [], definitions: [APIDefinitionSource] = [],
        progress: (@Sendable (RunProgress) async -> Void)? = nil
    ) async throws -> MatrixReport {
        guard (1...16).contains(environments.count), (1...4).contains(concurrency),
            Set(environments.map(\.id)).count == environments.count
        else { throw WorkflowError.invalidConfiguration }
        try configuration.validate()
        var shared = configuration
        shared.retentionBytes = min(
            configuration.retentionBytes, 32 * 1024 * 1024 / environments.count)
        let settings = shared
        let runs = try await withThrowingTaskGroup(of: (Int, MatrixRun).self) { group in
            func submit(_ index: Int) {
                let environment = environments[index]
                group.addTask {
                    let report = try await CollectionRunner.run(
                        requests: requests, environment: environment, configuration: settings,
                        profiles: profiles, secrets: secrets, tlsProfiles: tlsProfiles,
                        definitions: definitions, progress: progress)
                    return (index, MatrixRun(environmentID: environment.id, report: report))
                }
            }
            var next = 0
            var results: [(Int, MatrixRun)] = []
            while next < min(concurrency, environments.count) {
                submit(next)
                next += 1
            }
            while let result = try await group.next() {
                results.append(result)
                if next < environments.count {
                    submit(next)
                    next += 1
                }
            }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
        // One pass per environment instead of a reverse scan for every request.
        let terminal = runs.map { run in
            var positions: [UUID: (index: Int, visits: Int)] = [:]
            for (index, attempt) in run.report.outcomes.enumerated() where attempt.state != .notRun
            {
                let previous = positions[attempt.requestID]?.visits ?? 0
                positions[attempt.requestID] = (index, previous + (attempt.attempt == 1 ? 1 : 0))
            }
            return positions
        }
        let comparisons = requests.map { request in
            let outcomes = runs.indices.map { index in
                terminal[index][request.id].map { runs[index].report.outcomes[$0.index] }
            }
            let comparable =
                runs.count >= 2
                && outcomes.allSatisfy { $0?.status != nil && $0?.state != .cancelled }
                && Set(outcomes.map { $0?.iteration }).count == 1
                && Set(terminal.map { $0[request.id]?.visits }).count == 1
            let states = outcomes.map { "\($0?.state.rawValue ?? "notRun")/\($0?.status ?? 0)" }
            let checks = outcomes.map { $0?.checkSignature }
            let fingerprints = outcomes.map { $0?.fingerprint }
            return MatrixComparison(
                requestID: request.id, statesDiffer: Set(states).count > 1,
                checksDiffer: checks.dropFirst().contains { $0 != checks[0] },
                bodiesDiffer: fingerprints.dropFirst().contains { $0 != fingerprints[0] },
                includesNotRun: outcomes.contains { $0 == nil }, comparable: comparable)
        }
        return MatrixReport(runs: runs, comparisons: comparisons)
    }
}
