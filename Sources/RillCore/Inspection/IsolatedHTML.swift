import Foundation
import libxml2

/// Rebuild a display-only document. The web view receives neither the original markup
/// nor any URL from it. Each allowed link is replaced by an opaque local reference.
public struct IsolatedHTML: Sendable {
    /// Only one automatic main-frame about:blank is needed for loadHTMLString.
    public struct Navigation: Sendable {
        private var initial = true
        public init() {}
        public mutating func allow(_ url: URL?, mainFrame: Bool, automatic: Bool) -> Bool {
            guard initial, mainFrame, automatic, url?.absoluteString == "about:blank" else {
                return false
            }
            initial = false
            return true
        }
    }
    public let document: String
    public let links: [URL]

    public func destination(for reference: URL) -> URL? {
        guard reference.scheme == "rill-link", reference.host == "preview",
            let index = Int(reference.lastPathComponent), links.indices.contains(index),
            reference.absoluteString == "rill-link://preview/\(index)"
        else { return nil }
        return links[index]
    }
    private static let tags = Set(
        """
        a abbr article aside b bdi bdo blockquote br caption cite code col colgroup dd del details dfn div dl dt em
        figcaption figure footer h1 h2 h3 h4 h5 h6 header hr i ins kbd li main mark nav ol p pre q rp rt ruby s samp
        section small span strong sub summary sup table tbody td tfoot th thead time tr u ul var wbr
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let discard: Set<String> = [
        "script", "noscript", "iframe", "frame", "object", "embed", "applet", "svg", "math",
        "template", "canvas",
        "input", "textarea", "select", "video", "audio", "title", "link", "meta", "base", "source",
        "track", "portal",
    ]
    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(
            of: "<", with: "&lt;"
        )
        .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    public init(_ html: String, baseURL: String?) throws {
        var content = ""
        var css = ""
        var targets: [URL] = []
        var linkBudget = 2 * 1024 * 1024
        try MessageMarkup.read(html, html: true) { document in
            guard let root = xmlDocGetRootElement(document) else {
                throw MessageToolError.invalidDocument
            }
            var remaining = 60_000
            func walk(_ node: xmlNodePtr, depth: Int) throws {
                try Task.checkCancellation()
                remaining -= 1
                guard remaining >= 0, depth <= 96, content.utf8.count <= 8 * 1024 * 1024,
                    css.utf8.count <= 512 * 1024
                else {
                    throw MessageToolError.limit
                }
                if node.pointee.type == XML_TEXT_NODE, let value = node.pointee.content {
                    content += Self.escape(String(cString: value))
                    return
                }
                guard node.pointee.type == XML_ELEMENT_NODE, let name = node.pointee.name else {
                    return
                }
                let tag = String(cString: name).lowercased()
                guard !Self.discard.contains(tag) else { return }
                if tag == "style" {
                    if let value = node.pointee.children?.pointee.content {
                        css += Self.rules(String(cString: value))
                    }
                    return
                }
                if tag == "img" {
                    if let alt = MessageMarkup.attribute("alt", in: node) {
                        content += Self.escape(alt)
                    }
                    return
                }
                let visible = Self.tags.contains(tag) || tag == "body"
                if visible {
                    content += "<" + tag
                    for key in ["id", "class", "title", "dir", "lang", "colspan", "rowspan"] {
                        if let value = MessageMarkup.attribute(key, in: node),
                            value.utf8.count < 4096
                        {
                            if ["colspan", "rowspan"].contains(key),
                                !(1...100).contains(Int(value) ?? 0)
                            {
                                continue
                            }
                            content += " \(key)=\"\(Self.escape(value))\""
                        }
                    }
                    if let style = MessageMarkup.attribute("style", in: node) {
                        let safe = Self.declarations(style)
                        if !safe.isEmpty { content += " style=\"\(Self.escape(safe))\"" }
                    }
                    if tag == "a", let href = MessageMarkup.attribute("href", in: node),
                        let target = MessageLink.resolve(href, against: baseURL, relative: true)
                    {
                        linkBudget -= target.absoluteString.utf8.count
                        guard linkBudget >= 0 else { throw MessageToolError.limit }
                        content += " href=\"rill-link://preview/\(targets.count)\""
                        targets.append(target)
                    }
                    content += ">"
                }
                var child = node.pointee.children
                while let next = child {
                    try walk(next, depth: depth + 1)
                    child = next.pointee.next
                }
                if visible && !["br", "hr", "wbr", "col"].contains(tag) {
                    content += "</" + tag + ">"
                }
            }
            try walk(root, depth: 0)
        }
        links = targets
        document = """
            <!doctype html><html><head><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'none'; connect-src 'none'; base-uri 'none'; form-action 'none'; frame-src 'none'; object-src 'none'">
            <meta name="referrer" content="no-referrer">
            <style>body{font:15px -apple-system,sans-serif;margin:16px;overflow-wrap:anywhere}pre{white-space:pre-wrap}table{border-collapse:collapse}td,th{padding:.3em}\(css)</style></head>
            \(content)</html>
            """
    }

    /// Only presentational declarations with a small value grammar. CSS escapes,
    /// imports, comments, custom properties and resource-bearing functions are absent.
    private static let properties = Set(
        """
        color background background-color text-align text-decoration text-transform letter-spacing line-height
        font font-size font-family font-style font-weight white-space word-break overflow-wrap vertical-align
        display list-style-type width height min-width min-height max-width max-height margin margin-top margin-right
        margin-bottom margin-left padding padding-top padding-right padding-bottom padding-left border border-radius
        border-top border-right border-bottom border-left border-color border-style border-width border-spacing
        border-collapse table-layout box-sizing flex flex-direction flex-wrap justify-content align-items gap
        """.split(whereSeparator: \.isWhitespace).map(String.init))

    private static func declarations(_ source: String) -> String {
        var result = ""
        for item in source.split(separator: ";") {
            guard item.utf8.count <= 512, let separator = item.firstIndex(of: ":") else { continue }
            let key = item[..<separator].trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let value = item[item.index(after: separator)...].trimmingCharacters(
                in: .whitespacesAndNewlines)
            guard properties.contains(key), !value.isEmpty,
                value.utf8.allSatisfy({ safeASCII($0) || "#%.,()\"'".utf8.contains($0) })
            else { continue }
            if value.contains("(") || value.contains(")") {
                guard
                    value.range(
                        of: #"^(rgb|rgba|hsl|hsla)\([0-9.,% -]+\)$"#,
                        options: [.regularExpression, .caseInsensitive]) != nil
                else { continue }
            }
            result += key + ":" + value + ";"
        }
        return result
    }
    private static func safeASCII(_ byte: UInt8) -> Bool {
        (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte)
            || [32, 45, 95].contains(byte)
    }
    private static func rules(_ text: String) -> String {
        var css = ""
        for block in text.split(separator: "}") {
            let pair = block.split(separator: "{", omittingEmptySubsequences: false)
            guard pair.count == 2 else { continue }
            let selector = pair[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...256).contains(selector.utf8.count),
                selector.utf8.allSatisfy({ safeASCII($0) || "#.,>*".utf8.contains($0) })
            else { continue }
            let body = declarations(String(pair[1]))
            if !body.isEmpty { css += selector + "{" + body + "}" }
        }
        return css
    }
}
