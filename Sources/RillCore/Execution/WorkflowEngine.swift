import Foundation

public struct WorkflowStepResult: Sendable {
    public var exchange: Exchange
    public var variables: [String: String]
    public var next: String?
    public var stop: Bool
    public var skipped = false
    public var commitVariablesOnFailure = false
    mutating func requireSuccessWhenUnchecked(requireStatus: Bool = false) {
        guard !skipped, exchange.checks.isEmpty || requireStatus else { return }
        AttemptTrace.current?.check(.defaultStatus, (200...299).contains(exchange.status))
        exchange.checks.append(
            CheckResult(
                title: requireStatus
                    ? "HTTP status is 2xx (no status check configured)"
                    : "HTTP status is 2xx (no native checks configured)",
                passed: (200...299).contains(exchange.status)))
    }
    /// A matching response body cannot establish success. Only an
    /// explicit status assertion may opt a reviewed step into a negative test.
    mutating func requireReviewedStatus(_ request: RequestDraft) {
        let statusChecked =
            !request.expectedStatus.isEmpty
            || request.assertions?.contains { $0.enabled && $0.kind == .status } == true
        requireSuccessWhenUnchecked(requireStatus: !statusChecked)
    }
    public var passed: Bool { exchange.checks.allSatisfy(\.passed) }
}
public enum WorkflowEngine {
    /// An interactive send can require consent after expansion, before transport dispatch.
    public typealias InsecureTLSApproval =
        @Sendable (
            _ profileName: String, _ displayOrigin: String
        ) async -> Bool

    public static func variables(in environment: Environment?) -> [String: String] {
        environment?.variables.filter { $0.enabled && !$0.name.isEmpty }.reduce(
            into: [String: String]()
        ) { $0[$1.name] = $1.value } ?? [:]
    }
    public static func environment(_ variables: [String: String], id: UUID? = nil) -> Environment {
        var environment = Environment(name: "Run-local snapshot")
        if let id { environment.id = id }
        environment.variables = variables.sorted { $0.key < $1.key }.map {
            Field(name: $0.key, value: $0.value)
        }
        return environment
    }
    public static func validateVariables(_ values: [String: String]) throws {
        guard values.count <= 1024,
            values.allSatisfy({ $0.key.utf8.count <= 128 && $0.value.utf8.count <= 1024 * 1024 }),
            values.reduce(0, { $0 + $1.key.utf8.count + $1.value.utf8.count }) <= 4 * 1024 * 1024
        else { throw WorkflowError.limit }
    }
    public static func prepare(_ request: RequestDraft, variables: [String: String]) throws
        -> HookOutcome
    {
        try validateVariables(variables)
        try ResponseRules.validate(request.assertions ?? [], request.extractions ?? [])
        let result = try HookRuntime.execute(
            request.preHook, request: request, variables: variables)
        guard !result.stop, result.next == nil, result.checks.allSatisfy(\.passed) else {
            throw WorkflowError.hookFailure
        }
        return result
    }
    public static func execute(
        _ request: RequestDraft, variables: [String: String], environmentID: UUID? = nil,
        budget: ResponseBudget = .standard,
        profiles: [AuthenticationProfile] = [], secrets: NamedSecretResolver? = nil,
        tlsProfiles: [TLSProfile] = [], identities: any TLSIdentityProvider = SystemTLSIdentities(),
        definitions: [APIDefinitionSource] = [],
        fileTLS: FileTLSConfiguration? = nil, cookieJar: CookieJar? = nil,
        followRedirects: Bool = true, recordEvidence: Bool = false,
        approveInsecureTLS: InsecureTLSApproval? = nil
    ) async throws -> WorkflowStepResult {
        try Task.checkCancellation()
        if recordEvidence && AttemptTrace.current == nil {
            let trace = AttemptTrace()
            var result = try await AttemptTrace.$current.withValue(trace) {
                try await execute(
                    request, variables: variables, environmentID: environmentID, budget: budget,
                    profiles: profiles,
                    secrets: secrets,
                    tlsProfiles: tlsProfiles, identities: identities, definitions: definitions,
                    fileTLS: fileTLS,
                    cookieJar: cookieJar, followRedirects: followRedirects,
                    approveInsecureTLS: approveInsecureTLS)
            }
            result.exchange.evidence = trace.standalone(result.exchange, request: request)
            return result
        }
        let prepared = try prepare(request, variables: variables)
        var exchange = try await RequestEngine.execute(
            prepared.request, environment: environment(prepared.variables, id: environmentID),
            budget: budget,
            profiles: profiles, secrets: secrets, tlsProfiles: tlsProfiles, identities: identities,
            definitions: definitions, followRedirects: followRedirects,
            fileTLS: fileTLS, cookieJar: cookieJar, headerEdits: [],
            approveInsecureTLS: approveInsecureTLS
        )
        if let trace = AttemptTrace.current {
            for check in prepared.checks { trace.check(.hook, check.passed) }
        }
        exchange.checks += prepared.checks
        guard exchange.checks.allSatisfy(\.passed) else {
            AttemptTrace.current?.skipCaptures()
            return WorkflowStepResult(exchange: exchange, variables: variables, stop: false)
        }
        do {
            var updates = prepared.variables
            for (key, value) in try ResponseRules.extract(
                request.extractions ?? [], response: exchange)
            { updates[key] = value }
            try validateVariables(updates)
            AttemptTrace.current?.extracted()
            let post = try HookRuntime.execute(
                request.postHook, request: prepared.request, variables: updates, response: exchange)
            try validateVariables(post.variables)
            if let trace = AttemptTrace.current {
                for check in post.checks { trace.check(.hook, check.passed) }
            }
            exchange.checks += post.checks
            guard post.checks.allSatisfy(\.passed) else {
                return WorkflowStepResult(exchange: exchange, variables: variables, stop: false)
            }
            return WorkflowStepResult(
                exchange: exchange, variables: post.variables, next: post.next, stop: post.stop)
        } catch is CancellationError { throw CancellationError() } catch {
            AttemptTrace.current?.check(.extractionOrHook, false)
            exchange.checks.append(
                CheckResult(title: "Extraction or post-hook failed", passed: false))
            return WorkflowStepResult(exchange: exchange, variables: variables, stop: false)
        }
    }
}
