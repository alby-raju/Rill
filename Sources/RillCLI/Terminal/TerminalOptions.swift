import Darwin
import Foundation
import RillCore

/// Keep HTTPie-compatible names separate from Rill's existing script-facing options.
/// For example -d means download here and data for 'request'.
struct TerminalOptions {
    static let switches: Set<String> = [
        "json", "form", "multipart", "compress", "unsorted", "sorted", "headers", "meta", "body",
        "verbose", "all", "stream", "download", "continue", "quiet", "ignore-netrc", "offline",
        "follow", "check-status", "path-as-is", "chunked", "ignore-stdin", "help", "manual",
        "version",
        "traceback", "debug", "overwrite",
    ]
    static let parameters: Set<String> = [
        "boundary", "raw", "pretty", "style", "response-charset", "response-mime", "format-options",
        "print", "history-print", "output", "session", "session-read-only", "auth", "auth-type",
        "proxy", "max-redirects", "max-headers", "timeout", "verify", "ssl", "ciphers", "cert",
        "cert-key", "cert-key-pass", "default-scheme", "session-key-file", "resume-etag",
        "netrc-file",
        "proxy-bypass", "proxy-ca-cert",
    ]
    static let aliases = [
        "j": "json", "f": "form", "x": "compress", "s": "style", "p": "print", "h": "headers",
        "m": "meta",
        "b": "body", "v": "verbose", "P": "history-print", "S": "stream", "o": "output",
        "d": "download",
        "c": "continue", "q": "quiet", "a": "auth", "A": "auth-type", "F": "follow",
        "I": "ignore-stdin",
    ]
    var settings: [String: [String]] = [:]
    var words: [String] = []
    var formatting: [(String, String)] = []
    var configDirectory: URL
    var secureDefault: Bool
    func has(_ key: String) -> Bool { settings[key] != nil }
    func count(_ key: String) -> Int { settings[key]?.count ?? 0 }
    func value(_ key: String) -> String? { settings[key]?.last }
    func integer(_ name: String, default fallback: Int, range: ClosedRange<Int>) throws -> Int {
        guard let input = value(name) else { return fallback }
        guard let parsed = Int(input), range.contains(parsed) else {
            throw CLIError.usage("Invalid --\(name) value.")
        }
        return parsed
    }
    var timeout: Double { Double(value("timeout") ?? "30") ?? -1 }
    var deadline: ContinuousClock.Instant? {
        timeout == 0 ? nil : ContinuousClock.now.advanced(by: .seconds(timeout))
    }
    var quiet: Bool { has("quiet") }
    var terminal: Bool { isatty(STDOUT_FILENO) == 1 }
    var selection: String {
        if let custom = value("print") { return custom }
        if has("verbose") { return count("verbose") > 1 ? "HBhbm" : "HBhb" }
        if has("offline") { return "HB" }
        return terminal ? "hb" : "b"
    }
    var historySelection: String {
        guard has("all") || has("verbose") else { return "" }
        return value("history-print") ?? selection
    }
    private static let selectors = ["body": "b", "headers": "h", "meta": "m"]

    init(_ command: String, _ arguments: [String]) throws {
        secureDefault = command == "https"
        let env = ProcessInfo.processInfo.environment
        configDirectory =
            env["RILL_HTTP_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                ".config/rill/http")
        if !arguments.prefix(while: { $0 != "--" }).contains("--no-config") {
            let file = configDirectory.appendingPathComponent("config.json")
            if FileManager.default.fileExists(atPath: file.path) {
                struct Defaults: Decodable { var default_options: [String] }
                let bytes = try BoundedFileInput.read(file, limit: 65536)
                let defaults = try JSONDecoder().decode(Defaults.self, from: bytes)
                try parse(defaults.default_options)
                guard words.isEmpty else {
                    throw CLIError.usage("Defaults cannot contain request items.")
                }
            }
        }
        try parse(arguments)
        guard timeout.isFinite, timeout >= 0, timeout <= 300,
            [selection, value("history-print") ?? ""].allSatisfy({ $0.allSatisfy("HBhbm".contains) }
            ),
            !has("session") || !has("session-read-only"),
            !has("json") || !(has("form") || has("multipart")),
            !has("continue") || has("download"),
            !has("stream") || (!has("download") && !has("output")),
            !has("offline") || !(has("stream") || has("download") || has("output")),
            !has("boundary") || has("multipart") || has("form"),
            !has("auth-type") || ["basic", "bearer", "digest"].contains(value("auth-type")!),
            !has("cert-key") || has("cert"), !has("cert-key-pass") || has("cert"),
            !has("session-key-file") || has("session") || has("session-read-only")
        else { throw CLIError.usage("Incompatible terminal options. See rill http --manual.") }
    }

    private mutating func parse(_ arguments: [String]) throws {
        guard arguments.count <= 1024, arguments.reduce(0, { $0 + $1.utf8.count }) <= 2097152 else {
            throw CLIError.usage("Too many arguments.")
        }
        var iterator = arguments.makeIterator()
        var end = false
        var outputResets = Set<String>()
        while let token = iterator.next() {
            if end || !token.hasPrefix("-") || token == "-" {
                words.append(token)
                continue
            }
            if token == "--" {
                end = true
                continue
            }
            if token.hasPrefix("--") {
                let pair = token.dropFirst(2).split(
                    separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let name = String(pair[0])
                if name.hasPrefix("no-") {
                    let reset = String(name.dropFirst(3))
                    guard pair.count == 1,
                        Self.switches.contains(reset) || Self.parameters.contains(reset)
                            || reset == "config"
                    else { throw CLIError.usage("Unknown option reset.") }
                    settings[reset] = nil
                    if Self.selectors[reset] != nil {
                        outputResets.insert("print")
                    } else if [
                        "print", "history-print", "verbose", "style", "pretty", "format-options",
                    ].contains(reset) {
                        outputResets.insert(reset)
                    }
                    formatting.removeAll { $0.0 == reset }
                    if reset == "sorted" || reset == "unsorted" {
                        flag(reset == "sorted" ? "unsorted" : "sorted")
                    }
                } else if Self.parameters.contains(name) {
                    guard let argument = pair.count == 2 ? String(pair[1]) : iterator.next() else {
                        throw CLIError.usage("Missing --\(name) value.")
                    }
                    settings[name, default: []].append(argument)
                    if name == "format-options" { formatting.append((name, argument)) }
                } else if Self.switches.contains(name), pair.count == 1 {
                    flag(name)
                } else {
                    throw CLIError.usage("Unknown option. See rill http --help.")
                }
            } else {
                var rest = token.dropFirst()
                while let first = rest.popFirst() {
                    guard let name = Self.aliases[String(first)] else {
                        throw CLIError.usage("Unknown short option.")
                    }
                    if Self.parameters.contains(name) {
                        guard
                            let argument = rest.isEmpty
                                ? iterator.next()
                                : String(rest.first == "=" ? rest.dropFirst() : rest)
                        else {
                            throw CLIError.usage("Missing option value.")
                        }
                        settings[name, default: []].append(argument)
                        break
                    }
                    flag(name)
                }
            }
        }
        // HTTPie's output resets clear the shared destination after parsing
        // this set of options, including aliases that occur after the reset.
        for key in outputResets {
            settings[key] = nil
            formatting.removeAll { $0.0 == key }
        }
    }
    private mutating func flag(_ name: String) {
        // The -h/-b/-m shortcuts are aliases for explicit --print values.
        // The last selector wins, even when --verbose occurs later.
        if let section = Self.selectors[name] {
            settings["print", default: []].append(section)
            return
        }
        if name == "sorted" || name == "unsorted" {
            let value = name == "sorted" ? "true" : "false"
            formatting.append((name, "json.sort_keys:\(value),headers.sort:\(value)"))
        }
        if name == "sorted" { settings["unsorted"] = nil }
        if name == "unsorted" { settings["sorted"] = nil }
        settings[name, default: []].append("1")
    }
}
