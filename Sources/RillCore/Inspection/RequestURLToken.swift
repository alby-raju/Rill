import Foundation

/// Display ranges in the original UTF-16 text, in paint order. Unlike URLComponents,
/// this also accepts unfinished input, bare hosts and Rill's localhost shortcuts.
/// This never prepares a request, resolves variables or rewrites the address.
package struct RequestURLToken: Equatable, Sendable {
    package enum Part: Sendable {
        case scheme, host, port, path, parameter, queryName, queryValue, variable
    }

    package let part: Part
    package let range: NSRange

    package static func highlights(in text: String) -> [Self] {
        // Keep typing responsive even when an import contains a huge address.
        guard !text.isEmpty, text.utf8.count <= 8192 else { return [] }
        let limit = 256
        var variables: [Self] = []
        let masked = NSMutableString(string: text)
        for match in VariableExpansion.template.matches(
            in: text, range: NSRange(location: 0, length: masked.length))
        {
            // Colons, slashes and other punctuation inside a template aren't URL
            // delimiters. Keep offsets exact even for non-BMP characters.
            let range = match.range(at: 2)
            masked.replaceCharacters(in: range, with: String(repeating: "x", count: range.length))
            if match.range(at: 1).length.isMultiple(of: 2) {
                guard variables.count < limit else { return [] }
                variables.append(Self(part: .variable, range: range))
            }
        }
        let source = masked as String
        var tokens: [Self] = []
        func paint(_ part: Part, _ slice: Substring) {
            guard !slice.isEmpty else { return }
            tokens.append(
                Self(part: part, range: NSRange(slice.startIndex..<slice.endIndex, in: source)))
        }

        let address = source.drop(while: \.isWhitespace).prefix { $0 != "#" }
        var location = address.prefix { $0 != "?" }
        if let divider = location.range(of: "://"), !location[..<divider.lowerBound].contains("/") {
            paint(.scheme, location[..<divider.lowerBound])
            location = location[divider.upperBound...]
        }
        let authority = location.prefix { $0 != "/" }
        let host =
            authority.lastIndex(of: "@").map { authority[authority.index(after: $0)...] }
            ?? authority
        // Ignore all internal colons, including while still typing an IPv6 literal.
        let port =
            host.hasPrefix("[")
            ? host.firstIndex(of: "]").flatMap {
                host[host.index(after: $0)...].firstIndex(of: ":")
            }
            : host.firstIndex(of: ":")
        if let port {
            paint(.host, host[..<port])
            paint(.port, host[host.index(after: port)...])
        } else {
            paint(.host, host)
        }

        let path = location[authority.endIndex...]
        paint(.path, path)
        if path.contains("/:") {
            for segment in path.split(separator: "/") where segment.hasPrefix(":") {
                if RequestPathParameters.valid(String(segment.dropFirst())) {
                    guard tokens.count < limit else { return [] }
                    paint(.parameter, segment)
                }
            }
        }
        let query = address[location.endIndex...].dropFirst()
        for item in query.split(separator: "&") {
            guard tokens.count < limit else { return [] }
            let key = item.prefix { $0 != "=" }
            paint(.queryName, key)
            paint(.queryValue, item[key.endIndex...].dropFirst())
        }
        guard tokens.count + variables.count <= limit else { return [] }
        return tokens + variables
    }
}
