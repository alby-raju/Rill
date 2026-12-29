import Foundation

/// Derived from the parsed request and import policy only. Never stat an upload path
/// or resolve a credential to produce these findings.
public enum RequestImportFinding: String, Sendable, CaseIterable {
    case remapped = "New ID"
    case missingUpload = "Select an upload"
    case uploadReference = "Upload metadata only"
    case scriptsDisabled = "Foreign scripts disabled"
    case hooksDisabled = "Native hooks disabled"
    case scriptsOmitted = "Scripts and tests omitted"
    case transportOmitted = "Transport settings omitted"
    case examplesOmitted = "Response examples omitted"
    case credentialOmitted = "Credential discarded"
    case credentialStaged = "Credential staged on Apply"
    case sourceRemapped = "Definition link remapped"
    case introspectionOff = "Automatic introspection disabled"
    case clientIdentity = "Choose a local client identity"

    static func groups(
        in workspace: Workspace, foreign: Bool = false,
        extra: [UUID: Set<Self>] = [:]
    ) -> [[Self]] {
        let identity = Set(
            (workspace.tlsProfiles ?? []).filter {
                $0.requiresClientIdentity || $0.identityReference != nil
            }.map(\.id))
        return workspace.requests.prefix(30).map { request in
            var found = extra[request.id] ?? []
            found.insert(.remapped)
            func upload(_ file: UploadFileReference?) {
                if let file, file.fileID != 0, file.modificationDate != .distantPast {
                    found.insert(.uploadReference)
                } else {
                    found.insert(.missingUpload)
                }
            }
            if request.bodyMode == .binary || request.binaryFile != nil {
                upload(request.binaryFile)
            }
            for part in request.multipartParts ?? [] where part.kind == .file { upload(part.file) }
            if request.foreignScripts?.isEmpty == false { found.insert(.scriptsDisabled) }
            if request.preHook != nil || request.postHook != nil { found.insert(.hooksDisabled) }
            if !request.credential.isEmpty {
                found.insert(foreign ? .credentialStaged : .credentialOmitted)
            }
            if request.apiLink != nil { found.insert(.sourceRemapped) }
            if request.graphql?.introspectOnEndpointChange == true
                || request.inactiveGraphQL?.introspectOnEndpointChange == true
            {
                found.insert(.introspectionOff)
            }
            if let id = request.tlsProfileID, identity.contains(id) {
                found.insert(.clientIdentity)
            }
            return Self.allCases.filter(found.contains)
        }
    }
}

public struct WorkspaceImportPreview: Sendable {
    public let collections: Int
    public let requests: Int
    public let environments: Int
    public let profiles: Int
    public let tlsProfiles: Int
    public let secretDescriptors: Int
    public let requestFindings: [[RequestImportFinding]]
    public let requestNames: [String]
    public let warnings: [String]
}
public struct WorkspaceImportPlan: Sendable {
    private let baseline: Workspace
    private let merged: Workspace
    public let preview: WorkspaceImportPreview
    let addedRequestIDs: Set<UUID>
    public init(
        incoming: Workspace, current: Workspace,
        metadata: WorkspaceMetadataSelection? = nil
    ) throws {
        baseline = current
        merged = try WorkspaceImport.merging(incoming, into: current, metadata: metadata)
        addedRequestIDs = Set(merged.requests.map(\.id)).subtracting(current.requests.map(\.id))
        var disk = merged
        disk.history = []
        for index in disk.requests.indices { disk.requests[index].credential = "" }
        _ = try WorkspaceFile.encode(disk)
        var warnings = [
            "Imported identities are regenerated. Existing requests and drafts are retained.",
            "Headers, URLs, bodies and environment values remain plain text and may contain secrets.",
        ]
        if !(incoming.authProfiles ?? []).isEmpty {
            warnings.append(
                "Auth references may use configured local/process providers. No requests are sent until you choose Send."
            )
        }
        if incoming.requests.contains(where: { !$0.credential.isEmpty }) {
            warnings.append(
                "Incoming request passwords/tokens are discarded; configure auth locally after import."
            )
        }
        if !(incoming.namedSecrets ?? []).isEmpty {
            warnings.append(
                "Named-secret descriptors get fresh Keychain identities; configure their values locally. Colliding names and references are renamed."
            )
        }
        if (incoming.tlsProfiles ?? []).contains(where: {
            $0.requiresClientIdentity || $0.identityReference != nil
        }) {
            warnings.append(
                "Client identities must be selected locally; foreign Keychain references are removed."
            )
        }
        if (incoming.tlsProfiles ?? []).contains(where: { $0.mode == .insecure }) {
            warnings.append(
                "The import includes insecure TLS profiles. They remain visibly marked and desktop Send requires confirmation."
            )
        }
        if incoming.requests.contains(where: {
            $0.binaryFile != nil || ($0.multipartParts ?? []).contains(where: { $0.file != nil })
        }) {
            warnings.append(
                "File references are retained, not read or attached. Send verifies local file identity/size/time before reading."
            )
        }
        if incoming.requests.contains(where: { !($0.foreignScripts ?? []).isEmpty }) {
            warnings.append(
                "Foreign script source remains disabled review material; it may contain secrets and stays plain text in native exports/backups."
            )
        }
        if incoming.requests.contains(where: { $0.preHook != nil || $0.postHook != nil }) {
            warnings.append(
                "Native hook sources remain plain text and are disabled on import. Review before explicitly enabling them."
            )
        }
        if !(incoming.apiDefinitions ?? []).isEmpty {
            warnings.append(
                "API definition snapshots and examples remain plain text. Source links are remapped and generation baselines reset for refresh review; contract checks use imported snapshots."
            )
        }
        if !(incoming.mockProjects ?? []).isEmpty {
            warnings.append(
                "Mock projects and unapplied JSON drafts are imported as plain text. No listeners start automatically."
            )
        }
        if !incoming.history.isEmpty {
            warnings.append("Incoming response history is not imported.")
        }
        preview = WorkspaceImportPreview(
            collections: incoming.collections.count, requests: incoming.requests.count,
            environments: incoming.environments.count, profiles: incoming.authProfiles?.count ?? 0,
            tlsProfiles: incoming.tlsProfiles?.count ?? 0,
            secretDescriptors: incoming.namedSecrets?.count ?? 0,
            requestFindings: RequestImportFinding.groups(in: incoming),
            requestNames: incoming.requests.prefix(30).map {
                $0.name.utf8.count > 512
                    ? String(decoding: $0.name.utf8.prefix(512), as: UTF8.self) + "…" : $0.name
            }, warnings: warnings)
    }
    public func applying(to current: Workspace) throws -> Workspace {
        guard !current.needsSave(comparedTo: baseline) else { throw WorkspaceError.conflict }
        var applied = merged
        // Responses can arrive during preview without becoming workspace edits.
        applied.history = current.history
        return applied
    }
}
