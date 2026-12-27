import AppKit

extension RillSyntax {
    private static let tokens = try! NSRegularExpression(
        pattern:
            #""(?:[^"\\]|\\.)*"(\s*:)?|(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)|\b(true|false|null)\b"#)
    static func highlightJSON(
        _ string: String, offset: Int = 0, limit: Int,
        paint: @escaping (NSColor, NSRange) -> Void
    ) {
        var remaining = limit
        Self.tokens.enumerateMatches(
            in: string, range: NSRange(location: 0, length: (string as NSString).length)
        ) { token, _, stop in
            guard let token, remaining > 0 else {
                stop.pointee = true
                return
            }
            remaining -= 1
            var location = token.range
            location.location += offset
            let color: NSColor
            if token.range(at: 1).location != NSNotFound {
                location.length -= token.range(at: 1).length
                color = RillSyntax.key
            } else if token.range(at: 2).location != NSNotFound {
                color = RillSyntax.violet
            } else if token.range(at: 3).location != NSNotFound {
                color = RillSyntax.amber
            } else {
                color = RillSyntax.value
            }
            paint(color, location)
        }
    }
}
