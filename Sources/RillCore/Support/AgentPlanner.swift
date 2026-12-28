import Foundation
import FoundationModels

/// A proposal only. The caller chooses the source and origin and reviews the resolved traffic.
public struct AgentIntent: Sendable, Equatable {
    public enum Kind: String, Sendable { case run, load }
    public let kind: Kind
    public let count: Int
    public let concurrency: Int

    public init(kind: Kind, count: Int = 1, concurrency: Int = 1) {
        self.kind = kind
        self.count = count
        self.concurrency = concurrency
    }
}

public enum AgentPlanner {
    public enum Provider: String, CaseIterable, Sendable {
        case bob = "IBM Bob"
        case device = "Apple Intelligence"
    }

    enum Failure: LocalizedError {
        case prompt, command, limit, response, executable, key, hooks, bob, device

        var errorDescription: String? {
            switch self {
            case .prompt:
                "I couldn’t verify the traffic in that proposal. Please specify the number of runs and how many at once."
            case .command:
                "I couldn’t identify one clear test. Describe a single request, a collection run or a performance test."
            case .limit:
                "Use 1–500 repetitions and 1–10 concurrent requests. Concurrency cannot exceed the number of repetitions."
            case .response:
                "I couldn’t verify the AI response. Nothing was changed or sent to the API. Try rephrasing your question."
            case .executable:
                "Choose the trusted bob executable from your Bob Shell installation."
            case .key:
                "Provide an IBM Bob inference API key or set BOB_API_KEY. A general key also needs a team ID. Interactive login alone cannot run Bob Shell."
            case .hooks:
                "Bob Shell has global hooks or unreadable settings. Choose an approved installation without global hooks."
            case .bob:
                "Bob Shell could not respond. Check Node.js 24+, your license, API key, team ID and network connection."
            case .device:
                "Apple Intelligence requires an available on-device model on macOS 26 or later."
            }
        }
    }

    /// Avoid searching the current directory, an inherited PATH or the project being tested.
    public static var detectedBob: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            URL(fileURLWithPath: "/opt/homebrew/bin/bob"),
            URL(fileURLWithPath: "/usr/local/bin/bob"),
            home.appendingPathComponent(".local/bin/bob"),
            home.appendingPathComponent(".bob/bin/bob"),
        ].first(where: isBobExecutable)
    }

    public static func isBobExecutable(_ file: URL) -> Bool {
        guard file.isFileURL, file.host?.isEmpty != false, file.lastPathComponent == "bob",
            !file.path.contains(":"), !file.path.contains("\0"),
            FileManager.default.isExecutableFile(atPath: file.path)
        else { return false }
        return (try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]))?
            .isRegularFile == true
    }

    /// Ask the model first. Only a proposed API action enters local validation.
    public static func respond(
        to turn: AgentConversation, provider: Provider, executable: URL? = nil,
        bobKey: String = "", teamID: String = "", useEnvironment: Bool = true,
        usage: DeviceTokenUsage.Observer? = nil
    ) async throws -> AgentReply {
        try Task.checkCancellation()
        do {
            let text = try turn.input(for: provider)
            let reply: String
            switch provider {
            case .bob:
                guard let program = executable ?? detectedBob, isBobExecutable(program) else {
                    throw Failure.executable
                }
                let environment = useEnvironment ? ProcessInfo.processInfo.environment : [:]
                reply = try await bob(
                    text, executable: program,
                    key: bobKey.isEmpty ? environment["BOB_API_KEY"] ?? "" : bobKey,
                    team: teamID.isEmpty ? environment["BOB_TEAM_ID"] ?? "" : teamID,
                    home: FileManager.default.homeDirectoryForCurrentUser,
                    capabilities: turn.capabilities)
            case .device:
                guard #available(macOS 26.0, *),
                    case .available = SystemLanguageModel.default.availability
                else { throw Failure.device }
                reply = try await AgentDeviceModel.respond(
                    to: text, capabilities: turn.capabilities, mentions: turn.mentions,
                    guideOnly: turn.guide != nil, usage: usage
                )
            }
            try Task.checkCancellation()
            return try turn.interpret(reply)
        } catch {
            try Task.checkCancellation()
            if error is CancellationError { throw CancellationError() }
            if let failure = error as? Failure { throw failure }
            // Child diagnostics, Foundation errors and model replies can contain private data.
            throw provider == .bob ? Failure.bob : Failure.device
        }
    }

    // A model cannot silently increase the operator's request count or concurrency.
    // This check applies to proposed traffic only. It never classifies a chat message.
    static func traffic(_ text: String, hasTarget: Bool = false) throws -> AgentIntent {
        try TrafficLimits(text, hasTarget: hasTarget).resolve()
    }

    /// A model supplies the operation. Local quantity checks can veto it, but cannot
    /// turn a single send into a load test or silently downgrade a repeated run.
    static func workspaceTraffic(_ text: String, proposed: AgentIntent.Kind) throws -> AgentIntent {
        let checked = try TrafficLimits(text, hasTarget: true, proposed: proposed).resolve()
        guard checked.kind == proposed else { throw Failure.prompt }
        return checked
    }

    private struct TrafficLimits {
        private static let units = [
            "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
            "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen",
            "seventeen", "eighteen", "nineteen",
        ]
        private static let tens = [
            "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
        ]
        private static let volumes: Set<String> = [
            "request", "requests", "req", "reqs", "iteration", "iterations", "iter", "iters",
            "times", "time", "repetitions", "reps", "calls", "runs", "hits", "samples", "total",
        ]
        private static let parallel: Set<String> = [
            "concurrency", "conc", "parallelism", "workers", "threads", "c",
        ]
        private static let actions: Set<String> = [
            "run", "send", "test", "execute", "try", "check", "get", "rerun", "repeat",
            "hit", "call", "benchmark", "benchmarking", "again",
        ]
        // A connected model can infer intent from an API subject even without a known verb.
        // It still cannot choose the destination, override quantities or add traffic.
        private static let subjects: Set<String> = [
            "api", "request", "req", "endpoint", "collection", "json", "file", "attachment",
            "workspace", "service", "server", "url",
        ]
        private static let availability: Set<String> = [
            "responds", "responding", "reachable", "available", "works", "working", "respond",
            "calling", "hitting", "testing", "running", "ping", "probe", "measure", "exercise",
        ]

        let total: Int?
        let concurrent: Int?
        let load: Bool

        // The structured workspace action already supplies intent. Preserve free-form
        // wording, checking only for unsafe data, conflicting actions and quantities.
        // The legacy count-bearing provider format still uses stricter validation.
        private static func workspaceTokens(_ input: String) throws -> [String] {
            guard input.utf8.count <= 3072 else { throw Failure.prompt }
            let text = input.lowercased().replacingOccurrences(of: "’", with: "'")
            var words: [String] = []
            for word in text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }) {
                if word.hasSuffix("n't") { throw Failure.command }
                if word.contains(where: \.isNumber) {
                    let left = text[..<word.startIndex].last
                    let right = text[word.endIndex...].first
                    if left == "-" || left == "−" || right == "%" { throw Failure.command }
                    if let right, ".,:".contains(right),
                        text[word.endIndex...].dropFirst().first?.isNumber == true
                    {
                        throw Failure.command
                    }
                    if (word.last == "x" && Int(word.dropLast()) != nil)
                        || (word.first == "x" && Int(word.dropFirst()) != nil)
                    {
                        words += [String(word.filter(\.isNumber)), "times"]
                        continue
                    }
                    guard Int(word) != nil else { throw Failure.prompt }
                }
                words.append(String(word))
            }
            return try checkedWords(words)
        }

        // Normalize quantity syntax only after a provider has proposed a run.
        private static func tokens(_ input: String) throws -> [String] {
            guard input.utf8.count <= 1024 else { throw Failure.prompt }
            let prose = input.lowercased()
                .replacingOccurrences(
                    of: #"\b(?:post|put|delete|patch|head|options) +(?=request|endpoint|api)"#,
                    with: "", options: .regularExpression
                )
                .replacingOccurrences(of: "’", with: "'")
                .replacingOccurrences(of: "let's", with: "let us")
                .replacingOccurrences(of: "i'd", with: "i would")
                .replacingOccurrences(of: "we'd", with: "we would")
                .replacingOccurrences(of: "re-run", with: "rerun")
                .replacingOccurrences(
                    of: #"^(hey|hi|hello)! +"#, with: "$1 ", options: .regularExpression
                )
                .replacingOccurrences(
                    of: #"\b(?:pls|plz)\b"#, with: "please", options: .regularExpression
                )
                .replacingOccurrences(
                    of: #"\b(?:once more|one more time)\b"#, with: "again",
                    options: .regularExpression
                )
                .replacingOccurrences(
                    of: #"\bwould you mind running\b"#, with: "run", options: .regularExpression
                )
                .replacingOccurrences(
                    of: #"\bconcurrency level\b"#, with: "concurrency", options: .regularExpression
                )
                .replacingOccurrences(
                    of: #"\b(load|performance|perf|stress)-?test\b"#,
                    with: "$1 test", options: .regularExpression
                )
                .replacingOccurrences(
                    of: #"\b([a-z]+)-([a-z]+)\b"#,
                    with: "$1 $2", options: .regularExpression
                )
                .replacingOccurrences(
                    of: #"\b(?:x([0-9]+)|([0-9]+)x)\b"#,
                    with: "$1$2 times", options: .regularExpression
                )
                .replacingOccurrences(of: #"[.!?]+$"#, with: "", options: .regularExpression)
            if prose.contains(#/\b(?:don|wouldn|won|shouldn|can|couldn)'t\b/#) {
                throw Failure.command
            }
            guard prose.wholeMatch(of: #/[a-z0-9][a-z0-9 ,]*/#) != nil,
                !prose.contains(#/[0-9],[0-9]|[a-z][0-9]|[0-9][a-z]/#)
            else { throw Failure.prompt }
            let tokens = prose.split { $0 == " " || $0 == "," }.map(String.init)
            return try checkedWords(tokens)
        }

        private static func checkedWords(_ tokens: [String]) throws -> [String] {
            let forbidden: Set<String> = [
                "secret", "secrets", "password", "passphrase", "token", "credentials", "bearer",
                "authorization", "cookie", "key", "apikey", "auth", "ssh", "shell", "script",
                "exec", "sudo", "command", "curl", "prompt", "ignore", "tool", "system",
                "bash", "zsh", "terminal", "python", "rm", "cat", "echo", "wget", "chmod",
                "passwords", "keys", "cookies", "tokens", "credential", "private",
            ]
            guard tokens.count <= 96, forbidden.isDisjoint(with: tokens) else {
                throw Failure.prompt
            }
            return tokens
        }

        private static func numbers(_ tokens: [String]) throws -> [String] {
            var result: [String] = []
            var rest = tokens[...]
            while let word = rest.popFirst() {
                if word == "once" && result.last != "at" || word == "twice" || word == "thrice" {
                    result += [word == "once" ? "1" : word == "twice" ? "2" : "3", "times"]
                    continue
                }
                if word.first?.isNumber == true {
                    guard let n = Int(word), n > 0, n <= 500 else { throw Failure.limit }
                    result.append(String(n))
                    continue
                }
                var value: Int
                if let small = units.firstIndex(of: word) {
                    value = small
                } else if let multiple = tens.firstIndex(of: word) {
                    value = (multiple + 2) * 10
                } else if word == "a", rest.first == "hundred" {
                    value = 1
                } else {
                    result.append(word)
                    continue
                }
                if (1...9).contains(value), rest.first == "hundred" {
                    rest = rest.dropFirst()
                    value *= 100
                    if rest.first == "and" { rest = rest.dropFirst() }
                    if let suffix = rest.first, let multiple = tens.firstIndex(of: suffix) {
                        value += (multiple + 2) * 10
                        rest = rest.dropFirst()
                    }
                }
                if value >= 20, value.isMultiple(of: 10), let suffix = rest.first,
                    let small = units.firstIndex(of: suffix), small > 0,
                    small < 10 || value.isMultiple(of: 100)
                {
                    value += small
                    rest = rest.dropFirst()
                }
                guard (1...500).contains(value) else { throw Failure.limit }
                result.append(String(value))
            }
            return result
        }

        init(_ input: String, hasTarget: Bool, proposed: AgentIntent.Kind? = nil) throws {
            let tokens = try proposed == nil ? Self.tokens(input) : Self.workspaceTokens(input)
            let words = try Self.numbers(tokens)
            let text = words.joined(separator: " ")
            var unsupported: Set<String> = [
                "no", "not", "never", "dont", "cannot", "stop", "cancel", "avoid", "skip",
                "except", "without", "unless", "instead", "or", "maybe", "then", "before",
                "after", "later", "tomorrow", "schedule", "dry", "preview", "simulate",
                "explain", "describe", "delete", "remove", "save", "modify", "edit", "create",
                "upload", "download", "install", "post", "patch", "put", "head", "options",
                "retry", "retries", "until", "every", "per", "rps", "qps", "seconds", "second",
                "minutes", "minute", "hours", "hour", "duration", "delay", "forever", "unlimited",
                "between", "minus", "negative", "thousand", "million", "dozen", "hundred",
                "more", "less", "few", "some", "several", "about", "approximately",
                "first", "last", "filter", "exclude", "omit", "wait", "defer", "pause",
                "background", "output", "export", "change", "configure", "diagnostics", "debug",
                "refuse", "abort", "prevent", "disable", "bypass", "attempts",
            ]
            if proposed != nil {
                // Method compatibility is checked against the locally resolved request.
                unsupported.subtract(["post", "patch", "put", "head", "options"])
                // A quantifier for a group does not specify an interval. Only
                // exempt a scope noun here, so schedules still fail preflight.
                let scopes = ["request", "collection", "saved", "api", "endpoint"]
                if words.indices.filter({ words[$0] == "every" }).allSatisfy({
                    scopes.contains(words.dropFirst($0 + 1).first ?? "")
                }) {
                    unsupported.remove("every")
                }
            }
            guard unsupported.isDisjoint(with: words),
                proposed != nil
                    || !text.contains(
                        #/\b(?:how (?:do|can|could|should|would) (?:i|we)|why|when|should i|if you|do i)\b|^what\b/#
                    )
            else { throw Failure.command }

            // A single review can include a request to report observations. Check conjunctions
            // conservatively when two quantities could imply separate runs.
            let checkClauses = !hasTarget || words.contains { Int($0) != nil }
            for index in words.indices where checkClauses && words[index] == "and" {
                let suffix = words[(index + 1)...]
                guard
                    words[..<index].last == "ahead" || suffix.first.flatMap(Int.init) != nil
                        || Self.parallel.contains(suffix.first ?? "")
                else { throw Failure.command }
            }
            // A default of ten sends needs independent evidence of a performance
            // test. This guard can reject a proposal, never promote a send to a load.
            let load: Bool
            if let proposed {
                let performance: Set<String> = [
                    "load", "performance", "stress", "speed", "perf", "benchmark", "benchmarking",
                    "loadtest", "stresstest", "throughput", "perftest",
                ]
                let explicit = !performance.isDisjoint(with: words)
                guard !explicit || proposed == .load else { throw Failure.prompt }
                load = proposed == .load && explicit
            } else {
                load = text.contains(
                    #/\b(?:(?:load|perf|performance|stress|speed) (?:test(?:ing)?|check)|benchmark(?:ing)?|under load|test (?:the )?performance)\b/#
                )
            }
            guard
                hasTarget || load || !Self.actions.isDisjoint(with: words)
                    || !Self.availability.isDisjoint(with: words)
                    || !Self.subjects.isDisjoint(with: words)
            else { throw Failure.command }
            var total: Int?
            var concurrent: Int?
            var explicitGroup = false
            for (index, word) in words.enumerated() {
                guard let n = Int(word) else { continue }
                let before = words[..<index]
                let after = words[(index + 1)...]
                let namedParallel =
                    Self.parallel.contains(before.last ?? "")
                    || (before.last == "of"
                        && Self.parallel.union(["groups", "batches", "sets"]).contains(
                            before.dropLast().last ?? ""))
                let volume = Self.volumes.contains(after.first ?? "")
                let tail = volume ? after.dropFirst() : after
                let parallelSuffix =
                    [
                        "parallel", "concurrent", "concurrently", "simultaneous",
                        "simultaneously", "workers", "threads",
                    ].contains(tail.first ?? "")
                    || tail.starts(with: ["in", "parallel"]) || tail.starts(with: ["at", "once"])
                    || tail.starts(with: ["at", "a", "time"])
                if namedParallel || parallelSuffix {
                    guard concurrent == nil, !namedParallel || !volume else {
                        throw Failure.command
                    }
                    concurrent = n
                    explicitGroup = volume || Self.volumes.contains(tail.dropFirst().first ?? "")
                } else {
                    guard total == nil,
                        volume || load || ["count", "total", "repeat"].contains(before.last ?? "")
                    else { throw Failure.command }
                    total = n
                }
            }
            let parallelWords = Self.parallel.union([
                "parallel", "concurrent", "concurrently", "simultaneous", "simultaneously",
            ])
            if !parallelWords.isDisjoint(with: words) && concurrent == nil {
                throw Failure.command
            }
            if words.contains("repeat") && total == nil { throw Failure.command }
            if total == nil && explicitGroup { total = concurrent }
            if concurrent != nil && !load && total == nil { throw Failure.command }
            if let concurrent, !(1...min(10, total ?? 10)).contains(concurrent) {
                throw Failure.limit
            }
            self.total = total
            self.concurrent = concurrent
            self.load = load
        }

        private var repeats: Bool { load || (total ?? 1) > 1 || concurrent != nil }

        func resolve() throws -> AgentIntent {
            if repeats { return try AgentPlanner.checkedLoad(total ?? 10, concurrent ?? 1) }
            return AgentIntent(kind: .run)
        }
    }

    private static func checkedLoad(_ count: Int, _ concurrency: Int) throws -> AgentIntent {
        guard (1...500).contains(count), (1...10).contains(concurrency), concurrency <= count else {
            throw Failure.limit
        }
        return AgentIntent(kind: .load, count: count, concurrency: concurrency)
    }

    /// Reject unknown or duplicate keys, booleans, numeric strings, rounded fractions and exponents.
    static func proposal(_ text: String, for prompt: String, hasTarget: Bool = false) throws
        -> AgentIntent
    {
        guard text.utf8.count <= 1024,
            let value = try? JSONValueParser(Data(text.utf8), preserveNumberSpelling: true).parse(),
            value.object?.count == 3,
            let action = value["action"]?.string.flatMap(AgentIntent.Kind.init(rawValue:)),
            case .number(let n)? = value["count"], let count = Int(n),
            case .number(let c)? = value["concurrency"], let concurrency = Int(c)
        else { throw Failure.response }
        let intent: AgentIntent
        switch action {
        case .run:
            guard count == 1, concurrency == 1 else { throw Failure.response }
            intent = AgentIntent(kind: .run)
        case .load:
            intent = try checkedLoad(count, concurrency)
        }
        guard try traffic(prompt, hasTarget: hasTarget) == intent else { throw Failure.response }
        return intent
    }

    static func bob(
        _ prompt: String, executable: URL, key: String, team: String, home: URL,
        capabilities: [AgentCapability] = []
    ) async throws -> String {
        guard (1...8192).contains(key.utf8.count), key.utf8.allSatisfy({ (33...126).contains($0) }),
            team.isEmpty || team.wholeMatch(of: #/[A-Za-z0-9][A-Za-z0-9_.-]{0,127}/#) != nil
        else { throw Failure.key }

        // User-level lifecycle hooks run independently of Bob's tool permission groups.
        let settings = home.appendingPathComponent(".bob/settings/settings.json")
        let files = FileManager.default
        if files.fileExists(atPath: settings.path) {
            guard let data = try? BoundedFileInput.read(settings, limit: 1024 * 1024),
                let value = try? JSONValueParser(data).parse(), value.object != nil,
                value["hooks"] == nil || value["hooks"]?.object?.isEmpty == true
            else { throw Failure.hooks }
        }

        let directory = files.temporaryDirectory.appendingPathComponent(
            "rill-bob-" + UUID().uuidString, isDirectory: true)
        try files.createDirectory(
            at: directory, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }

        var arguments = [
            "run", "--format", "json", "--mode", "ask", "--disable-tool-groups",
            "read,edit,execute,browser,mcp,skill,todo,subagent,mode",
            "--disable-mcp", "--disable-subagents", "--max-turns", "1",
            "--config-dir", directory.path,
        ]
        if !team.isEmpty { arguments += ["--team-id", team] }
        let path = executable.deletingLastPathComponent().path
        let catalog =
            capabilities.isEmpty
            ? ""
            : """

            For app management, inspection or navigation, propose exactly one available capability:
            {"action":"application","tool":"<id>","target":"","value":""}
            Copy any named target or new title exactly from the latest message. Leave unused arguments empty.
            Open tools only hand off to the native editor. No action is complete until reviewed.
            Available Rill actions:
            \(AgentCapability.catalog(capabilities))
            """
        let result = try await BoundedProcess.run(
            executable: executable, arguments: arguments, directory: directory,
            input: Data((instructions + catalog + "\nConversation data: " + prompt + "\n").utf8),
            timeout: 60, outputLimit: 128 * 1024, diagnosticsLimit: 16 * 1024,
            environment: [
                "HOME": home.path, "PATH": "/usr/bin:/bin:\(path):/opt/homebrew/bin:/usr/local/bin",
                "BOB_API_KEY": key,
            ])
        try Task.checkCancellation()
        guard result.status == 0 else { throw Failure.bob }
        guard let value = try? JSONValueParser(result.output, preserveNumberSpelling: true).parse(),
            value["type"]?.string == "result", value["status"]?.string == "success",
            value["error"] == nil, value["stats"]?["tool_calls"] == .number("0"),
            let reply = value["last_message"]?.string
        else { throw Failure.response }
        return reply
    }
}
