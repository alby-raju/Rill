import Foundation

public enum EnvironmentInheritance: Hashable, Sendable {
    case standalone
    case workspaceDefault
    case pinned(UUID)
}

extension Environment {
    public func inheritance(in environments: [Environment]) -> EnvironmentInheritance {
        guard let parentID else { return .standalone }
        return willFollowDefaultChange(in: environments) ? .workspaceDefault : .pinned(parentID)
    }

    /// Before explicit inheritance choices, assigning a first default also linked
    /// root environments. A previously detached child stays detached.
    public func willFollowDefaultChange(in environments: [Environment]) -> Bool {
        willFollowDefaultChange(from: environments.first { $0.isDefault == true }?.id)
    }

    func willFollowDefaultChange(from current: UUID?) -> Bool {
        isDefault != true && followsWorkspaceDefault != false && parentID == current
    }

    mutating func detachParent() {
        parentID = nil
        followsWorkspaceDefault = false
    }
}

extension WorkspaceOperations {
    public static func setInheritance(
        _ inheritance: EnvironmentInheritance, for id: UUID, in workspace: inout Workspace
    ) throws {
        var environments = workspace.environments
        guard let index = environments.firstIndex(where: { $0.id == id }) else {
            throw EditingError.missingItem
        }
        var item = environments[index]
        switch inheritance {
        case .standalone: item.detachParent()
        case .workspaceDefault:
            guard let base = environments.first(where: { $0.isDefault == true }) else {
                throw EditingError.invalidParent
            }
            item.parentID = base.id
            item.followsWorkspaceDefault = true
        case .pinned(let parent):
            item.parentID = parent
            item.followsWorkspaceDefault = false
        }
        environments[index] = item
        try EnvironmentResolver.validateHierarchy(environments)
        workspace.environments = environments
    }

    public static func canDeleteEnvironment(_ id: UUID, in workspace: Workspace) -> Bool {
        workspace.selectedEnvironmentID != id
            && workspace.environments.contains { $0.id == id && $0.isDefault != true }
            && !workspace.environments.contains { $0.parentID == id }
    }
}
