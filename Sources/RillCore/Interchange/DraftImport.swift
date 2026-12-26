import Foundation

/// Held only for the duration of an explicit import. Neither actor suspends
/// while the editor and workspace locks protect the two file replacements.
struct DraftImportTarget: Sendable {
    let url: URL
    let credentials: any CredentialStore
    let expected: WorkspaceRevision
    let prior: [RequestDraft]

    func locked<T>(_ apply: (Data?) throws -> T) throws -> T {
        try WorkspaceFileLock.withLock(at: url) {
            let previous: Data?
            if FileManager.default.fileExists(atPath: url.path) {
                let file = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
                guard file.isSymbolicLink == false, file.isRegularFile == true
                else { throw WorkspaceError.unavailable }
                previous = try WorkspaceFile.readBounded(from: url)
            } else {
                previous = nil
            }
            guard (previous.map(WorkspaceRevision.init(data:)) ?? .absent) == expected
            else { throw WorkspaceError.conflict }
            if let previous {
                try WorkspaceFile.checkJSONBounds(previous)
                let persisted = try JSONDecoder().decode(EditorSessionState.self, from: previous)
                var sanitized = prior
                for i in sanitized.indices { sanitized[i].credential = "" }
                guard persisted.drafts == sanitized else { throw WorkspaceError.conflict }
            } else if !prior.isEmpty {
                throw WorkspaceError.conflict
            }
            return try apply(previous)
        }
    }

    func write(_ editor: EditorSessionState, workspaceRevision: WorkspaceRevision) throws
        -> DraftImportReceipt
    {
        var updated = editor
        updated.checkpointID = UUID()
        updated.baseRevision = workspaceRevision
        var disk = updated
        for i in disk.drafts.indices { disk.drafts[i].credential = "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(disk)
        try WorkspaceFile.checkJSONBounds(data)
        try WorkspaceFile.atomicWrite(data, to: url)
        return DraftImportReceipt(
            editor: updated, previous: expected, revision: WorkspaceRevision(data: data))
    }

    func restore(_ previous: Data?) throws {
        if let previous {
            try WorkspaceFile.atomicWrite(previous, to: url)
        } else {
            try FileManager.default.removeItem(at: url)
        }
    }
}

struct DraftImportReceipt: Sendable {
    let editor: EditorSessionState
    let previous: WorkspaceRevision
    let revision: WorkspaceRevision
}
