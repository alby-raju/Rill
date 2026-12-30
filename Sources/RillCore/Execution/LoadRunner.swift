import Foundation

public struct LoadConfiguration: Sendable {
    public static let countRange = 1...10_000
    public static let concurrencyRange = 1...64
    public static let rampRange = 0...60_000
    public var count = 10
    public var concurrency = 1
    public var rampMilliseconds = 0
    public init() {}
    public func validate() throws {
        guard Self.countRange.contains(count), Self.concurrencyRange.contains(concurrency),
            Self.rampRange.contains(rampMilliseconds)
        else { throw WorkflowError.invalidConfiguration }
    }
}
public struct LatencySample: Codable, Sendable {
    public let index: Int
    public let state: RunState
    public let duration: Double
    public let status: Int?
    public internal(set) var failureKind: RunFailureKind? = nil
    public internal(set) var tlsFailure: TLSFailure? = nil
}
public struct LoadReport: Codable, Sendable {
    public let samples: [LatencySample]
    public let duration: Double
    public var successes: Int { samples.filter { $0.state == .passed }.count }
    public var failures: Int { samples.filter { $0.state == .failed }.count }
    public var cancelled: Bool {
        samples.contains { $0.state == .cancelled || $0.state == .notRun }
    }
    public var passed: Bool { !samples.isEmpty && !cancelled && failures == 0 }
    public var throughput: Double {
        duration > 0
            ? Double(samples.filter { $0.state == .passed || $0.state == .failed }.count) / duration
            : 0
    }
    public var minimum: Double? {
        samples.filter { $0.state == .passed || $0.state == .failed }.map(\.duration).min()
    }
    public var maximum: Double? {
        samples.filter { $0.state == .passed || $0.state == .failed }.map(\.duration).max()
    }
    /// Nearest rank: sorted[ceil(p*n)-1], clamped at zero for p=0.
    public func percentile(_ probability: Double) -> Double? {
        guard probability.isFinite, (0...1).contains(probability) else { return nil }
        let sorted = samples.filter { $0.state == .passed || $0.state == .failed }.map(\.duration)
            .sorted()
        guard !sorted.isEmpty else { return nil }
        return sorted[max(0, Int(ceil(probability * Double(sorted.count))) - 1)]
    }
}
public enum LoadRunner {
    /// Reports settled samples in completion order. Keep the observer synchronous
    /// and lightweight so recording a count never waits on the UI thread.
    public static func run(
        request: RequestDraft, environment: Environment?, configuration: LoadConfiguration,
        profiles: [AuthenticationProfile] = [], secrets: NamedSecretResolver? = nil,
        tlsProfiles: [TLSProfile] = [], identities: any TLSIdentityProvider = SystemTLSIdentities(),
        definitions: [APIDefinitionSource] = [],
        progress: (@Sendable (RunProgress) -> Void)? = nil,
        executor: CollectionRunner.Executor? = nil
    ) async throws -> LoadReport {
        try configuration.validate()
        let started = ProcessInfo.processInfo.systemUptime
        let values = WorkflowEngine.variables(in: environment)
        let budget = try ResponseBudget(
            downloadBytes: min(
                ResourceLimits.responseBytes, 32 * 1024 * 1024 / configuration.concurrency))
        let execute: CollectionRunner.Executor =
            executor ?? { draft, variables in
                try await WorkflowEngine.execute(
                    draft, variables: variables, budget: budget, profiles: profiles,
                    secrets: secrets, tlsProfiles: tlsProfiles, identities: identities,
                    definitions: definitions)
            }
        return await withTaskGroup(of: LatencySample.self) { group in
            func submit(_ index: Int) {
                group.addTask {
                    var before: Double?
                    do {
                        let offset =
                            configuration.count > 1
                            ? Double(configuration.rampMilliseconds) / 1000 * Double(index)
                                / Double(configuration.count - 1) : 0
                        let remaining = offset - (ProcessInfo.processInfo.systemUptime - started)
                        if remaining > 0 { try await Task.sleep(for: .seconds(remaining)) }
                        try Task.checkCancellation()
                        before = ProcessInfo.processInfo.systemUptime
                        var result = try await execute(request, values)
                        try Task.checkCancellation()
                        if ReviewedTraffic.current != nil {
                            result.requireReviewedStatus(request)
                        } else {
                            result.requireSuccessWhenUnchecked()
                        }
                        return LatencySample(
                            index: index, state: result.passed ? .passed : .failed,
                            duration: ProcessInfo.processInfo.systemUptime - before!,
                            status: result.exchange.status,
                            failureKind: result.passed ? nil : .assertion)
                    } catch is CancellationError {
                        return LatencySample(
                            index: index, state: .cancelled, duration: 0, status: nil)
                    } catch let error as URLError where error.code == .cancelled {
                        return LatencySample(
                            index: index, state: .cancelled, duration: 0, status: nil)
                    } catch {
                        return LatencySample(
                            index: index, state: .failed,
                            duration: before.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0,
                            status: nil, failureKind: RunFailureKind.classify(error),
                            tlsFailure: TLSFailure.classify(error))
                    }
                }
            }
            var next = 0
            var samples: [LatencySample] = []
            while next < min(configuration.count, configuration.concurrency) {
                submit(next)
                next += 1
            }
            while let sample = await group.next() {
                samples.append(sample)
                if !Task.isCancelled && next < configuration.count {
                    submit(next)
                    next += 1
                }
                progress?(
                    RunProgress(
                        completed: samples.count, requestID: request.id, state: sample.state))
            }
            for index in next..<configuration.count {
                samples.append(
                    LatencySample(index: index, state: .notRun, duration: 0, status: nil))
            }
            return LoadReport(
                samples: samples.sorted { $0.index < $1.index },
                duration: ProcessInfo.processInfo.systemUptime - started)
        }
    }
}

/// Retain only a matched sample summary within the current runner window.
/// A revision change or dynamic destination makes the comparison unavailable.
public struct LoadObservation: Sendable {
    private let requestID: UUID
    private let method: HTTPMethod
    private let revision: UUID
    private let environmentID: UUID?
    private let configuration: LoadConfiguration
    private let fixedTarget: Bool
    private let statuses: [Int: Int]
    private let median: Double?

    public init(
        _ report: LoadReport, request: RequestDraft, revision: UUID, environmentID: UUID?,
        configuration: LoadConfiguration
    ) {
        requestID = request.id
        method = request.method
        self.revision = revision
        self.environmentID = environmentID
        self.configuration = configuration
        fixedTarget =
            !request.url.contains("{{") && request.preHook?.enabled != true
            && (request.pathParameters ?? []).allSatisfy { !$0.enabled }
        var counts: [Int: Int] = [:]
        for sample in report.samples {
            if let status = sample.status { counts[status, default: 0] += 1 }
        }
        statuses = counts
        median =
            report.samples.count == configuration.count
                && report.samples.allSatisfy {
                    $0.state == .passed && $0.status != nil && $0.duration.isFinite
                        && $0.duration >= 0
                } ? report.percentile(0.5) : nil
    }

    public func comparison(with previous: Self) -> String {
        guard requestID == previous.requestID, environmentID == previous.environmentID,
            method == previous.method, revision == previous.revision
        else { return "Comparison unavailable. Target, environment or workspace revision changed." }
        guard fixedTarget && previous.fixedTarget else {
            return "Comparison unavailable. The execution destination may vary."
        }
        guard configuration.count == previous.configuration.count,
            configuration.concurrency == previous.configuration.concurrency,
            configuration.rampMilliseconds == previous.configuration.rampMilliseconds
        else { return "Comparison unavailable. Sample count, concurrency or ramp changed." }
        guard let median, let prior = previous.median, statuses == previous.statuses else {
            return "Comparison unavailable. Outcomes differ or the sample is incomplete."
        }
        return String(
            format:
                "Matched samples · median %.1f ms previously, %.1f ms now. Two runs cannot establish a trend.",
            prior * 1_000, median * 1_000)
    }
}
