import Foundation

/// Explicitly choose which incoming fields may replace local space metadata.
/// With no policy, importing into a populated space keeps its existing identity.
public struct WorkspaceMetadataSelection: OptionSet, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let name = Self(rawValue: 1)
    public static let icon = Self(rawValue: 2)
    public static let color = Self(rawValue: 4)
    public static let all: Self = [.name, .icon, .color]
}

public enum WorkspaceImport {
    /// Build an entirely validated value before publishing any imported edits.
    /// Imported auth credentials are never trusted as local Keychain material.
    public static func merging(
        _ incoming: Workspace, into existing: Workspace,
        metadata: WorkspaceMetadataSelection? = nil
    ) throws -> Workspace {
        try WorkspaceFile.validate(incoming)
        try WorkspaceFile.validate(existing)
        var result = existing
        let empty =
            existing.collections.isEmpty && existing.requests.isEmpty
            && existing.environments.isEmpty
        let selected = metadata ?? (empty ? .all : [])
        if selected.contains(.name), let name = incoming.name {
            result.name = name
        }
        if !selected.isDisjoint(with: [.icon, .color]), let incomingIcon = incoming.icon {
            var icon = existing.icon ?? WorkspaceIcon()
            if selected.contains(.icon) { icon.name = incomingIcon.name }
            if selected.contains(.color) { icon.color = incomingIcon.color }
            guard icon.valid else { throw WorkspaceError.invalidStructure }
            result.icon = icon
        }
        var sourceIDs: [UUID: UUID] = [:]
        for var source in incoming.apiDefinitions ?? [] {
            let old = source.id
            source.id = UUID()
            sourceIDs[old] = source.id
            if result.apiDefinitions == nil { result.apiDefinitions = [] }
            result.apiDefinitions?.append(source)
        }
        for var project in incoming.mockProjects ?? [] {
            project.id = UUID()
            for index in project.routes.indices {
                project.routes[index].id = UUID()
                if let origin = project.routes[index].origin, origin.kind == .definition,
                    let id = sourceIDs[origin.sourceID]
                {
                    project.routes[index].origin = MockFixtureOrigin(
                        kind: .definition, sourceID: id, operation: origin.operation)
                }
            }
            if result.mockProjects == nil { result.mockProjects = [] }
            result.mockProjects?.append(project)
        }
        var collections: [UUID: UUID] = [:]
        let tlsIDs = Dictionary(
            uniqueKeysWithValues: (incoming.tlsProfiles ?? []).map { ($0.id, UUID()) })
        for var profile in incoming.tlsProfiles ?? [] {
            profile.id = tlsIDs[profile.id]!
            profile.requiresClientIdentity =
                profile.requiresClientIdentity || profile.identityReference != nil
            profile.identityReference = nil
            if result.tlsProfiles == nil { result.tlsProfiles = [] }
            result.tlsProfiles?.append(profile)
        }
        let profileIDs = Dictionary(
            uniqueKeysWithValues: (incoming.authProfiles ?? []).map { ($0.id, UUID()) })
        var secretNames: [String: String] = [:]
        var used = Set(
            try (existing.namedSecrets ?? []).map {
                try NamedSecretResolver.environmentKey(for: $0.name)
            })
        for secret in incoming.namedSecrets ?? [] {
            var name = secret.name
            if used.contains(try NamedSecretResolver.environmentKey(for: name)) {
                name = String(name.prefix(100)) + "-import-" + UUID().uuidString.prefix(8)
            }
            used.insert(try NamedSecretResolver.environmentKey(for: name))
            secretNames[secret.name] = name
            if result.namedSecrets == nil { result.namedSecrets = [] }
            result.namedSecrets?.append(NamedSecret(name: name))
        }
        let secretPattern = try NSRegularExpression(
            pattern: #"\{\{\s*secret:([A-Za-z0-9_.-]+)\s*\}\}"#)
        func rewrite(_ text: String) -> String {
            guard !secretNames.isEmpty else { return text }
            var result = text
            for match in secretPattern.matches(
                in: text, range: NSRange(text.startIndex..., in: text)
            ).reversed() {
                guard let keyRange = Range(match.range(at: 1), in: text),
                    let range = Range(match.range, in: result),
                    let name = secretNames[String(text[keyRange])]
                else { continue }
                result.replaceSubrange(range, with: "{{secret:" + name + "}}")
            }
            return result
        }
        for var profile in incoming.authProfiles ?? [] {
            profile.id = profileIDs[profile.id]!
            profile.secretName = secretNames[profile.secretName] ?? profile.secretName
            profile.username = rewrite(profile.username)
            profile.apiKeyName = rewrite(profile.apiKeyName)
            if let name = profile.oauth?.clientSecretName {
                profile.oauth?.clientSecretName = secretNames[name] ?? name
            }
            profile.tokenExpiresAt = nil
            if result.authProfiles == nil { result.authProfiles = [] }
            result.authProfiles?.append(profile)
        }
        for var collection in incoming.collections {
            let original = collection.id
            collection.id = UUID()
            if let id = collection.authProfileID {
                collection.authProfileID = profileIDs[id] ?? UUID()
            }
            collections[original] = collection.id
            result.collections.append(collection)
        }
        let inherited = Dictionary(uniqueKeysWithValues: result.collections.map { ($0.id, $0) })
        let environmentIDs = Dictionary(
            uniqueKeysWithValues: incoming.environments.map { ($0.id, UUID()) })
        for var request in incoming.requests {
            if let scope = request.importedAccess {
                request.importedAccess = APIAccessScope(
                    origin: scope.origin,
                    environmentIDs: scope.environmentIDs?.map { environmentIDs[$0] ?? UUID() }
                        .sorted(),
                    collectionID: collections[scope.collectionID] ?? UUID(),
                    authProfileID: scope.authProfileID.flatMap { profileIDs[$0] },
                    tlsProfileID: scope.tlsProfileID.flatMap { tlsIDs[$0] },
                    extraHeaders: fields(scope.extraHeaders))
            }
            request.id = UUID()
            request.collectionID = request.collectionID.flatMap { collections[$0] }
            request.credential = ""
            if let id = request.apiLink?.sourceID {
                request.apiLink?.sourceID = sourceIDs[id]!
                request.apiLink?.baseline = Data()
            }
            request.graphql?.introspectOnEndpointChange = false
            request.inactiveGraphQL?.introspectOnEndpointChange = false
            request.preHook?.enabled = false
            request.postHook?.enabled = false
            if let id = request.tlsProfileID { request.tlsProfileID = tlsIDs[id] ?? UUID() }
            if let id = request.authProfileID { request.authProfileID = profileIDs[id] ?? UUID() }
            request.updateInheritedProfile(
                request.collectionID.flatMap { inherited[$0]?.authProfileID })
            request.url = rewrite(request.url)
            request.body = rewrite(request.body)
            request.username = rewrite(request.username)
            request.contentType = rewrite(request.contentType)
            request.binaryContentType = request.binaryContentType.map(rewrite)
            request.apiKeyName = request.apiKeyName.map(rewrite)
            func fields(_ fields: [Field]) -> [Field] {
                fields.map { field in
                    var copy = field
                    copy.name = rewrite(copy.name)
                    copy.value = rewrite(copy.value)
                    return copy
                }
            }
            request.headers = fields(request.headers)
            request.parameters = fields(request.parameters)
            request.pathParameters = request.pathParameters.map(fields)
            if var gql = request.graphql {
                gql.variables = rewrite(gql.variables)
                gql.query = rewrite(gql.query)
                request.graphql = gql
            }
            if var gql = request.inactiveGraphQL {
                gql.variables = rewrite(gql.variables)
                gql.query = rewrite(gql.query)
                request.inactiveGraphQL = gql
            }
            request.formFields = request.formFields.map(fields)
            request.multipartParts = request.multipartParts?.map { part in
                var copy = part
                copy.name = rewrite(copy.name)
                copy.value = rewrite(copy.value)
                copy.filename = rewrite(copy.filename)
                copy.contentType = rewrite(copy.contentType)
                return copy
            }
            result.requests.append(request)
        }
        let hasDefault = existing.environments.contains { $0.isDefault == true }
        for var environment in incoming.environments {
            if hasDefault {
                // Incoming roots lose their default status on merge. Their followers
                // stay pinned to that imported root, never to a local destination.
                if environment.isDefault == true { environment.isDefault = false }
                environment.followsWorkspaceDefault = false
            }
            environment.id = environmentIDs[environment.id]!
            environment.parentID = environment.parentID.flatMap { environmentIDs[$0] }
            environment.variables = environment.variables.map { field in
                var copy = field
                copy.value = rewrite(copy.value)
                return copy
            }
            result.environments.append(environment)
        }
        try WorkspaceFile.validate(result)
        return result
    }
}
