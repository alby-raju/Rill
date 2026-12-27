import Foundation
import Synchronization

public enum AgentSource: Sendable {
    case json(Data, environment: Data?)
    case request(
        RequestDraft, environment: Environment?,
        profiles: [AuthenticationProfile] = [], tlsProfiles: [TLSProfile] = [],
        definitions: [APIDefinitionSource] = [])
}

public struct AgentReceipt: Sendable {
    public let passed: Int
    public let failed: Int
    public let cancelled: Bool
    public let total: Int
    public let duration: Double
    public let p95: Double?
    public let statuses: [Int: Int]
    public let issues: [String]
    public let checkCount: Int
    public let failedChecks: Int
}

private enum AgentRunError: LocalizedError {
    case limit, target, unsupported, credentials, insecure, loadMethod, invalidInput, consumed

    var errorDescription: String? {
        switch self {
        case .limit:
            "Choose at most 500 requests in total and up to 10 concurrent samples. Use a smaller input if necessary."
        case .target:
            "Enter one HTTP or HTTPS origin without a path, credentials or query. Remove Host overrides and keep HTTPS requests on HTTPS."
        case .unsupported:
            "Use self-contained requests without scripts, hooks, extractions, file uploads, client identities or insecure TLS."
        case .credentials:
            "A credential or profile is unavailable. This run cannot read Keychain or shell secrets."
        case .insecure:
            "Requests with credentials need an HTTPS server or a local loopback address."
        case .loadMethod:
            "Load tests accept only GET and HEAD without method overrides."
        case .invalidInput:
            "Check the request, variables and checks. Attach a Postman v2 collection with an optional environment, or a native Rill workspace on its own."
        case .consumed:
            "This plan has already been used. Prepare and review a new plan."
        }
    }
}

/// A reviewed snapshot. Copies share the same single execution permit.
public struct AgentRun: Sendable {
    public let origin: String
    public let steps: [String]
    public let total: Int
    public let usesCredentials: Bool
    public let intent: AgentIntent

    private let target: RunServer
    private let inputs: Inputs
    private final class Permit: Sendable {
        let consumed = Mutex(false)
    }
    private let permit = Permit()

    public static func prepare(source: AgentSource, origin: String, intent: AgentIntent)
        async throws -> AgentRun
    {
        try Task.checkCancellation()
        guard (1...500).contains(intent.count), (1...10).contains(intent.concurrency),
            intent.concurrency <= intent.count
        else {
            throw AgentRunError.limit
        }
        if case .run = intent.kind, intent.count != 1 || intent.concurrency != 1 {
            throw AgentRunError.limit
        }
        guard let server = try? RunServer(origin), let url = URL(string: origin),
            let destination = CookieSessionOrigin(url),
            origin.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw AgentRunError.target }
        let address = origin.hasSuffix("/") ? String(origin.dropLast()) : origin
        do {
            return try OAuthAuthorization.$current.withValue(nil) {
                try RunServer.$current.withValue(server) {
                    let inputs = try Inputs.load(source, origin: address, limit: 500 / intent.count)
                    guard !inputs.requests.isEmpty, inputs.requests.count <= 500 / intent.count
                    else {
                        throw AgentRunError.limit
                    }
                    var steps = [String]()
                    var sensitive = false
                    var remaining = 64 * 1024 * 1024 / intent.count
                    for draft in inputs.requests {
                        try Task.checkCancellation()
                        let request = try inputs.validate(draft, intent: intent)
                        guard let url = request.url, CookieSessionOrigin(url) == destination else {
                            throw AgentRunError.target
                        }
                        remaining -= (request.httpBody?.count ?? 0) + url.absoluteString.utf8.count
                        for (key, value) in request.allHTTPHeaderFields ?? [:] {
                            remaining -= key.utf8.count + value.utf8.count
                        }
                        guard remaining >= 0 else { throw AgentRunError.limit }
                        sensitive = sensitive || inputs.hasCredentials(draft, prepared: request)
                        steps.append(Self.label(draft))
                    }
                    guard
                        !sensitive || destination.scheme == "https"
                            || ["localhost", "127.0.0.1", "::1", "[::1]"].contains(destination.host)
                    else { throw AgentRunError.insecure }
                    return AgentRun(
                        origin: address, steps: steps, total: steps.count * intent.count,
                        usesCredentials: sensitive, intent: intent, target: server, inputs: inputs)
                }
            }
        } catch is CancellationError { throw CancellationError() } catch let failure
            as AgentRunError
        { throw failure } catch is RunServer.Failure {
            throw AgentRunError.target
        } catch is AuthenticationError { throw AgentRunError.credentials } catch is TLSError {
            throw AgentRunError.unsupported
        } catch is NativeFileRunError { throw AgentRunError.unsupported } catch {
            throw AgentRunError.invalidInput
        }
    }

    // Never expand a path for display. Hide template values, query strings and opaque identifiers.
    private static func label(_ draft: RequestDraft) -> String {
        let visible = draft.name.prefix { !"?/#@={}:".contains($0) }
        let name = RunConsole.label(String(visible), limit: 48)
        let prefix = draft.method.rawValue + "  " + (name.isEmpty ? "Request" : name)
        let input = draft.url.replacingOccurrences(
            of: "{{baseUrl}}/", with: "https://local.invalid/")
        guard let path = URLComponents(string: input)?.percentEncodedPath,
            !path.isEmpty, path.utf8.count <= 96,
            path.split(separator: "/").allSatisfy({ segment in
                segment.utf8.count <= 20 && !HTTPEncoding.isSensitiveField(String(segment))
                    && segment.allSatisfy { $0.isASCII && ($0.isLetter || $0 == "-" || $0 == "_") }
            })
        else { return prefix }
        return prefix + "  " + path
    }

    public func execute(progress: @escaping @Sendable (Int, Int) async -> Void) async throws
        -> AgentReceipt
    {
        try permit.consumed.withLock { consumed in
            guard !consumed else { throw AgentRunError.consumed }
            consumed = true
        }
        let started = ProcessInfo.processInfo.systemUptime
        let budget = try ResponseBudget(
            downloadBytes: min(
                ResourceLimits.responseBytes, 32 * 1024 * 1024 / intent.concurrency))
        var outcomes = [RunAttempt]()
        try await OAuthAuthorization.$current.withValue(nil) {
            try await RunServer.$current.withValue(target) {
                try await withThrowingTaskGroup(of: RunAttempt?.self) { group in
                    var next = 0
                    while next < total || !group.isEmpty {
                        while !Task.isCancelled && next < total
                            && next - outcomes.count < intent.concurrency
                        {
                            let draft = inputs.requests[next % inputs.requests.count]
                            group.addTask { try await inputs.sample(draft, budget: budget) }
                            next += 1
                        }
                        guard let result = try await group.next(), let result,
                            result.state == .passed || result.state == .failed
                        else {
                            group.cancelAll()
                            break
                        }
                        outcomes.append(result)
                        await progress(outcomes.count, total)
                    }
                }
            }
        }
        let durations = outcomes.filter { $0.status != nil }.map(\.duration).sorted()
        let p95 = durations.isEmpty ? nil : durations[Int(ceil(Double(durations.count) * 0.95)) - 1]
        let passed = outcomes.filter { $0.state == .passed }.count
        var statuses = [Int: Int]()
        var issues = [String]()
        for row in outcomes {
            if let status = row.status { statuses[status, default: 0] += 1 }
            guard row.state == .failed, issues.count < 20 else { continue }
            let number = (inputs.requests.firstIndex { $0.id == row.requestID } ?? 0) + 1
            let message = "Step \(number) · \(steps[number - 1]) · " + Self.explanation(row)
            if !issues.contains(message) { issues.append(message) }
        }
        return AgentReceipt(
            passed: passed, failed: outcomes.count - passed,
            cancelled: outcomes.count < total || Task.isCancelled, total: total,
            duration: ProcessInfo.processInfo.systemUptime - started,
            p95: p95, statuses: statuses, issues: issues,
            checkCount: outcomes.reduce(0) { $0 + ($1.checkCount ?? 0) },
            failedChecks: outcomes.reduce(0) { $0 + ($1.failedCheckCount ?? 0) })
    }

    private static func explanation(_ row: RunAttempt) -> String {
        if let status = row.status {
            let hint: String
            switch status {
            case 401: hint = "Check the credential and token expiry."
            case 403: hint = "Check permissions and token scope."
            case 429: hint = "Check the server rate limit before retrying."
            case 300...399: hint = "Redirects are disabled. Review the target."
            case 500...599: hint = "Check the service logs."
            default: hint = "Review the expected status and response checks."
            }
            return "HTTP \(status) · " + hint
        }
        if let tls = row.tlsFailure { return tls.message }
        switch row.failureKind {
        case .timeout, .deadline: return "Request timed out."
        case .resourceLimit: return "The response exceeded a resource limit."
        case .transport: return "Connection failed. Check that the service is reachable."
        case .contract: return "Check the request against its API definition."
        case .authentication: return "The request credential was unavailable."
        default: return "The request could not complete. Check the request settings."
        }
    }
}

extension AgentRun {
    private struct Inputs: Sendable {
        let requests: [RequestDraft]
        let environment: Environment
        let secrets: NamedSecretResolver?
        var profiles: [AuthenticationProfile] = []
        var tlsProfiles: [TLSProfile] = []
        var definitions: [APIDefinitionSource] = []

        static func load(_ source: AgentSource, origin: String, limit: Int) throws -> Self {
            switch source {
            case .request(
                let draft, let environment, let profiles, let tlsProfiles, let definitions):
                var context = environment ?? Environment(name: "Run")
                if WorkflowEngine.variables(in: context)["baseUrl"] == nil {
                    context.variables.append(Field(name: "baseUrl", value: origin))
                }
                try WorkflowEngine.validateVariables(WorkflowEngine.variables(in: context))
                return Self(
                    requests: [draft], environment: context, secrets: nil, profiles: profiles,
                    tlsProfiles: tlsProfiles, definitions: definitions)
            case .json(let data, let environment):
                guard data.count <= 8 * 1024 * 1024, (environment?.count ?? 0) <= 4 * 1024 * 1024
                else { throw AgentRunError.limit }
                try WorkspaceFile.checkJSONBounds(data)
                guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                else { throw AgentRunError.invalidInput }
                if object["requests"] != nil {
                    guard environment == nil, object["item"] == nil else {
                        throw AgentRunError.invalidInput
                    }
                    let workspace = try WorkspaceFile.decode(data)
                    guard workspace.requests.count <= limit else { throw AgentRunError.limit }
                    let selected = try workspace.selectedEnvironmentID.map {
                        try EnvironmentResolver.resolve($0, in: workspace.environments)
                    }
                    let file = try NativeFileRun.prepare(
                        workspace: data,
                        overrides: WorkflowEngine.variables(in: selected)["baseUrl"] == nil
                            ? ["baseUrl": origin] : [:])
                    return Self(
                        requests: file.requests, environment: file.environment,
                        secrets: file.secrets,
                        profiles: workspace.authProfiles ?? [],
                        tlsProfiles: workspace.tlsProfiles ?? [],
                        definitions: workspace.apiDefinitions ?? [])
                }
                guard object["item"] != nil else { throw AgentRunError.invalidInput }
                let collection = try PostmanImporter.parse(data, discardUploadPaths: true)
                guard collection.workspace.requests.count <= limit else {
                    throw AgentRunError.limit
                }
                let variables = try environment.map {
                    try PostmanImporter.parse($0, discardUploadPaths: true)
                }
                let contexts =
                    collection.workspace.environments + (variables?.workspace.environments ?? [])
                let hasBase = contexts.contains {
                    WorkflowEngine.variables(in: $0)["baseUrl"] != nil
                }
                let file = try PostmanFileRun.prepare(
                    collection: data, environment: environment,
                    overrides: hasBase ? [:] : ["baseUrl": origin])
                return Self(
                    requests: file.requests, environment: file.environment, secrets: file.secrets)
            }
        }

        func validate(_ draft: RequestDraft, intent: AgentIntent) throws -> URLRequest {
            guard draft.preHook == nil, draft.postHook == nil, (draft.extractions ?? []).isEmpty,
                (draft.foreignScripts ?? []).isEmpty, draft.binaryFile == nil,
                (draft.multipartParts ?? []).isEmpty, draft.bodyMode != .binary,
                draft.bodyMode != .multipart
            else { throw AgentRunError.unsupported }
            try ResponseRules.validate(draft.assertions ?? [], [])
            if let profile = try TLSProfiles.selected(draft.tlsProfileID, from: tlsProfiles),
                profile.mode == .insecure || profile.requiresClientIdentity
                    || profile.identityReference != nil
            {
                throw AgentRunError.unsupported
            }
            let resolved = try AuthenticationProfiles.applying(to: draft, profiles: profiles)
            if resolved.auth != .none && resolved.credential.isEmpty {
                throw AgentRunError.credentials
            }
            let prepared = try RequestEngine.prepare(
                draft, environment: environment, profiles: profiles, secrets: secrets)
            if case .load = intent.kind {
                guard draft.method == .GET || draft.method == .HEAD,
                    ["X-HTTP-Method-Override", "X-Method-Override", "X-HTTP-Method"].allSatisfy({
                        prepared.value(forHTTPHeaderField: $0) == nil
                    })
                else { throw AgentRunError.loadMethod }
            }
            if let contract = try APIContractContext(draft.apiLink, definitions: definitions),
                try !contract.requestChecks(prepared).allSatisfy(\.passed)
            {
                throw AgentRunError.invalidInput
            }
            return prepared
        }

        func hasCredentials(_ request: RequestDraft, prepared: URLRequest) -> Bool {
            func sensitive(_ name: String) -> Bool {
                HTTPEncoding.isSensitiveField(name)
                    || ["auth", "key", "sig", "signature", "x-key"].contains(name.lowercased())
            }
            let supplied =
                request.headers + request.parameters + (request.formFields ?? [])
                + (request.pathParameters ?? []) + environment.variables
            if request.auth != .none || request.authProfileID != nil
                || secrets?.catalog.isEmpty == false
                || supplied.contains(where: {
                    $0.enabled && ($0.isMasked == true || sensitive($0.name))
                })
                || (prepared.allHTTPHeaderFields ?? [:]).keys.contains(where: sensitive)
            {
                return true
            }
            return prepared.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
                .queryItems?.contains(where: { sensitive($0.name) }) ?? false
        }

        func sample(_ input: RequestDraft, budget: ResponseBudget) async throws -> RunAttempt? {
            var config = RunConfiguration()
            config.executionLimit = 1
            config.retentionBytes = 0
            var draft = input
            draft.timeout = min(30, input.timeout)
            let report = try await CollectionRunner.run(
                requests: [draft], environment: environment, configuration: config,
                executor: { request, variables in
                    var result = try await WorkflowEngine.execute(
                        request, variables: variables, budget: budget, profiles: profiles,
                        secrets: secrets, tlsProfiles: tlsProfiles, definitions: definitions,
                        followRedirects: false)
                    result.requireSuccessWhenUnchecked()
                    return result
                })
            return report.outcomes.first
        }
    }
}
