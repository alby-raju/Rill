import Foundation

/// A narrowly scoped shortcut to an editable, local review. Never infer a name
/// from a guide, a prior assistant answer, a URL, or other workspace contents.
public struct GuideCreation: Equatable, Sendable {
    public let kind: String
    public let name: String?

    public init?(_ turn: AgentConversation) {
        guard !turn.includesAddress else { return nil }
        let text = turn.instruction
        guard
            let match = text.wholeMatch(
                of:
                    #/(?i)(?:(?:hey|hi|hello)[, ]+)?(?:(?:can|could|would|will) you )?(?:please )?(?:just )?(?:create|make|add|start|set up) (?:me )?(?:(?:a|one|another) )?(?:new )?(?:local )?(workspace|collection)(?: for me)?(?: (?:called|named) (.+?))?(?: please)?[.?!]?/#
            )
        else { return nil }
        kind = match.1.lowercased()
        if let raw = match.2 {
            let title = Self.clean(String(raw))
            guard !title.isEmpty, !title.lowercased().contains(" and ") else { return nil }
            name = title
        } else {
            name = nil
        }
    }

    public static func followUpName(_ text: String) -> String? {
        let reply = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.hasSuffix("?"), reply.utf8.count <= 280,
            !reply.contains("\n"), !reply.contains("://")
        else { return nil }
        let clean = clean(
            reply.replacingOccurrences(
                of: #"(?i)^(?:call it|name it|use the name) +"#, with: "",
                options: .regularExpression))
        guard !clean.isEmpty else { return nil }
        return clean
    }

    private static func clean(_ text: String) -> String {
        text.trimmingCharacters(
            in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”")))
    }
}
