import Foundation
import RillCore

/// Decode exactly the fields advertised for a project. Values are never passed
/// to an argument parser. A review ID identifies the immutable server-side plan.
struct MCPSelection {
    let object: JSONValue

    func id(_ key: String) throws -> UUID {
        guard let text = object[key]?.string, let result = UUID(uuidString: text)
        else { throw ReviewError.input }
        return result
    }

    func environment(in workspace: Workspace) throws -> RillCore.Environment? {
        if workspace.environments.isEmpty {
            guard object["environmentID"] == nil else { throw ReviewError.input }
            return nil
        }
        let selected = try id("environmentID")
        guard workspace.environments.contains(where: { $0.id == selected }) else {
            throw ReviewError.input
        }
        return try EnvironmentResolver.resolve(selected, in: workspace.environments)
    }

    func resolve(
        flow: AgentWorkflow, fields: [AgentWorkflow.Input], file: URL,
        snapshot: Data, targets: ProjectAudit.TargetInventory
    ) throws -> ReviewedSelection {
        var allowed = Set(fields.map(\.name))
        if flow.format == "native" {
            allowed.formUnion(["inputs", "mockID"])
            if flow.operation == .collection { allowed.formUnion(["cookies", "cookieName"]) }
        }
        guard let supplied = object.object, Set(supplied.keys).isSubset(of: allowed)
        else { throw ReviewError.input }
        var numeric: [String: Int] = [:]
        for field in fields {
            guard let value = object[field.name] else { throw ReviewError.input }
            if field.type == "integer" {
                guard case .number(let spelling) = value, let n = Int(spelling),
                    let min = field.minimum, let max = field.maximum, (min...max).contains(n)
                else { throw ReviewError.input }
                numeric[field.name] = n
            }
        }
        let planID = UUID().uuidString
        if flow.format == "postman" {
            let folder = flow.operation == .collection
            guard let pointer = object["pointer"]?.string,
                folder
                    ? targets.collections.contains(where: { $0.pointer == pointer })
                    : targets.requests.contains(where: { $0.pointer == pointer })
            else { throw ReviewError.input }
            return try ReviewedSelection(
                postman: .init(
                    pointer: pointer, folder: folder,
                    stopOnFailure: true), file: file, snapshot: snapshot, planID: planID)
        }
        let workspace = try WorkspaceFile.decode(snapshot)
        let env = try environment(in: workspace)
        let collection: RequestCollection?
        var requests: [RequestDraft]
        var load: LoadConfiguration?
        var config = RunConfiguration()
        if flow.operation == .collection {
            let group = try id("collectionID")
            guard let match = workspace.collections.first(where: { $0.id == group }) else {
                throw ReviewError.input
            }
            collection = match
            requests = workspace.requests.filter { $0.collectionID == group }
            if let cookies = object["cookies"] {
                guard let enabled = cookies.bool else { throw ReviewError.input }
                config.cookieSession = enabled
            }
            if let name = object["cookieName"] {
                guard config.cookieSession == true, let value = name.string,
                    HTTPEncoding.isHeaderName(value), value.utf8.count <= 128
                else { throw ReviewError.input }
            }
        } else {
            collection = nil
            let target = try id("requestID")
            guard let draft = workspace.requests.first(where: { $0.id == target }) else {
                throw ReviewError.input
            }
            requests = [draft]
            if flow.operation == .load {
                guard let count = numeric["count"], let concurrency = numeric["concurrency"],
                    let ramp = numeric["rampMilliseconds"], concurrency <= count
                else { throw ReviewError.input }
                var limits = LoadConfiguration()
                limits.count = count
                limits.concurrency = concurrency
                limits.rampMilliseconds = ramp
                load = limits
            }
        }
        config.executionLimit = requests.count
        var changes = try MCPRunInputs.apply(
            object["inputs"], requests: &requests, environment: env,
            workspace: workspace)
        if object["mockID"] != nil {
            guard RunServer.current != nil, config.cookieSession != true else {
                throw ReviewError.unsupported
            }
            for request in requests { try ReviewedMocks.validateRequest(request, environment: env) }
            changes.append(
                "Temporary destination · this session’s local mock. Only use public test data.")
        }
        let operation = try ReviewedNativeRun(
            workspace: workspace, requests: requests,
            environment: env, collection: collection, configuration: config, load: load,
            cookieName: object["cookieName"]?.string)
        return try ReviewedSelection(
            native: operation, file: file, snapshot: snapshot, planID: planID,
            command: flow.operation.executionTool, changes: changes)
    }
}
