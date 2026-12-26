import Darwin
import Foundation
import RillCore

struct TerminalDisplay {
    let options: TerminalOptions
    var indent = 4
    var xmlIndent = 2
    var jsonSorted = false
    var headerSorted = false
    var prettyJSON = true
    var prettyXML = true
    var charset = String.Encoding.utf8
    let color: Bool
    let format: Bool
    // ANSI foreground colours for names, string values and scalar literals.
    // These profiles use standard and bright terminal colours, so they do not
    // depend on truecolour support or an external syntax highlighter.
    typealias Palette = (key: Int, value: Int, literal: Int)
    static let styles: [String: Palette] = [
        "auto": (36, 32, 33), "default": (34, 32, 33), "bw": (0, 0, 0),
        "abap": (34, 32, 35), "algol": (37, 36, 33), "algol_nu": (37, 36, 35),
        "arduino": (36, 33, 34), "autumn": (31, 32, 33), "borland": (94, 36, 95),
        "coffee": (33, 32, 31), "colorful": (95, 92, 96), "dracula": (96, 93, 95),
        "emacs": (34, 31, 35), "friendly": (34, 32, 31), "friendly_grayscale": (90, 37, 97),
        "fruity": (32, 93, 95), "github-dark": (94, 96, 93), "gruvbox-dark": (93, 92, 95),
        "gruvbox-light": (33, 32, 35), "igor": (34, 32, 36), "inkpot": (96, 95, 33),
        "lightbulb": (93, 96, 95), "lilypond": (36, 32, 35), "lovelace": (35, 31, 34),
        "manni": (36, 32, 31), "material": (96, 92, 93), "monokai": (35, 93, 96),
        "murphy": (32, 31, 35), "native": (34, 92, 93), "night-owl": (96, 93, 94),
        "nord": (96, 92, 95), "nord-darker": (94, 92, 95), "one-dark": (91, 92, 93),
        "paraiso-dark": (95, 96, 93), "paraiso-light": (35, 36, 33), "pastie": (31, 34, 32),
        "perldoc": (34, 35, 36), "pie": (36, 33, 35), "pie-dark": (96, 93, 91),
        "pie-light": (34, 33, 31), "rainbow_dash": (96, 95, 93), "rrt": (91, 96, 93),
        "sas": (34, 35, 32), "solarized": (33, 36, 35), "solarized-dark": (93, 96, 94),
        "solarized-light": (33, 36, 34), "staroffice": (34, 31, 36), "stata-dark": (96, 91, 93),
        "stata-light": (36, 31, 34), "tango": (33, 32, 34), "trac": (31, 32, 34),
        "vim": (93, 95, 96), "vs": (34, 31, 32), "xcode": (35, 31, 36), "zenburn": (92, 91, 96),
    ]
    let palette: Palette
    func write(_ bytes: Data) throws {
        try RequestTransportOptions.writeStdout(bytes, cancelled: { Task.isCancelled })
    }
    var streamRemainder = Data()

    init(_ options: TerminalOptions) throws {
        self.options = options
        let style = options.value("style") ?? "auto"
        guard let selected = Self.styles[style] else {
            throw CLIError.usage(
                "Unknown style. Use one of " + Self.styles.keys.sorted().joined(separator: ", "))
        }
        palette = selected
        let mode = options.value("pretty") ?? (options.terminal ? "all" : "none")
        guard ["all", "colors", "format", "none"].contains(mode) else {
            throw CLIError.usage("Invalid --pretty setting.")
        }
        color = (mode == "all" || mode == "colors") && selected.key > 0 && getenv("NO_COLOR") == nil
        format = mode == "all" || mode == "format"
        jsonSorted = true
        headerSorted = format
        for (_, group) in options.formatting {
            for item in group.split(separator: ",") {
                let parts = item.split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { throw CLIError.usage("Expected setting:value.") }
                let value = parts[1].lowercased()
                func bool() throws -> Bool {
                    guard let result = Bool(value) else {
                        throw CLIError.usage("Use true or false for formatting switches.")
                    }
                    return result
                }
                switch parts[0] {
                case "json.indent", "xml.indent":
                    guard let n = Int(value), (0...16).contains(n) else {
                        throw CLIError.usage("Use indentation from 0 to 16.")
                    }
                    if parts[0] == "xml.indent" { xmlIndent = n } else { indent = n }
                case "json.sort_keys": jsonSorted = try bool()
                case "json.format": prettyJSON = try bool()
                case "xml.format": prettyXML = try bool()
                case "headers.sort": headerSorted = try bool() && format
                default: throw CLIError.usage("Unsupported formatting setting.")
                }
            }
        }
        if let encoding = options.value("response-charset") {
            let code = CFStringConvertIANACharSetNameToEncoding(encoding as CFString)
            guard code != kCFStringEncodingInvalidId else {
                throw CLIError.usage("Unknown response encoding.")
            }
            charset = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(code))
        }
    }

    func text(_ message: String) throws {
        if !options.quiet { try write(Data(message.utf8)) }
    }
    func safe(_ string: String) -> String {
        var result = ""
        for c in string.unicodeScalars {
            if (c.value < 32 && c.value != 10 && c.value != 9) || (127...159).contains(c.value) {
                result += String(format: "\\u%04X", c.value)
            } else {
                result.unicodeScalars.append(c)
            }
        }
        return result
    }
    func headers(_ first: String, fields: [Field]) throws {
        let title = safe(first)
        try text(color ? "\u{1B}[\(palette.key)m\(title)\u{1B}[0m\n" : title + "\n")
        let ordered =
            headerSorted ? fields.sorted { $0.name.lowercased() < $1.name.lowercased() } : fields
        for field in ordered {
            let name = RequestTerminalColor.paint(
                safe(field.name), code: palette.key, enabled: color)
            try text(name + ": " + safe(field.value) + "\n")
        }
        try text("\n")
    }

    func body(_ data: Data, mime: String?, response: Bool, line: Bool = false) throws {
        if data.isEmpty || options.quiet { return }
        if !format && !color && !options.terminal && !(response && options.has("response-charset"))
        {
            try write(data)
            return
        }
        guard var string = String(data: data, encoding: response ? encoding(mime) : .utf8),
            !string.contains("\0")
        else {
            try text("[binary body, \(data.count) bytes]\n")
            return
        }
        let media = (response ? options.value("response-mime") ?? mime : mime)?.lowercased() ?? ""
        let event = media.hasPrefix("text/event-stream") && string.hasPrefix("data:")
        var payload = ""
        if event {
            payload = String(string.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let eventJSON =
            event && (payload.hasPrefix("{") || payload.hasPrefix("["))
            && (try? JSONTextFormatter.pretty(payload)) != nil
        if eventJSON { string = payload }
        var json = media.contains("json") || eventJSON
        if format && data.count <= 8 * 1024 * 1024 {
            if !json, prettyJSON, media.hasPrefix("text/"),
                !(response && options.has("response-mime")),
                let first = string.first(where: { !$0.isWhitespace }), first == "{" || first == "[",
                (try? JSONTextFormatter.terminal(string, indentation: 0)) != nil
            {
                json = true
            }
            if json && prettyJSON {
                let sorted = jsonSorted ? try? JSONRequestFields.sortedJSON(string) : nil
                string =
                    (try? JSONTextFormatter.terminal(
                        sorted ?? string, indentation: indent, sortKeys: jsonSorted && sorted == nil
                    )) ?? string
            } else if prettyXML && media.contains("xml") {
                string = formattedXML(string)
            }
        }
        if options.terminal || color { string = safe(string) }
        let language: RequestTerminalColor.Language?
        if json {
            language = .json
        } else if media.contains("xml") || media.contains("html") {
            language = .markup
        } else if media.contains("javascript") || media.contains("ecmascript")
            || media.hasPrefix("text/css")
        {
            language = .script
        } else if media.hasPrefix("application/x-www-form-urlencoded") {
            language = .form
        } else {
            language = nil
        }
        if color, let language {
            string = RequestTerminalColor.body(string, language: language)
            // Use placeholders to avoid cascading replacements in remapped styles.
            for code in [36, 32, 33] {
                string = string.replacingOccurrences(
                    of: "\u{1B}[\(code)m", with: "\u{1B}[0\(code)m")
            }
            for (code, selected) in [(36, palette.key), (32, palette.value), (33, palette.literal)]
            {
                string = string.replacingOccurrences(
                    of: "\u{1B}[0\(code)m", with: "\u{1B}[\(selected)m")
            }
        }
        if eventJSON { string = "data: " + string.replacingOccurrences(of: "\n", with: "\ndata: ") }
        try text(string)
        if (line || options.terminal) && !string.hasSuffix("\n") { try text("\n") }
    }

    private func formattedXML(_ source: String) -> String {
        guard let pretty = try? XMLTextFormatter.pretty(source), pretty != source else {
            return source
        }
        // Foundation chooses the declaration and indentation when serializing.
        // Preserve the original declaration and scale the actual nesting width.
        var rows = pretty.split(separator: "\n", omittingEmptySubsequences: false)[...]
        if rows.first?.hasPrefix("<?xml ") == true { rows = rows.dropFirst() }
        var result = ""
        if source.hasPrefix("<?xml "), let end = source.range(of: "?>") {
            result += source[..<end.upperBound] + "\n"
        }
        var width: Int?
        for row in rows {
            let spaces = row.prefix(while: { $0 == " " }).count
            let tag = row.dropFirst(spaces)
            if tag.first == "<", spaces > 0 {
                let unit = width ?? spaces
                width = unit
                let depth = spaces / unit
                guard depth <= 64 else { return source }
                result += String(repeating: " ", count: depth * xmlIndent) + tag
            } else {
                result += row
            }
            result += "\n"
        }
        return String(result.dropLast())
    }

    private func encoding(_ mime: String?) -> String.Encoding {
        guard !options.has("response-charset"), let mime else { return charset }
        for field in mime.split(separator: ";").dropFirst() {
            let pair = field.split(separator: "=", maxSplits: 1)
            guard pair.count == 2,
                pair[0].trimmingCharacters(in: .whitespaces).lowercased() == "charset"
            else { continue }
            let label = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: " \"\t"))
            let code = CFStringConvertIANACharSetNameToEncoding(label as CFString)
            if code != kCFStringEncodingInvalidId {
                return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(code))
            }
        }
        return charset
    }

    mutating func stream(_ chunk: Data, mime: String?, finish: Bool = false) throws {
        if options.quiet { return }
        if !format && !color && !options.has("response-charset") && !options.terminal {
            try write(chunk)
            return
        }
        let separator: Data
        switch encoding(mime) {
        case .utf16LittleEndian: separator = Data([10, 0])
        case .utf16BigEndian: separator = Data([0, 10])
        case .utf32LittleEndian: separator = Data([10, 0, 0, 0])
        case .utf32BigEndian: separator = Data([0, 0, 0, 10])
        default: separator = Data([10])
        }
        let offset = max(0, streamRemainder.count - separator.count + 1)
        streamRemainder.append(chunk)
        var cursor = streamRemainder.startIndex + offset
        while let range = streamRemainder.range(
            of: separator, in: cursor..<streamRemainder.endIndex)
        {
            if (range.lowerBound - streamRemainder.startIndex) % separator.count != 0 {
                cursor = range.lowerBound + 1
                continue
            }
            guard range.upperBound - streamRemainder.startIndex <= 8 * 1024 * 1024 else {
                throw RillError.responseTooLarge
            }
            let line = streamRemainder[..<range.upperBound]
            try body(Data(line), mime: mime, response: true, line: true)
            streamRemainder = streamRemainder[range.upperBound...]
            cursor = streamRemainder.startIndex
        }
        guard streamRemainder.count <= 8 * 1024 * 1024 else { throw RillError.responseTooLarge }
        if finish {
            try body(streamRemainder, mime: mime, response: true)
            streamRemainder.removeAll()
        }
    }
    func request(_ request: TerminalRequest, selection: String) throws {
        if selection.contains("H") { try headers(request.startLine, fields: request.fields) }
        if selection.contains("B") && request.body.exists {
            try body(request.body.data, mime: request.header("Content-Type"), response: false)
        }
    }
}
