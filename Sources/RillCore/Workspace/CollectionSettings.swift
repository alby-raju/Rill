import Foundation

public struct WorkspaceIcon: Codable, Equatable, Sendable {
    public static let colors = [
        "gray", "green", "pink", "blue", "red", "orange", "purple", "aqua", "yellow",
    ]
    public static let names = [
        "default", "circle", "triangle", "square", "rhombus", "hexagon", "heart", "star", "thumbUp",
        "rocket", "cloud", "bulb", "diamond", "lock", "wrench", "hammer", "flame", "monitor",
        "mobile", "globe", "database", "creditCard", "paperPencil", "bubble",
    ]
    public var name: String
    public var color: String
    public init(name: String = "default", color: String = "gray") {
        self.name = name
        self.color = color
    }
    public var valid: Bool { Self.colors.contains(color) && Self.names.contains(name) }
}

extension RequestDraft {
    mutating func detachAsDraft() {
        collectionID = nil
        apiLink = nil
        // An inherited profile becomes an explicit selection. Do not revive
        // dormant credentials if the original collection had no profile.
        if inheritsCollectionAuth == true {
            auth = .none
            username = ""
            credential = ""
        }
        inheritsCollectionAuth = false
    }
    public var usesCollectionAuth: Bool {
        inheritsCollectionAuth ?? (auth == .none && authProfileID == nil)
    }
    /// Keep the selected profile ID on the request so every sender (including
    /// headless runs and live preview) resolves the same profile at send time.
    public mutating func updateInheritedProfile(_ id: UUID?) {
        guard usesCollectionAuth else { return }
        if collectionID == nil, inheritsCollectionAuth == true {
            // A dormant Basic/Bearer credential must not start sending merely
            // because an inheriting request was moved to Unfiled.
            auth = .none
            inheritsCollectionAuth = nil
            authProfileID = nil
            return
        }
        // Clearing the default must not wake up a dormant request credential.
        // nil stays eligible for a future default. An explicit opt-out stays false.
        if id == nil, inheritsCollectionAuth == true { auth = .none }
        inheritsCollectionAuth = id == nil ? nil : true
        authProfileID = id
    }
}

extension WorkspaceOperations {
    public static func excludeMaskedValues(from workspace: inout Workspace) {
        let masked = SharedVariables.maskedNames(in: workspace.environments)
        for i in workspace.environments.indices {
            for j in workspace.environments[i].variables.indices
            where workspace.environments[i].variables[j].isMasked == true
                || masked.contains(workspace.environments[i].variables[j].name)
            {
                workspace.environments[i].variables[j].isMasked = true
                workspace.environments[i].variables[j].value = ""
                workspace.environments[i].variables[j].enabled = false
            }
        }
    }
    public static func excludeLocalEnvironments(from workspace: inout Workspace) {
        let excluded = Set(workspace.environments.filter { $0.isLocalOnly != false }.map(\.id))
        workspace.environments.removeAll { excluded.contains($0.id) }
        if let id = workspace.selectedEnvironmentID, excluded.contains(id) {
            workspace.selectedEnvironmentID = nil
        }
        for i in workspace.environments.indices {
            if let parent = workspace.environments[i].parentID, excluded.contains(parent) {
                workspace.environments[i].detachParent()
            }
        }
    }
    public static func setCollectionProfile(
        _ profile: UUID?, collection id: UUID, in workspace: inout Workspace
    ) throws {
        guard let index = workspace.collections.firstIndex(where: { $0.id == id }),
            profile == nil || (workspace.authProfiles ?? []).contains(where: { $0.id == profile })
        else { throw EditingError.missingItem }
        workspace.collections[index].authProfileID = profile
        for i in workspace.requests.indices where workspace.requests[i].collectionID == id {
            workspace.requests[i].updateInheritedProfile(profile)
        }
    }
    @discardableResult
    public static func duplicateCollection(_ id: UUID, in workspace: inout Workspace) throws
        -> RequestCollection
    {
        guard var copy = workspace.collections.first(where: { $0.id == id }) else {
            throw EditingError.missingItem
        }
        copy.id = UUID()
        copy.name += " copy"
        let requests = workspace.requests.filter { $0.collectionID == id }.map { original in
            var item = original
            item.id = UUID()
            item.collectionID = copy.id
            return item
        }
        workspace.collections.append(copy)
        workspace.requests.append(contentsOf: requests)
        return copy
    }
    @discardableResult
    public static func duplicateEnvironment(_ id: UUID, in workspace: inout Workspace) throws
        -> Environment
    {
        guard var copy = workspace.environments.first(where: { $0.id == id }) else {
            throw EditingError.missingItem
        }
        copy.id = UUID()
        copy.isDefault = false
        copy.followsWorkspaceDefault =
            copy.parentID != nil
            && copy.willFollowDefaultChange(
                in: workspace.environments)
        let base = copy.name + " copy"
        let names = Set(workspace.environments.map { $0.name.lowercased() })
        copy.name = base
        var suffix = 2
        while names.contains(copy.name.lowercased()) {
            copy.name = "\(base) \(suffix)"
            suffix += 1
        }
        for i in copy.variables.indices { copy.variables[i].id = UUID() }
        workspace.environments.append(copy)
        return copy
    }
}

extension WorkspaceOperations {
    /// Use the existing parent chain as the single source of truth for fallback.
    /// Explicit parent relationships survive switching the default.
    public static func setDefaultEnvironment(_ id: UUID?, in workspace: inout Workspace) throws {
        guard id == nil || workspace.environments.contains(where: { $0.id == id }) else {
            throw EditingError.missingItem
        }
        let old = workspace.environments.first { $0.isDefault == true }?.id
        var updated = workspace
        for index in updated.environments.indices {
            var item = updated.environments[index]
            if item.id == id || item.isDefault == true {
                item.detachParent()
            } else if item.willFollowDefaultChange(from: old) {
                item.parentID = id
                item.followsWorkspaceDefault = id != nil
            } else {
                // Freeze legacy explicit parents before one can become the default.
                item.followsWorkspaceDefault = false
            }
            item.isDefault = item.id == id
            updated.environments[index] = item
        }
        try WorkspaceFile.validate(updated)
        workspace = updated
    }
}
