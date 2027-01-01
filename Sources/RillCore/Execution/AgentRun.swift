import Foundation
import Synchronization

public enum AgentSource: Sendable {
    case json(Data, environment: Data?, operation: Int? = nil)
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

/// In reviewed order, even when responses complete concurrently. A request may have many
/// samples. No response content, workspace labels or binding values enter this projection.
public struct AgentSample: Sendable {
    public let ordinal: Int
    public let step: Int
    public let requestID: UUID
    public let dispatched: Bool
    public let state: RunState
    public let finding: RunFinding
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
    public internal(set) var dispatched = 0
    public internal(set) var samples: [AgentSample] = []
    public var uncertain: Int { max(0, dispatched - statuses.values.reduce(0, +)) }
}

public enum AgentSessionError: LocalizedError {
    case changed, insecure

    public var errorDescription: String? {
        switch self {
        case .changed:
            "The cookies changed after review. Review the request again before sending."
        case .insecure:
            "Stored cookies require HTTPS or a local loopback server for a chat run."
        }
    }
}

private enum AgentRunError: LocalizedError {
    case limit, target, unsupported, credentials, insecure, loadMethod, invalidInput, consumed
    case emptyCollection, invalidAttachment, missingVariable, readTransport, missingInput, contract

    var errorDescription: String? {
        switch self {
        case .limit:
            "Choose at most \(AgentCapabilityCatalog.reviewedCount.upperBound) requests in total and up to \(AgentCapabilityCatalog.reviewedConcurrency.upperBound) concurrent samples. Use a smaller input if necessary."
        case .target:
            "Enter one HTTP or HTTPS origin without a path, credentials or query. Remove Host and method overrides and keep HTTPS requests on HTTPS."
        case .readTransport:
            "For GET or HEAD with a body, use identity encoding, Connection close and matching Content-Length. Omit Transfer-Encoding and Proxy-Authorization."
        case .unsupported:
            "Use self-contained requests without scripts, hooks, extractions, file uploads, client identities or insecure TLS."
        case .credentials:
            "A credential or profile is missing, empty or expired. Check the selected environment, or use Workbench for Keychain and shell secrets."
        case .missingVariable:
            "A required variable is missing. Check the selected environment before running."
        case .missingInput:
            MissingReviewedInput.guidance
        case .contract:
            ReviewedSessionError.contract.guidance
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
    public var usesCookieJar: Bool { session != nil }
    public let sendsStoredCookies: Bool
    public let intent: AgentIntent

    private let session: CookieJar.Review?
    private let sessionSteps: [Bool]

    private let targets: [RunServer]
    private let inputs: Inputs
    private let permit = AgentExecutionPermit()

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
    public static func prepare(
        source: AgentSource, origin: String? = nil, intent: AgentIntent,
        cookieJar: CookieJar? = nil
    ) async throws -> AgentRun {
        try Task.checkCancellation()
        guard intent.valid else { throw AgentRunError.limit }
        let override = try origin.map { try Destination($0) }
        do {
            return try OAuthAuthorization.$current.withValue(nil) {
                let review = reviewedSession(
                    source, override: override, intent: intent, jar: cookieJar)
                var sessionSteps = [Bool]()
                var sendsStoredCookies = false
                let limit = AgentCapabilityCatalog.reviewedCount.upperBound / intent.count
                let inputs = try RunServer.$current.withValue(override?.server) {
                    try Inputs.load(source, origin: override?.origin, limit: limit)
                }
                guard !inputs.requests.isEmpty, inputs.requests.count <= limit else {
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
                    let secure =
                        destination.authority.scheme == "https"
                        || ["localhost", "127.0.0.1", "::1", "[::1]"].contains(
                            destination.authority.host)
                    if inputs.hasCredentials(draft, prepared: request) {
                        sensitive = true
                        guard secure else { throw AgentRunError.insecure }
                    }
                    sessionSteps.append(secure && review != nil)
                    if let review, request.value(forHTTPHeaderField: "Cookie") == nil {
                        var candidate = request
                        review.jar.applyCookies(to: &candidate)
                        if let header = candidate.value(forHTTPHeaderField: "Cookie") {
                            guard secure else { throw AgentSessionError.insecure }
                            sendsStoredCookies = true
                            remaining -= header.utf8.count
                            guard remaining >= 0 else { throw AgentRunError.limit }
                        }
                    }
                    destinations.append(destination)
                    steps.append(Self.label(draft))
                }
                let origins = destinations.map(\.origin)
                let count = Set(origins).count
                return AgentRun(
                    origin: count == 1 ? origins[0] : "\(count) servers", stepOrigins: origins,
                    steps: steps, total: steps.count * intent.count,
                    usesCredentials: sensitive || sendsStoredCookies,
                    sendsStoredCookies: sendsStoredCookies, intent: intent,
                    session: sessionSteps.contains(true) ? review : nil, sessionSteps: sessionSteps,
                    targets: destinations.map(\.server),
                    inputs: inputs)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let failure as AgentTarget.Failure {
            throw failure
        } catch let failure as AgentSessionError {
            throw failure
        } catch is MissingReviewedInput {
            throw AgentRunError.missingInput
        } catch is ContractError {
            throw AgentRunError.contract
        } catch ReviewedSessionError.credentials {
            throw AgentRunError.credentials
        } catch ReviewedSessionError.readTransport {
            throw AgentRunError.readTransport
        } catch ReviewedSessionError.unsupported {
            throw AgentRunError.target
        } catch RillError.missingVariable {
            throw AgentRunError.missingVariable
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

    private static func reviewedSession(
        _ source: AgentSource, override: Destination?, intent: AgentIntent, jar: CookieJar?
    ) -> CookieJar.Review? {
        guard intent.kind == .run, let jar, !jar.hasSessionScope else { return nil }
        switch source {
        case .json: return nil
        case .collection:
            guard override == nil else { return nil }
        case .request(let draft, let environment, _, _, _):
            // A single request always receives an origin. Verify it against the
            // saved address before any override injects missing variables.
            guard let original = AgentMessageInput.currentOrigin(draft, environment: environment),
                let url = URL(string: original), let saved = CookieSessionOrigin(url),
                saved == override?.authority
            else { return nil }
        }
        return CookieJar.Review(jar)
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
        guard permit.claim() else { throw AgentRunError.consumed }
        guard session?.isCurrent() != false else { throw AgentSessionError.changed }
        let started = ProcessInfo.processInfo.systemUptime
        let budget = try ResponseBudget(
            downloadBytes: min(
                ResourceLimits.responseBytes, 32 * 1024 * 1024 / intent.concurrency))
        let dispatches = Mutex(0)
        let observer = HTTPDispatch.observer
        var ordered = [RunAttempt?](repeating: nil, count: total)
        var stoppedAfterFailure = false
        let cookieSent = Mutex(Set<Int>())
        try await OAuthAuthorization.$current.withValue(nil) {
            try await withThrowingTaskGroup(of: (Int, RunAttempt?).self) { group in
                var next = 0
                var completed = 0
                var stopping = false
                while true {
                    while !stopping && !Task.isCancelled && next < total
                        && next - completed < intent.concurrency
                    {
                        if session?.isCurrent() == false { break }
                        let ordinal = next
                        let index = ordinal % inputs.requests.count
                        guard
                            group.addTaskUnlessCancelled(operation: {
                                guard !Task.isCancelled else { return (ordinal, nil) }
                                do {
                                    let result = try await RunServer.$current.withValue(
                                        targets[index]
                                    ) {
                                        try await HTTPDispatch.$observer.withValue({ id in
                                            dispatches.withLock { $0 += 1 }
                                            observer?(id)
                                        }) {
                                            try await inputs.sample(
                                                inputs.requests[index], budget: budget,
                                                cookieJar: sessionSteps[index] ? session?.jar : nil,
                                                sharedSession: session != nil,
                                                onCookie: {
                                                    cookieSent.withLock { _ = $0.insert(ordinal) }
                                                })
                                        }
                                    }
                                    return (ordinal, result)
                                } catch is CancellationError {
                                    return (ordinal, nil)
                                }
                            })
                        else { break }
                        next += 1
                    }
                    guard let (ordinal, result) = try await group.next() else { break }
                    ordered[ordinal] = result
                    guard let result, result.state == .passed || result.state == .failed else {
                        // Drain already-started children so an earlier cancellation cannot
                        // erase another sample's recorded response or authorize later work.
                        stopping = true
                        group.cancelAll()
                        continue
                    }
                    // A failed prerequisite could leave an earlier account active.
                    // Never guess which member of a shared session is its login.
                    if session != nil, result.state == .failed, next < total {
                        stopping = true
                        stoppedAfterFailure = true
                    }
                    completed += 1
                    await progress(completed, total)
                }
            }
        }
        let outcomes = ordered.compactMap { $0 }.filter {
            $0.state == .passed || $0.state == .failed
        }
        let durations = outcomes.filter { $0.status != nil }.map(\.duration).sorted()
        let p95 = durations.isEmpty ? nil : durations[Int(ceil(Double(durations.count) * 0.95)) - 1]
        let passed = outcomes.filter { $0.state == .passed }.count
        var statuses = [Int: Int]()
        var issues = [String]()
        if session != nil && Task.isCancelled {
            issues.append("The cancelled run did not update Workbench cookies.")
        } else if session?.publish() == false {
            issues.append(
                "The Workbench cookies changed during the run. Its session was left untouched.")
        }
        if stoppedAfterFailure {
            issues.append("Remaining session steps stopped after a failed request or check.")
        }
        var samples = [AgentSample]()
        for (ordinal, result) in ordered.enumerated() {
            guard let row = result else { continue }
            let index = ordinal % inputs.requests.count
            let finding = row.finding
            samples.append(
                AgentSample(
                    ordinal: ordinal + 1, step: index + 1, requestID: row.requestID,
                    dispatched: row.evidence?.dispatched == true, state: row.state, finding: finding
                ))
            if let status = row.status { statuses[status, default: 0] += 1 }
            guard row.state == .failed || finding.code == .outcomeUnknown, issues.count < 20 else {
                continue
            }
            let message =
                "Step \(index + 1) · \(steps[index]) · "
                + Self.explanation(
                    row, finding: finding, method: inputs.requests[index].method,
                    cookieSent: cookieSent.withLock { $0.contains(ordinal) })
            if !issues.contains(message) { issues.append(message) }
        }
        return AgentReceipt(
            passed: passed, failed: outcomes.count - passed,
            cancelled: outcomes.count < total || Task.isCancelled, total: total,
            duration: ProcessInfo.processInfo.systemUptime - started,
            p95: p95, statuses: statuses, issues: issues,
            checkCount: outcomes.reduce(0) { $0 + ($1.checkCount ?? 0) },
            failedChecks: outcomes.reduce(0) { $0 + ($1.failedCheckCount ?? 0) },
            dispatched: dispatches.withLock { $0 }, samples: samples)
    }

    private static func explanation(
        _ row: RunAttempt, finding: RunFinding, method: HTTPMethod, cookieSent: Bool
    ) -> String {
        if let status = row.status {
            let hint: String
            switch status {
            case 401:
                hint =
                    cookieSent
                    ? "A cookie was sent. Check the session, credential and token expiry."
                    : "No cookie was sent. Check credentials and, for a session login, sign in and verify the cookie scope in Cookie Manager."
            case 403: hint = "Check permissions and token scope."
            case 429: hint = "Check the server rate limit before retrying."
            case 300...399: hint = "Redirects are disabled. Review the target."
            case 500...599: hint = "Check the service logs."
            default: hint = "Review the expected status and response checks."
            }
            return finding.summary + " " + hint
        }
        if let tls = row.tlsFailure { return tls.message }
        if finding.code == .outcomeUnknown {
            let duplicate =
                method == .POST
                ? " Another POST could create a duplicate. Look for an existing record or a server receipt first."
                : ""
            let timeout =
                row.failureKind == .timeout || row.failureKind == .deadline
                ? "Request timed out. " : ""
            return timeout + finding.summary + duplicate
        }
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
            case .json(let data, let environment, let operation):
                if let operation {
                    let all = try load(
                        .json(data, environment: environment), origin: origin,
                        limit: AgentCapabilityCatalog.reviewedCount.upperBound)
                    guard all.requests.indices.contains(operation) else {
                        throw AgentRunError.invalidAttachment
                    }
                    return Self(
                        requests: [all.requests[operation]], environment: all.environment,
                        secrets: all.secrets, profiles: all.profiles, tlsProfiles: all.tlsProfiles,
                        definitions: all.definitions)
                }
                guard let origin else { throw AgentTarget.Failure.missing }
                guard data.count <= AgentCapabilityCatalog.discovery.maximumBytes,
                    (environment?.count ?? 0) <= 4 * 1024 * 1024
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
            guard AgentCapabilityCatalog.supportsReview(draft) else {
                throw AgentRunError.unsupported
            }
            try ResponseRules.validate(draft.assertions ?? [], [])
            if let profile = try TLSProfiles.selected(draft.tlsProfileID, from: tlsProfiles),
                profile.mode == .insecure || profile.requiresClientIdentity
                    || profile.identityReference != nil
            {
                throw AgentRunError.unsupported
            }
            let prepared = try ReviewedInput.prepare(
                draft, environment: environment, profiles: profiles, policy: .desktop
            ) { name in
                guard let secrets else { throw AuthenticationError.missingSecret }
                return try secrets.resolve(name)
            }
            if case .load = intent.kind {
                guard draft.method == .GET || draft.method == .HEAD else {
                    throw AgentRunError.loadMethod
                }
            }
            if let contract = try APIContractContext(draft.apiLink, definitions: definitions) {
                let review = APIContractContext.Review(
                    requestID: draft.id, deferredCookies: false, deferredAuthorization: false)
                guard try contract.requestChecks(prepared, review: review).allSatisfy(\.passed)
                else { throw AgentRunError.contract }
            }
            return prepared
        }

        func hasCredentials(_ request: RequestDraft, prepared: URLRequest) -> Bool {
            secrets?.catalog.isEmpty == false
                || ReviewedInput.hasCredentials(
                    request, prepared: prepared, environment: environment)
        }

        func sample(
            _ input: RequestDraft, budget: ResponseBudget, cookieJar: CookieJar?,
            sharedSession: Bool, onCookie: @escaping @Sendable () -> Void
        ) async throws -> RunAttempt? {
            var config = RunConfiguration()
            config.executionLimit = 1
            config.retentionBytes = 0
            var draft = input
            draft.timeout = min(30, input.timeout)
            let report = try await RunEvidence.recording {
                try await CollectionRunner.run(
                    requests: [draft], environment: environment, configuration: config,
                    executor: { request, variables in
                        var result = try await WorkflowEngine.execute(
                            request, variables: variables, environmentID: self.environment.id,
                            budget: budget, profiles: profiles,
                            secrets: secrets, tlsProfiles: tlsProfiles, definitions: definitions,
                            cookieJar: cookieJar, followRedirects: false)
                        if result.exchange.preparedRequest?.headers.contains(where: {
                            $0.name.caseInsensitiveCompare("Cookie") == .orderedSame
                        }) == true {
                            onCookie()
                        }
                        if sharedSession {
                            result.requireReviewedStatus(request)
                        } else {
                            result.requireSuccessWhenUnchecked()
                        }
                        return result
                    })
            }
            return report.outcomes.first
        }
    }
}
