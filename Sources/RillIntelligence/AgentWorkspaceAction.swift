import Foundation
import RillCore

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
            fields.count == (operation == .edit ? 6 : operation == .load ? 7 : 5),
            let source = object["source"]?.string.flatMap(Source.init(rawValue:)),
            let name = object["name"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
            let collection = object["collection"]?.string?.trimmingCharacters(
                in: .whitespacesAndNewlines),
            name.utf8.count <= 256, collection.utf8.count <= 256,
            collection.isEmpty || (!name.isEmpty && (source == .request || source == .named)),
            name.isEmpty || source == .named || source == .request || source == .collection
        else { throw ProposalFailure.response }
        if operation == .edit {
            guard [.request, .named, .current, .previous, .unspecified].contains(source),
                let proposal = object["edit"]
            else { throw ProposalFailure.response }
            guard let change = try? AgentDraftEdit(proposal) else { throw ProposalFailure.response }
            try change.validateReference(in: user, request: name, collection: collection)
            edit = change
        } else {
            edit = nil
        }
        self.operation = operation
        self.source = source
        self.name = name
        self.collection = collection
        switch operation {
        case .load:
            guard case .number(let n)? = object["count"], let count = Int(n),
                case .number(let c)? = object["concurrency"], let concurrency = Int(c)
            else { throw ProposalFailure.response }
            let proposed = AgentIntent(kind: .load, count: count, concurrency: concurrency)
            guard proposed.valid else { throw ProposalFailure.limit }
            intent = proposed
        case .run: intent = AgentIntent(kind: .run)
        default: intent = nil
        }
    }

    /// A suggestion copied from history, or a guessed parent, needs an explicit choice.
    public func hasGroundedName(in text: String) -> Bool {
        Self.maskingTitles(in: text, first: name, second: collection) != nil
    }

    /// Candidates are argument literals only. They never select a tool or a target.
    package static func methodLiterals(in message: String) -> [String] {
        HTTPMethod.allCases.map(\.rawValue).filter { titleSpan($0, in: message) != nil }
    }

    /// For a draft with no proposed method, prefer HTTP's uppercase spelling over
    /// ordinary words in the same message. Preserve lowercase shorthand, but a
    /// sentence-initial “Put” alone is insufficient to infer a PUT request.
    /// Callers reserve the new title and its parent before checking the remainder.
    package static func draftMethodLiterals(in message: String) -> [String] {
        let verbs = HTTPMethod.allCases.map(\.rawValue)
        let explicit = verbs.filter { titleSpan($0, in: message, caseSensitive: true) != nil }
        if !explicit.isEmpty { return explicit }
        return verbs.filter {
            titleSpan($0.lowercased(), in: message, caseSensitive: true) != nil
        }
    }

    /// Match both titles against the same user turn. Reserve the longer span first so
    /// “Login” cannot be counted twice when it also occurs in “Login Services”.
    package static func maskingTitles(
        in text: String, first: String, second: String, third: String = ""
    )
        -> String?
    {
        guard !first.isEmpty else { return nil }
        let titles = [first, second, third].filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        var result = text
        for title in titles {
            guard !title.contains("\0"), let span = titleSpan(title, in: result) else { return nil }
            result.replaceSubrange(span, with: "\0")
        }
        // An identifier such as “v2” inside a title must never count as traffic.
        return result.replacingOccurrences(of: "\0", with: "request")
    }

    static func titleSpan(
        _ title: String, in text: String, excluding reserved: Range<String.Index>? = nil,
        enclosing inner: Range<String.Index>? = nil, caseSensitive: Bool = false
    ) -> Range<String.Index>? {
        guard !title.isEmpty, !title.contains("\0") else { return nil }
        let quotes: [Character: Character] = ["\"": "\"", "'": "'", "“": "”", "‘": "’", "«": "»"]
        func boundary(_ character: Character) -> Bool {
            character.isWhitespace || ".,!?:;()[]{}".contains(character)
        }
        var start = text.startIndex
        while start < text.endIndex,
            let match = text.range(
                of: title, options: caseSensitive ? .literal : .caseInsensitive,
                range: start..<text.endIndex)
        {
            var span = match
            if let left = text[..<match.lowerBound].last, let right = quotes[left],
                text[match.upperBound...].first == right
            {
                span = text.index(before: match.lowerBound)..<text.index(after: match.upperBound)
            }
            if reserved?.overlaps(span) != true,
                inner.map({ span.lowerBound <= $0.lowerBound && span.upperBound >= $0.upperBound })
                    ?? true,
                text[..<span.lowerBound].last.map(boundary) ?? true,
                text[span.upperBound...].first.map(boundary) ?? true
            {
                return span
            }
            start = text.index(after: match.lowerBound)
        }
        return nil
    }
}
