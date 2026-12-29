import Foundation
import RillCore

extension AgentReply {
    /// Literal arguments competing for spans of the latest user message.
    /// A current/previous reference, count or generated answer isn't a title.
    var argumentLiterals: [String] {
        let edit: AgentDraftEdit?
        var values = [String]()
        switch self {
        case .workspace(let action):
            values = [action.name, action.collection]
            edit = action.edit
        case .application(let call):
            if call.reference == nil { values += [call.target, call.collection] }
            if let literal = call.valueLiteral { values.append(literal) }
            edit = nil
        case .edit(let change): edit = change
        default: return []
        }
        switch edit?.change {
        case .body(let value, _), .header(_, let value?), .tlsProfile(let value?):
            values.append(value)
        default: break
        }
        return values.filter { !$0.isEmpty }
    }
}

extension AgentConversation {
    /// Reserve each grounded title and setting exactly once, longest first. The
    /// remaining numbers belong to run controls or need clarification.
    func remainingLiterals(after steps: [AgentReply]) -> String {
        var text = literals
        for argument in steps.flatMap(\.argumentLiterals).sorted(by: { $0.count > $1.count }) {
            if let span = AgentWorkspaceAction.titleSpan(argument, in: text) {
                text.replaceSubrange(span, with: "\0")
            }
        }
        return text
    }

    /// A volume proposal can be within limits yet have lost a number, e.g. by
    /// copying the batch size into both fields. Check the proposed controls as
    /// a set, never infer a tool or assign a number to a field from word order.
    func validateRunQuantities(_ steps: [AgentReply]) throws {
        var controls = Set<Int>()
        var previous = Set<Int>()
        var changed = Set<Int>()
        for (index, step) in steps.enumerated() {
            guard case .workspace(let action) = step, let intent = action.intent else { continue }
            controls.formUnion([intent.count, intent.concurrency])
            // Only the first step can revise a pending review. A later
            // 'previous' may refer to another step's newly resolved subject.
            // A fresh server override also changes the destination.
            var inherited: AgentIntent?
            if index == 0, !includesAddress, action.source == .previous, task.canReviseRun,
                case .traffic(_, let prior) = task.review
            {
                previous.formUnion([prior.count, prior.concurrency])
                inherited = prior
            }
            if intent.count != inherited?.count { changed.insert(intent.count) }
            if intent.concurrency != inherited?.concurrency { changed.insert(intent.concurrency) }
        }
        guard !controls.isEmpty else { return }

        // A title or a sibling plan step's argument isn't a sample count.
        // URLs and file names have already been removed from the instruction.
        let supplied = Self.runLiterals(in: remainingLiterals(after: steps))
        // One is the default for both a single call and serial execution.
        // Every increase requires an explicit quantity, even for one API.
        // A provider cannot invent traffic from an empty set of quantities.
        changed.remove(1)
        guard supplied.isSubset(of: controls.union(previous)), changed.isSubset(of: supplied)
        else { throw ProposalFailure.response }
    }

    // Cover a full three-digit group, even beyond the run limit. Stopping
    // at the limit can turn an oversized compound number into smaller calls.
    private static let cardinals: [String: Int] = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .spellOut
        // English multiplicative adverbs aren't emitted by a cardinal formatter.
        var entries = ["twice": 2, "thrice": 3]
        for n in 0..<1000 {
            if let words = formatter.string(from: NSNumber(value: n)) {
                let spelling = words.replacingOccurrences(of: "-", with: " ")
                entries[spelling] = n
                if n >= 100 && !n.isMultiple(of: 100) {
                    entries[spelling.replacingOccurrences(of: " hundred ", with: " hundred and ")] =
                        n
                }
            }
        }
        // A larger scale by itself already exceeds the budget. Preserve
        // it as evidence even when preceded by a smaller multiplier.
        var scale = 1000
        while let words = formatter.string(from: NSNumber(value: scale)),
            let unit = words.split(separator: " ").last
        {
            entries[String(unit)] = scale
            guard scale <= Int.max / 1000 else { break }
            scale *= 1000
        }
        return entries
    }()

    package static func runLiterals(in text: String) -> Set<Int> {
        var result = Set<Int>()
        let punctuation = CharacterSet(charactersIn: ".,!?:;()[]{}«»“”‘’\"'")
        var tokens = text.lowercased().split(whereSeparator: \.isWhitespace).map {
            $0.trimmingCharacters(in: punctuation)
        }[...]
        while let first = tokens.first {
            // Preserve dates, ordinals, identifiers and version numbers as
            // whole tokens. A multiplication sign can touch a repeat count.
            var digits = first[...]
            if let prefix = digits.first, "x×".contains(prefix) {
                digits.removeFirst()
            } else if let suffix = digits.last, "x×".contains(suffix) {
                digits.removeLast()
            }
            if let n = Int(digits) {
                result.insert(n)
                tokens.removeFirst()
                continue
            }
            var length = min(tokens.count, 5)
            while length > 0 {
                let words = tokens.prefix(length).joined(separator: " ")
                    .replacingOccurrences(of: "-", with: " ")
                if let n = cardinals[words] {
                    // "One" also refers to the selected subject.
                    if n != 1 { result.insert(n) }
                    break
                }
                length -= 1
            }
            tokens.removeFirst(max(1, length))
        }
        return result
    }
}
