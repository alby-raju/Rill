import Foundation

/// Defaults only contain values explicitly entered there. Creating an environment
/// must never promote an existing environment's private values into defaults.
public enum SharedVariables {
    public static func maskedNames(in scopes: [Environment]) -> Set<String> {
        var names = Set<String>()
        for scope in scopes {
            for field in scope.variables where field.isMasked == true && !field.name.isEmpty {
                names.insert(field.name)
            }
        }
        return names
    }

    private static func ensureDefaults(in workspace: inout Workspace) {
        guard !workspace.environments.contains(where: { $0.isDefault == true }) else { return }
        var base = Environment(name: "Defaults")
        base.isLocalOnly = true
        base.isDefault = true
        let existingNames = Set(workspace.environments.map(\.name))
        var suffix = 1
        while existingNames.contains(base.name) {
            suffix += 1
            base.name = "Defaults \(suffix)"
        }
        for index in workspace.environments.indices
        where workspace.environments[index].parentID == nil {
            workspace.environments[index].parentID = base.id
        }
        workspace.environments.insert(base, at: 0)
    }

    @discardableResult public static func createEnvironment(
        named name: String, in workspace: inout Workspace
    ) throws -> UUID {
        var result = workspace
        var item = Environment(name: name)
        item.isLocalOnly = true
        // Only adding a shared variable needs to create a shared root.
        item.parentID = result.environments.first { $0.isDefault == true }?.id
        result.environments.append(item)
        try EnvironmentResolver.validateHierarchy(result.environments)
        workspace = result
        return item.id
    }

    public static func add(_ name: String, masked: Bool, in workspace: inout Workspace) throws {
        guard ResponseRules.validVariable(name), !name.hasPrefix("request."),
            !name.hasPrefix("response.")
        else { throw VariableEditError.invalid }
        guard !workspace.environments.contains(where: { $0.variables.contains { $0.name == name } })
        else { throw VariableEditError.conflict }
        var result = workspace
        ensureDefaults(in: &result)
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
        let masked = maskedNames(in: workspace.environments).contains(name)
        if let i = workspace.environments[index].variables.lastIndex(where: { $0.name == name }) {
            if let value {
                workspace.environments[index].variables[i].value = value
                if masked { workspace.environments[index].variables[i].isMasked = true }
            } else if workspace.environments[index].isDefault == true {
                workspace.environments[index].variables[i].value = ""
            } else {
                workspace.environments[index].variables.remove(at: i)
            }
        } else if let value {
            var field = Field(name: name, value: value)
            if masked { field.isMasked = true }
            workspace.environments[index].variables.append(field)
        }
    }
}
