import Foundation
import Synchronization

public enum AgentSource: Sendable {
    case json(Data, environment: Data?)
    case request(
        RequestDraft, environment: Environment?,
        profiles: [AuthenticationProfile] = [], tlsProfiles: [TLSProfile] = [],
        definitions: [APIDefinitionSource] = [])
    case collection(
        requests: [RequestDraft], environment: Environment?,
        profiles: [AuthenticationProfile] = [], tlsProfiles: [TLSProfile] = [],
        definitions: [APIDefinitionSource] = [])

    public enum CollectionScope: Sendable {
        case one(UUID), all
    }

    /// Resolve saved membership in sidebar order before applying draft contents.
    /// Pass the entire result to one collection plan so every step shares the same
    /// preflight, resource budget and single-use approval.
    public static func savedRequests(
        in workspace: Workspace, drafts: [RequestDraft], scope: CollectionScope
    ) throws -> [RequestDraft] {
        let collections: [RequestCollection]
        switch scope {
        case .one(let id):
            guard let group = workspace.collections.first(where: { $0.id == id }) else {
                throw AgentMessageInput.Failure.changed
            }
            collections = [group]
        case .all:
            collections = workspace.collections
        }
        let edits = Dictionary(drafts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var members: [UUID: [Int]] = [:]
        for (index, request) in workspace.requests.enumerated() {
            guard let id = request.collectionID else { continue }
            if case .one(let selected) = scope, id != selected { continue }
            members[id, default: []].append(index)
        }
        var requests: [RequestDraft] = []
        for collection in collections {
            for index in members.removeValue(forKey: collection.id) ?? [] {
                let saved = workspace.requests[index]
                var draft = edits[saved.id] ?? saved
                guard draft.collectionID == collection.id else {
                    throw AgentMessageInput.Failure.changed
                }
                draft.updateInheritedProfile(collection.authProfileID)
                requests.append(draft)
            }
        }
        guard members.isEmpty else { throw AgentMessageInput.Failure.changed }
        return requests
    }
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
    case emptyCollection, invalidAttachment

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
        case .emptyCollection:
            "No requests to run. Add a request to a collection and try again."
        case .invalidInput:
            "Check the request URLs, environment variables and response checks."
        case .invalidAttachment:
            "Check the requests, variables and checks in the attachment. Use a Postman v2 collection with an optional environment or a native Rill workspace on its own."
        case .consumed:
            "This plan has already been used. Prepare and review a new plan."
        }
    }
}

/// A reviewed snapshot. Copies share the same single execution permit.
public struct AgentRun: Sendable {
    /// A common server or a count for mixed destinations. Review stepOrigins alongside steps.
    public let origin: String
    public let stepOrigins: [String]
    public let steps: [String]
    public let total: Int
    public let usesCredentials: Bool
    public let intent: AgentIntent

    private let targets: [RunServer]
    private let inputs: Inputs
    private final class Permit: Sendable {
        let consumed = Mutex(false)
    }
    private let permit = Permit()

    private struct Destination {
        let origin: String
        let server: RunServer
        let authority: CookieSessionOrigin

        init(_ origin: String?) throws {
            guard let origin else { throw AgentTarget.Failure.missing }
            guard let server = try? RunServer(origin), let url = URL(string: origin),
                let authority = CookieSessionOrigin(url),
                origin.utf8.allSatisfy({ (33...126).contains($0) })
            else { throw AgentRunError.target }
            self.origin = origin.hasSuffix("/") ? String(origin.dropLast()) : origin
            self.server = server
            self.authority = authority
        }
    }

    /// Saved collections retain each member's server unless the user explicitly
    /// supplies an override. File imports and individual runs require an origin.
    public static func prepare(source: AgentSource, origin: String? = nil, intent: AgentIntent)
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
        let override = try origin.map { try Destination($0) }
        do {
            return try OAuthAuthorization.$current.withValue(nil) {
                let inputs = try RunServer.$current.withValue(override?.server) {
                    try Inputs.load(source, origin: override?.origin, limit: 500 / intent.count)
                }
                guard !inputs.requests.isEmpty, inputs.requests.count <= 500 / intent.count
                else {
                    throw AgentRunError.limit
                }
                var steps = [String]()
                var destinations = [Destination]()
                var sensitive = false
                var remaining = 64 * 1024 * 1024 / intent.count
                for draft in inputs.requests {
                    try Task.checkCancellation()
                    let destination =
                        try override
                        ?? Destination(
                            AgentMessageInput.currentOrigin(draft, environment: inputs.environment))
                    let request = try RunServer.$current.withValue(destination.server) {
                        try inputs.validate(draft, intent: intent)
                    }
                    guard let url = request.url, CookieSessionOrigin(url) == destination.authority
                    else { throw AgentRunError.target }
                    remaining -= (request.httpBody?.count ?? 0) + url.absoluteString.utf8.count
                    for (key, value) in request.allHTTPHeaderFields ?? [:] {
                        remaining -= key.utf8.count + value.utf8.count
                    }
                    guard remaining >= 0 else { throw AgentRunError.limit }
                    if inputs.hasCredentials(draft, prepared: request) {
                        sensitive = true
                        guard
                            destination.authority.scheme == "https"
                                || ["localhost", "127.0.0.1", "::1", "[::1]"].contains(
                                    destination.authority.host)
                        else { throw AgentRunError.insecure }
                    }
                    destinations.append(destination)
                    steps.append(Self.label(draft))
                }
                let origins = destinations.map(\.origin)
                let count = Set(origins).count
                return AgentRun(
                    origin: count == 1 ? origins[0] : "\(count) servers", stepOrigins: origins,
                    steps: steps, total: steps.count * intent.count,
                    usesCredentials: sensitive, intent: intent, targets: destinations.map(\.server),
                    inputs: inputs)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let failure as AgentTarget.Failure {
            throw failure
        } catch let failure as AgentRunError {
            throw failure
        } catch is RunServer.Failure {
            throw AgentRunError.target
        } catch is AuthenticationError {
            throw AgentRunError.credentials
        } catch is TLSError, is NativeFileRunError {
            throw AgentRunError.unsupported
        } catch {
            if case .json = source { throw AgentRunError.invalidAttachment }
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
            try await withThrowingTaskGroup(of: RunAttempt?.self) { group in
                var next = 0
                while next < total || !group.isEmpty {
                    while !Task.isCancelled && next < total
                        && next - outcomes.count < intent.concurrency
                    {
                        let index = next % inputs.requests.count
                        group.addTask {
                            // Scope the reviewed destination to this step, including concurrent runs.
                            try await RunServer.$current.withValue(targets[index]) {
                                try await inputs.sample(inputs.requests[index], budget: budget)
                            }
                        }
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

        private static func workbench(
            _ requests: [RequestDraft], environment: Environment?, origin: String?,
            profiles: [AuthenticationProfile], tlsProfiles: [TLSProfile],
            definitions: [APIDefinitionSource]
        ) throws -> Self {
            var context = environment ?? Environment(name: "Run")
            if let origin, WorkflowEngine.variables(in: context)["baseUrl"] == nil {
                context.variables.append(Field(name: "baseUrl", value: origin))
            }
            try WorkflowEngine.validateVariables(WorkflowEngine.variables(in: context))
            return Self(
                requests: requests, environment: context, secrets: nil, profiles: profiles,
                tlsProfiles: tlsProfiles, definitions: definitions)
        }

        static func load(_ source: AgentSource, origin: String?, limit: Int) throws -> Self {
            switch source {
            case .request(
                let draft, let environment, let profiles, let tlsProfiles, let definitions):
                guard let origin else { throw AgentTarget.Failure.missing }
                return try workbench(
                    [draft], environment: environment, origin: origin,
                    profiles: profiles, tlsProfiles: tlsProfiles, definitions: definitions)
            case .collection(
                let requests, let environment, let profiles, let tlsProfiles, let definitions):
                guard !requests.isEmpty else { throw AgentRunError.emptyCollection }
                guard requests.count <= limit else { throw AgentRunError.limit }
                return try workbench(
                    requests, environment: environment, origin: origin,
                    profiles: profiles, tlsProfiles: tlsProfiles, definitions: definitions)
            case .json(let data, let environment):
                guard let origin else { throw AgentTarget.Failure.missing }
                guard data.count <= 8 * 1024 * 1024, (environment?.count ?? 0) <= 4 * 1024 * 1024
                else { throw AgentRunError.limit }
                try WorkspaceFile.checkJSONBounds(data)
                guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                else { throw AgentRunError.invalidAttachment }
                if object["requests"] != nil {
                    guard environment == nil, object["item"] == nil else {
                        throw AgentRunError.invalidAttachment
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
                guard object["item"] != nil else { throw AgentRunError.invalidAttachment }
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
