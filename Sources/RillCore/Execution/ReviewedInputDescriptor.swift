import Foundation

/// Publish only editable field names. A fixed route has no implicit variable.
package struct ReviewedInputDescriptor: Encodable, Sendable {
    package let requestID: UUID
    let location: String
    let name: String
    package let configured: Bool

    package static func describe(
        _ requests: [RequestDraft], environment: Environment? = nil,
        maximum: Int = 512, offset: Int = 0
    ) -> [Self] {
        var skip = offset
        var result: [Self] = []
        let masked = Set((environment?.variables ?? []).filter { $0.isMasked == true }.map(\.name))
        let values = WorkflowEngine.variables(in: environment)
        for request in requests {
            if result.count >= maximum { break }
            var seen = Set<String>()
            func add(_ location: String, _ name: String, _ configured: Bool) {
                guard result.count < maximum, MissingReviewedInput.canRequest(name),
                    seen.insert(location + "/" + name).inserted
                else { return }
                if skip > 0 {
                    skip -= 1
                    return
                }
                result.append(
                    Self(
                        requestID: request.id, location: location, name: name,
                        configured: configured))
            }
            let server = originVariables(request.url)
            let paths = request.pathParameters ?? []
            let byName = Dictionary(grouping: paths, by: \.name)
            for name in RequestPathParameters.names(in: request.url) {
                let rows = byName[name] ?? []
                guard rows.count <= 1, rows.first?.isMasked != true else { continue }
                let value = rows.first.flatMap { $0.enabled ? $0.value : nil }
                add("path", name, value.map(Self.usableSegment) ?? false)
            }
            let counts = Dictionary(grouping: request.parameters, by: \.name)
            for row in request.parameters where row.isMasked != true && counts[row.name]?.count == 1
            {
                add("query", row.name, row.enabled)
            }
            let segments = pathSegments(request.url)
            let rootAllowed = allowsEmptyRoot(request, segments: segments)
            func variable(_ field: String, path: Bool = false) {
                guard let key = variableName(field), !masked.contains(key), !server.contains(key)
                else { return }
                let configured =
                    values[key].map {
                        !path || Self.usableSegment($0) || (rootAllowed && $0.isEmpty)
                    } ?? false
                add("variable", key, configured)
            }
            for segment in segments { variable(String(segment), path: true) }
            for field in paths + request.parameters + (request.formFields ?? [])
            where field.enabled && field.isMasked != true
                && MissingReviewedInput.canRequest(field.name)
            {
                variable(field.value)
            }
        }
        return result
    }

    /// Inspect the literal source only. No expansion, origin, query, fragment, or body.
    package static func pathSegments(_ url: String) -> [Substring] {
        let end = url.firstIndex { $0 == "?" || $0 == "#" } ?? url.endIndex
        let prefix = url[..<end]
        let start = prefix.range(of: "://")?.upperBound ?? prefix.startIndex
        guard let slash = prefix[start...].firstIndex(of: "/") else { return [] }
        return prefix[slash...].split(separator: "/")
    }

    /// A variable that also determines the destination must be configured locally.
    package static func originVariables(_ url: String) -> Set<String> {
        let start = url.range(of: "://")?.upperBound ?? url.startIndex
        let end = url[start...].firstIndex { "/?#".contains($0) } ?? url.endIndex
        let origin = String(url[..<end])
        let pattern = VariableExpansion.template
        var keys = Set<String>()
        pattern.enumerateMatches(in: origin, range: NSRange(origin.startIndex..., in: origin)) {
            match, _, _ in
            guard let match, let range = Range(match.range(at: 3), in: origin) else { return }
            keys.insert(origin[range].trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return keys
    }

    /// Only whole placeholders can be edited. Match the whitespace rules of VariableExpansion.
    package static func variableName(_ field: String) -> String? {
        guard field.hasPrefix("{{"), field.hasSuffix("}}") else { return nil }
        let key = field.dropFirst(2).dropLast(2).trimmingCharacters(in: .whitespacesAndNewlines)
        return ResponseRules.validVariable(key) ? key : nil
    }

    package static func usableSegment(_ value: String) -> Bool {
        !["", ".", ".."].contains(value.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// A saved GET or HEAD may explicitly bind its entire path to the server root.
    /// A missing variable or an empty ID inside a longer route is never that case.
    private static func allowsEmptyRoot(_ request: RequestDraft, segments: [Substring]) -> Bool {
        guard request.method == .GET || request.method == .HEAD, segments.count == 1,
            let segment = segments.first
        else { return false }
        let url = request.url
        let start = url.range(of: "://")?.upperBound ?? url.startIndex
        guard let slash = url[start...].firstIndex(of: "/") else { return false }
        let end = url.firstIndex { $0 == "?" || $0 == "#" } ?? url.endIndex
        return url.index(after: slash) == segment.startIndex && segment.endIndex == end
    }

    /// Check every known path before the first write. Query fields may deliberately be empty.
    static func validatePath(_ request: RequestDraft, environment: Environment?) throws {
        let fields = Dictionary(grouping: request.pathParameters ?? [], by: \.name)
        let values = WorkflowEngine.variables(in: environment)
        let masked = Set((environment?.variables ?? []).filter { $0.isMasked == true }.map(\.name))
        for name in RequestPathParameters.names(in: request.url) {
            let rows = fields[name] ?? []
            guard let row = rows.first(where: \.enabled), usableSegment(row.value) else {
                guard !rows.contains(where: { $0.isMasked == true }),
                    MissingReviewedInput.canRequest(name)
                else { throw ReviewedSessionError.credentials }
                throw MissingReviewedInput(requestID: request.id, location: "path", name: name)
            }
        }
        var checked = Set<String>()
        let segments = pathSegments(request.url)
        let rootAllowed = allowsEmptyRoot(request, segments: segments)
        for segment in segments {
            guard let name = variableName(String(segment)), checked.insert(name).inserted,
                let raw = values[name]
            else { continue }
            if rootAllowed && raw.isEmpty { continue }
            // Keep secrets and dynamic values in the normal preparation path.
            let resolved =
                raw.contains("{{")
                ? try? VariableExpansion.resolve(
                    raw, values: values, protected: masked, allowDynamic: false)
                : raw
            if let resolved, !usableSegment(resolved) {
                guard !masked.contains(name), !originVariables(request.url).contains(name),
                    MissingReviewedInput.canRequest(name)
                else {
                    throw ReviewedSessionError.credentials
                }
                throw MissingReviewedInput(requestID: request.id, location: "variable", name: name)
            }
        }
    }
}
