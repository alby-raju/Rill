import Darwin
import Foundation
import RillCore

enum CLIError: Error { case usage(String), assertion, runtime }
struct Arguments: Sendable {
    var command = "help", operands: [String] = [], values: [String: [String]] = [:],
        flags: Set<String> = []
    var referencedRunInputs: [URL] = []
    var configuredOverrideCount = 0
    static let booleanOptions: Set<String> = Set([
        "quiet", "detail", "json", "agent", "evidence", "apply", "continue-on-failure",
        "allow-insecure",
        "allow-lan", "overwrite", "show-messages", "help", "version", "insecure",
        "fail-fast", "metadata-only", "strict-headers", "github-annotations", "control-stdin",
        "include-system-roots", "cookies", "script-inventory", "translate-scripts", "dry-run",
        "choose-attachment", "review-ca", "accept-import-warnings",
        "multipart", "offline", "raw-preview", "stdin", "no-follow", "body-stdout", "pretty-json",
        "pretty-xml",
        "headers-stdout", "from-har", "all-saved", "save-drafts", "show-origins", "targets",
    ]).union(RequestTransportOptions.flags)
    static let valueOptions: Set<String> = Set([
        "color", "workspace", "environment", "tls", "iterations", "delay", "retries",
        "retry-delay", "report", "report-format", "allure", "output", "format", "source",
        "endpoint", "query", "query-file", "variables", "header", "metadata", "timeout",
        "proto", "descriptor", "method", "data", "data-file", "count", "concurrency", "ramp",
        "config", "seed", "seed-time", "deadline", "comparison-output", "ignore-json",
        "ignore-header", "query-param", "json-field", "header-file", "default-scheme",
        "response-header", "save-test",
        "latency-percent", "latency-floor", "raw-html-diff", "port", "routes", "project", "repo",
        "mcp-config", "instructions",
        "message",
        "token-file", "destination", "client-id",
        "client-secret-name", "scope", "save-secret", "plugins-dir", "trust-file", "plugin",
        "service", "wait", "send", "auth-profile", "proto-include", "collection",
        "environment-file", "env-var", "ssl-client-cert", "ssl-client-key", "folder",
        "folder-pointer",
        "iteration-data", "iteration-data-format", "globals", "export-environment", "export-scope",
        "ca-cert", "ssl-client-p12", "ssl-passphrase-file", "ssl-client-origin", "ssl-client-map",
        "binary-file", "form", "download", "attachments", "session", "session-key-file",
        "request-id", "execution-limit", "space-metadata", "request", "request-pointer",
        "operation-id", "operation-index",
        "secret-env", "server", "expect-plan", "bin-dir", "progress", "compare-workspace",
    ]).union(RequestTransportOptions.values).union(OAuthOptions.values)
    init(_ input: [String]) throws {
        guard input.count <= 512, input.reduce(0, { $0 + $1.utf8.count }) <= 2 * 1024 * 1024 else {
            throw CLIError.usage("Arguments exceed limits.")
        }
        let boolean = Self.booleanOptions
        let valued = Self.valueOptions
        var index = 0
        var foundCommand = false
        while index < input.count {
            let item = ["-H": "--header", "-d": "--data"][input[index]] ?? input[index]
            if item.hasPrefix("--") {
                let name = String(item.dropFirst(2))
                if boolean.contains(name) {
                    guard flags.insert(name).inserted else {
                        throw CLIError.usage("Duplicate flag.")
                    }
                } else if valued.contains(name) {
                    index += 1
                    guard index < input.count, !input[index].hasPrefix("--") else {
                        throw CLIError.usage("Missing option value.")
                    }
                    guard
                        values[name] == nil
                            || [
                                "header", "metadata", "proto-include", "env-var", "secret-env",
                                "ignore-json",
                                "ignore-header", "form", "request-id", "query-param", "json-field",
                                "header-file", "response-header", "proxy-bypass",
                                "session-save-header",
                            ].contains(name)
                    else { throw CLIError.usage("Duplicate option.") }
                    values[name, default: []].append(input[index])
                } else {
                    throw CLIError.usage("Unknown option; use --help.")
                }
            } else if item.hasPrefix("-") {
                throw CLIError.usage("Use named long options; see --help.")
            } else if !foundCommand {
                command = item
                foundCommand = true
            } else {
                operands.append(item)
            }
            index += 1
        }
        if !Set(["mcp-config", "instructions"]).isDisjoint(with: values.keys),
            command != "help" || operands != ["mcp"] || value("project") == nil || flags != ["json"]
        {
            throw CLIError.usage(ProjectConnection.usage)
        }
        if flags.contains("agent"), command != "help" || !foundCommand {
            throw CLIError.usage("Use rill help [COMMAND] --agent.")
        }
        if flags.contains("targets"), command != "project-inspect" {
            throw CLIError.usage("Use project-inspect FILE --targets --json.")
        }
        if value("expect-plan") != nil, !supportsPlanCheck || flags.contains("dry-run") {
            throw CLIError.usage(
                "Use --expect-plan with the exact JSON workflow from rill help --json after approval. No requests sent."
            )
        }
        try applyRunConfig()
        if flags.contains("save-drafts") || value("space-metadata") != nil {
            guard command == "collection-import", value("format") == "httpie" else {
                throw CLIError.usage(
                    "--save-drafts and --space-metadata require collection-import --format httpie.")
            }
        }
        if command != "preflight" && value("compare-workspace") != nil {
            throw CLIError.usage("--compare-workspace requires preflight.")
        }
        if command != "request" && value("save-test") != nil {
            throw CLIError.usage("--save-test requires request.")
        }
        if command != "run",
            !Set(["config", "seed-time", "deadline"]).isDisjoint(
                with: values.keys)
                || (command != "contract-run" && value("comparison-output") != nil)
                || !Set(["github-annotations", "fail-fast"]).isDisjoint(with: flags)
        {
            throw CLIError.usage(
                "Run configuration, seed time, deadline, snapshot and annotation options require a file run."
            )
        }
        if command != "mock-generate" && flags.contains("from-har") {
            throw CLIError.usage("--from-har requires mock-generate.")
        }
        if !["run", "mock-generate"].contains(command), value("seed") != nil {
            throw CLIError.usage("--seed requires a file run or mock-generate.")
        }
        if command != "report-diff",
            !Set([
                "ignore-json", "ignore-header", "latency-percent", "latency-floor", "raw-html-diff",
            ]).isDisjoint(
                with: values.keys)
                || !Set(["metadata-only", "strict-headers"]).isDisjoint(with: flags)
        {
            throw CLIError.usage("Comparison rules require report-diff.")
        }
        let preflightOnly: Set<String> = [
            "environment-file", "env-var", "ssl-client-cert", "ssl-client-key", "folder",
            "folder-pointer", "globals",
        ]
        let allowedInputs: Set<String> =
            command == "run"
            ? [
                "env-var", "environment-file", "folder", "folder-pointer", "ssl-client-cert",
                "ssl-client-key",
                "globals",
            ]
            : command == "request" ? ["env-var", "ssl-client-cert", "ssl-client-key"] : []
        let fileOnly = preflightOnly.subtracting(allowedInputs)
        if command != "preflight", !fileOnly.isDisjoint(with: values.keys) {
            throw CLIError.usage(
                "PEM certificate/key options require run, request or preflight; folder/environment/variable inputs are supported by run and preflight, and request also accepts --env-var."
            )
        }
        if value("collection") != nil && command != "run" {
            throw CLIError.usage("--collection is supported only by native file runs.")
        }
        if command != "openapi-review",
            value("operation-id") != nil || value("operation-index") != nil
        {
            throw CLIError.usage("Operation selection requires openapi-review --source FILE.")
        }
        if value("request-id") != nil && command != "contract-run" {
            throw CLIError.usage("--request-id requires contract-run.")
        }
        if command != "request",
            !flags.isDisjoint(with: ["body-stdout", "pretty-json", "pretty-xml"])
        {
            throw CLIError.usage("Response body output options require request.")
        }
        if command != "request",
            !flags.isDisjoint(with: RequestTransportOptions.flags)
                || !RequestTransportOptions.values.isDisjoint(with: values.keys)
        {
            throw CLIError.usage("Ad-hoc transport options require request.")
        }
        if command != "request", flags.contains("headers-stdout") || value("response-header") != nil
        {
            throw CLIError.usage("--headers-stdout and --response-header require request.")
        }
        if flags.contains("no-follow") && command != "request" {
            throw CLIError.usage("--no-follow requires request.")
        }
        if value("json-field") != nil && command != "request" {
            throw CLIError.usage("--json-field requires request.")
        }
        if value("query-param") != nil && command != "request" {
            throw CLIError.usage("--query-param requires request.")
        }
        if value("header-file") != nil && command != "request" {
            throw CLIError.usage("--header-file requires request.")
        }
        if value("default-scheme") != nil && command != "request" {
            throw CLIError.usage("--default-scheme requires request.")
        }
        if !["run", "request"].contains(command),
            !FileTLSOptions.values.subtracting(["ssl-client-cert", "ssl-client-key"]).isDisjoint(
                with: values.keys)
                || !FileTLSOptions.flags.isDisjoint(with: flags)
        {
            throw CLIError.usage(
                "TLS file execution options require run or request; preflight supports only PEM pair inspection."
            )
        }
        if command != "run", value("iteration-data") != nil || value("iteration-data-format") != nil
        {
            throw CLIError.usage("Iteration-data options are supported only by file runs.")
        }
        if !["run", "preflight"].contains(command), flags.contains("translate-scripts") {
            throw CLIError.usage(
                "--translate-scripts requires a Postman file run or offline preflight.")
        }
        if command != "preflight", flags.contains("script-inventory") {
            throw CLIError.usage(
                "--script-inventory is supported only by offline Postman preflight.")
        }
        if command != "request",
            !flags.isDisjoint(with: ["multipart", "offline", "raw-preview", "stdin"])
                || !Set(["binary-file", "form", "download"]).isDisjoint(with: values.keys)
        {
            throw CLIError.usage("Preview, upload and download options require request.")
        }
        if command != "request", value("session") != nil || value("session-key-file") != nil {
            throw CLIError.usage("Persistent cookie sessions require request.")
        }
        if flags.contains("accept-import-warnings"), !foreignReview {
            throw CLIError.usage(
                "--accept-import-warnings requires an Insomnia or HTTPie reviewed file run.")
        }
        if !flags.isDisjoint(with: ["choose-attachment", "review-ca"]) {
            guard command == "run", supportsPlanCheck,
                flags.contains("dry-run") || value("expect-plan") != nil
            else {
                throw CLIError.usage(
                    "Use --choose-attachment or --review-ca with a reviewed Postman pointer run. --review-ca requires --ca-cert."
                )
            }
        }
        if command != "run", value("attachments") != nil {
            throw CLIError.usage("--attachments requires a Postman file run.")
        }
        let savedRun = Self.savedCommands.contains(command)
        if flags.contains("dry-run"), command != "run", command != "install" {
            guard savedRun || command == "perf" || command == "contract-run",
                value("workspace")?.isEmpty == false
            else {
                throw CLIError.usage(
                    "Use --dry-run with run FILE, install, or a saved run with --workspace FILE.")
            }
        }
        if flags.contains("evidence") {
            guard savedRun || command == "run" || command == "report-diff",
                flags.isDisjoint(with: ["quiet", "dry-run", "github-annotations"]),
                value("progress") != "always"
            else {
                throw CLIError.usage(
                    "Use --evidence on report-diff or a file or saved run without --quiet, --dry-run, --github-annotations or --progress always."
                )
            }
        }
        if !savedRun, command != "run", flags.contains("cookies") {
            throw CLIError.usage("--cookies requires a file or saved request/collection run.")
        }
        if !savedRun, value("execution-limit") != nil {
            throw CLIError.usage("--execution-limit requires a saved request/collection run.")
        }
        if flags.contains("all-saved") {
            guard command == "run-collection", operands.isEmpty,
                value("workspace")?.isEmpty == false
            else {
                throw CLIError.usage(
                    "Use run-collection --all-saved --workspace FILE without a collection operand.")
            }
        }
        if command != "run", value("export-environment") != nil || value("export-scope") != nil {
            throw CLIError.usage("--export-environment is supported only by file runs.")
        }
        if let color = value("color"), !["auto", "always", "never"].contains(color) {
            throw CLIError.usage("--color expects auto, always or never.")
        }
        if flags.contains("json") && flags.contains("detail") {
            throw CLIError.usage("Choose --json or --detail.")
        }
        if let format = value("report-format"),
            !["json", "markdown", "junit", "html", "ndjson", "recipe"].contains(format)
        {
            throw CLIError.usage("Unknown report format.")
        }
        if flags.contains("help") {
            operands = command == "help" ? operands : [command]
            command = "help"
        }
        if flags.contains("version") { command = "version" }
        if command != "help" && command != "version" { try validateCommandOptions() }
    }
    var requestSelected: Bool { value("request") != nil || value("request-pointer") != nil }
    var folderSelected: Bool { value("folder") != nil || value("folder-pointer") != nil }
    func value(_ name: String) -> String? { values[name]?.first }
    func required(_ name: String) throws -> String {
        guard let value = value(name), !value.isEmpty else {
            throw CLIError.usage("Missing required --" + name + ".")
        }
        return value
    }
    func operand(_ index: Int = 0) throws -> String {
        guard operands.indices.contains(index) else {
            throw CLIError.usage("Missing command input; see --help.")
        }
        return operands[index]
    }
    func integer(_ name: String, default fallback: Int) throws -> Int {
        guard let text = value(name) else { return fallback }
        guard let number = Int(text) else { throw CLIError.usage("Expected an integer option.") }
        return number
    }
    func savedRunConfiguration() throws -> RunConfiguration {
        var configuration = RunConfiguration()
        configuration.requireSuccessWhenUnchecked = true
        configuration.iterations = try integer("iterations", default: 1)
        configuration.retries = try integer("retries", default: 0)
        configuration.delayMilliseconds = try integer("delay", default: 0)
        configuration.retryDelayMilliseconds = try integer("retry-delay", default: 0)
        configuration.stopOnFailure = !flags.contains("continue-on-failure")
        configuration.cookieSession = flags.contains("cookies")
        configuration.executionLimit = try integer(
            "execution-limit", default: configuration.executionLimit)
        guard (1...10_000).contains(configuration.executionLimit) else {
            throw CLIError.usage("--execution-limit requires 1 to 10000 attempts.")
        }
        return configuration
    }
    func seconds(_ name: String = "timeout", default fallback: Double = 30) throws -> Double {
        guard let text = value(name) else { return fallback }
        guard let number = Double(text), number.isFinite, (0.1...300).contains(number) else {
            throw CLIError.usage("Expected a bounded duration.")
        }
        return number
    }
    func variableOverrides() throws -> [String: String] {
        var overrides: [String: String] = [:]
        for row in values["env-var"] ?? [] {
            guard let split = row.firstIndex(of: "="), split != row.startIndex else {
                throw CLIError.usage(
                    "--env-var expects a nonempty key=value; values are never printed.")
            }
            overrides[String(row[..<split])] = String(row[row.index(after: split)...])
        }
        return overrides
    }
    func fields(_ name: String) throws -> [Field] {
        try (values[name] ?? []).map { row in
            guard let colon = row.firstIndex(of: ":") else {
                throw CLIError.usage("Fields use name:value.")
            }
            return Field(
                name: String(row[..<colon]).trimmingCharacters(in: .whitespaces),
                value: String(row[row.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
        }
    }
    var workspaceURL: URL {
        URL(
            fileURLWithPath: value("workspace")
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                    "Library/Application Support/Rill/workspace.json"
                ).path)
    }
    var color: Bool {
        if value("color") == "never" { return false }
        if value("color") == "always" { return true }
        let environment = ProcessInfo.processInfo.environment
        return isatty(STDOUT_FILENO) == 1 && environment["NO_COLOR"] == nil
            && environment["TERM"] != "dumb"
    }
    var liveProgress: Bool {
        guard !quiet, !flags.contains("json"), !flags.contains("evidence") else { return false }
        if let mode = value("progress"), mode != "auto" { return mode == "always" }
        return isatty(STDERR_FILENO) == 1 && isatty(STDOUT_FILENO) == 1
            && ProcessInfo.processInfo.environment["TERM"] != "dumb"
    }
    var quiet: Bool { flags.contains("quiet") }
    func text(_ value: String) throws {
        if !quiet { try FileHandle.standardOutput.write(contentsOf: Data((value + "\n").utf8)) }
    }
    func json<T: Encodable>(_ value: T) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        guard data.count <= 32 * 1024 * 1024 else { throw WorkflowError.limit }
        if !quiet { try FileHandle.standardOutput.write(contentsOf: data + Data([10])) }
    }
    func write(_ data: Data, to path: String) throws {
        let destination = try outputDestination(path)
        if flags.contains("overwrite") {
            try RunReportExporter.write(data, to: destination)
        } else {
            try WorkspaceFile.writeNew(data, to: destination)
        }
    }
    func outputDestination(_ path: String) throws -> URL {
        let destination = URL(fileURLWithPath: path)
        if command == "run" {
            guard !protectsFileRunInput(destination) else {
                throw CLIError.usage(
                    "Output cannot replace run inputs, including data and TLS files.")
            }
        }
        guard destination.resolvingSymlinksInPath() != workspaceURL.resolvingSymlinksInPath() else {
            throw CLIError.usage("Output cannot replace the active workspace.")
        }
        if !flags.contains("overwrite"), FileManager.default.fileExists(atPath: destination.path) {
            throw CLIError.usage("Output exists; choose a new path or --overwrite.")
        }
        return destination
    }
    func environment(_ workspace: Workspace) throws -> RillCore.Environment? {
        let selected: UUID?
        if let name = value("environment") {
            let matches = workspace.environments.filter {
                $0.id.uuidString == name || $0.name == name
            }
            guard matches.count == 1 else {
                throw CLIError.usage("Environment is missing or ambiguous.")
            }
            selected = matches[0].id
        } else {
            selected = workspace.selectedEnvironmentID
        }
        return try selected.map { try EnvironmentResolver.resolve($0, in: workspace.environments) }
    }
    func request(_ name: String, in workspace: Workspace) throws -> RequestDraft {
        let matches = workspace.requests.filter { $0.id.uuidString == name || $0.name == name }
        guard matches.count == 1 else { throw CLIError.usage("Request is missing or ambiguous.") }
        return try transport(matches[0], workspace: workspace)
    }
    func transport(_ input: RequestDraft, workspace: Workspace) throws -> RequestDraft {
        var request = input
        if let name = value("tls") {
            let matches = (workspace.tlsProfiles ?? []).filter {
                $0.id.uuidString == name || $0.name == name
            }
            guard matches.count == 1 else {
                throw CLIError.usage("TLS profile is missing or ambiguous.")
            }
            request.tlsProfileID = matches[0].id
        }
        if let id = request.tlsProfileID,
            workspace.tlsProfiles?.first(where: { $0.id == id })?.mode == .insecure,
            !flags.contains("allow-insecure")
        {
            throw CLIError.usage("Insecure TLS requires --allow-insecure on this invocation.")
        }
        if let name = value("auth-profile") {
            let matches = (workspace.authProfiles ?? []).filter {
                $0.id.uuidString == name || $0.name == name
            }
            guard matches.count == 1 else {
                throw CLIError.usage("Auth profile is missing or ambiguous.")
            }
            request.authProfileID = matches[0].id
        }
        return request
    }
    func body() throws -> String {
        if let path = value("data-file") {
            guard
                let text = String(
                    data: try BoundedFileInput.read(URL(fileURLWithPath: path), limit: 1024 * 1024),
                    encoding: .utf8)
            else { throw CLIError.usage("Expected UTF-8 data.") }
            return text
        }
        return value("data") ?? "{}"
    }
}
let usage = """
    Rill \(RillVersion.number) — native API workbench CLI (macOS 15+)

    Usage: rill COMMAND [input] [--workspace PATH] [options]

      install [--bin-dir DIR] [--dry-run]  Create a personal rill link, default ~/.local/bin
      doctor [--workspace FILE] [--json]  Read-only local installation/input diagnostics
      completion bash|zsh|fish           Print shell completion source
      http [OPTIONS] [METHOD] URL [ITEM...]   Compose an HTTPie-style request (http --help)
      https [OPTIONS] [METHOD] URL [ITEM...]  Default to HTTPS
      httpie cli export-args            Show the terminal argument schema
      help [COMMAND] --json             Discover agent capabilities and argument templates
      help [COMMAND] --agent [--output NEW_FILE]   Print or save an AGENTS.md guide
      help COMMAND                      Show focused command help
      --accept-import-warnings         Acknowledge conversion limits after import preview
      --choose-attachment              Select one upload at the terminal before approval
      --review-ca                      Bind --ca-cert bytes to the reviewed Postman plan
      --expect-plan ID                  Check the plan and ask for approval once in a terminal
      help mcp --json --project FILE [--instructions FILE] [--mcp-config FILE]   Preview local setup
      mcp --project FILE [--native-approval]   Serve one local project over MCP stdio
      mcp --setup                 Connect Bob Shell and ChatGPT desktop in a local test folder
      mcp --print-config          Print a local MCP connection for API testing
      mcp --api [--native-approval]  Open an attached spec or application URL over MCP
      mcp --spec FILE [--native-approval]      Test one local OpenAPI or Swagger spec over MCP

      preflight FILE               Offline Postman v2 collection inspection; sends no requests
          --request /Folder/Name   One request by path or --request-pointer /item/0/item/0
          --secret-env KEY=NAME    Declare a process binding without reading its value
          --folder /Parent/Child   Exact folder names; escape ~ as ~0 and / as ~1
          --folder-pointer /item/1/item/0   Alternative zero-based folder indices
          --translate-scripts      Validate the finite native script subset; never evaluate JavaScript
          --script-inventory       Redacted source locations, inheritance counts and lexical API hints
          --globals FILE           Postman globals JSON; lower precedence than collection variables
          --environment-file FILE --env-var key=value (repeatable)
          --ssl-client-cert FILE --ssl-client-key FILE (unencrypted PEM key)
          --json                   Structured diagnostics; exit 2 for blocked inputs
      run COLLECTION.json          Run Postman v2 (default) or native inputs without desktop setup
          --request /Folder/Name   One Postman request or --request-pointer /item/0/item/0
          --secret-env KEY=NAME    Explicit Postman variable from a process secret (repeatable)
          --server ORIGIN          Replace HTTP(S) origin, preserving encoded paths and queries
          --show-origins           With --dry-run, show destination origins without paths
          --folder /Parent/Child   Selected subtree; inherited scripts/settings still checked
          --folder-pointer /item/1/item/0   Alternative zero-based folder indices from HTML reports
          --format native          Read a native Rill workspace file without opening Keychain
          --collection NAME_OR_ID --environment NAME_OR_ID   Native selection
          --allow-insecure         Native insecure profiles require explicit opt-in
          --attachments FILE       Bind Postman upload slots to explicit local files
          --dry-run                Print a redacted plan without sending or writing outputs
          --ca-cert FILE           DER/PEM roots for this run; --include-system-roots adds system trust
          --ssl-client-cert FILE --ssl-client-key FILE   PEM identity (encrypted PKCS#8 or clear)
          --ssl-client-p12 FILE   Memory-only PKCS#12 identity
          --ssl-passphrase-file FILE   Required for encrypted PEM, optional for PKCS#12
          --ssl-client-origin https://HOST:PORT   Required exact origin for a single client identity
          --ssl-client-map FILE    Versioned JSON map for up to 16 exact HTTPS origins
          --insecure               Explicitly disable server certificate/hostname verification
          --globals FILE           Postman globals JSON; lowest variable precedence
          --environment-file FILE --env-var key=value (repeatable)
          --iteration-data FILE    JSON/CSV rows; sets iteration count (cannot use --iterations)
          --iteration-data-format json|csv   Optional override for the file extension
          --iterations N --delay MS --retries N --retry-delay MS --continue-on-failure
          --report FILE --report-format json|markdown|junit|html|ndjson|recipe --allure DIR
          --config FILE            Versioned option defaults; CLI options take precedence
          --seed UINT64 --seed-time EPOCH   Run-scoped deterministic templates (SplitMix64-v1)
          --deadline SECONDS       Total execution deadline (0.01–86400), including pacing
          --comparison-output FILE Explicit raw body/header snapshot; may contain credentials
          --github-annotations     Redacted final failure annotations on stderr
          --translate-scripts      Opt-in finite script translation (Postman only)
          --cookies                Private in-memory cookie jar for this run only
          --export-environment FILE  Explicit raw final variables (Postman environment JSON)
          --export-scope environment  Only the environment layer of a translated Postman run
          --output FILE --timeout SECONDS   Explicit last-response export and request timeout
          --json | --detail        Unsupported scripts/inputs block before traffic
      project-inspect FILE         Read JSON request pointers with line and byte locations
      project-inspect FILE --targets --json   List local Rill or Postman names and selectors
      project-diff BEFORE AFTER    Compare like JSON formats without showing values
      report-diff BEFORE AFTER     Compare versioned reports/raw snapshots; --metadata-only
          --evidence   Require stable native IDs and emit two redacted diagnostic lines on stderr
          --ignore-json POINTER --ignore-header NAME (repeatable) --strict-headers
          --latency-percent N --latency-floor MS --json; unknown data cannot prove equality
          --raw-html-diff FILE includes potentially sensitive JSON paths and values
      request [METHOD] URL         Ad-hoc HTTP request; defaults to GET or POST with a body
          :[PORT][/PATH]            Shortcut for http://localhost
          --default-scheme http|https  Supply the scheme for a bare host or localhost shortcut
          --offline [--raw-preview]  Preview a buffered request as JSON without sending
          --query-param NAME=VALUE   Append a URL query field (repeatable)
          --stdin                   Read a UTF-8 request body from standard input
          --no-follow               Return the first response without following redirects
          --body-stdout             Write only the raw response body to stdout
          --pretty-json              Write only the formatted JSON response body to stdout
          --save-test FILE           Save a new native test from a live inline request (plaintext inputs)
          --pretty-xml               Write only the formatted XML response body to stdout
          --stream                  Stream raw response bytes to stdout
          --proxy URL               Use an HTTP CONNECT, HTTPS CONNECT or SOCKS5 proxy
          --proxy-ca-cert FILE      Trust a private CA for the HTTPS proxy only
          --proxy-bypass DOMAIN     Exclude a proxy domain (repeatable)
          --proxy-user USER --proxy-password-file FILE    Proxy credentials
          --max-redirects N --show-redirects  Limit and trace redirects
          --resume-etag ETAG        Resume an existing --download file using a strong ETag
          --session-save-header NAME | --session-save-auth  Persist selected HTTPS request headers
          --headers-stdout          Print the final HTTP status and response headers
          --response-header NAME    Print only named response headers (repeatable; --json available)
          --json-field PATH=VALUE   Compose nested JSON fields (repeatable, := for typed JSON)
          -H, --header name:value   Repeatable request headers
          --header-file NAME=FILE   Read a request header value from a UTF-8 file (repeatable)
          -d, --data TEXT           UTF-8 text body; or --data-file FILE (1 MiB)
          --binary-file FILE       Stream an explicit binary body
          --form NAME=VALUE|NAME@PATH   Repeatable form fields; --multipart forces multipart
          --ca-cert FILE           Explicit trust roots; scoped client TLS flags also apply
          --env-var key=value       Temporary overrides (repeatable); --timeout SECONDS
          --output FILE            Explicit raw response export; --overwrite permits replacement
          --session FILE --session-key-file FILE   Encrypted cookies for one HTTP origin
          --download FILE          Stream a successful GET to disk (256 MiB)
          --json                   Redacted status/timing/byte summary; non-2xx exits 3
          --workspace FILE         Explicit saved --environment/--auth-profile/--tls selection
      init [--json]                Create a new empty workspace (never overwrites)
      list | search TEXT           List saved IDs/names; search metadata
      run-request NAME_OR_ID       Run one saved request through shared workflow engine
      run-collection NAME_OR_ID    Run a collection; run-folder is an alias
      run-collection --all-saved --workspace FILE   Everything in the saved workspace
          --cookies --execution-limit N   Saved runs use a private jar and 1–10000 attempt budget when selected
      backup --output FILE        Credential-omitting native backup
      restore FILE --apply         Restore with a retained pre-restore backup
      diagnostics --output FILE   Allowlisted support data
      collection-import FILE       Preview native/postman/insomnia/har/bruno/httpie
          --format FORMAT --apply  Apply reviewed import (foreign credentials may use Keychain)
          --format httpie          Store unsaved drafts in a separate editor checkpoint
              --save-drafts        Explicitly convert incoming drafts to saved requests
              --space-metadata name,icon,color | all | none    Replace selected metadata
      openapi-list                  List saved definition IDs/operations
      openapi-import FILE_OR_URL    Preview; --apply commits linked requests
      openapi-refresh SOURCE_ID     Refresh saved location; --source overrides it; --apply
      openapi-review --source FILE  List operations offline. Test generated samples with
          --operation-id NAME | --operation-index N  Select a unique ID or zero-based position
      openapi-review SOURCE_ID      Review a local candidate with --source FILE [--json]
          --format examples|mock --output NEW_FILE   Generate impacted requests or routes
      contract-check REQUEST       Send a contract-linked request through shared checks
      contract-run SOURCE_ID       Run a saved definition's contracts [--request-id UUID ...]
          --comparison-output FILE  Save private response data for report-diff
      graphql --endpoint URL       --query TEXT or --query-file FILE; --variables JSON
      grpc --endpoint URL          --proto FILE or --descriptor FILE; --method service/method
          --data JSON              Sends one message and half-closes every call mode
      sse --endpoint URL           Bounded SSE session
      ws --endpoint URL            --send TEXT --wait SECONDS; bounded WebSocket session
      perf REQUEST                 --count N --concurrency N --ramp MILLISECONDS
          --dry-run --workspace FILE [--show-origins]   Plan saved runs, contracts or perf offline
      mock-generate FILE           Write a local mock project with --output FILE [--seed UINT64 | --from-har]
      mock-serve --project FILE     Or --routes FILE; --port N --json --control-stdin
      history-diff ID ID            Compare two saved history entries
      git-init | git-status         --repo DIRECTORY (separate from runtime data)
      git-commit --repo DIRECTORY   --message TEXT; exports portable workspace first
      plugins --plugins-dir DIR    List versioned data-only native extensions
      plugin-enable ID              --plugins-dir DIR --trust-file FILE --apply
      plugin-disable ID             --trust-file FILE --apply
      plugin-template              --plugin ID --service ID --plugins-dir DIR --trust-file FILE --apply
      oauth-client                 --endpoint URL --client-id ID --client-secret-name NAME
          --save-secret NAME        Acquire client-credentials token into Keychain; never prints token
      share-serve --token-file FILE [--port N] [--allow-lan]
      share-pull URL --token-file FILE --destination FILE [--allow-lan]

    Inline OAuth for request and run: --oauth-endpoint URL --oauth-origin HTTPS_ORIGIN
      --oauth-client-id ID --oauth-client-secret-name NAME reads RILL_OAUTH_SECRET_NAME
      --oauth-scope TEXT --oauth-client-auth basic|body --oauth-ca-cert FILE
    Saved runs: --environment NAME_OR_ID --tls NAME_OR_ID --allow-insecure
      --auth-profile NAME_OR_ID --server ORIGIN   Unchecked responses require HTTP 2xx
    Run options:
      --progress auto|always|never  Live attempts on stderr, suppressed for --json and --quiet
      --iterations N --delay MS --retries N --retry-delay MS --continue-on-failure
      --evidence   Write a redacted, versioned JSON diagnostic to stderr for a file or saved run
      --detail shows individual attempts/checks; --json retains machine-readable output.
      --color auto|always|never (default auto; respects NO_COLOR).
      --report FILE --report-format json|markdown|junit|html|ndjson|recipe --allure DIRECTORY
      --output FILE explicitly exports raw response data; it may contain secrets.
    Protocols: --timeout SECONDS, --header name:value (GraphQL, SSE, WS), --metadata name:value (gRPC)
      --proto-include DIRECTORY supplies additional local compiler imports (repeatable).
      --show-messages explicitly prints transient stream messages; default output is counts/status.
    General: --quiet --overwrite --help --version
    Exit codes: 0 success, 2 configuration/input, 3 runtime, 4 checks failed, 130 cancelled.
    Sharing removes bodies, credentials, profiles, values, schemas and executable hooks;
      labels and URL hosts/paths remain visible. LAN HTTP carries the token without encryption.
    Git export retains entered URL/header/body/environment content; review it before commit.
    Plugin API v1 registers data-only request-template/mock-route services; no native/JAR code loading.
    """
