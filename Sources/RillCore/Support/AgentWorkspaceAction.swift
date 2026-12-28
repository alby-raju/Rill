import Foundation

/// The model identifies the operation and quotes a name from the user's message.
/// Identifiers, URLs, actual matches and approval are kept on the client.
public struct AgentWorkspaceAction: Equatable, Sendable {
    public enum Operation: String, Sendable { case run, load, explain, results, edit }
    public enum Source: String, Sendable {
        case unspecified, named, request, collection, allCollections, current, previous, address,
            attachment
    }

    public let operation: Operation
    public let source: Source
    public let name: String
    public let collection: String
    public let intent: AgentIntent?
    public let edit: AgentDraftEdit?

    init(_ object: JSONValue, user: String) throws {
        guard let fields = object.object,
            let operation = object["operation"]?.string.flatMap(Operation.init(rawValue:)),
            fields.count == (operation == .edit ? 6 : 5),
            let source = object["source"]?.string.flatMap(Source.init(rawValue:)),
            let name = object["name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
            let collection = object["collection"]?.string?.trimmingCharacters(
                in: .whitespacesAndNewlines),
            name.utf8.count <= 256, collection.utf8.count <= 256,
            collection.isEmpty || (!name.isEmpty && (source == .request || source == .named)),
            name.isEmpty || source == .named || source == .request || source == .collection
        else { throw AgentPlanner.Failure.response }
        if operation == .edit {
            guard [.request, .named, .current, .previous, .unspecified].contains(source),
                let proposal = object["edit"]
            else { throw AgentPlanner.Failure.response }
            let change = try AgentDraftEdit(proposal)
            try change.validateReference(in: user)
            edit = change
        } else {
            edit = nil
        }
        self.operation = operation
        self.source = source
        self.name = name
        self.collection = collection
        if operation == .run || operation == .load {
            let quantities = Self.maskingTitles(in: user, first: name, second: collection) ?? user
            intent = try AgentPlanner.workspaceTraffic(
                quantities, proposed: operation == .load ? .load : .run)
        } else {
            intent = nil
        }
    }

    /// A suggestion copied from history, or a guessed parent, needs an explicit choice.
    public func hasGroundedName(in text: String) -> Bool {
        Self.maskingTitles(in: text, first: name, second: collection) != nil
    }

    /// Match both titles against the same user turn. Reserve the longer span first so
    /// “Login” cannot be counted twice when it also occurs in “Login Services”.
    static func maskingTitles(in text: String, first: String, second: String) -> String? {
        guard !first.isEmpty else { return nil }
        let titles = [first, second].filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        var result = text
        for title in titles {
            guard !title.contains("\0"), let span = titleSpan(title, in: result) else { return nil }
            result.replaceSubrange(span, with: "\0")
        }
        // An identifier such as “v2” inside a title must never count as traffic.
        return result.replacingOccurrences(of: "\0", with: "request")
    }

    static func titleSpan(_ title: String, in text: String) -> Range<String.Index>? {
        guard !title.isEmpty else { return nil }
        let quotes: [Character: Character] = ["\"": "\"", "'": "'", "“": "”", "‘": "’", "«": "»"]
        func boundary(_ character: Character) -> Bool {
            character.isWhitespace || ".,!?:;()[]{}".contains(character)
        }
        var start = text.startIndex
        while start < text.endIndex,
            let match = text.range(
                of: title, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                range: start..<text.endIndex)
        {
            var span = match
            if let left = text[..<match.lowerBound].last, let right = quotes[left],
                text[match.upperBound...].first == right
            {
                span = text.index(before: match.lowerBound)..<text.index(after: match.upperBound)
            }
            if text[..<span.lowerBound].last.map(boundary) ?? true,
                text[span.upperBound...].first.map(boundary) ?? true
            {
                return span
            }
            start = text.index(after: match.lowerBound)
        }
        return nil
    }
}
