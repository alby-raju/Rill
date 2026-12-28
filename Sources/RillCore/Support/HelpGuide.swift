import Foundation

/// Only the guide shipped in the app can supply chat answers, references or suggestions.
/// Markdown in the repository is generated from the same records.
public struct HelpSection: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let category: String
    public let icon: String
    public let keywords: String
    public let aliases: [String]?
    public let body: String
    public let steps: [String]
    public let note: String?
    public let related: [String]
    public let prompt: String?

    public var answer: String {
        let list = steps.enumerated().map { "\($0.offset + 1). \($0.element)" }
        return [body, list.joined(separator: "\n"), note].compactMap { $0 }.joined(
            separator: "\n\n")
    }
}

public struct HelpGuide: Sendable {
    public static let bundled: HelpGuide = {
        guard let url = RillResources.url(forResource: "Help", withExtension: "json"),
            let data = try? BoundedFileInput.read(url, limit: 512 * 1024),
            let guide = try? HelpGuide(data: data)
        else { return HelpGuide(sections: []) }
        return guide
    }()

    public let sections: [HelpSection]
    private let index: [Entry]
    public init(data: Data) throws {
        guard data.count <= 512 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let rows = try JSONDecoder().decode([HelpSection].self, from: data)
        let ids = Set(rows.map(\.id))
        guard !rows.isEmpty, ids.count == rows.count,
            rows.allSatisfy({
                !$0.title.isEmpty && !$0.steps.isEmpty && $0.answer.utf8.count <= 3000
                    && Set($0.related).isSubset(of: ids)
            })
        else { throw CocoaError(.fileReadCorruptFile) }
        self.init(sections: rows)
    }

    private init(sections: [HelpSection]) {
        self.sections = sections
        index = sections.map(Entry.init)
    }

    public func section(_ id: String) -> HelpSection? { sections.first { $0.id == id } }

    private static let filler: Set<String> = [
        "a", "an", "and", "are", "about", "at", "by", "can", "could", "do", "does", "for",
        "from", "get", "give", "help", "how", "i", "in", "into", "is", "it", "me", "mean",
        "my", "of", "on", "or", "please", "rill", "set", "should", "show", "tell", "the",
        "this", "to", "up", "use", "using", "we", "what", "when", "where", "with", "would",
        "you", "your", "guide", "docs", "documentation", "s", "see", "explain", "find",
    ]

    private static func words(_ text: String) -> [String] {
        text.folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US")
        )
        .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        .filter { !filler.contains($0) }
    }

    private struct Entry: Sendable {
        let topic: HelpSection
        let title: Set<String>
        let tags: Set<String>
        let aliases: [Set<String>]
        let full: Set<String>
        init(_ topic: HelpSection) {
            self.topic = topic
            title = Set(words(topic.title))
            tags = Set(words(topic.keywords))
            aliases = (topic.aliases ?? []).map { Set(words($0)) }
            full = Set(words(topic.category + " " + topic.answer))
        }

        func score(_ terms: Set<String>, prefix: Bool) -> Int {
            // Prefer an alternate task name over a partial match on a common verb.
            // For example, “create an environment” should outrank “create a collection”.
            var value = aliases.contains(terms) ? 50 : 0
            for word in terms {
                if title.contains(word) { value += 10 }
                if tags.contains(word) { value += 8 }
                if full.contains(word) { value += 1 }
                if prefix && word.count >= 2 && !tags.contains(word) && !title.contains(word)
                    && (tags.contains { $0.hasPrefix(word) }
                        || title.contains { $0.hasPrefix(word) })
                {
                    value += 4
                }
            }
            return value
        }
    }

    private func ranked(_ terms: Set<String>, prefix: Bool) -> [(topic: HelpSection, score: Int)] {
        index.compactMap { entry -> (topic: HelpSection, score: Int)? in
            let score = entry.score(terms, prefix: prefix)
            return score > 0 ? (entry.topic, score) : nil
        }.sorted { $0.score > $1.score }
    }

    public func search(_ query: String) -> [HelpSection] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return sections }
        let terms = Set(Self.words(String(text.prefix(512))).prefix(24))
        if terms.isEmpty {
            return sections.filter {
                $0.title.localizedCaseInsensitiveContains(text)
                    || $0.answer.localizedCaseInsensitiveContains(text)
            }
        }
        return ranked(terms, prefix: true).map(\.topic)
    }

    public static func isFollowUp(_ question: String) -> Bool {
        let text = question.lowercased().trimmingCharacters(
            in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return [
            "tell me more", "explain that", "explain this guide", "explain in more detail",
            "why is that", "what does that mean", "what does this mean",
        ].contains(text)
            || text.contains(
                #/^(?:explain|clarify|what does|can you explain|tell me more about) step [1-9]\b/#)
    }

    /// A how-to is always read-only. Never use a guide example as the user's instruction.
    /// Target-specific questions and operational commands stay with the normal planner.
    public func guidance(for question: String, following previous: String? = nil) -> HelpSection? {
        let text = question.lowercased().trimmingCharacters(
            in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if ["what is rill", "what does rill do", "what is an api", "what is an api client"]
            .contains(text)
        {
            return section("basics")
        }
        if ["how do i set up rill", "how to set up rill", "rill setup", "how do i install rill"]
            .contains(text)
        {
            return section("install")
        }
        if ["what can you do", "help", "rill help", "how do i use ask rill"].contains(text) {
            return section("ask-rill")
        }
        if ["how do i get started", "getting started", "where do i start", "how do i use rill"]
            .contains(text)
        {
            return section("welcome")
        }
        if let previous, ["what next", "what's next", "then what", "next step"].contains(text),
            let next = section(previous)?.related.first
        {
            return section(next)
        }
        if let previous, Self.isFollowUp(text) { return section(previous) }
        let terms = Set(Self.words(text).prefix(24))
        let howTo =
            text.hasPrefix("how do i ") || text.hasPrefix("how can i ") || text.hasPrefix("how to ")
        guard !terms.isEmpty, !text.contains("://"),
            howTo
                || ![
                    "this request", "this collection", "my last", "this response", "that request",
                    "that collection", "the last run", "my results", "what happened", "what did",
                    "what came back", "did it", "did that", "what was", "what were", "my request",
                    "current request", "current collection", "my collection",
                ].contains(where: text.contains)
        else { return nil }
        let questionPrefixes = [
            "how ", "where ", "what ", "what’s ", "what's ", "why ", "when ", "can i ", "is there ",
            "does rill ", "help ", "guide ", "docs ", "documentation ", "tell me about ",
            "explain ",
            "show me how ", "walk me through how ", "can you explain ", "can you show me how ",
            "i need help ", "i want to learn ", "how-to ", "which ",
        ]
        let direct = questionPrefixes.contains { text.hasPrefix($0) }
        // A short topic like “TLS profiles” is useful offline, but “performance test
        // this” or “please run my collection” is an instruction even without a leading verb.
        if !direct {
            let operational: Set<String> = [
                "send", "run", "create", "list", "open", "change", "show", "move", "delete",
                "edit", "switch", "add", "test", "rename", "set", "make", "start", "stop",
                "use", "load", "duplicate", "review", "inspect", "execute", "repeat", "try",
            ]
            let words = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
            guard words.count <= 4, operational.isDisjoint(with: words) else { return nil }
        }
        let ranked = ranked(terms, prefix: false)
        guard let best = ranked.first, best.score >= 8,
            let entry = index.first(where: { $0.topic.id == best.topic.id })
        else { return nil }
        if entry.aliases.contains(terms) { return best.topic }
        let matched = terms.intersection(entry.tags.union(entry.title))
        guard !matched.isEmpty, direct || matched.count == terms.count else { return nil }
        if text.hasPrefix("explain ") && !terms.isSubset(of: entry.tags.union(entry.title)) {
            return nil
        }
        // Generic verbs by themselves do not identify a topic.
        let generic: Set<String> = [
            "create", "new", "make", "open", "run", "send", "change", "add", "setup",
            "test", "first", "local", "api", "http",
        ]
        if matched.isSubset(of: generic) { return nil }
        return best.topic
    }
}
