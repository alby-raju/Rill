import Foundation

/// A loaded definition owns one in-memory session. Scope entries to the exact origin,
/// scheme and scopes. A late prompt cannot restore a session after sign-out.
package actor APISignInSession {
    private struct Key: Hashable {
        let origin: String
        let method: APISignIn
    }
    private var values: [Key: APIAccessInput] = [:]
    private var generation = UUID()

    package init() {}

    package func forget() {
        generation = UUID()
        values.removeAll()
    }

    package func resolver(
        origin: String, methods: [APISignIn],
        acquire: @Sendable (APISignIn) async throws -> APIAccessInput
    ) async throws -> NamedSecretResolver {
        let revision = generation
        var variables: [String: String] = [:]
        var staged: [Key: APIAccessInput] = [:]
        for (index, method) in methods.enumerated() {
            try Task.checkCancellation()
            let key = Key(origin: origin, method: method)
            let input: APIAccessInput
            if let saved = values[key] {
                input = saved
            } else {
                input = try await acquire(method)
                guard generation == revision else { throw CancellationError() }
            }
            variables["RILL_SECRET_ACCESS_\(index)"] = try input.normalized(for: method)
            if method.kind == .basic { variables["RILL_SECRET_ACCESS_USER"] = input.username }
            staged[key] = input
        }
        try Task.checkCancellation()
        values.merge(staged) { _, next in next }
        return NamedSecretResolver(catalog: [], processEnvironment: variables)
    }
}
