import Foundation

/// Space names are UI metadata. Only generated identities select storage.
public struct LocalSpaceStorage: Sendable {
    private let root: URL
    public let directory: URL
    public var workspace: URL { directory.appendingPathComponent("workspace.json") }
    public var checkpoint: URL { directory.appendingPathComponent("editor-session.json") }
    public init(root: URL, id: UUID) {
        self.root = root
        directory = root.appendingPathComponent("Spaces", isDirectory: true)
            .appendingPathComponent(id.uuidString, isDirectory: true)
    }
    public func create(name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard root.isFileURL, !name.isEmpty, name.utf8.count <= 256, !name.contains("\0")
        else { throw EditingError.invalidName }
        let parent = directory.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard !((try parent.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink ?? true)
        else { throw WorkspaceError.unavailable }
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        var initial = Workspace()
        initial.name = name
        try WorkspaceFile.create(initial, at: workspace)
    }
    public func verify() throws {
        let parent = directory.deletingLastPathComponent()
        for path in [parent, directory, workspace] {
            guard try path.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
            else {
                throw WorkspaceError.unavailable
            }
        }
        _ = try WorkspaceFile.decode(
            BoundedFileInput.read(workspace, limit: ResourceLimits.workspaceBytes))
    }
}
