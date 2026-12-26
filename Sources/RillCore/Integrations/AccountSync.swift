import Foundation

public enum AccountSyncError: LocalizedError {
    case invalid, denied, failed, stale
    public var errorDescription: String? {
        switch self {
        case .invalid:
            "Use an HTTPS origin or a numeric loopback server with a port. Space names and keys use letters, digits, underscores and hyphens."
        case .denied: "The service rejected the invitation or account key."
        case .failed:
            "Sync unavailable. Check the server and try again. Your local workspace remains available."
        case .stale: "The server copy changed. Check for changes before transferring again."
        }
    }
}

/// Store this record only in Keychain. The credential, destination and space are
/// inseparable. Preferences hold only the local identifier and a revision receipt.
public struct SyncAccount: Sendable {
    public struct Revision: Sendable {
        fileprivate let id: UUID
        fileprivate let tag: String
    }

    public struct Review: Sendable {
        public let plan: WorkspaceFolderSync
        fileprivate let tag: String?
        public let revision: Revision?
    }

    private struct Access: Codable {
        let server: String
        let space: String
        let key: String
    }

    public let id: UUID
    public let server: URL
    public let space: String
    private let key: String
    private var location: URL { URL(string: "rill-account://" + id.uuidString)! }
    private var resource: String { "spaces/" + space }

    private static func valid(_ value: String, _ range: ClosedRange<Int>) -> Bool {
        range.contains(value.utf8.count)
            && value.utf8.allSatisfy {
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                    || $0 == 45 || $0 == 95
            }
    }

    private init(id: UUID, server: String, space: String, key: String) throws {
        guard server.utf8.count <= 2048, !server.contains("\\"),
            let parts = URLComponents(string: server), let host = parts.percentEncodedHost,
            !host.isEmpty,
            !host.contains("%"), parts.user == nil, parts.password == nil, parts.fragment == nil,
            parts.query == nil, ["", "/"].contains(parts.percentEncodedPath),
            (1...65535).contains(parts.port ?? 443),
            parts.scheme == "https"
                || (parts.scheme == "http" && parts.port != nil
                    && ["127.0.0.1", "[::1]"].contains(host)),
            let url = parts.url, url.absoluteString == server,
            Self.valid(space, 1...64), Self.valid(key, 24...256)
        else { throw AccountSyncError.invalid }
        self.id = id
        self.server = url
        self.space = space
        self.key = key
    }

    public static func create(server: String, space: String, invite: String) async throws -> (
        Self, String
    ) {
        let registration = try Self(id: UUID(), server: server, space: space, key: invite)
        let (response, bytes) = try await registration.send("POST", "accounts", limit: 256)
        guard response.statusCode == 201, let key = String(data: bytes, encoding: .utf8),
            valid(key, 43...43)
        else { throw AccountSyncError.failed }
        return (try Self(id: registration.id, server: server, space: space, key: key), key)
    }

    public static func signIn(server: String, space: String, key: String) async throws -> Self {
        guard valid(key, 43...43) else { throw AccountSyncError.invalid }
        let account = try Self(id: UUID(), server: server, space: space, key: key)
        let (response, _) = try await account.send("GET", "account", limit: 256)
        guard response.statusCode == 204 else { throw AccountSyncError.failed }
        return account
    }

    public func delete() async throws {
        let (response, _) = try await send("DELETE", "account", limit: 256)
        guard response.statusCode == 204 else { throw AccountSyncError.failed }
    }

    public func save(in vault: any CredentialStore) throws {
        let record = Access(server: server.absoluteString, space: space, key: key)
        try vault.write(String(decoding: JSONEncoder().encode(record), as: UTF8.self), id: id)
    }
    public static func restore(_ id: UUID, from vault: any CredentialStore) throws -> Self {
        let record = try JSONDecoder().decode(Access.self, from: Data(vault.read(id).utf8))
        return try Self(id: id, server: record.server, space: record.space, key: record.key)
    }

    private func send(
        _ method: String, _ path: String, limit: Int, body: Data? = nil, tag: String? = nil
    ) async throws -> (HTTPURLResponse, Data) {
        let url = server.appendingPathComponent("v1").appendingPathComponent(path)
        var request = URLRequest(url: url, timeoutInterval: 25)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(
                tag ?? "*", forHTTPHeaderField: tag == nil ? "If-None-Match" : "If-Match")
        } else if let tag {
            request.setValue(tag, forHTTPHeaderField: "If-None-Match")
        }
        let result = try await IsolatedService.exchange(
            request, limit: limit, loopbackOnly: server.scheme == "http")
        switch result.0.statusCode {
        case 401, 403: throw AccountSyncError.denied
        case 412: throw AccountSyncError.stale
        default: return result
        }
    }

    private func revision(_ response: HTTPURLResponse) throws -> String {
        guard let tag = response.value(forHTTPHeaderField: "ETag"), tag.utf8.count == 34,
            tag.first == "\"", tag.last == "\"", tag.dropFirst().dropLast().allSatisfy(\.isHexDigit)
        else { throw AccountSyncError.failed }
        return tag
    }

    public func review(_ workspace: Workspace, selection: FolderSelection, link: FolderSyncLink?)
        async throws -> Review
    {
        guard
            let result = try await poll(
                workspace, selection: selection, link: link, ifUnchanged: nil)
        else { throw AccountSyncError.failed }
        return result
    }

    /// Reuse a validator only when this same local workspace generation was already current.
    public func poll(
        _ workspace: Workspace, selection: FolderSelection, link: FolderSyncLink?,
        ifUnchanged revision: Revision?
    ) async throws -> Review? {
        let validator =
            revision?.id == id && link?.folder == location && link?.selection == selection
            ? revision?.tag : nil
        let (response, bytes) = try await send(
            "GET", resource, limit: ResourceLimits.workspaceBytes, tag: validator)
        if response.statusCode == 304, let validator, try self.revision(response) == validator {
            return nil
        }
        guard [200, 204].contains(response.statusCode) else { throw AccountSyncError.failed }
        let tag = response.statusCode == 200 ? try self.revision(response) : nil
        let plan = try WorkspaceFolderSync(
            workspace: workspace, location: location, selection: selection,
            link: link, snapshot: tag == nil ? nil : bytes)
        let next = plan.status == .current ? tag.map { Revision(id: id, tag: $0) } : nil
        return Review(plan: plan, tag: tag, revision: next)
    }

    public func confirm(_ review: Review) async throws {
        guard review.plan.folder == location, review.plan.status.canImport, let tag = review.tag
        else { throw AccountSyncError.stale }
        let (response, _) = try await send(
            "GET", resource, limit: ResourceLimits.workspaceBytes, tag: tag)
        guard response.statusCode == 304, try revision(response) == tag else {
            throw AccountSyncError.stale
        }
    }

    public func publish(_ review: Review, current: Workspace, recovery: URL) async throws
        -> FolderSyncLink
    {
        guard review.plan.folder == location else { throw AccountSyncError.stale }
        let (data, link) = try review.plan.publication(current: current, recovery: recovery)
        let (response, _) = try await send("PUT", resource, limit: 256, body: data, tag: review.tag)
        guard response.statusCode == 204, try revision(response) != review.tag else {
            throw AccountSyncError.failed
        }
        return link
    }
}
