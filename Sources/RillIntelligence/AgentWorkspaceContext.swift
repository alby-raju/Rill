import Foundation
import RillCore

/// Local inventory for resolving a proposed subject or offering a picker.
/// No inventory, identifier or request contents cross the provider boundary.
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
        let parent: Target?

        init(_ name: String, parent: Target? = nil) {
            self.name = name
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

    package enum TitleMatch: Equatable, Sendable {
        case invalid, missing, ambiguous, unique(Target)
    }

    /// Bind only a literal from this turn. When a parent is supplied, resolve
    /// it independently before considering any of its members.
    package static func resolve(
        _ action: AgentWorkspaceAction, in turn: AgentConversation, workspace: Workspace
    ) -> TitleMatch {
        resolve(
            name: action.name, collection: action.collection, kind: action.targetKind,
            in: workspace, source: turn.literals)
    }

    package static func resolve(
        _ call: AgentToolCall, kind: Kind, in workspace: Workspace
    ) -> TitleMatch {
        guard let source = call.titleSource, call.collection.isEmpty || kind == .request else {
            return .invalid
        }
        return resolve(
            name: call.target, collection: call.collection, kind: kind, in: workspace,
            source: source)
    }

    private static func resolve(
        name: String, collection: String, kind: Kind?, in workspace: Workspace, source: String
    ) -> TitleMatch {
        var literals = source
        var parent: UUID?
        if !collection.isEmpty {
            // Reserve the longer title first. A parent can contain the entire
            // request title or vice versa. Neither field may borrow the other's span.
            let parentFirst = collection.count >= name.count
            let first = parentFirst ? collection : name
            let second = parentFirst ? name : collection
            guard let a = AgentWorkspaceAction.titleSpan(first, in: literals),
                let b = AgentWorkspaceAction.titleSpan(second, in: literals, excluding: a)
            else { return .invalid }
            let parentText = literals.replacingCharacters(in: parentFirst ? b : a, with: "\0")
            let match = resolve(
                named: collection, kind: .collection, in: workspace, literals: parentText)
            guard case .unique(.collection(let id)) = match else { return match }
            parent = id
            literals.replaceSubrange(parentFirst ? a : b, with: "\0")
        }
        return resolve(
            named: name, kind: kind, in: workspace, literals: literals,
            parent: parent)
    }

    /// Keep at most one candidate, even when the entire workspace is in scope.
    /// A longer title covering the same words can block a match, never select
    /// a different target. Quotation marks delimit an explicit shorter title.
    static func resolve(
        named name: String, kind: Kind?, in workspace: Workspace, literals: String,
        parent: UUID? = nil
    ) -> TitleMatch {
        guard RunConsole.label(name, limit: 128) == name,
            let span = AgentWorkspaceAction.titleSpan(name, in: literals)
        else { return .invalid }
        let quoted = String(literals[span]).caseInsensitiveCompare(name) != .orderedSame
        func obscures(_ other: String) -> Bool {
            guard !quoted, other.range(of: name, options: .caseInsensitive) != nil else {
                return false
            }
            return AgentWorkspaceAction.titleSpan(other, in: literals, enclosing: span) != nil
        }
        var candidate: Target?
        if kind != .request && parent == nil {
            for group in workspace.collections {
                guard group.name.caseInsensitiveCompare(name) == .orderedSame else {
                    if obscures(group.name) { return .ambiguous }
                    continue
                }
                guard candidate == nil else { return .ambiguous }
                guard RunConsole.label(group.name, limit: 128) == group.name else {
                    return .invalid
                }
                candidate = .collection(group.id)
            }
        }
        if kind != .collection {
            for request in workspace.requests where parent == nil || request.collectionID == parent
            {
                guard request.name.caseInsensitiveCompare(name) == .orderedSame else {
                    if obscures(request.name) { return .ambiguous }
                    continue
                }
                guard candidate == nil else { return .ambiguous }
                guard RunConsole.label(request.name, limit: 128) == request.name else {
                    return .invalid
                }
                candidate = .request(request.id)
            }
        }
        return candidate.map(TitleMatch.unique) ?? .missing
    }
}

extension AgentWorkspaceAction {
    package var targetKind: AgentWorkspaceContext.Kind? {
        if edit != nil || source == .request || !collection.isEmpty { return .request }
        return source == .collection ? .collection : nil
    }
}
