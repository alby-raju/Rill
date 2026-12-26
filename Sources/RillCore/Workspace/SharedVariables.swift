import Foundation

/// A definition is shared by name. Each root defines its default, while
/// children inherit the parent until the user enters a local override.
public enum SharedVariables {
    public static func add(_ name: String, masked: Bool, in workspace: inout Workspace) throws {
        guard ResponseRules.validVariable(name), !name.hasPrefix("request."),
            !name.hasPrefix("response.")
        else { throw VariableEditError.invalid }
        guard !workspace.environments.contains(where: { $0.variables.contains { $0.name == name } })
        else { throw VariableEditError.conflict }
        var result = workspace
        if result.environments.isEmpty {
            var base = Environment(name: "Default")
            base.isLocalOnly = true
            base.isDefault = true
            result.environments.append(base)
        }
        for i in result.environments.indices where result.environments[i].parentID == nil {
            var field = Field(name: name)
            if masked { field.isMasked = true }
            result.environments[i].variables.append(field)
        }
        _ = try WorkspaceFile.encode(result)
        workspace = result
    }
    public static func mask(_ name: String, enabled: Bool, in workspace: inout Workspace) {
        for i in workspace.environments.indices {
            for j in workspace.environments[i].variables.indices
            where workspace.environments[i].variables[j].name == name {
                workspace.environments[i].variables[j].isMasked = enabled ? true : nil
            }
        }
    }
    public static func set(
        _ name: String, value: String?, environment id: UUID, in workspace: inout Workspace
    ) throws {
        guard let index = workspace.environments.firstIndex(where: { $0.id == id }) else {
            throw EditingError.missingItem
        }
        if let i = workspace.environments[index].variables.lastIndex(where: { $0.name == name }) {
            if let value {
                workspace.environments[index].variables[i].value = value
            } else {
                workspace.environments[index].variables.remove(at: i)
            }
        } else if let value {
            let inherited = try EnvironmentResolver.resolve(id, in: workspace.environments)
            var field = Field(name: name, value: value)
            if inherited.variables.contains(where: { $0.name == name && $0.isMasked == true }) {
                field.isMasked = true
            }
            workspace.environments[index].variables.append(field)
        }
    }
}
