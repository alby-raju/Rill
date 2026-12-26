import Foundation

public enum RequestPathError: LocalizedError {
    case invalid, missing
    public var errorDescription: String? {
        switch self {
        case .invalid:
            "Use distinct path parameter names with letters, numbers, underscores or dashes. Each enabled row must match a /:name segment."
        case .missing:
            "Enter a value for each enabled path parameter or escape the colon with a backslash."
        }
    }
}

/// Substitute complete path segments only. Authority, query, fragment and variable
/// expansions cannot introduce a second round of parameter interpretation.
public enum RequestPathParameters {
    private static func transform(
        _ url: String, unescape: Bool = false, _ edit: (String) throws -> String
    ) rethrows -> String {
        let end = url.firstIndex { $0 == "?" || $0 == "#" } ?? url.endIndex
        let prefix = url[..<end]
        let afterHost = prefix.range(of: "://")?.upperBound ?? url.startIndex
        guard let start = prefix[afterHost...].firstIndex(of: "/") else { return url }
        let parts = try prefix[start...].split(separator: "/", omittingEmptySubsequences: false).map
        {
            let part = String($0)
            if unescape && part.hasPrefix("\\:") { return String(part.dropFirst()) }
            if part.hasPrefix(":"), valid(String(part.dropFirst())) {
                return try edit(String(part.dropFirst()))
            }
            return part
        }
        return String(url[..<start]) + parts.joined(separator: "/") + String(url[end...])
    }
    public static func valid(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 256
            && name.utf8.allSatisfy {
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0)
                    || $0 == 45 || $0 == 95
            }
    }
    public static func names(in url: String) -> [String] {
        guard url.contains("/:") else { return [] }
        var seen = Set<String>()
        var result: [String] = []
        _ = transform(url) { name in
            if seen.insert(name).inserted { result.append(name) }
            return ":" + name
        }
        return result
    }
    public static func synchronize(_ request: inout RequestDraft) {
        let names = names(in: request.url)
        let old = request.pathParameters ?? []
        guard !names.isEmpty else {
            request.pathParameters = nil
            return
        }
        let byName = Dictionary(old.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let retained = Set(names)
        request.pathParameters = names.enumerated().map { index, name in
            if let field = byName[name] { return field }
            if old.count == names.count, !retained.contains(old[index].name) {
                var field = old[index]
                field.name = name
                return field
            }
            return Field(name: name)
        }
    }
    public static func rename(
        _ name: String, to replacement: String, in request: inout RequestDraft
    ) throws {
        guard valid(replacement),
            let index = request.pathParameters?.firstIndex(where: { $0.name == name }),
            replacement == name || !names(in: request.url).contains(replacement)
        else { throw RequestPathError.invalid }
        request.url = transform(request.url) { ":" + ($0 == name ? replacement : $0) }
        request.pathParameters?[index].name = replacement
    }
    public static func validate(_ request: RequestDraft) throws {
        let rows = request.pathParameters ?? []
        let enabled = rows.filter(\.enabled)
        guard rows.count <= 10000, Set(enabled.map(\.name)).count == enabled.count,
            Set(enabled.map(\.name)).isSubset(of: Set(names(in: request.url)))
        else {
            throw RequestPathError.invalid
        }
    }
    public static func resolve(_ request: RequestDraft, expand: (String) throws -> String) throws
        -> String
    {
        guard request.pathParameters != nil || request.url.contains("/\\:") else {
            return try expand(request.url)
        }
        try validate(request)
        let values = Dictionary(
            uniqueKeysWithValues: (request.pathParameters ?? []).filter(\.enabled).map {
                ($0.name, $0.value)
            })
        var remaining = ResourceLimits.workspaceBytes
        let address = try transform(request.url, unescape: true) { name in
            guard let value = values[name] else { return ":" + name }
            let raw = try expand(value)
            guard !raw.isEmpty, raw != ".", raw != ".." else { throw RequestPathError.missing }
            let component = HTTPEncoding.component(raw)
            remaining -= component.utf8.count
            guard remaining >= 0 else { throw EditingError.expansionLimit }
            return component
        }
        return try expand(address)
    }
}
