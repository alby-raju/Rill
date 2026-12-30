import Foundation

/// An approved local edit publishes exactly the bytes validated before confirmation.
/// The host supplies the same pinned project path as it supplied at discovery.
package struct ReviewedWorkspaceEdit: Sendable {
    private let before: Data
    private let after: Data
    private let permit = AgentExecutionPermit()

    package init(snapshot: Data, workspace: Workspace) throws {
        let saved = try WorkspaceFile.decode(snapshot)
        // A normal decoder ignores future fields. Never silently drop those fields,
        // normalize legacy timeouts or round numeric data while changing another area.
        let original = try JSONValueParser(snapshot).parse()
        let roundTrip = try JSONValueParser(WorkspaceFile.encode(saved)).parse()
        guard Self.preserves(original, encoded: roundTrip) else {
            throw WorkspaceError.invalidStructure
        }

        var allowed = saved
        if workspace.mockProjects != saved.mockProjects {
            allowed.mockProjects = workspace.mockProjects
        } else if let request = workspace.requests.last, request.credential.isEmpty,
            request.inheritsCollectionAuth != true, request.auth == .none,
            request.authProfileID == nil
        {
            allowed.requests.append(request)
        }
        guard allowed == workspace, saved != workspace else {
            throw WorkspaceError.invalidStructure
        }
        allowed.storageRevision = UUID()
        let bytes = try WorkspaceFile.encode(allowed)
        // A successful edit must still be discoverable under the tighter agent limits.
        _ = try ProjectAudit.targets(bytes)
        self.before = snapshot
        self.after = bytes
    }

    package func commit(to file: URL) throws -> Data {
        guard permit.claim() else { throw WorkspaceError.conflict }
        return try WorkspaceFileLock.withLock(at: file) {
            // An unreadable revision also invalidates other reviews of this snapshot.
            let current: Data
            do {
                current = try BoundedFileInput.read(file, limit: ProjectAudit.maximumBytes)
            } catch is ArchiveImportError {
                throw WorkspaceError.conflict
            }
            guard current == before else { throw WorkspaceError.conflict }
            try Task.checkCancellation()
            try WorkspaceFile.atomicWrite(after, to: file)
            return after
        }
    }

    private static func preserves(_ original: JSONValue, encoded: JSONValue) -> Bool {
        switch (original, encoded) {
        case (.object(let old), .object(let new)):
            return old.allSatisfy { key, value in
                guard let encoded = new[key] else { return value == .null }
                return preserves(value, encoded: encoded)
            }
        case (.array(let old), .array(let new)):
            return old.count == new.count && zip(old, new).allSatisfy { preserves($0, encoded: $1) }
        case (.string(let old), .string(let new)) where old != new:
            guard old.count == 36,
                let uuid = UUID(uuidString: String(decoding: old, as: UTF8.self))
            else { return false }
            return new == Data(uuid.uuidString.utf8)
        default: return original == encoded
        }
    }
}
