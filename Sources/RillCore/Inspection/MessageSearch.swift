import Foundation

public enum MessageToolError: LocalizedError, Equatable {
    case invalidPattern, invalidCapture, limit, invalidJSONPath, invalidXPath, invalidDocument,
        unsafeLink

    public var errorDescription: String? {
        switch self {
        case .invalidPattern: "Check the regular expression."
        case .invalidCapture: "The replacement refers to a missing capture group."
        case .limit:
            "The size, match count or processing limit was reached. Narrow the search or filter."
        case .invalidJSONPath:
            "Check the JSONPath expression. Start with $ and use a property, index, slice, wildcard or filter."
        case .invalidXPath: "Check the XPath expression and namespace prefixes."
        case .invalidDocument:
            "Check the document format. XML declarations with DTDs and external entities are unsupported."
        case .unsafeLink: "Use an HTTP or HTTPS link without embedded credentials or variables."
        }
    }
}

/// Retain UTF-16 ranges into one immutable snapshot. Both AppKit selections and
/// replacement captures must refer to that exact string, including combining marks.
public struct MessageSearch: Sendable {
    public let text: String
    public let ranges: [NSRange]
    private let groups: [[NSRange]]
    private let regex: Bool

    public init(_ text: String, query: String, regex: Bool, matchCase: Bool) throws {
        guard text.utf8.count <= 16 * 1024 * 1024, query.utf8.count <= 2048 else {
            throw MessageToolError.limit
        }
        self.text = text
        self.regex = regex
        guard !query.isEmpty else {
            ranges = []
            groups = []
            return
        }
        let pattern = regex ? query : NSRegularExpression.escapedPattern(for: query)
        guard
            let expression = try? NSRegularExpression(
                pattern: pattern, options: matchCase ? [] : [.caseInsensitive])
        else { throw MessageToolError.invalidPattern }
        guard expression.numberOfCaptureGroups <= 99 else { throw MessageToolError.limit }
        let deadline = ContinuousClock.now + .milliseconds(750)
        var results = [[NSRange]]()
        var stopped = false
        expression.enumerateMatches(
            in: text, options: [.reportProgress, .reportCompletion],
            range: NSRange(location: 0, length: text.utf16.count)
        ) { match, flags, stop in
            if flags.contains(.internalError) || Task.isCancelled || .now > deadline {
                stopped = true
                stop.pointee = true
                return
            }
            guard let match else { return }
            guard results.count < 50_000, (results.count + 1) * match.numberOfRanges <= 250_000
            else {
                stopped = true
                stop.pointee = true
                return
            }
            results.append((0..<match.numberOfRanges).map { match.range(at: $0) })
        }
        try Task.checkCancellation()
        guard !stopped else { throw MessageToolError.limit }
        ranges = results.map { $0[0] }
        groups = results
    }

    public func replacing(_ index: Int? = nil, with replacement: String) throws -> String {
        guard replacement.utf8.count <= 64 * 1024 else { throw MessageToolError.limit }
        if let index, !groups.indices.contains(index) { throw MessageToolError.invalidCapture }
        let source = text as NSString
        let parts = try template(replacement)
        var result = ""
        var size = 0
        func append(_ fragment: String) throws {
            size += fragment.utf8.count
            guard size <= 16 * 1024 * 1024 else { throw MessageToolError.limit }
            result.append(fragment)
        }
        var cursor = 0
        for (position, group) in groups.enumerated() where index == nil || index == position {
            try Task.checkCancellation()
            let match = group[0]
            try append(
                source.substring(with: NSRange(location: cursor, length: match.location - cursor)))
            for part in parts {
                switch part {
                case .literal(let value): try append(value)
                case .group(let number):
                    let range = group[number]
                    if range.location != NSNotFound { try append(source.substring(with: range)) }
                }
            }
            cursor = NSMaxRange(match)
        }
        try append(source.substring(from: cursor))
        return result
    }

    private enum Part { case literal(String), group(Int) }

    private func template(_ replacement: String) throws -> [Part] {
        guard regex, let first = groups.first else { return [.literal(replacement)] }
        var remaining = replacement[...]
        var parts: [Part] = []
        var literal = ""
        while let character = remaining.popFirst() {
            if character == "$", remaining.first == "$" {
                remaining.removeFirst()
                literal.append("$")
            } else if character == "$", let digit = remaining.first, digit.isASCII && digit.isNumber
            {
                let digits = remaining.prefix(2).prefix { $0.isASCII && $0.isNumber }
                guard let number = Int(digits), first.indices.contains(number) else {
                    throw MessageToolError.invalidCapture
                }
                if !literal.isEmpty { parts.append(.literal(literal)) }
                literal = ""
                parts.append(.group(number))
                remaining.removeFirst(digits.count)
            } else {
                literal.append(character)
            }
        }
        if !literal.isEmpty { parts.append(.literal(literal)) }
        guard parts.count * groups.count <= 2_000_000 else { throw MessageToolError.limit }
        return parts
    }
}
