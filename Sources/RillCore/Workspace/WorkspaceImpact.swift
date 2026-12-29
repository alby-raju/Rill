import Foundation

/// Static differences only. No execution, template generators, Keychain, identity lookup,
/// hooks, file access or retained workspace. These are possible consumers, never proof of a read.
public struct WorkspaceImpact: Sendable {
    public enum Finding: String, Encodable, Sendable {
        case added, removed, originChanged, authChanged, inheritedAuthChanged, authOverrideRetained
        case tlsChanged, bindingChanged, overrideRetained, originUnknown, unresolved, runtime, limit

        public var hasGap: Bool {
            switch self {
            case .added, .removed, .originUnknown, .unresolved, .runtime, .limit: true
            default: false
            }
        }
    }

    public struct Row: Identifiable, Sendable {
        public let id: UUID
        public let findings: [Finding]
        /// Optional local display only. Never included in diagnostics or model context.
        public let localOriginChange: String?
        public let historicalReads: [BindingRead.Origin]
    }

    public let inspected: Int
    public let rows: [Row]
    public let omitted: Int
    public var partial: Bool {
        omitted > 0 || rows.contains { $0.findings.contains(where: \.hasGap) }
    }

    public static func compare(
        from before: Workspace, to after: Workspace, scope: Set<UUID>? = nil,
        showOrigins: Bool = false, historical: AttemptEvidence? = nil
    ) async throws -> Self {
        try Task.checkCancellation()
        let old = try Context(before)
        let new = try Context(after)
        let overrides = old.shadowedChanges(comparedTo: new)
        var ids = before.requests.map(\.id)
        ids += after.requests.compactMap { old.requests[$0.id] == nil ? $0.id : nil }
        if let scope {
            ids = ids.filter(scope.contains)
            guard ids.count == scope.count else { throw EditingError.missingItem }
        }
        var rows: [Row] = []
        let count = min(ids.count, 10_000)
        let clock = ContinuousClock()
        var slice = clock.now
        var edges = 0
        for id in ids.prefix(count) {
            try Task.checkCancellation()
            if edges >= 2_000 || clock.now - slice >= .milliseconds(25) {
                await Task.yield()
                slice = clock.now
                edges = 0
            }
            let reads = historical?.requestID == id ? historical?.reads.map(\.origin) ?? [] : []
            guard let previous = old.requests[id], let updated = new.requests[id] else {
                rows.append(
                    Row(
                        id: id, findings: [old.requests[id] == nil ? .added : .removed],
                        localOriginChange: nil, historicalReads: reads))
                continue
            }
            var findings: [Finding] = []
            let previousProfile = previous.authProfileID.flatMap { old.profiles[$0] }
            let updatedProfile = updated.authProfileID.flatMap { new.profiles[$0] }
            if previous.authProfileID != updated.authProfileID || previousProfile != updatedProfile
                || (previous.authProfileID == nil && updated.authProfileID == nil
                    && (previous.auth != updated.auth || previous.username != updated.username
                        || previous.credential != updated.credential
                        || previous.apiKeyName != updated.apiKeyName
                        || previous.apiKeyLocation != updated.apiKeyLocation))
            {
                findings.append(
                    previous.usesCollectionAuth && updated.usesCollectionAuth
                        ? .inheritedAuthChanged : .authChanged)
            } else if previous.collectionID != updated.collectionID && !updated.usesCollectionAuth {
                findings.append(.authOverrideRetained)
            }
            let previousTLS = previous.tlsProfileID.flatMap { old.tls[$0] }
            let updatedTLS = updated.tlsProfileID.flatMap { new.tls[$0] }
            if previous.tlsProfileID != updated.tlsProfileID || previousTLS != updatedTLS {
                findings.append(.tlsChanged)
            }
            var originChange: String?
            do {
                let a = try old.inspect(previous)
                let b = try new.inspect(updated)
                edges += a.used.count + b.used.count + 1
                if let first = a.origin, let second = b.origin {
                    if first != second {
                        findings.append(.originChanged)
                        if showOrigins { originChange = first + " → " + second }
                    }
                } else {
                    findings.append(.originUnknown)
                }
                if a.used.union(b.used).contains(where: {
                    let earlier = old.bindings[$0]
                    let later = new.bindings[$0]
                    guard earlier?.isMasked != true, later?.isMasked != true else { return false }
                    return earlier?.id != later?.id
                        || earlier?.value.utf8.elementsEqual(later?.value.utf8 ?? "".utf8) == false
                }) {
                    findings.append(.bindingChanged)
                }
                if !b.used.isDisjoint(with: overrides) { findings.append(.overrideRetained) }
                if a.runtime || b.runtime { findings.append(.runtime) }
                if a.unresolved || b.unresolved
                    || (previous.tlsProfileID != nil && previousTLS == nil)
                    || (updated.tlsProfileID != nil && updatedTLS == nil)
                {
                    findings.append(.unresolved)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                findings.append(.limit)
            }
            if !findings.isEmpty || !reads.isEmpty {
                rows.append(
                    Row(
                        id: id, findings: findings, localOriginChange: originChange,
                        historicalReads: reads))
            }
        }
        return Self(inspected: count, rows: rows, omitted: ids.count - count)
    }

    private struct Projection {
        var used: Set<String> = []
        var runtime = false
        var unresolved = false
        var origin: String?
    }

    private struct Context {
        let requests: [UUID: RequestDraft]
        let profiles: [UUID: AuthenticationProfile]
        let tls: [UUID: TLSProfile]
        let bindings: [String: Field]
        let values: [String: String]
        let parent: [String: Field]
        let runtimeNames: Set<String>

        init(_ workspace: Workspace) throws {
            requests = Dictionary(
                workspace.requests.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            profiles = Dictionary(
                (workspace.authProfiles ?? []).map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first })
            tls = Dictionary(
                (workspace.tlsProfiles ?? []).map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first })
            guard requests.count == workspace.requests.count,
                profiles.count == (workspace.authProfiles ?? []).count,
                tls.count == (workspace.tlsProfiles ?? []).count
            else { throw WorkspaceError.invalidStructure }
            let sets = workspace.environments
            let environment = try workspace.selectedEnvironmentID.map {
                try EnvironmentResolver.resolve($0, in: sets)
            }
            bindings = Dictionary(
                uniqueKeysWithValues: (environment?.variables ?? []).map { ($0.name, $0) })
            let parentID = sets.first { $0.id == environment?.id }?.parentID
            let inherited = try parentID.map { try EnvironmentResolver.resolve($0, in: sets) }
            parent = Dictionary(
                uniqueKeysWithValues: (inherited?.variables ?? []).map { ($0.name, $0) })
            let captured = Set(
                workspace.requests.flatMap {
                    ($0.extractions ?? []).filter(\.enabled).map(\.variable)
                })
            runtimeNames = captured
            values = bindings.filter {
                !$0.key.hasPrefix("secret:") && $0.value.isMasked != true
                    && !captured.contains($0.key) && $0.value.value.utf8.count <= 8192
            }.mapValues(\.value)
        }

        func shadowedChanges(comparedTo other: Self) -> Set<String> {
            Set(parent.keys).union(other.parent.keys).filter {
                guard let current = bindings[$0], current == other.bindings[$0] else {
                    return false
                }
                return parent[$0] != other.parent[$0] && current.id != parent[$0]?.id
                    && current.id != other.parent[$0]?.id
            }
        }

        func inspect(_ request: RequestDraft) throws -> Projection {
            var result = Projection()
            let profile = request.authProfileID.flatMap { profiles[$0] }
            let active = try? AuthenticationProfiles.applying(
                to: request, profiles: profile.map { [$0] } ?? [])
            result.unresolved = active == nil
            result.runtime = request.preHook?.enabled == true || request.postHook?.enabled == true
            let references = try VariableRefactoring.dependencies(in: active ?? request)
            var remaining = 2_000
            var visiting = Set<String>()
            func visit(_ key: String) throws {
                remaining -= 1
                guard remaining >= 0, visiting.count <= 32 else { throw WorkflowError.limit }
                if visiting.contains(key) {
                    result.unresolved = true
                    return
                }
                guard result.used.insert(key).inserted else { return }
                if key.hasPrefix("$") || runtimeNames.contains(key) {
                    result.runtime = true
                    return
                }
                guard let value = values[key] else {
                    result.unresolved = true
                    return
                }
                visiting.insert(key)
                for dependency in try VariableRefactoring.dependencies(in: value) {
                    try visit(dependency)
                }
                visiting.remove(key)
            }
            for key in references { try visit(key) }
            if request.preHook?.enabled != true, request.url.utf8.count <= 8192,
                let address = try? RequestPathParameters.resolve(
                    request,
                    expand: {
                        try VariableExpansion.resolve($0, values: values, allowDynamic: false)
                    }), address.utf8.count <= 8192,
                let parsed = URLComponents(
                    string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
                let url = parsed.url, let origin = CookieSessionOrigin(url), origin.isValid,
                origin.host.utf8.allSatisfy({ (33...126).contains($0) })
            {
                let host =
                    origin.host.contains(":") && !origin.host.hasPrefix("[")
                    ? "[\(origin.host)]" : origin.host
                result.origin = "\(origin.scheme)://\(host):\(origin.port)"
            }
            return result
        }
    }
}
