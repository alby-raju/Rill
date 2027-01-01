import Foundation
import RillCore

/// Attachments are bounded local snapshots. Only their presence goes to the provider.
struct AgentAttachments: Sendable {
    struct File: Sendable {
        let name: String
        let data: Data
        var snapshot: AgentFileSnapshot?
    }

    var collection: File?
    var environment: File?

    enum Failure: LocalizedError {
        case format, count, large
        var errorDescription: String? {
            switch self {
            case .format:
                "Attach a Postman v2 collection, a Rill workspace or a Postman environment as JSON."
            case .count:
                "Attach one collection and one optional environment. Remove an attachment to replace it."
            case .large:
                "Choose readable JSON files up to 8 MB for a collection and 4 MB for an environment."
            }
        }
    }

    nonisolated func adding(_ urls: [URL]) async throws -> Self {
        guard (1...2).contains(urls.count) else { throw Failure.count }
        var result = self
        for url in urls {
            try Task.checkCancellation()
            guard url.isFileURL, url.pathExtension.lowercased() == "json" else {
                throw Failure.format
            }
            guard let data = try? BoundedFileInput.read(url, limit: 8 * 1024 * 1024) else {
                throw Failure.large
            }
            guard (try? WorkspaceFile.checkJSONBounds(data)) != nil,
                let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { throw Failure.format }
            let file = File(name: url.lastPathComponent, data: data)
            if root["item"] != nil || root["requests"] != nil {
                guard result.collection == nil else { throw Failure.count }
                guard let snapshot = try? AgentFileSnapshot(data: data) else {
                    throw Failure.format
                }
                result.collection = File(name: file.name, data: data, snapshot: snapshot)
            } else if root["values"] != nil {
                guard data.count <= 4 * 1024 * 1024 else { throw Failure.large }
                guard result.environment == nil else { throw Failure.count }
                result.environment = file
            } else {
                throw Failure.format
            }
        }
        return result
    }
}
