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
    let palette: Int
    func write(_ bytes: Data) throws {
        try RequestTransportOptions.writeStdout(bytes, cancelled: { Task.isCancelled })
    }
    var streamRemainder = Data()

    init(_ options: TerminalOptions) throws {
        self.options = options
        let style = options.value("style") ?? "auto"
        guard
            let code = [
                "auto": 36, "default": 36, "solarized": 33, "monokai": 35, "fruity": 32,
                "native": 34, "bw": 0,
            ][style]
        else {
            throw CLIError.usage("Use auto, default, monokai, solarized, fruity, native or bw.")
        }
        palette = code
        let mode = options.value("pretty") ?? (options.terminal ? "all" : "none")
        guard ["all", "colors", "format", "none"].contains(mode) else {
            throw CLIError.usage("Invalid --pretty setting.")
        }
        color = (mode == "all" || mode == "colors") && code > 0 && getenv("NO_COLOR") == nil
        format = mode == "all" || mode == "format"
        jsonSorted = !options.has("unsorted")
        headerSorted = format && !options.has("unsorted")
        for group in options.settings["format-options"] ?? [] {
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
                case "headers.sort": headerSorted = try bool()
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
        try text(color ? "\u{1B}[\(palette)m\(title)\u{1B}[0m\n" : title + "\n")
        let ordered =
            headerSorted ? fields.sorted { $0.name.lowercased() < $1.name.lowercased() } : fields
        for field in ordered {
            try text(safe(field.name) + ": " + safe(field.value) + "\n")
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
        guard var string = String(data: data, encoding: response ? charset : .utf8),
            !string.contains("\0")
        else {
            try text("[binary body, \(data.count) bytes]\n")
            return
        }
        let media = (response ? options.value("response-mime") ?? mime : mime)?.lowercased() ?? ""
        let json = media.contains("json")
        if format && data.count <= 8 * 1024 * 1024 {
            if json && prettyJSON {
                if jsonSorted { string = (try? JSONRequestFields.sortedJSON(string)) ?? string }
                if let pretty = try? JSONTextFormatter.pretty(string) {
                    if indent == 2 {
                        string = pretty
                    } else {
                        let rows = pretty.split(separator: "\n", omittingEmptySubsequences: false)
                        var adjusted = ""
                        for row in rows {
                            let spaces = row.prefix(while: { $0 == " " }).count
                            guard
                                adjusted.utf8.count + spaces / 2 * indent + row.utf8.count <= 16
                                    * 1024 * 1024
                            else { throw RillError.responseTooLarge }
                            if !adjusted.isEmpty { adjusted += "\n" }
                            adjusted +=
                                String(repeating: " ", count: spaces / 2 * indent)
                                + row.dropFirst(spaces)
                        }
                        string = adjusted
                    }
                }
            } else if prettyXML && media.contains("xml") {
                if let pretty = try? XMLTextFormatter.pretty(string), pretty != string {
                    if xmlIndent == 2 {
                        string = pretty
                    } else {
                        let rows = pretty.split(separator: "\n", omittingEmptySubsequences: false)
                        string = rows.map { row in
                            let spaces = row.prefix(while: { $0 == " " }).count
                            guard row.dropFirst(spaces).first == "<" else { return String(row) }
                            return String(repeating: " ", count: spaces / 2 * xmlIndent)
                                + String(row.dropFirst(spaces))
                        }.joined(separator: "\n")
                    }
                }
            }
        }
        if options.terminal || color { string = safe(string) }
        if color && (json || media.contains("xml")) {
            string = RequestTerminalColor.body(string, json: json).replacingOccurrences(
                of: "\u{1B}[36m", with: "\u{1B}[\(palette)m")
        }
        try text(string)
        if (line || options.terminal) && !string.hasSuffix("\n") { try text("\n") }
    }

    mutating func stream(_ chunk: Data, mime: String?, finish: Bool = false) throws {
        if options.quiet { return }
        if !format && !color && !options.has("response-charset") && !options.terminal {
            try write(chunk)
            return
        }
        streamRemainder.append(chunk)
        while let end = streamRemainder.firstIndex(of: 10) {
            let line = streamRemainder[...end]
            try body(Data(line), mime: mime, response: true, line: true)
            streamRemainder = streamRemainder[(end + 1)...]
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
            if request.body.streaming {
                try text("[streaming standard input]\n")
            } else {
                try body(request.body.data, mime: request.header("Content-Type"), response: false)
            }
        }
    }
}
