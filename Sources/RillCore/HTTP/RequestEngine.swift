import Foundation
import Synchronization

public enum RillError: LocalizedError {
    case unsupportedBodyMethod, invalidAPIKey, invalidURL, missingVariable(String), invalidHeader(
        String), responseTooLarge, invalidWorkspace, invalidLimits, invalidTimeout, duplicateHeader
    public var errorDescription: String? {
        switch self {
        case .unsupportedBodyMethod:
            "Downloads require GET."
        case .invalidAPIKey: "Enter a nonempty API-key name."
        case .invalidLimits: "Response download limits must be between 1 byte and 256 MiB."
        case .invalidTimeout: "Request timeout must be between 1 and 300 seconds."
        case .duplicateHeader:
            "This header must occur only once. Check authentication, transport and content fields."
        case .invalidURL: "Enter a valid http:// or https:// URL."
        case .missingVariable(let name):
            "No value found for {{\(name)}} in the selected environment."
        case .invalidHeader(let name):
            "Invalid header: \(name). Header names must be HTTP tokens and values cannot contain line breaks."
        case .responseTooLarge: "Response exceeded the configured download limit."
        case .invalidWorkspace: "This file is not a supported Rill workspace."
        }
    }
}
public struct ResponseBudget: Sendable {
    public let downloadBytes: Int
    public let previewBytes: Int
    public static let standard = ResponseBudget(uncheckedBytes: ResourceLimits.responseBytes)
    private init(uncheckedBytes: Int) {
        downloadBytes = uncheckedBytes
        previewBytes = ResourceLimits.previewBytes
    }
    public init(downloadBytes: Int, previewBytes: Int = ResourceLimits.previewBytes) throws {
        guard (1...(256 * 1024 * 1024)).contains(downloadBytes),
            (128...(8 * 1024 * 1024)).contains(previewBytes)
        else { throw RillError.invalidLimits }
        self.downloadBytes = downloadBytes
        self.previewBytes = previewBytes
    }
}

enum HTTPClientConfiguration {
    static func make() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        return configuration
    }
}

final class FileRunHTTPConnections: Sendable {
    @TaskLocal static var current: FileRunHTTPConnections?
    private typealias Entry = (host: String, port: Int, session: URLSession)
    private struct Pool: Sendable {
        var recent: [Entry] = []
        var closed = false
    }
    private let sessions = Mutex(Pool())

    static func withSession<T: Sendable>(_ operation: @Sendable () async throws -> T) async rethrows
        -> T
    {
        let connections = FileRunHTTPConnections()
        defer { connections.close() }
        return try await $current.withValue(connections) { try await operation() }
    }

    func session(for url: URL) -> URLSession? {
        guard url.scheme == "http", let host = url.host?.lowercased() else { return nil }
        let port = url.port ?? 80
        let (session, retired) = sessions.withLock { pool -> (URLSession?, URLSession?) in
            // A delayed task may have inherited the TaskLocal before teardown.
            guard !pool.closed else { return (nil, nil) }
            if let index = pool.recent.firstIndex(where: { $0.host == host && $0.port == port }) {
                let match = pool.recent.remove(at: index)
                pool.recent.append(match)
                return (match.session, nil)
            }
            let retired = pool.recent.count == 4 ? pool.recent.removeFirst().session : nil
            let session = URLSession(configuration: HTTPClientConfiguration.make())
            pool.recent.append((host, port, session))
            return (session, retired)
        }
        retired?.finishTasksAndInvalidate()
        return session
    }

    private func close() {
        let retired = sessions.withLock { pool in
            pool.closed = true
            let recent = pool.recent
            pool.recent = []
            return recent
        }
        for origin in retired { origin.session.invalidateAndCancel() }
    }
}

enum RequestHeaderAction: String, Sendable { case add, upsert, remove }

struct RequestHeaderEdit: Sendable {
    let action: RequestHeaderAction
    let name: String
    let value: String
}

private extension PreparedRequestSummary {
    mutating func maskPathParameters(of draft: RequestDraft) {
        guard
            draft.pathParameters?.contains(where: { $0.enabled }) == true
                || draft.url.contains("{{secret:")
        else { return }
        guard var parts = URLComponents(string: url) else {
            url = "Unavailable"
            return
        }
        parts.path = "/[redacted]"
        url = parts.url?.absoluteString ?? "Unavailable"
    }
}

public enum RequestEngine {
    /// An interactive send can require consent after expansion, before transport dispatch.
    public typealias InsecureTLSApproval =
        @Sendable (
            _ profileName: String, _ displayOrigin: String
        ) async -> Bool

    public static func resolve(_ text: String, variables: [String: String]) throws -> String {
        try VariableExpansion.resolve(text, values: variables)
    }

    public static func prepare(
        _ input: RequestDraft, environment: Environment?, profiles: [AuthenticationProfile] = [],
        secrets: NamedSecretResolver? = nil
    ) throws -> URLRequest {
        try prepare(input, environment: environment, profiles: profiles) { name in
            guard let secrets else { throw AuthenticationError.missingSecret }
            return try secrets.resolve(name)
        }
    }

    /// A read-only snapshot. The live editor must never read upload files or Keychain.
    public static func preview(
        _ input: RequestDraft, environment: Environment?,
        profiles: [AuthenticationProfile] = []
    ) throws -> RequestPreview {
        try readOnlyPreview(input, environment: environment, profiles: profiles).snapshot
    }

    static func readOnlyPreview(
        _ input: RequestDraft, environment: Environment?, profiles: [AuthenticationProfile]
    ) throws -> (
        snapshot: RequestPreview, prepared: URLRequest, outcome: HookOutcome,
        apiKey: APIKeyLocation?
    ) {
        let outcome = try RequestPreparation.prepare(
            input, variables: VariableExpansion.previewValues(environment))
        var draft = outcome.request
        let upload =
            draft.graphql == nil && (draft.bodyMode == .binary || draft.bodyMode == .multipart)
        if upload { draft.bodyMode = RequestBodyMode.none }
        var deferred = false
        let prepared = try prepare(
            draft,
            environment: RequestPreparation.environment(outcome.variables, id: environment?.id),
            profiles: profiles
        ) { name in
            try NamedSecretResolver.validateName(name)
            deferred = true
            return "rill-redacted.invalid"
        }
        var summary = PreparedRequestSummary(prepared)
        summary.maskPathParameters(of: draft)
        // A custom API key may itself be named like an ordinarily visible header.
        let auth = try AuthenticationProfiles.applying(to: draft, profiles: profiles)
        let apiKey: APIKeyLocation? = auth.auth == .apiKey ? (auth.apiKeyLocation ?? .header) : nil
        let supplied = Set(draft.headers.filter(\.enabled).map { $0.name.lowercased() })
        let dynamic = supplied.contains { $0.contains("{{") }
        for i in summary.headers.indices
        where apiKey != nil || dynamic || supplied.contains(summary.headers[i].name.lowercased()) {
            summary.headers[i].value = "[redacted]"
        }
        let snapshot = RequestPreview(
            summary: summary, deferredSecrets: deferred, deferredUpload: upload)
        return (snapshot, prepared, outcome, apiKey)
    }

    // Validate concrete inputs without asking any credential provider for a value.
    // A placeholder can change URL/header validity, so such a step remains deferred.
    public static func prepareForPlanning(
        _ input: RequestDraft, environment: Environment?, profiles: [AuthenticationProfile] = []
    ) throws -> Bool {
        var deferred = false
        do {
            _ = try prepare(input, environment: environment, profiles: profiles) { name in
                try NamedSecretResolver.validateName(name)
                deferred = true
                return "rill-redacted.invalid"
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as RunServer.Failure { throw error } catch let error as RillError {
            if case .missingVariable = error { throw error }
            guard deferred else { throw error }
        } catch AuthenticationError.invalidName {
            throw AuthenticationError.invalidName
        } catch let failure as OAuthAuthorization.Failure {
            throw failure
        } catch  where deferred {
            return true
        }
        return deferred || OAuthAuthorization.current != nil
    }

    static func prepare(
        _ input: RequestDraft, environment: Environment?, profiles: [AuthenticationProfile],
        headerEdits: [RequestHeaderEdit] = [], includeImplicitHeaders: Bool = true,
        review: ReviewedInput.Policy? = nil,
        resolveSecret: @escaping (String) throws -> String
    ) throws -> URLRequest {
        try input.importedAccess?.check(
            URL(string: input.url), collection: input.collectionID, environment: environment?.id)
        let draft = try AuthenticationProfiles.applying(to: input, profiles: profiles)
        let variables =
            environment?.variables.filter { $0.enabled && !$0.name.isEmpty }.reduce(
                into: [String: String]()
            ) { $0[$1.name] = $1.value } ?? [:]
        var expandedBytes = 0
        func expand(_ value: String) throws -> String {
            let result = try VariableExpansion.resolve(
                value, values: variables,
                secretLookup: resolveSecret)
            expandedBytes += result.utf8.count
            guard expandedBytes <= ResourceLimits.workspaceBytes else {
                throw EditingError.expansionLimit
            }
            return result
        }
        // Include hydrated Postman steps and the final dispatch of every reviewed CLI/MCP run.
        let policy = ReviewedTraffic.current == nil ? review : .headless
        func credential() throws -> String {
            let value = try expand(draft.credential)
            if policy != nil { try ReviewedInput.credentials(value) }
            return value
        }
        let address = try RequestPathParameters.resolve(draft, expand: expand).trimmingCharacters(
            in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: address),
            ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
            components.host?.isEmpty == false, components.user == nil, components.password == nil
        else { throw RillError.invalidURL }
        if let access = input.importedAccess {
            var destination = components
            try RunServer.current?.apply(to: &destination)
            try access.check(
                destination.url, collection: input.collectionID, environment: environment?.id)
        }
        // Preserve the caller's existing percent-encoded query byte-for-byte.
        // New fields encode literal plus, spaces, Unicode and delimiters independently.
        var query = components.percentEncodedQuery
        func appendQuery(_ name: String, _ value: String) {
            let pair = HTTPEncoding.component(name) + "=" + HTTPEncoding.component(value)
            query = query.map { $0.isEmpty ? pair : $0 + "&" + pair } ?? pair
        }
        let keyName =
            draft.auth == .apiKey
            ? try expand(draft.apiKeyName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        if draft.auth == .apiKey && keyName.isEmpty { throw RillError.invalidAPIKey }
        let keyInQuery = draft.auth == .apiKey && draft.apiKeyLocation == .query
        if keyInQuery {
            query = HTTPEncoding.removingQuery(keyName, from: query)
        }
        for field in draft.parameters where field.enabled && !field.name.isEmpty {
            let name = try expand(field.name)
            let value = try expand(field.value)
            if !keyInQuery || name != keyName { appendQuery(name, value) }
        }
        if keyInQuery { appendQuery(keyName, try credential()) }
        components.percentEncodedQuery = query
        components.fragment = nil
        try RunServer.current?.apply(to: &components)
        guard let url = components.url else { throw RillError.invalidURL }
        guard draft.timeout.isFinite, (1...300).contains(draft.timeout) else {
            throw RillError.invalidTimeout
        }
        try input.importedAccess?.check(
            url, collection: input.collectionID, environment: environment?.id)
        var request = URLRequest(url: url)
        request.httpMethod = draft.method.rawValue
        request.timeoutInterval = draft.timeout
        if includeImplicitHeaders { addImplicitHeaders(to: &request) }
        var headerNames = Set<String>()
        for field in draft.headers where field.enabled && !field.name.isEmpty {
            let name = try expand(field.name)
            let value = try expand(field.value)
            guard HTTPEncoding.isHeaderName(name), !hasInvalidHeaderValue(value) else {
                throw RillError.invalidHeader(name)
            }
            let key = name.lowercased()
            if headerNames.insert(key).inserted {
                request.setValue(value, forHTTPHeaderField: name)
            } else {
                // Combine in entry order. Never combine framing, singleton or credential fields.
                guard HTTPEncoding.canCombine(key), !(key == keyName.lowercased() && !keyInQuery),
                    let first = request.value(forHTTPHeaderField: name),
                    !first.isEmpty, !value.isEmpty, first.utf8.count + value.utf8.count <= 65534
                else { throw RillError.duplicateHeader }
                request.setValue(first + ", " + value, forHTTPHeaderField: name)
            }
        }
        for edit in headerEdits {
            let key = edit.name.lowercased()
            let ownsAuthorization = draft.auth == .bearer || draft.auth == .basic
            let ownsContentType =
                draft.graphql != nil || draft.bodyMode == .form
                || draft.bodyMode == .multipart
            guard !(ownsAuthorization && key == "authorization"),
                !(draft.auth == .apiKey && !keyInQuery && key == keyName.lowercased()),
                !(ownsContentType && key == "content-type"),
                !hasInvalidHeaderValue(edit.value)
            else { throw WorkflowError.invalidConfiguration }
            switch edit.action {
            case .add:
                guard headerNames.insert(key).inserted else { throw RillError.duplicateHeader }
                request.setValue(edit.value, forHTTPHeaderField: edit.name)
            case .upsert:
                headerNames.insert(key)
                request.setValue(edit.value, forHTTPHeaderField: edit.name)
            case .remove:
                if headerNames.remove(key) != nil {
                    request.setValue(nil, forHTTPHeaderField: edit.name)
                }
            }
        }
        let body: Data?
        if let graphql = draft.graphql {
            guard draft.method == .POST else { throw GraphQLError.invalidInput }
            let encoded = try Data(
                ResponseJSON.encoded(GraphQL.payload(graphql, resolve: expand)).utf8)
            guard encoded.count <= 4 * 1024 * 1024 else { throw WorkflowError.limit }
            body = encoded
        } else {
            switch draft.bodyMode {
            case .none?: body = nil
            case .form?:
                guard
                    !(draft.formFields ?? []).contains(where: {
                        $0.enabled && $0.fileTextName != nil
                    })
                else {
                    throw UploadError.unavailable
                }
                let fields = try (draft.formFields ?? []).filter { $0.enabled && !$0.name.isEmpty }
                    .map {
                        HTTPEncoding.formComponent(try expand($0.name)) + "="
                            + HTTPEncoding.formComponent(try expand($0.value))
                    }
                body = Data(fields.joined(separator: "&").utf8)
            case .multipart?, .binary?: throw UploadError.requiresFreeze
            case .text?: body = Data(try expand(draft.body).utf8)
            case nil: body = draft.body.isEmpty ? nil : Data(try expand(draft.body).utf8)
            }
        }
        if let body {
            request.httpBody = body
            let type =
                draft.graphql != nil
                ? "application/json"
                : draft.bodyMode == .form
                    ? "application/x-www-form-urlencoded" : try expand(draft.contentType)
            guard !hasInvalidHeaderValue(type) else {
                throw RillError.invalidHeader("Content-Type")
            }
            if draft.bodyMode == .form || draft.graphql != nil {
                // A structured encoder owns its wire content type.
                request.setValue(type, forHTTPHeaderField: "Content-Type")
            } else if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue(type, forHTTPHeaderField: "Content-Type")
            }
        }
        switch draft.auth {
        case .none: break
        case .bearer:
            let token = try credential()
            guard !hasInvalidHeaderValue(token) else {
                throw RillError.invalidHeader("Authorization")
            }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        case .apiKey:
            if !keyInQuery {
                let value = try credential()
                guard HTTPEncoding.isHeaderName(keyName), !hasInvalidHeaderValue(value)
                else { throw RillError.invalidHeader(keyName) }
                request.setValue(value, forHTTPHeaderField: keyName)
            }
        case .basic:
            let token = try "\(expand(draft.username)):\(credential())".data(
                using: .utf8)!.base64EncodedString()
            request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        if RunServer.current != nil || input.importedAccess != nil,
            request.value(forHTTPHeaderField: "Host") != nil
        {
            throw RunServer.Failure.conflictingHost
        }
        try OAuthAuthorization.current?.validate(request, auth: draft.auth)
        if let policy { try ReviewedInput.validate(request, policy: policy) }
        return request
    }
    public static func freeze(
        _ input: RequestDraft, environment: Environment?, profiles: [AuthenticationProfile] = [],
        secrets: NamedSecretResolver? = nil
    ) throws -> PreparedHTTPRequest {
        try freeze(
            input, environment: environment, profiles: profiles, secrets: secrets, headerEdits: [])
    }

    private static func freeze(
        _ input: RequestDraft, environment: Environment?, profiles: [AuthenticationProfile],
        secrets: NamedSecretResolver?, headerEdits: [RequestHeaderEdit],
        includeImplicitHeaders: Bool = true
    ) throws -> PreparedHTTPRequest {
        let draft = try AuthenticationProfiles.applying(to: input, profiles: profiles)
        func prepareHeaders(_ request: RequestDraft) throws -> URLRequest {
            try prepare(
                request, environment: environment, profiles: [], headerEdits: headerEdits,
                includeImplicitHeaders: includeImplicitHeaders
            ) {
                name in
                guard let secrets else { throw AuthenticationError.missingSecret }
                return try secrets.resolve(name)
            }
        }
        guard draft.graphql == nil && (draft.bodyMode == .multipart || draft.bodyMode == .binary)
        else { return PreparedHTTPRequest(request: try prepareHeaders(draft)) }
        guard
            draft.bodyMode != .multipart
                || !headerEdits.contains(where: { $0.name.lowercased() == "content-type" })
        else { throw WorkflowError.invalidConfiguration }
        var headersOnly = draft
        headersOnly.bodyMode = RequestBodyMode.none
        var request = try prepareHeaders(headersOnly)
        let upload = try UploadBody.create(draft, environment: environment, secrets: secrets)
        request.httpBodyStream = InputStream(url: upload.url)
        request.setValue(String(upload.count), forHTTPHeaderField: "Content-Length")
        if draft.bodyMode == .multipart || request.value(forHTTPHeaderField: "Content-Type") == nil
        {
            request.setValue(upload.contentType, forHTTPHeaderField: "Content-Type")
        }
        return PreparedHTTPRequest(request: request, temporaryBody: upload.url)
    }
    private static func addImplicitHeaders(to request: inout URLRequest) {
        if request.value(forHTTPHeaderField: "Accept") == nil {
            request.setValue("application/json, */*;q=0.5", forHTTPHeaderField: "Accept")
        }
        if request.value(forHTTPHeaderField: "User-Agent") == nil {
            request.setValue("Rill/" + RillVersion.number, forHTTPHeaderField: "User-Agent")
        }
    }

    private static func hasInvalidHeaderValue(_ value: String) -> Bool {
        value.unicodeScalars.contains { ($0.value < 32 && $0.value != 9) || $0.value == 127 }
    }
    /// With `headersOnly`, return after the response headers and skip body and response checks.
    public static func execute(
        _ draft: RequestDraft, environment: Environment?, budget: ResponseBudget = .standard,
        profiles: [AuthenticationProfile] = [], secrets: NamedSecretResolver? = nil,
        tlsProfiles: [TLSProfile] = [], identities: any TLSIdentityProvider = SystemTLSIdentities(),
        definitions: [APIDefinitionSource] = [], followRedirects: Bool = true,
        fileTLS: FileTLSConfiguration? = nil, cookieJar: CookieJar? = nil,
        headersOnly: Bool = false,
        transport: AdHocHTTPTransport = .init()
    ) async throws -> Exchange {
        try await execute(
            draft, environment: environment, budget: budget, profiles: profiles, secrets: secrets,
            tlsProfiles: tlsProfiles, identities: identities, definitions: definitions,
            followRedirects: followRedirects, fileTLS: fileTLS, cookieJar: cookieJar,
            headerEdits: [], headersOnly: headersOnly, transport: transport)
    }

    public static func download(
        _ draft: RequestDraft, environment: Environment?, to destination: URL,
        overwrite: Bool = false, profiles: [AuthenticationProfile] = [],
        secrets: NamedSecretResolver? = nil, tlsProfiles: [TLSProfile] = [],
        followRedirects: Bool = true,
        fileTLS: FileTLSConfiguration? = nil, cookieJar: CookieJar? = nil,
        transport: AdHocHTTPTransport = .init(), resumeETag: String? = nil
    ) async throws -> DownloadResult {
        guard draft.method == .GET else { throw RillError.unsupportedBodyMethod }
        try Task.checkCancellation()
        let sink = try ResponseFileSink(
            destination: destination, overwrite: overwrite, resumeETag: resumeETag)
        let exchange = try await execute(
            draft, environment: environment,
            budget: ResponseBudget(downloadBytes: 256 * 1024 * 1024),
            profiles: profiles, secrets: secrets, tlsProfiles: tlsProfiles,
            followRedirects: followRedirects, fileTLS: fileTLS,
            cookieJar: cookieJar,
            headerEdits: [], download: sink, transport: transport)
        if (200...299).contains(exchange.status) { try sink.commit() }
        return DownloadResult(
            status: exchange.status, duration: exchange.duration,
            bodyBytes: exchange.originalBodyBytes ?? 0)
    }

    static func execute(
        _ draft: RequestDraft, environment: Environment?, budget: ResponseBudget = .standard,
        profiles: [AuthenticationProfile] = [], secrets: NamedSecretResolver? = nil,
        tlsProfiles: [TLSProfile] = [], identities: any TLSIdentityProvider = SystemTLSIdentities(),
        definitions: [APIDefinitionSource] = [], followRedirects: Bool = true,
        fileTLS: FileTLSConfiguration? = nil, cookieJar: CookieJar? = nil,
        headerEdits: [RequestHeaderEdit], download: ResponseFileSink? = nil,
        headersOnly: Bool = false, transport: AdHocHTTPTransport = .init(),
        approveInsecureTLS: InsecureTLSApproval? = nil
    ) async throws -> Exchange {
        try Task.checkCancellation()
        let retry = fileTLS?.retryTarget
        if retry != nil,
            draft.tlsProfileID != nil || transport.proxy != nil
                || cookieJar?.hasSessionScope == true
        {
            throw FileTLSError.invalidOptions
        }
        // A one-time exception must neither expose stored cookies nor let an
        // unverified Set-Cookie affect later verified requests.
        let cookieJar = retry == nil ? cookieJar : nil
        try draft.importedAccess?.check(
            URL(string: draft.url), collection: draft.collectionID, environment: environment?.id)
        let selectedProfile = try TLSProfiles.selected(
            draft.tlsProfileID, from: tlsProfiles,
            fileIdentityAvailable: fileTLS?.hasClientIdentity == true)
        var tlsProfile =
            fileTLS?.overridesTrust == true ? fileTLS?.profile : selectedProfile ?? fileTLS?.profile
        // Keep mTLS identity validation ahead of secret expansion and upload staging.
        // Only the interactive insecure profile has to wait for the effective scheme.
        let approval =
            fileTLS == nil && selectedProfile?.mode == .insecure ? approveInsecureTLS : nil
        var savedIdentity =
            fileTLS == nil && approval == nil
            ? try selectedProfile?.identityReference.map { try identities.identity(for: $0) } : nil
        let scopedSession = cookieJar?.hasSessionScope == true
        func freezeRequest() throws -> PreparedHTTPRequest {
            try freeze(
                draft, environment: environment, profiles: profiles, secrets: secrets,
                headerEdits: headerEdits, includeImplicitHeaders: !scopedSession)
        }
        let frozen: PreparedHTTPRequest
        if let trace = AttemptTrace.current {
            frozen = try AttemptTrace.$readingRequest.withValue(true, operation: freezeRequest)
            trace.prepare()
        } else {
            frozen = try freezeRequest()
        }
        defer { frozen.removeTemporaryBody() }
        var request = frozen.request
        try ReviewedTraffic.current?.authorize(request, id: draft.id)
        // Hooks and substitutions can change the destination between attempts.
        try retry?.consume(for: request.url)
        // Review the exact request we're about to send. Do not expand templates a second
        // time after consent, or let an HTTP send carry an unapproved trust override.
        if let approval, let profile = selectedProfile {
            try Task.checkCancellation()
            guard let url = request.url else { throw RillError.invalidURL }
            if url.scheme?.lowercased() == "http" {
                tlsProfile = nil
            } else {
                guard let origin = HTTPSOrigin(url: url)?.displayOrigin else {
                    throw RillError.invalidURL
                }
                guard await approval(profile.name, origin) else {
                    throw CancellationError()
                }
                try Task.checkCancellation()
                savedIdentity = try profile.identityReference.map {
                    try identities.identity(for: $0)
                }
            }
        }
        try download?.configure(&request)
        let fileCredential = fileTLS?.credential(for: request.url)
        if fileTLS != nil, let selectedProfile,
            selectedProfile.requiresClientIdentity || selectedProfile.identityReference != nil,
            fileCredential == nil
        {
            throw FileTLSError.invalidOrigin
        }
        let identity = fileTLS == nil ? savedIdentity : fileCredential?.0
        if let oauth = OAuthAuthorization.current {
            let header = try await oauth.bearer(
                insecure: tlsProfile?.mode == .insecure, persistentSession: scopedSession)
            request.setValue(header, forHTTPHeaderField: "Authorization")
        }
        // A linked contract may require a cookie supplied by an earlier login.
        // Validate the exact outgoing headers after applying the run's private jar.
        let automaticCookies = request.value(forHTTPHeaderField: "Cookie") == nil ? cookieJar : nil
        try cookieJar?.prepare(&request, insecure: tlsProfile?.mode == .insecure)
        if scopedSession { addImplicitHeaders(to: &request) }
        let contract = try APIContractContext(draft.apiLink, definitions: definitions)
        if let contract {
            guard try contract.requestChecks(request).allSatisfy(\.passed) else {
                throw ContractError.requestRejected
            }
        }
        let delegate = HTTPTransportDelegate(
            prepared: frozen, profile: tlsProfile, identity: identity,
            retryTarget: retry,
            certificates: fileCredential?.1,
            identityPersistence: fileTLS == nil && ReviewedTraffic.current == nil
                ? .forSession : .none,
            followRedirects: followRedirects && ReviewedTraffic.current == nil,
            transport: transport,
            automaticCookies: automaticCookies)
        // CFNetwork may resend a bodyless GET/HEAD if the peer closes before
        // replying. Keep reviewed reads within the approved dispatch budget
        // using the same single-write path that preserves GET/HEAD bodies.
        if (draft.method == .GET || draft.method == .HEAD),
            ReviewedTraffic.current != nil || request.httpBody != nil || frozen.temporaryBody != nil
        {
            let start = ProcessInfo.processInfo.systemUptime
            try HTTPDispatch.begin(draft.id)
            let received = try await PayloadReadTransport.run(
                request, delegate: delegate, jar: automaticCookies,
                budget: budget, headersOnly: headersOnly, download: download)
            let http = received.http
            AttemptTrace.current?.reply(http.statusCode)
            if headersOnly || download != nil || transport.stream != nil {
                return Exchange(
                    requestID: draft.id, requestName: draft.name, method: draft.method,
                    url: http.url?.absoluteString ?? "", status: http.statusCode,
                    duration: ProcessInfo.processInfo.systemUptime - start,
                    headers: headersOnly ? received.headers : [], body: Data(), checks: [],
                    originalBodyBytes: received.count)
            }
            return completed(
                draft, request: request, http: http, headers: received.headers,
                data: received.body, start: start, headersElapsed: received.headersAt - start,
                profiles: profiles, contract: contract, tlsProfile: tlsProfile, budget: budget)
        }
        // Keep challenge state and body replay isolated on the original path. For plain,
        // bodyless HTTP reads, the task delegate still enforces the same redirect policy.
        let pooled: URLSession?
        if let url = request.url, url.scheme == "http", url.user == nil, url.password == nil,
            draft.method == .GET || draft.method == .HEAD, fileTLS == nil, tlsProfile == nil,
            transport.proxy == nil, transport.stream == nil, !transport.directLoopback,
            cookieJar == nil, request.value(forHTTPHeaderField: "Authorization") == nil,
            request.value(forHTTPHeaderField: "Proxy-Authorization") == nil,
            request.value(forHTTPHeaderField: "Cookie") == nil
        {
            pooled = FileRunHTTPConnections.current?.session(for: url)
        } else {
            pooled = nil
        }
        let session: URLSession
        if let pooled {
            session = pooled
        } else {
            let configuration = HTTPClientConfiguration.make()
            cookieJar?.configure(configuration)
            if transport.directLoopback {
                guard request.url?.host == "127.0.0.1", !followRedirects, transport.proxy == nil
                else { throw RillError.invalidURL }
                configuration.connectionProxyDictionary = [:]
            }
            if let proxy = transport.proxy { configuration.proxyConfigurations = [proxy] }
            session = URLSession(
                configuration: configuration, delegate: delegate, delegateQueue: nil)
        }
        defer { if pooled == nil { session.invalidateAndCancel() } }
        func transportFailure(_ error: Error) throws -> Never {
            if Task.isCancelled { throw CancellationError() }
            if let rejection = delegate.tlsRejection { throw rejection }
            throw error
        }
        let start = ProcessInfo.processInfo.systemUptime
        try HTTPDispatch.begin(draft.id)
        if let stream = delegate.stream {
            do {
                let (http, count) = try await stream.receive(in: session, request: request)
                AttemptTrace.current?.reply(http.statusCode)
                return Exchange(
                    requestID: draft.id, requestName: draft.name, method: draft.method,
                    url: http.url?.absoluteString ?? "", status: http.statusCode,
                    duration: ProcessInfo.processInfo.systemUptime - start,
                    headers: [], body: Data(), checks: [], originalBodyBytes: count)
            } catch { try transportFailure(error) }
        }
        let received: (URLSession.AsyncBytes, URLResponse)
        do {
            received = try await session.bytes(
                for: request, delegate: pooled == nil ? nil : delegate)
        } catch {
            try transportFailure(error)
        }
        let (bytes, response) = received
        guard let http = response as? HTTPURLResponse else { throw RillError.invalidURL }
        cookieJar?.observeLocalCookies(http)
        AttemptTrace.current?.reply(http.statusCode)
        let headersElapsed = ProcessInfo.processInfo.systemUptime - start
        let maximum = budget.downloadBytes
        if let download {
            var count = 0
            if (200...299).contains(http.statusCode) {
                guard response.expectedContentLength <= Int64(maximum) else {
                    throw RillError.responseTooLarge
                }
                let prefix = try download.prepareResponse(http, limit: maximum)
                do { count = try await download.stream(bytes, limit: maximum - prefix) } catch {
                    try transportFailure(error)
                }
                let encoding = http.value(forHTTPHeaderField: "Content-Encoding")?.lowercased()
                if (encoding == nil || encoding == "identity"),
                    response.expectedContentLength >= 0,
                    Int64(count) != response.expectedContentLength
                {
                    throw URLError(.networkConnectionLost)
                }
                try download.validateCompletion(received: count)
                count += prefix
            }
            return Exchange(
                requestID: draft.id, requestName: draft.name, method: draft.method,
                url: http.url?.absoluteString ?? "", status: http.statusCode,
                duration: ProcessInfo.processInfo.systemUptime - start,
                headers: [], body: Data(), checks: [], originalBodyBytes: count)
        }
        let headers = http.allHeaderFields.map {
            Field(name: String(describing: $0.key), value: String(describing: $0.value))
        }.sorted { $0.name < $1.name }
        if headersOnly {
            bytes.task.cancel()
            try Task.checkCancellation()
            return Exchange(
                requestID: draft.id, requestName: draft.name, method: draft.method,
                url: http.url?.absoluteString ?? "", status: http.statusCode,
                duration: headersElapsed, headers: headers, body: Data(), checks: [])
        }
        if response.expectedContentLength > Int64(maximum) { throw RillError.responseTooLarge }
        var data = Data()
        do {
            for try await byte in bytes {
                if data.count >= maximum { throw RillError.responseTooLarge }
                if data.count % 4096 == 0 { try Task.checkCancellation() }
                data.append(byte)
            }
        } catch { try transportFailure(error) }
        return completed(
            draft, request: request, http: http, headers: headers, data: data,
            start: start, headersElapsed: headersElapsed, profiles: profiles, contract: contract,
            tlsProfile: tlsProfile, budget: budget)
    }

    private static func completed(
        _ draft: RequestDraft, request: URLRequest, http: HTTPURLResponse,
        headers: [Field], data: Data, start: Double, headersElapsed: Double,
        profiles: [AuthenticationProfile],
        contract: APIContractContext?, tlsProfile: TLSProfile?, budget: ResponseBudget
    ) -> Exchange {
        var checks: [CheckResult] = []
        if !draft.expectedStatus.isEmpty {
            let matches = Int(draft.expectedStatus) == http.statusCode
            AttemptTrace.current?.check(.expectedStatus, matches, status: draft.expectedStatus)
            checks.append(
                CheckResult(
                    title: matches
                        ? "Status equals \(draft.expectedStatus)"
                        : "Expected \(draft.expectedStatus), received \(http.statusCode)",
                    passed: matches))
        }
        if !draft.bodyContains.isEmpty {
            let matches = String(data: data, encoding: .utf8)?.contains(draft.bodyContains) == true
            AttemptTrace.current?.check(.bodyContains, matches)
            checks.append(
                CheckResult(title: "Body contains \(draft.bodyContains)", passed: matches))
        }
        checks += ResponseRules.evaluate(
            draft.assertions ?? [],
            response: Exchange(
                requestID: draft.id, requestName: draft.name, method: draft.method,
                url: http.url?.absoluteString ?? "", status: http.statusCode, duration: 0,
                headers: headers, body: data, checks: []))
        if draft.graphql != nil {
            if let result = try? GraphQL.result(data) {
                AttemptTrace.current?.check(.graphQLEnvelope, result.valid)
                AttemptTrace.current?.check(.graphQLErrors, result.errors.isEmpty)
                checks.append(CheckResult(title: "GraphQL response envelope", passed: result.valid))
                checks.append(
                    CheckResult(title: "GraphQL server errors", passed: result.errors.isEmpty))
            } else {
                AttemptTrace.current?.check(.graphQLEnvelope, false)
                checks.append(
                    CheckResult(title: "GraphQL response envelope invalid", passed: false))
            }
        }
        if let contract {
            let contractChecks = contract.responseChecks(
                Exchange(
                    requestID: draft.id, requestName: draft.name, method: draft.method,
                    url: http.url?.absoluteString ?? "", status: http.statusCode, duration: 0,
                    headers: headers, body: data, checks: []),
                trace: AttemptTrace.current)
            checks += contractChecks
        }
        var summary = PreparedRequestSummary(request)
        summary.maskPathParameters(of: draft)
        let effective = try? AuthenticationProfiles.applying(to: draft, profiles: profiles)
        var reportedURL = http.url ?? request.url!
        if effective?.auth == .apiKey && effective?.apiKeyLocation == .query,
            var parts = URLComponents(url: reportedURL, resolvingAgainstBaseURL: false)
        {
            parts.percentEncodedQuery = nil
            if let safe = parts.url { reportedURL = safe }
        }
        if effective?.auth == .apiKey || draft.importedAccess?.extraHeaders.isEmpty == false {
            for index in summary.headers.indices { summary.headers[index].value = "[redacted]" }
        }
        summary.tlsPolicy = tlsProfile?.mode.rawValue ?? TLSMode.system.rawValue
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        return Exchange(
            requestID: draft.id, requestName: draft.name, method: draft.method,
            url: reportedURL.absoluteString, status: http.statusCode,
            duration: elapsed, headers: headers, body: data, checks: checks,
            preparedRequest: summary, previewLimit: budget.previewBytes,
            downloadLimit: budget.downloadBytes,
            events: [
                ExecutionEvent(elapsed: 0, title: "Prepared request; transport started"),
                ExecutionEvent(elapsed: headersElapsed, title: "Response headers received"),
                ExecutionEvent(elapsed: elapsed, title: "Response body complete"),
            ])
    }
}

// URLSession callbacks share immutable request and Security handles. Rejection and
// redirect state each have a lock. Streaming writes stay on the serial delegate queue.
final class HTTPTransportDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let rejectionLock = NSLock()
    private var rejection: URLError?
    var tlsRejection: URLError? { rejectionLock.withLock { rejection } }
    func rejectTLS(_ code: URLError.Code, reason: TLSFailure? = nil) {
        let error = URLError(code, userInfo: reason.map { [NSUnderlyingErrorKey: $0] } ?? [:])
        rejectionLock.withLock { rejection = error }
    }
    let prepared: PreparedHTTPRequest
    let profile: TLSProfile?
    let retryTarget: TLSRetryTarget?
    let identity: SecIdentity?
    let certificates: [SecCertificate]?
    let identityPersistence: URLCredential.Persistence
    let followRedirects: Bool
    private let automaticCookies: CookieJar?
    let transport: AdHocHTTPTransport
    let stream: HTTPResponseStream?
    private let redirectLock = NSLock()
    private var redirectCount = 0
    init(
        prepared: PreparedHTTPRequest, profile: TLSProfile?, identity: SecIdentity?,
        retryTarget: TLSRetryTarget? = nil,
        certificates: [SecCertificate]? = nil,
        identityPersistence: URLCredential.Persistence = .forSession,
        followRedirects: Bool = true, transport: AdHocHTTPTransport = .init(),
        automaticCookies: CookieJar? = nil
    ) {
        self.prepared = prepared
        self.profile = profile
        self.retryTarget = retryTarget
        self.identity = identity
        self.certificates = certificates
        self.identityPersistence = identityPersistence
        self.followRedirects = followRedirects && retryTarget == nil
        self.automaticCookies = automaticCookies
        self.transport = transport
        stream = transport.stream.map(HTTPResponseStream.init)
    }
    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        completionHandler(stream?.received(response) == false ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        stream?.received(data, task: dataTask)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?)
    {
        stream?.complete(error)
    }

    // A request's trust policy belongs to its HTTPS origin. Proxy trust is separate.
    func trustOverride(for space: URLProtectionSpace) -> TLSProfile? {
        guard let profile, profile.mode != .system,
            FileTLSConfiguration.matches(space, url: prepared.request.url)
        else { return nil }
        return profile
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler:
            @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        switch challenge.protectionSpace.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            guard let profile = trustOverride(for: challenge.protectionSpace) else {
                completionHandler(.performDefaultHandling, nil)
                return
            }
            guard let trust = challenge.protectionSpace.serverTrust else {
                rejectTLS(.serverCertificateUntrusted)
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            if profile.mode != .insecure,
                let reason = TLSProfiles.trustFailure(
                    trust, host: challenge.protectionSpace.host, profile: profile)
            {
                rejectTLS(.serverCertificateUntrusted, reason: reason)
                completionHandler(.cancelAuthenticationChallenge, nil)
            } else {
                completionHandler(.useCredential, URLCredential(trust: trust))
            }
        case NSURLAuthenticationMethodClientCertificate:
            guard let identity, challenge.previousFailureCount == 0,
                FileTLSConfiguration.matches(challenge.protectionSpace, url: prepared.request.url)
            else {
                rejectTLS(
                    challenge.previousFailureCount > 0
                        ? .clientCertificateRejected : .clientCertificateRequired)
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            completionHandler(
                .useCredential,
                URLCredential(
                    identity: identity,
                    certificates: certificates?.isEmpty == false ? certificates : nil,
                    persistence: identityPersistence))
        default: completionHandler(.performDefaultHandling, nil)
        }
    }
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        needNewBodyStream completionHandler: @escaping @Sendable (InputStream?) -> Void
    ) {
        completionHandler(prepared.newBodyStream())
    }
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        func origin(_ url: URL?) -> String? {
            guard let url, let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased()
            else { return nil }
            return "\(scheme)://\(host):\(url.port ?? (scheme == "https" ? 443 : 80))"
        }
        let number = redirectLock.withLock {
            redirectCount += 1
            return redirectCount
        }
        let decision: HTTPRedirectHop.Decision
        if !followRedirects {
            decision = .disabled
        } else if origin(request.url) != origin(prepared.request.url) {
            decision = .crossOrigin
        } else if number > (transport.maximumRedirects ?? Int.max) {
            decision = .limit
        } else {
            decision = .followed
        }
        transport.traceRedirect?(
            HTTPRedirectHop(status: response.statusCode, number: number, decision: decision))
        guard decision == .followed else { return completionHandler(nil) }
        automaticCookies?.observeLocalCookies(response)
        var next = request
        automaticCookies?.applyCookies(to: &next)
        completionHandler(next)
    }
}
