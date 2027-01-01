import Foundation

/// A reviewed login has exactly one producer. The response is never a general
/// variable. Only the declared consumers receive an opaque bearer credential.
struct ReviewedLogin: Sendable {
    private let source: UUID
    private let capture: ResponseExtraction?
    private let consumers: Set<UUID>
    let cookies: Bool
    let cookieName: String?

    var usesBearerCapture: Bool { capture != nil }

    init?(
        requests: [RequestDraft], environment: Environment?, profiles: [AuthenticationProfile],
        cookies: Bool, cookieName: String?
    ) throws {
        if let cookieName {
            guard cookies, cookieName.utf8.count <= 128, HTTPEncoding.isHeaderName(cookieName)
            else {
                throw ReviewedSessionError.session
            }
        }
        let extractions = requests.first?.extractions ?? []
        guard !requests.dropFirst().contains(where: { !($0.extractions ?? []).isEmpty })
        else { throw ReviewedSessionError.unsupported }
        guard cookies || !extractions.isEmpty else { return nil }
        guard let login = requests.first, requests.count > 1 else {
            throw ReviewedSessionError.session
        }
        source = login.id
        self.cookies = cookies
        self.cookieName = cookieName
        capture = extractions.first
        guard let capture else {
            consumers = []
            return
        }
        try ResponseRules.validate([], extractions)
        guard extractions.count == 1, capture.enabled, capture.kind == .json,
            !(try ResponseJSON.pathTokens(capture.selector)).isEmpty,
            !(environment?.variables ?? []).contains(where: { $0.name == capture.variable })
        else { throw ReviewedSessionError.session }
        let reference = "{{" + capture.variable + "}}"
        var ids = Set<UUID>()
        for request in requests.dropFirst() {
            let resolved = try AuthenticationProfiles.applying(to: request, profiles: profiles)
            let auth = request.headers.filter {
                $0.enabled && $0.name.caseInsensitiveCompare("Authorization") == .orderedSame
            }
            if resolved.auth == .bearer, request.authProfileID != nil,
                resolved.credential == reference
            {
                guard auth.isEmpty else { throw ReviewedSessionError.session }
                ids.insert(request.id)
            } else if auth.contains(where: { $0.value == "Bearer " + reference }) {
                guard auth.count == 1, resolved.auth == .none else {
                    throw ReviewedSessionError.session
                }
                ids.insert(request.id)
            }
        }
        guard !ids.isEmpty else { throw ReviewedSessionError.session }
        consumers = ids
    }

    func isLogin(_ id: UUID) -> Bool { id == source }
    func requiresToken(_ id: UUID) -> Bool { consumers.contains(id) }

    /// Remove only the reviewed capture. An ordinary template elsewhere still
    /// fails as unresolved because the token is never added to the environment.
    func applying(to request: RequestDraft, token: String?) throws -> RequestDraft {
        var copy = request
        if request.id == source { copy.extractions = nil }
        guard requiresToken(request.id) else { return copy }
        guard let token else { throw AuthenticationError.missingSecret }
        if let capture { AttemptTrace.current?.read(capture.variable) }
        copy.headers.removeAll {
            $0.enabled && $0.name.caseInsensitiveCompare("Authorization") == .orderedSame
        }
        copy.authProfileID = nil
        copy.inheritsCollectionAuth = false
        copy.auth = .bearer
        copy.credential = token
        return copy
    }

    /// No parsing or verification of JWT claims. Accept only a nonempty JSON
    /// string representable as one Bearer credential, never a nested template.
    func token(from exchange: Exchange) throws -> String? {
        guard let capture else { return nil }
        guard exchange.bodyWasTruncated != true,
            case .string(let bytes) = try ResponseJSON.value(exchange.body, path: capture.selector),
            (1...65528).contains(bytes.count)
        else { throw AuthenticationError.missingSecret }
        let value = bytes.prefix { $0 != 61 }
        guard !value.isEmpty, bytes.dropFirst(value.count).allSatisfy({ $0 == 61 }),
            value.allSatisfy({
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                    || [45, 46, 95, 126, 43, 47].contains($0)
            })
        else { throw AuthenticationError.missingSecret }
        return String(decoding: bytes, as: UTF8.self)
    }
}

/// Owned by one invocation. A later run, even in the same client, starts empty.
actor ReviewedLoginRun {
    private let environmentID: UUID?
    private let policy: ReviewedLogin
    private let jar: CookieJar?
    private var token: String?

    init(_ policy: ReviewedLogin, environmentID: UUID? = nil) {
        self.environmentID = environmentID
        self.policy = policy
        jar = policy.cookies ? CookieJar() : nil
    }

    func execute(
        _ request: RequestDraft, variables: [String: String],
        profiles: [AuthenticationProfile], secrets: NamedSecretResolver?,
        tlsProfiles: [TLSProfile], identities: any TLSIdentityProvider,
        definitions: [APIDefinitionSource]
    ) async throws -> WorkflowStepResult {
        let step = try policy.applying(to: request, token: token)
        var result = try await WorkflowEngine.execute(
            step, variables: variables, environmentID: environmentID, profiles: profiles,
            secrets: secrets,
            tlsProfiles: tlsProfiles, identities: identities, definitions: definitions,
            cookieJar: jar,
            followRedirects: false)
        guard policy.isLogin(request.id) else {
            result.requireReviewedStatus(request)
            return result
        }
        // An expected failure status or an unrelated passing assertion cannot
        // establish a login. No later step is permitted after an unmet prerequisite.
        let accepted = (200...299).contains(result.exchange.status)
        if !accepted || result.exchange.checks.isEmpty {
            result.checkLogin(.http2xx, passed: accepted)
        }
        guard result.passed else {
            AttemptTrace.current?.skipCaptures()
            return result
        }
        if let jar {
            do {
                try jar.requireLoginCookie(named: policy.cookieName)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                result.checkLogin(.sessionCookie, passed: false)
                return result
            }
        }
        do {
            token = try policy.token(from: result.exchange)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            result.checkLogin(.bearerToken, passed: false)
        }
        return result
    }
}

private extension WorkflowStepResult {
    mutating func checkLogin(_ prerequisite: RuleObservation.LoginPrerequisite, passed: Bool) {
        AttemptTrace.current?.check(.loginPrerequisite, passed, loginPrerequisite: prerequisite)
        exchange.checks.append(CheckResult(title: prerequisite.label, passed: passed))
    }
}
