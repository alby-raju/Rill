import Foundation

/// Local snapshot for resolving a name supplied by a model. The index has no
/// prompt, intent or serialization API and holds no request contents or history.
public struct AgentWorkspaceContext: Sendable {
    public enum Kind: String, Codable, Sendable { case request, collection }

    // Request and collection UUIDs are unique within their own namespace only.
    public enum Target: Hashable, Sendable {
        case request(UUID), collection(UUID)

        public var kind: Kind {
            switch self {
            case .request: .request
            case .collection: .collection
            }
        }

        public var id: UUID {
            switch self {
            case .request(let id), .collection(let id): id
            }
        }
    }

    private struct Entry: Sendable {
        let name: String
        let key: String?
        let parent: Target?

        init(_ name: String, parent: Target? = nil) {
            self.name = name
            key = AgentWorkspaceContext.key(name)
            self.parent = parent
        }
    }

    /// Complete sidebar order, including closed requests and collapsed collections.
    public let targets: [Target]
    private let entries: [Target: Entry]

    public init(workspace: Workspace) {
        var index: [Target: Entry] = [:]
        var grouped: [UUID?: [Target]] = [:]
        for request in workspace.requests {
            let target = Target.request(request.id)
            index[target] = Entry(request.name, parent: request.collectionID.map(Target.collection))
            grouped[request.collectionID, default: []].append(target)
        }
        var order: [Target] = []
        for group in workspace.collections {
            let target = Target.collection(group.id)
            index[target] = Entry(group.name)
            order.append(target)
            order.append(contentsOf: grouped[group.id] ?? [])
        }
        order.append(contentsOf: grouped[nil] ?? [])
        targets = order
        entries = index
    }

    public func contains(_ target: Target) -> Bool { entries[target] != nil }

    public func name(of target: Target) -> String? { entries[target]?.name }

    public func collection(of target: Target) -> Target? { entries[target]?.parent }

    public func isExact(_ target: Target, name: String) -> Bool {
        guard let key = Self.key(name) else { return false }
        return entries[target]?.key == key
    }

    /// Search structured title fields only. A collection qualifier is a strict
    /// scope, never a fallback hint. Nonexact candidates require a user choice.
    public func matches(name: String, kind: Kind? = nil, collection: String? = nil) -> [Target] {
        guard let key = Self.key(name) else { return [] }
        let parent = collection.flatMap(Self.key)
        if collection != nil && parent == nil { return [] }

        let candidates = targets.filter { target in
            guard kind == nil || kind == target.kind else { return false }
            guard let parent else { return true }
            guard let group = entries[target]?.parent else { return false }
            return entries[group]?.key == parent
        }
        let exact = candidates.filter { entries[$0]?.key == key }
        if !exact.isEmpty { return exact }

        let terms = Self.terms(key)
        guard !terms.isEmpty else { return [] }
        let partial = candidates.filter { target in
            guard let title = entries[target]?.key else { return false }
            return terms.isSubset(of: Self.terms(title))
        }
        guard partial.isEmpty, (4...64).contains(key.count) else { return partial }

        return candidates.filter { target in
            guard let title = entries[target]?.key else { return false }
            return Self.oneEditApart(key, title)
        }
    }

    // Keep the original identifier accessible even for an oversized label.
    // Never mistake a truncated prefix of a title for an exact match.
    private static func key(_ title: String) -> String? {
        guard title.utf8.count <= 1024 else { return nil }
        let normalized = title.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        ).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return normalized.isEmpty ? nil : normalized
    }

    private static func terms(_ title: String) -> Set<Substring> {
        Set(title.split { !$0.isLetter && !$0.isNumber })
    }

    /// Compare short titles in linear time, allowing a single insertion,
    /// omission, substitution or adjacent transposition for suggestions.
    private static func oneEditApart(_ query: String, _ title: String) -> Bool {
        guard abs(query.count - title.count) <= 1 else { return false }
        let offset = zip(query, title).prefix { left, right in left == right }.count
        let a = query.dropFirst(offset)
        let b = title.dropFirst(offset)
        if a.count != b.count {
            return a.count > b.count ? a.dropFirst() == b : b.dropFirst() == a
        }
        if a.dropFirst() == b.dropFirst() { return true }
        return a.prefix(2).elementsEqual(b.prefix(2).reversed()) && a.dropFirst(2) == b.dropFirst(2)
    }
}
