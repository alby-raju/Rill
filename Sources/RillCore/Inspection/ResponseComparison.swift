import Foundation

/// A temporary comparison belongs to the two records the user selected, even if
/// another reply arrives while JSON is being compared off the main actor.
public struct HistoryComparison: Sendable {
    private let first: Exchange
    private let second: Exchange
    private let revision: UUID

    public init(_ first: Exchange, _ second: Exchange, revision: UUID) {
        self.first = first
        self.second = second
        self.revision = revision
    }

    public func isCurrent(in history: [Exchange], selected: UUID?, revision: UUID) -> Bool {
        guard revision == self.revision, first.id == selected, first.id != second.id else {
            return false
        }
        return history.first { $0.id == first.id } == first
            && history.first { $0.id == second.id } == second
    }

    public var summary: String {
        let scope =
            first.requestID == second.requestID && first.method == second.method
            ? "Same request ID and method. The target or inputs may have changed."
            : "Different requests or methods. Compare the captured JSON only."
        func describe(_ exchange: Exchange) -> String {
            let source = exchange.evidence == nil ? "Limited trace" : "Live trace"
            return "\(source) · \(exchange.id.uuidString.prefix(8)) · \(exchange.finding.summary)"
        }
        return [scope, "− " + describe(first), "+ " + describe(second)].joined(separator: "\n")
    }

    public func compare() throws -> ResponseComparison {
        guard first.id != second.id else { throw ComparisonError.incomplete }
        for record in [first, second] {
            guard !record.body.isEmpty, record.bodyWasTruncated != true,
                (record.originalBodyBytes ?? record.body.count) == record.body.count
            else { throw ComparisonError.incomplete }
        }
        try Task.checkCancellation()
        return try ResponseComparator.compare(first, second)
    }
}

public struct ResponseDifference: Sendable {
    public let path: String
    public let before: String
    public let after: String
}
public struct ResponseComparison: Sendable {
    public let differences: [ResponseDifference]
    public let limited: Bool
    public var text: String {
        if differences.isEmpty {
            return "JSON values are equal (object order and number spelling ignored)."
        }
        return differences.map {
            "\($0.path.isEmpty ? "/" : $0.path)\n− \($0.before)\n+ \($0.after)"
        }.joined(separator: "\n\n")
            + (limited ? "\n\nComparison limited to 1,000 differences." : "")
    }
}
public enum ResponseComparator {
    public static func validPointer(_ value: String) -> Bool {
        guard value.utf8.count <= 4096, value.isEmpty || value.hasPrefix("/") else { return false }
        let bytes = Array(value.utf8)
        var index = 0
        while index < bytes.count {
            if bytes[index] == 126 {
                index += 1
                guard index < bytes.count, bytes[index] == 48 || bytes[index] == 49 else {
                    return false
                }
            }
            index += 1
        }
        return true
    }
    public static func compare(
        _ first: Exchange, _ second: Exchange, ignoring pointers: [String] = []
    ) throws -> ResponseComparison {
        guard pointers.count <= 100, pointers.allSatisfy(validPointer) else {
            throw ComparisonError.unsupported
        }
        let ignored = Set(pointers.map { Data($0.utf8) })
        guard first.bodyWasTruncated != true, second.bodyWasTruncated != true else {
            throw ComparisonError.incomplete
        }
        let left = try JSONValueParser(first.body).parse()
        let right = try JSONValueParser(second.body).parse()
        var differences: [ResponseDifference] = []
        var limited = false
        func record(_ path: String, _ before: JSONValue?, _ after: JSONValue?) throws {
            guard path.utf8.count <= 8192 else { throw ComparisonError.limit }
            if ignored.contains(Data(path.utf8)) { return }
            if differences.count >= 1000 {
                limited = true
                return
            }
            differences.append(
                ResponseDifference(
                    path: path, before: before?.summary ?? "(missing)",
                    after: after?.summary ?? "(missing)"))
        }
        func descend(_ before: JSONValue, _ after: JSONValue, path: String) throws {
            guard path.utf8.count <= 8192 else { throw ComparisonError.limit }
            if before == after || limited || ignored.contains(Data(path.utf8)) { return }
            switch (before, after) {
            case (.object(let lhs), .object(let rhs)):
                for key in Set(lhs.keys).union(rhs.keys).sorted(by: {
                    $0.bytes.lexicographicallyPrecedes($1.bytes)
                }) {
                    let child =
                        path + "/"
                        + key.text.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(
                            of: "/", with: "~1")
                    if let a = lhs[key], let b = rhs[key] {
                        try descend(a, b, path: child)
                    } else {
                        try record(child, lhs[key], rhs[key])
                    }
                    if limited { return }
                }
            case (.array(let lhs), .array(let rhs)):
                for index in 0..<max(lhs.count, rhs.count) {
                    let a = lhs.indices.contains(index) ? lhs[index] : nil
                    let b = rhs.indices.contains(index) ? rhs[index] : nil
                    if let a, let b {
                        try descend(a, b, path: path + "/\(index)")
                    } else {
                        try record(path + "/\(index)", a, b)
                    }
                    if limited { return }
                }
            default: try record(path, before, after)
            }
        }
        try descend(left, right, path: "")
        return ResponseComparison(differences: differences, limited: limited)
    }
}
