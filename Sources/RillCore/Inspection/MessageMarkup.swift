import Foundation
import libxml2

/// Native formatting runs, never HTML attributed-string import or browser
/// navigation. Only text, a small set of visual traits and checked links leave
/// the parser. No external content is loaded, including stylesheets and images.
public struct RenderedHTML: Sendable {
    public struct Run: Sendable {
        public let text: String
        public var heading = 0
        public var bold = false
        public var italic = false
        public var code = false
        public var link: URL?
    }
    public private(set) var runs: [Run] = []

    public init(_ html: String, baseURL: String?) throws {
        try MessageMarkup.read(html, html: true) { document in
            guard let root = xmlDocGetRootElement(document) else {
                throw MessageToolError.invalidDocument
            }
            var budget = 60_000
            var newLine = true
            var space = false
            func write(_ value: String, style: Run) throws {
                guard !value.isEmpty else { return }
                guard runs.count < 20_000 else { throw MessageToolError.limit }
                runs.append(
                    Run(
                        text: value, heading: style.heading, bold: style.bold,
                        italic: style.italic, code: style.code, link: style.link))
                newLine = value.hasSuffix("\n")
                space = false
            }
            func visit(_ node: xmlNodePtr, style: Run, depth: Int, pre: Bool) throws {
                try Task.checkCancellation()
                budget -= 1
                guard depth <= 96, budget >= 0 else { throw MessageToolError.limit }
                if node.pointee.type == XML_TEXT_NODE, let pointer = node.pointee.content {
                    let text = String(cString: pointer)
                    if pre {
                        try write(text, style: style)
                        return
                    }
                    let body = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    let prefix = !newLine && (space || text.first?.isWhitespace == true) ? " " : ""
                    if !body.isEmpty { try write(prefix + body, style: style) }
                    space = text.last?.isWhitespace == true
                    return
                }
                guard node.pointee.type == XML_ELEMENT_NODE, let name = node.pointee.name else {
                    return
                }
                let tag = String(cString: name).lowercased()
                guard
                    ![
                        "head", "script", "style", "noscript", "template", "iframe", "frame",
                        "object",
                        "embed", "applet", "svg", "math", "canvas", "audio", "video", "input",
                        "textarea",
                    ].contains(tag)
                else { return }
                let block = [
                    "body", "div", "p", "section", "header", "footer", "main", "article", "nav",
                    "aside", "blockquote", "ol", "ul", "li", "dt", "dd", "pre", "tr", "hr",
                    "h1", "h2", "h3", "h4", "h5", "h6",
                ].contains(tag)
                if block && !newLine { try write("\n", style: style) }
                var nested = style
                switch tag {
                case "h1", "h2", "h3", "h4", "h5", "h6":
                    nested.heading = Int(tag.dropFirst()) ?? 1
                    nested.bold = true
                case "b", "strong": nested.bold = true
                case "em", "i", "blockquote": nested.italic = true
                case "pre", "code", "samp", "kbd": nested.code = true
                case "br": try write("\n", style: style)
                case "li": try write("• ", style: style)
                case "hr": try write("────────", style: style)
                case "td", "th":
                    if tag == "th" { nested.bold = true }
                    if !newLine { try write("\t", style: style) }
                case "a":
                    if let href = MessageMarkup.attribute("href", in: node) {
                        nested.link = MessageLink.resolve(href, against: baseURL, relative: true)
                    }
                case "img":
                    if let alt = MessageMarkup.attribute("alt", in: node) {
                        try write(alt, style: style)
                    }
                default: break
                }
                var child = node.pointee.children
                while let current = child {
                    try visit(current, style: nested, depth: depth + 1, pre: pre || tag == "pre")
                    child = current.pointee.next
                }
                if block && !newLine { try write("\n", style: style) }
            }
            try visit(root, style: Run(text: ""), depth: 0, pre: false)
        }
    }
}

public enum MessageMarkup {
    // The DOM and evaluator are scoped to the calling task. No global entity
    // loader, XPath extension functions or shared error handlers are installed.
    fileprivate static func read<T>(_ source: String, html: Bool, body: (xmlDocPtr) throws -> T)
        throws -> T
    {
        guard source.utf8.count <= 2 * 1024 * 1024 else { throw MessageToolError.limit }
        guard !source.utf8.contains(0),
            source.range(of: "<!ENTITY", options: .caseInsensitive) == nil
        else {
            throw MessageToolError.invalidDocument
        }
        var input = source
        if html,
            let declaration = input.range(
                of: #"^\s*<!DOCTYPE\s+html\s*>"#, options: [.regularExpression, .caseInsensitive])
        {
            input.removeSubrange(declaration)
        }
        guard input.range(of: "<!DOCTYPE", options: .caseInsensitive) == nil else {
            throw MessageToolError.invalidDocument
        }
        try Task.checkCancellation()
        let count = Int32(input.utf8.count)
        let document = input.withCString { bytes -> xmlDocPtr? in
            if html {
                let options =
                    HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue
                    | HTML_PARSE_NOWARNING.rawValue | HTML_PARSE_IGNORE_ENC.rawValue
                    | HTML_PARSE_NODEFDTD.rawValue
                return htmlReadMemory(bytes, count, nil, "UTF-8", Int32(options))
            }
            let options =
                XML_PARSE_NONET.rawValue | XML_PARSE_NOERROR.rawValue | XML_PARSE_NOWARNING.rawValue
                | XML_PARSE_IGNORE_ENC.rawValue
            return xmlReadMemory(bytes, count, nil, "UTF-8", Int32(options))
        }
        guard let document else { throw MessageToolError.invalidDocument }
        defer { xmlFreeDoc(document) }
        guard document.pointee.intSubset == nil, document.pointee.extSubset == nil else {
            throw MessageToolError.invalidDocument
        }
        return try body(document)
    }

    fileprivate static func attribute(_ name: String, in node: xmlNodePtr) -> String? {
        guard let attribute = xmlHasProp(node, name), let text = attribute.pointee.children,
            text.pointee.type == XML_TEXT_NODE, text.pointee.next == nil
        else { return nil }
        return try? content(text)
    }

    private static func content(_ node: xmlNodePtr) throws -> String {
        guard let buffer = xmlBufferCreate() else { throw MessageToolError.limit }
        defer { xmlBufferFree(buffer) }
        guard xmlNodeBufGetContent(buffer, node) == 0, let bytes = xmlBufferContent(buffer)
        else { throw MessageToolError.invalidDocument }
        return String(cString: bytes)
    }

    // libxml2 reports unknown function names to process stderr even with a
    // context-specific handler. Keep arbitrary user tokens out of diagnostics.
    // XPath 1.0 literals have no escape syntax. A parenthesis after an axis
    // node test, operator or unary minus is also valid.
    private static func validateXPath(_ expression: String) throws {
        guard expression.utf8.count <= 2048, !expression.isEmpty, !expression.utf8.contains(0)
        else { throw MessageToolError.invalidXPath }
        let allowed: Set<String> = [
            "last", "position", "count", "id", "local-name", "namespace-uri", "name",
            "string", "concat", "starts-with", "contains", "substring-before", "substring-after",
            "substring", "string-length", "normalize-space", "translate", "boolean", "not",
            "true", "false", "lang", "number", "sum", "floor", "ceiling", "round",
            "node", "text", "comment", "processing-instruction", "and", "or", "div", "mod",
        ]
        var quote: Character?
        var token = ""
        var separator = false
        for character in expression {
            if let delimiter = quote {
                if character == delimiter { quote = nil }
            } else if character == "'" || character == "\"" {
                quote = character
                token = ""
            } else if character == "$" {
                throw MessageToolError.invalidXPath
            } else if character.isWhitespace {
                separator = true
            } else if character.isLetter || character.isNumber || !character.isASCII
                || "._:-".contains(character)
            {
                if separator {
                    token = ""
                    separator = false
                }
                token.append(character)
            } else {
                if character == "(", let last = token.components(separatedBy: "::").last {
                    let name = String(last.drop(while: { $0 == "-" }))
                    let subtraction = name.hasSuffix("-") && Double(name.dropLast()) != nil
                    if !name.isEmpty && !subtraction && !allowed.contains(name) {
                        throw MessageToolError.invalidXPath
                    }
                }
                token = ""
            }
        }
        guard quote == nil else { throw MessageToolError.invalidXPath }
    }

    public static func filter(_ text: String, xpath: String, html: Bool) throws -> String {
        try validateXPath(xpath)
        return try read(text, html: html) { document in
            guard let context = xmlXPathNewContext(document) else { throw MessageToolError.limit }
            defer { xmlXPathFreeContext(context) }
            context.pointee.opLimit = 1_000_000
            context.pointee.error = { _, _ in }
            if let root = xmlDocGetRootElement(document) {
                var namespace = root.pointee.nsDef
                while let current = namespace {
                    if let href = current.pointee.href {
                        if let prefix = current.pointee.prefix {
                            xmlXPathRegisterNs(context, prefix, href)
                        } else {
                            xmlXPathRegisterNs(context, "default", href)
                        }
                    }
                    namespace = current.pointee.next
                }
            }
            guard let value = xmlXPathEvalExpression(xpath, context) else {
                throw MessageToolError.invalidXPath
            }
            if value.pointee.type != XPATH_NODESET {
                // Conversion consumes the original result, including on failure.
                guard let scalar = xmlXPathConvertString(value) else {
                    throw MessageToolError.invalidXPath
                }
                defer { xmlXPathFreeObject(scalar) }
                guard let bytes = scalar.pointee.stringval else {
                    throw MessageToolError.invalidXPath
                }
                guard xmlStrlen(bytes) <= 8 * 1024 * 1024 else { throw MessageToolError.limit }
                return String(cString: bytes)
            }
            defer { xmlXPathFreeObject(value) }
            guard let set = value.pointee.nodesetval, let nodes = set.pointee.nodeTab else {
                return ""
            }
            guard set.pointee.nodeNr <= 50_000 else { throw MessageToolError.limit }
            var output = ""
            var size = 0
            for index in 0..<Int(set.pointee.nodeNr) {
                try Task.checkCancellation()
                guard let node = nodes[index], node.pointee.type != XML_NAMESPACE_DECL else {
                    throw MessageToolError.invalidXPath
                }
                let result: String
                if [XML_ATTRIBUTE_NODE, XML_TEXT_NODE, XML_CDATA_SECTION_NODE].contains(
                    node.pointee.type)
                {
                    result = try content(node)
                } else {
                    guard let buffer = xmlBufferCreate() else { throw MessageToolError.limit }
                    defer { xmlBufferFree(buffer) }
                    guard xmlNodeDump(buffer, document, node, 0, 0) >= 0,
                        let bytes = xmlBufferContent(buffer)
                    else { throw MessageToolError.invalidXPath }
                    result = String(cString: bytes)
                }
                size += result.utf8.count + 1
                guard size <= 8 * 1024 * 1024 else { throw MessageToolError.limit }
                if index != 0 { output += "\n" }
                output += result
            }
            return output
        }
    }
}
