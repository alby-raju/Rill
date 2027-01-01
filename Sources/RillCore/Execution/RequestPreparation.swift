import Foundation

/// Pure request preparation shared by execution, offline previews and explicit snapshots.
/// This layer has no transport, credential lookup or file I/O.
enum RequestPreparation {
    static func variables(in environment: Environment?) -> [String: String] {
        environment?.variables.filter { $0.enabled && !$0.name.isEmpty }.reduce(
            into: [String: String]()
        ) { $0[$1.name] = $1.value } ?? [:]
    }
    static func environment(_ variables: [String: String], id: UUID? = nil) -> Environment {
        var environment = Environment(name: "Run-local snapshot")
        if let id { environment.id = id }
        environment.variables = variables.sorted { $0.key < $1.key }.map {
            Field(name: $0.key, value: $0.value)
        }
        return environment
    }
    static func validateVariables(_ values: [String: String]) throws {
        guard values.count <= 1024,
            values.allSatisfy({ $0.key.utf8.count <= 128 && $0.value.utf8.count <= 1024 * 1024 }),
            values.reduce(0, { $0 + $1.key.utf8.count + $1.value.utf8.count }) <= 4 * 1024 * 1024
        else { throw WorkflowError.limit }
    }
    static func prepare(_ request: RequestDraft, variables: [String: String]) throws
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
}
