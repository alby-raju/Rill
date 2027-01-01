import Foundation

public enum APIDrift: String, Codable, Sendable {
    case added, changed, removed, locallyEdited, unchanged, configurationOnly
}
public struct APIDriftItem: Sendable {
    public let key: String
    public let state: APIDrift
}
public struct APIDriftReview: Sendable {
    public let key: String
    public let method: HTTPMethod
    public let baselinePosition: Int?
    public let candidatePosition: Int?
    public let definitionState: APIDrift
    public let workspaceState: APIDrift?
    public let linkedRequestID: UUID?
    /// Existing local consumers identified by definition ID and exact operation key.
    /// An edited example remains distinct from a newly added same-name operation.
    public let contractEnabled: Bool
    public let enabledChecks: Int
    public let captureIDs: [UUID]
    public let mocks: [MockUse]
    public struct MockUse: Sendable {
        public let projectID: UUID
        public let routeID: UUID
    }
}
// Keep operation keys separate from untrusted parameter names and paths. The
// legacy, bounded diagnostics are still available to text and CLI consumers.
public struct APIImportReviewNotes: Sendable {
    public enum Topic: CaseIterable, Sendable {
        case example, other, authentication, inputs, uploads, status
        init(_ gap: String) {
            if gap.hasPrefix("Review generated required ") {
                self = .inputs
            } else if gap.hasPrefix("No concrete documented success status") {
                self = .status
            } else if gap.hasPrefix("To include ") || gap.hasPrefix("Choose a file for ") {
                self = .uploads
            } else if gap.hasPrefix("Configure credentials for security scheme:")
                || gap.hasPrefix("OAuth/OpenID")
            {
                self = .authentication
            } else {
                self = .other
            }
        }
    }
    public struct Entry: Sendable {
        public let key: String
        public let details: [String]
    }
    public private(set) var entries: [Topic: [Entry]] = [:]
    public fileprivate(set) var notices: [String] = []
    public fileprivate(set) var newCollections: [String] = []
    public fileprivate(set) var renamedCollections = false
    public private(set) var checkedExamples = 0

    // Evaluate generated examples before access is applied, never a saved or
    // authenticated request. Parse the snapshot only once for the entire batch.
    fileprivate mutating func checkExamples(_ definition: APIDefinition) throws {
        let root = try JSONValueParser(definition.source.snapshot).parse()
        for operation in definition.operations {
            try Task.checkCancellation()
            let details: [String]
            do {
                let report = try definition.checkOperation(operation, root: root)
                // Missing sign-in and missing 2xx examples have dedicated groups.
                details = report.checks.filter {
                    !$0.passed && !$0.title.hasPrefix("Contract security presence")
                        && !$0.title.hasPrefix("Document a concrete 2xx response")
                }.prefix(9).map { String($0.title.prefix(500)) }
                checkedExamples += 1
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                details = [
                    "Rill could not generate or check this example. Review its schema and parameters."
                ]
            }
            if !details.isEmpty {
                entries[.example, default: []].append(Entry(key: operation.key, details: details))
            }
        }
    }

    fileprivate mutating func record(_ gaps: [String], key: String) {
        for (topic, details) in Dictionary(grouping: gaps, by: Topic.init) {
            entries[topic, default: []].append(Entry(key: key, details: details))
        }
    }
}
public struct APIImportPlan: Sendable {
    public let notes: APIImportReviewNotes
    private let baseline: Workspace
    private let updated: Workspace
    public let changes: [APIDriftItem]
    public let review: [APIDriftReview]
    public let warnings: [String]
    public let sourceID: UUID
    public let accessSummary: [String]
    let stagedSecrets: [UUID: String]
    public init(
        _ definition: APIDefinition, current: Workspace, refreshing sourceID: UUID? = nil,
        access: APIImportAccess? = nil, checkExamples: Bool = false
    )
        throws
    {
        try WorkspaceFile.validate(current)
        baseline = current
        let id = sourceID ?? definition.source.id
        self.sourceID = id
        let oldSource = (current.apiDefinitions ?? []).first { $0.id == id }
        if sourceID != nil && oldSource == nil { throw SchemaError.invalid }
        let old = try oldSource.map {
            try APIDefinitionLoader.parse($0.snapshot, location: $0.location, sourceID: id)
        }
        let prior = Dictionary(uniqueKeysWithValues: (old?.operations ?? []).map { ($0.key, $0) })
        let new = Dictionary(uniqueKeysWithValues: definition.operations.map { ($0.key, $0) })
        let keys = Set(prior.keys).union(new.keys).sorted()
        let snapshotChanged = oldSource?.snapshot != definition.source.snapshot
        func definitionState(_ key: String) -> APIDrift {
            guard let operation = new[key] else { return .removed }
            guard let previous = prior[key] else { return .added }
            if previous.fingerprint != operation.fingerprint { return .changed }
            return snapshotChanged ? .configurationOnly : .unchanged
        }
        var result = current
        guard access == nil || (sourceID == nil && oldSource == nil) else {
            throw APIAccessError.stale
        }
        let setup = try access?.prepare(definition, workspace: &result)
        stagedSecrets = setup?.credentials ?? [:]
        accessSummary = setup?.summary ?? []
        var changes: [APIDriftItem] = []
        var warnings = definition.warnings
        var notes = APIImportReviewNotes()
        if checkExamples { try notes.checkExamples(definition) }
        notes.notices = definition.warnings.filter { $0 != APIDefinitionLoader.sampleNotice }
        var collections: [String: UUID] = [:]
        var names = Set(current.collections.map(\.name))
        for operation in definition.operations where collections[operation.group] == nil {
            let name = definition.source.title + " / " + operation.group
            let reference = current.requests.first {
                $0.apiLink?.sourceID == id
                    && new[$0.apiLink!.operationKey]?.group == operation.group
            }
            let savedCollection = reference?.apiLink.flatMap {
                try? JSONDecoder().decode(RequestDraft.self, from: $0.baseline)
            }?.collectionID
            if let savedCollection,
                current.collections.contains(where: { $0.id == savedCollection })
            {
                collections[operation.group] = savedCollection
            } else if let collection = current.collections.first(where: { collection in
                collection.name == name
                    && current.requests.contains {
                        $0.collectionID == collection.id && $0.apiLink?.sourceID == id
                    }
            }) {
                collections[operation.group] = collection.id
            } else {
                // An empty folder has no source link. Never inherit an unrelated
                // folder's access or change its contents on the strength of a name.
                var distinct = name
                var suffix = 2
                while !names.insert(distinct).inserted {
                    distinct = name + " (\(suffix))"
                    suffix += 1
                    notes.renamedCollections = true
                }
                notes.newCollections.append(distinct)
                let collection = RequestCollection(name: distinct)
                collections[operation.group] = collection.id
                result.collections.append(collection)
            }
        }
        var linkedRequestIDs: [String: UUID] = [:]
        for key in keys {
            try Task.checkCancellation()
            let linked = result.requests.indices.filter {
                result.requests[$0].apiLink?.sourceID == id
                    && result.requests[$0].apiLink?.operationKey == key
            }
            guard linked.count <= 1 else { throw SchemaError.invalid }
            let index = linked.first
            if let index { linkedRequestIDs[key] = result.requests[index].id }
            if let operation = new[key] {
                var generated = operation.request
                generated.collectionID = collections[operation.group]
                if let index {
                    let existing = result.requests[index]
                    var snapshot = existing
                    snapshot.apiLink = nil
                    let encoded = try APIImportPlan.encode(snapshot)
                    if encoded != existing.apiLink?.baseline {
                        changes.append(APIDriftItem(key: key, state: .locallyEdited))
                        continue
                    }
                    generated.id = existing.id
                    let upstream = definitionState(key)
                    let drift = upstream == .added ? .changed : upstream
                    changes.append(APIDriftItem(key: key, state: drift))
                    // Preserve unchanged local values and identities even when unrelated source metadata changes.
                    if drift == .unchanged { continue }
                    generated.apiLink = APIRequestLink(
                        sourceID: id, operationKey: key, baseline: try Self.encode(generated))
                    result.requests[index] = generated
                } else {
                    // Keep user choices separate from the spec baseline so refresh preserves them.
                    var baseline = operation.original ?? generated
                    baseline.collectionID = generated.collectionID
                    baseline.id = generated.id
                    if let auth = setup?.auth[key] {
                        generated.authProfileID = auth
                        generated.inheritsCollectionAuth = false
                        for field in setup?.extra[key] ?? [] {
                            guard
                                !generated.headers.contains(where: {
                                    $0.name.caseInsensitiveCompare(field.name) == .orderedSame
                                })
                            else { throw APIAccessError.unsafeKey }
                            generated.headers.append(field)
                        }
                    }
                    if let tls = setup?.tls[key] { generated.tlsProfileID = tls }
                    if generated.authProfileID != nil || generated.tlsProfileID != nil {
                        guard let collection = generated.collectionID,
                            let url = URL(string: generated.url),
                            let origin = HTTPSOrigin(url: url)?.displayOrigin
                        else { throw APIAccessError.server }
                        generated.importedAccess = APIAccessScope(
                            origin: origin, environmentIDs: access?.selectedEnvironments?.sorted(),
                            collectionID: collection, authProfileID: generated.authProfileID,
                            tlsProfileID: generated.tlsProfileID,
                            extraHeaders: setup?.extra[key] ?? [])
                    }
                    generated.apiLink = APIRequestLink(
                        sourceID: id, operationKey: key, baseline: try Self.encode(baseline))
                    result.requests.append(generated)
                    changes.append(APIDriftItem(key: key, state: .added))
                }
                let gaps = operation.remainingGaps(signedIn: generated.authProfileID != nil)
                notes.record(gaps, key: key)
                if warnings.count < 100 {
                    warnings +=
                        gaps
                        .prefix(min(8, 100 - warnings.count)).map {
                            key + ": " + $0
                        }
                }
            } else if let index {
                var existing = result.requests[index]
                existing.apiLink = nil
                if try Self.encode(existing) == result.requests[index].apiLink?.baseline {
                    result.requests.remove(at: index)
                    changes.append(APIDriftItem(key: key, state: .removed))
                } else {
                    result.requests[index].apiLink = nil
                    changes.append(APIDriftItem(key: key, state: .locallyEdited))
                    let notice =
                        "Removed operation kept as an unlinked locally edited request: " + key
                    warnings.append(notice)
                    notes.notices.append(notice)
                }
            }
        }
        var source = definition.source
        source.id = id
        if result.apiDefinitions == nil { result.apiDefinitions = [] }
        result.apiDefinitions?.removeAll { $0.id == id }
        result.apiDefinitions?.append(source)
        try WorkspaceFile.validate(result)
        _ = try WorkspaceFile.encode(result)
        updated = result
        self.changes = changes
        let workspaceStates = Dictionary(uniqueKeysWithValues: changes.map { ($0.key, $0.state) })
        let baselinePositions = Self.positions(old?.operations ?? [])
        let candidatePositions = Self.positions(definition.operations)
        let linked = Dictionary(uniqueKeysWithValues: current.requests.map { ($0.id, $0) })
        var mocks: [String: [APIDriftReview.MockUse]] = [:]
        for project in current.mockProjects ?? [] {
            for route in project.routes {
                guard let origin = route.origin, origin.kind == .definition, origin.sourceID == id
                else { continue }
                mocks[origin.operation, default: []].append(
                    .init(projectID: project.id, routeID: route.id))
            }
        }
        review = keys.compactMap { key in
            guard let operation = new[key] ?? prior[key] else { return nil }
            let request = linkedRequestIDs[key].flatMap { linked[$0] }
            let assertions = (request?.assertions ?? []).filter(\.enabled).count
            let checks =
                assertions + (request?.expectedStatus.isEmpty == false ? 1 : 0)
                + (request?.bodyContains.isEmpty == false ? 1 : 0)
            return APIDriftReview(
                key: key, method: operation.request.method,
                baselinePosition: baselinePositions[key],
                candidatePosition: candidatePositions[key], definitionState: definitionState(key),
                workspaceState: workspaceStates[key], linkedRequestID: linkedRequestIDs[key],
                contractEnabled: request?.apiLink?.checkContract == true,
                enabledChecks: checks,
                captureIDs: (request?.extractions ?? []).filter(\.enabled).map(\.id),
                mocks: mocks[key] ?? [])
        }
        self.notes = notes
        self.warnings = Array(warnings.prefix(100))
    }
    private static func positions(_ operations: [APIOperation]) -> [String: Int] {
        Dictionary(
            uniqueKeysWithValues: operations.enumerated().map { ($0.element.key, $0.offset + 1) })
    }
    static func encode(_ request: RequestDraft) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(request)
    }
    /// Build from the candidate definition, never from an edited local draft.
    /// Existing operation IDs remain comparable across before/after contract runs.
    public func impactedExamples() throws -> Workspace {
        guard let source = updated.apiDefinitions?.first(where: { $0.id == sourceID }) else {
            throw SchemaError.invalid
        }
        let candidate = try APIDefinitionLoader.parse(
            source.snapshot, location: "Reviewed definition", sourceID: sourceID)
        let operations = Dictionary(uniqueKeysWithValues: candidate.operations.map { ($0.key, $0) })
        var examples = Workspace()
        examples.apiDefinitions = [candidate.source]
        let group = RequestCollection(name: "Reviewed changes")
        examples.collections = [group]
        for change in review
        where change.definitionState == .changed || change.definitionState == .added
            || change.workspaceState == .locallyEdited
        {
            try Task.checkCancellation()
            guard var draft = operations[change.key]?.request else { continue }
            draft.id = change.linkedRequestID ?? RunSources.id("review/\(sourceID)/\(change.key)")
            draft.collectionID = group.id
            draft.apiLink = APIRequestLink(
                sourceID: sourceID, operationKey: change.key, baseline: try Self.encode(draft))
            examples.requests.append(draft)
        }
        guard !examples.requests.isEmpty else { throw SchemaError.invalid }
        try WorkspaceFile.validate(examples)
        return examples
    }
    public func impactedMocks() throws -> MockProject {
        let examples = try impactedExamples()
        guard let source = examples.apiDefinitions?.first else { throw SchemaError.invalid }
        let definition = try APIDefinitionLoader.parse(
            source.snapshot, location: source.location, sourceID: sourceID)
        let keys = Set(examples.requests.compactMap { $0.apiLink?.operationKey })
        let scoped = APIDefinition(
            source: definition.source,
            operations: definition.operations.filter { keys.contains($0.key) }, warnings: [])
        let routes = try DefinitionMocks.routes(scoped, seed: 0)
        guard routes.count == keys.count else { throw SchemaError.invalid }
        try MockServer.validate(routes)
        return MockProject(name: "Reviewed changes", routes: routes)
    }
    public func applying(to current: Workspace) throws -> Workspace {
        guard !current.needsSave(comparedTo: baseline) else { throw WorkspaceError.conflict }
        var copy = updated
        copy.history = current.history
        return copy
    }
}
