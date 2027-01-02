import Foundation

/// Choices for a single request. Only profile IDs, never profile secrets, enter the import plan.
public struct APIRequestSetup: Sendable {
    public let key: String
    public let missingServerPrefix: String
    public var server: String {
        didSet {
            if server != oldValue {
                authProfileID = nil
                tlsProfileID = nil
            }
        }
    }
    public var authProfileID: UUID?
    public var tlsProfileID: UUID?
    public var pathValues: [String: String]
    public var parameters: [Field]
    public var headers: [Field]
    public var body: String
    public var example: String?

    public init(_ operation: APIOperation) {
        key = operation.key
        let first = operation.servers.first ?? ""
        server = first
        missingServerPrefix =
            first.hasPrefix("{{base_url}}") ? String(first.dropFirst("{{base_url}}".count)) : ""
        pathValues = operation.pathValues
        parameters = operation.request.parameters
        headers = operation.request.headers
        body = operation.request.body
        example = operation.examples.keys.sorted().first
    }

    public enum Problem: LocalizedError {
        case server, path, profile, body
        public var errorDescription: String? {
            switch self {
            case .server:
                "Enter the API server address, including any path prefix. Leave out the operation path, query and credentials."
            case .path: "Fill in each path value. Use a sample ID from the team if you’re unsure."
            case .profile:
                "Check the HTTPS address and select a compatible profile. Changing the server clears sign-in and certificate choices."
            case .body:
                "The body must fit within 1 MiB. Use the request editor for larger payloads."
            }
        }
    }

    public func destination() throws -> String {
        try destination(allowMissingServer: false)
    }

    fileprivate func destination(allowMissingServer: Bool) throws -> String {
        if allowMissingServer && server.hasPrefix("{{base_url}}") {
            return try path(at: server)
        }
        guard !server.isEmpty, !server.contains("#"),
            let parsed = try? APISpecLocation(server, mode: .document),
            var address = parsed.urls.first
        else { throw Problem.server }
        if address.hasSuffix("/") { address.removeLast() }
        if address == parsed.origin, !missingServerPrefix.isEmpty,
            !missingServerPrefix.contains("?"),
            !missingServerPrefix.contains("#"), !missingServerPrefix.contains("{"),
            !missingServerPrefix.contains("\\"), !missingServerPrefix.hasPrefix("//")
        {
            address += missingServerPrefix
        }
        return try path(at: address)
    }

    private func path(at address: String) throws -> String {
        guard let split = key.firstIndex(of: " ") else { throw Problem.path }
        var path = String(key[key.index(after: split)...])
        for (name, value) in pathValues {
            guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                value != ".", value != "..", value.utf8.count <= 4096
            else { throw Problem.path }
            let token = "{" + name + "}"
            let encoded = HTTPEncoding.component(value)
            guard (path.components(separatedBy: token).count - 1) * encoded.utf8.count <= 256 * 1024
            else { throw Problem.path }
            path = path.replacingOccurrences(of: token, with: encoded)
        }
        guard !path.contains("{"), !path.contains("?"), !path.contains("#"), !path.contains("\\"),
            path.utf8.count <= 256 * 1024
        else { throw Problem.path }
        return address + path
    }

    public func matches(_ profile: AuthenticationProfile, for draft: RequestDraft) -> Bool {
        profile.kind != .none && (draft.auth == .none || profile.kind == draft.auth)
            && (draft.auth != .apiKey
                || (draft.apiKeyLocation == profile.apiKeyLocation
                    && draft.apiKeyName == profile.apiKeyName))
    }
}

extension APIDefinition {
    public func preparedExample(
        _ setup: APIRequestSetup, profiles: [AuthenticationProfile] = [],
        tlsProfiles: [TLSProfile] = [], allowMissingServer: Bool = false
    ) throws -> APIDefinition {
        guard let op = operations.first(where: { $0.key == setup.key }) else {
            throw ContractError.missingSource
        }
        var draft = op.request
        draft.url = try setup.destination(allowMissingServer: allowMissingServer)
        if let id = setup.authProfileID {
            guard draft.url.hasPrefix("https://"),
                profiles.contains(where: {
                    $0.id == id && setup.matches($0, for: draft)
                })
            else { throw APIRequestSetup.Problem.profile }
            draft.authProfileID = id
            draft.inheritsCollectionAuth = false
        }
        if let id = setup.tlsProfileID {
            guard draft.url.hasPrefix("https://"),
                tlsProfiles.contains(where: {
                    $0.id == id && $0.mode != .insecure
                })
            else { throw APIRequestSetup.Problem.profile }
            draft.tlsProfileID = id
        }
        guard setup.body.utf8.count <= 1024 * 1024 else { throw APIRequestSetup.Problem.body }
        draft.body = setup.body
        draft.parameters = setup.parameters
        draft.headers = setup.headers
        let sample = APIOperation(
            key: op.key, group: op.group, operationID: op.operationID,
            request: draft, bodySource: op.bodySource, needsAuthentication: op.needsAuthentication,
            gaps: op.gaps.filter {
                draft.authProfileID == nil
                    || !$0.hasPrefix("Configure credentials for security scheme:")
            },
            parameterIssues: op.parameterIssues, fingerprint: op.fingerprint, signIns: op.signIns,
            original: op.request)
        return APIDefinition(source: source, operations: [sample], warnings: warnings)
    }
}

extension APIDefinition {
    /// Carry a server edit across operations with the same original server list only.
    /// Operation-specific URLs and explicit per-request edits take precedence.
    public func preparedImport(
        edits: [String: APIRequestSetup], selected: String?,
        missingServer: String? = nil
    ) throws -> APIDefinition {
        var changes: [[String]: Set<String>] = [:]
        for operation in operations {
            if let edit = edits[operation.key], edit.server != operation.servers.first {
                changes[operation.servers, default: []].insert(edit.server)
            }
        }
        let anchor = operations.first { $0.key == selected }
        let configured = try operations.map { operation in
            try Task.checkCancellation()
            var setup = edits[operation.key] ?? APIRequestSetup(operation)
            if setup.server == operation.servers.first, let choices = changes[operation.servers] {
                if choices.count == 1, let address = choices.first {
                    setup.server = address
                } else if let anchor, anchor.servers == operation.servers,
                    let address = edits[anchor.key]?.server
                {
                    setup.server = address
                }
            }
            let missing = setup.server.hasPrefix("{{base_url}}")
            if missing, let missingServer { setup.server = missingServer }
            guard edits[operation.key] != nil || setup.server != operation.servers.first else {
                return operation
            }
            let one = APIDefinition(source: source, operations: [operation], warnings: [])
            guard
                let result = try one.preparedExample(setup, allowMissingServer: true).operations
                    .first
            else { throw APIAccessError.stale }
            return result
        }
        return APIDefinition(
            source: source, operations: configured, warnings: warnings, skipped: skipped)
    }
}
