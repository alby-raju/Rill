import Foundation

/// Analyse the finite translation grammar separately from lexical hints.
/// Recognition alone never enables a foreign block.
public struct ScriptCompatibilityInventory: Encodable, Sendable {
    public enum Scope: String, Encodable, Sendable { case collection, folder, request }
    public enum Phase: String, Encodable, Sendable { case prerequest, test, other }
    public enum Disposition: String, Encodable, Sendable {
        case empty, unsupported, invalid, translated
    }
    public enum Coverage: String, Encodable, Sendable { case lexical, partial, limited }
    public struct Feature: Encodable, Sendable {
        public let code: String
        public let line: Int
        public let byteColumn: Int
    }
    public struct Construct: Encodable, Sendable {
        public enum Classification: String, Encodable, Sendable {
            case recognized, translated, unsupported
        }
        public let code: String
        public let line: Int
        public let byteColumn: Int
        public internal(set) var classification: Classification
    }
    public struct Source: Encodable, Sendable {
        public let location: String
        public let scope: Scope
        public let phase: Phase
        public let declaredDisabled: Bool
        public internal(set) var disposition: Disposition
        public var affectedRequests: Int
        public let coverage: Coverage
        public let features: [Feature]
        public internal(set) var constructs: [Construct] = []
    }
    public let schemaVersion = 1
    public private(set) var strategy = "foreign-source-blocked"
    public let analysis = "bounded-grammar-and-lexical-hints"
    public let supportedForeignConstructs = 0
    public private(set) var translatedForeignConstructs = 0
    public private(set) var sourceCount = 0
    public private(set) var requests = 0
    public private(set) var sources: [Source] = []
    public var omittedSources: Int { sourceCount - sources.count }
    public var complete: Bool {
        omittedSources == 0 && !sources.contains { $0.coverage != .lexical }
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, strategy, analysis, supportedForeignConstructs,
            translatedForeignConstructs
        case sourceCount, requests, sources, omittedSources, complete
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(schemaVersion, forKey: .schemaVersion)
        try values.encode(strategy, forKey: .strategy)
        try values.encode(analysis, forKey: .analysis)
        try values.encode(supportedForeignConstructs, forKey: .supportedForeignConstructs)
        try values.encode(translatedForeignConstructs, forKey: .translatedForeignConstructs)
        try values.encode(sourceCount, forKey: .sourceCount)
        try values.encode(requests, forKey: .requests)
        try values.encode(sources, forKey: .sources)
        try values.encode(omittedSources, forKey: .omittedSources)
        try values.encode(complete, forKey: .complete)
    }

    mutating func applyTranslation(_ plan: PostmanScriptPlan) {
        strategy = "bounded-native-translation"
        translatedForeignConstructs = plan.programs.reduce(0) { $0 + $1.operationCount }
        let translated = Set(plan.sourceLocations)
        for index in sources.indices where translated.contains(sources[index].location) {
            sources[index].disposition = .translated
            for statement in sources[index].constructs.indices
            where sources[index].constructs[statement].classification == .recognized {
                sources[index].constructs[statement].classification = .translated
            }
        }
    }

    public static func inspect(collection: Data, folder: String? = nil) throws -> Self {
        try inspect(PostmanFolderSelection.prepare(collection, folder: folder))
    }

    static func inspect(_ selection: PostmanFolderSelection) throws -> Self {
        guard selection.root["info"] is [String: Any],
            selection.root["item"] is [[String: Any]]
        else { throw PostmanImportError.invalid }
        var result = Self()
        var budget = ScriptFeatureScanner.Budget()
        var remainingConstructs = 4000
        var remainingNodes = 100_000
        func source(_ event: Any, location: String, scope: Scope) throws -> Source {
            guard let event = event as? [String: Any],
                let script = event["script"] as? [String: Any]
            else {
                return Source(
                    location: location, scope: scope, phase: .other, declaredDisabled: false,
                    disposition: .invalid, affectedRequests: 0, coverage: .lexical,
                    features: [.init(code: "source.invalid", line: 1, byteColumn: 1)])
            }
            let phase = (event["listen"] as? String).flatMap(Phase.init(rawValue:)) ?? .other
            let disabled = event["disabled"] as? Bool == true || script["disabled"] as? Bool == true
            var features: [Feature] = []
            var constructs: [Construct] = []
            let remote = script["src"] != nil
            if remote { features.append(.init(code: "source.external", line: 1, byteColumn: 1)) }
            let otherLanguage =
                (script["type"] as? String).map {
                    !["text/javascript", "application/javascript", "javascript"].contains($0)
                } ?? false
            if otherLanguage {
                features.append(.init(code: "source.otherLanguage", line: 1, byteColumn: 1))
            }
            let lines = script["exec"] as? [String]
            let empty =
                lines?.allSatisfy {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                } == true && !remote
            var coverage = Coverage.lexical
            let disposition: Disposition
            if empty {
                disposition = .empty
            } else if let lines {
                disposition = .unsupported
                let bytes = lines.reduce(0) { $0 + $1.utf8.count } + max(0, lines.count - 1)
                if bytes > 1024 * 1024 || lines.count > 10_000 || bytes > budget.bytes {
                    coverage = .limited
                    features.append(.init(code: "analysis.limit", line: 1, byteColumn: 1))
                } else {
                    budget.bytes -= bytes
                    let text = lines.joined(separator: "\n")
                    let scanned = try ScriptFeatureScanner.scan(text, budget: &budget)
                    coverage = scanned.coverage
                    features += scanned.features
                    if !remote && !otherLanguage && remainingConstructs > 0 {
                        do {
                            var parser = try ScriptParser(text, phase: phase)
                            defer { constructs += parser.constructs }
                            _ = try parser.parse()
                        } catch let failure as ScriptSyntaxFailure {
                            constructs.append(
                                .init(
                                    code: failure.code, line: failure.line,
                                    byteColumn: failure.byteColumn, classification: .unsupported))
                        }
                        constructs.sort { ($0.line, $0.byteColumn) < ($1.line, $1.byteColumn) }
                        if constructs.count > remainingConstructs {
                            constructs = Array(constructs.prefix(remainingConstructs))
                            coverage = .limited
                        }
                        remainingConstructs -= constructs.count
                    } else if remainingConstructs == 0 {
                        coverage = .limited
                    }
                }
            } else {
                disposition = remote ? .unsupported : .invalid
                if !remote {
                    features.append(
                        .init(code: "source.invalidOrMissingExec", line: 1, byteColumn: 1))
                }
            }
            return Source(
                location: location, scope: scope, phase: phase, declaredDisabled: disabled,
                disposition: disposition, affectedRequests: 0, coverage: coverage,
                features: features, constructs: constructs)
        }
        @discardableResult
        func walk(_ row: [String: Any], location: String, depth: Int) throws -> Int {
            try Task.checkCancellation()
            remainingNodes -= 1
            guard depth <= 33, remainingNodes >= 0 else { throw PostmanImportError.invalid }
            let scope: Scope = depth == 0 ? .collection : row["request"] != nil ? .request : .folder
            let start = result.sources.count
            if let value = row["event"] {
                let events = value as? [Any] ?? [value]
                result.sourceCount += events.count
                for (index, event) in events.prefix(max(0, 1000 - result.sources.count))
                    .enumerated()
                {
                    try Task.checkCancellation()
                    let path = location + "/event" + (value is [Any] ? "/\(index)" : "")
                    result.sources.append(try source(event, location: path, scope: scope))
                }
            }
            let end = result.sources.count
            var count = row["request"] == nil ? 0 : 1
            if let children = row["item"] as? [[String: Any]] {
                for (index, child) in children.enumerated() {
                    let original =
                        selection.originalIndices.indices.contains(depth)
                        ? selection.originalIndices[depth] : index
                    count += try walk(
                        child, location: location + "/item/\(original)", depth: depth + 1)
                }
            }
            for index in start..<end { result.sources[index].affectedRequests = count }
            return count
        }
        result.requests = try walk(selection.root, location: "", depth: 0)
        return result
    }
}
