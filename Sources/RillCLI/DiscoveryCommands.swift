import Foundation
import RillCore

extension RillCLI {
    static func help(_ args: Arguments) throws {
        guard args.operands.count <= 1 else { throw CLIError.usage("Use help [COMMAND].") }
        if !args.flags.isDisjoint(with: ["agent", "json"]) {
            return try AgentGuide.printHelp(args)
        }
        guard let command = args.operands.first else {
            try args.text(usage)
            return
        }
        guard commandNames.contains(command) else {
            throw CLIError.usage("Unknown help command; use --help.")
        }
        let focused: [String: String] = [
            "help":
                "help [COMMAND] [--json | --agent [--output NEW_FILE]]\nDiscover commands and reviewed project workflows. --json prints versioned inputs, argument templates, effects and result types. --agent prints Markdown or saves a new file such as AGENTS.md. Existing files are never replaced.",
            "mcp":
                MCPProject.usage
                    + """

                    Run rill mcp --setup [--folder NEW_FOLDER] [--server HTTPS_URL [--ca FILE]] to prepare a local project for Bob Shell and ChatGPT desktop. The default is ~/Rill API Tests. Existing settings are never replaced. Open a new local chat in that folder and give it an application URL. No credentials go in the settings. A server restricts both discovery and testing to its HTTPS origin.
                    Run rill mcp --print-config to print a local API connection for a trusted stdio client. This reads no credentials and changes no settings.
                    With --api use open_spec to attach non-secret JSON or YAML (512 KiB) or approve an application or spec URL. With --spec FILE choose a local file up to 8 MiB without sending it to the model. With --project FILE use an existing Rill or Postman project.
                    Start with list_targets and check_example offline, then preview_request and execute_request. For 2–10 GET or HEAD operations on one server use preview_requests and execute_requests for one approval. Public operations stay anonymous. Each run needs fresh confirmation. --native-approval enables Mac confirmation for clients without forms and local secure sign-in for API tests. Keep tokens, passwords and keys out of chat. Use forget_sign_in to clear session sign-ins or reload_project after editing a connected file.
                    API options
                      --server URL   Restrict lookup and API tests to one origin. Supply the missing server for local specs. Use HTTPS for sign-in or a private CA.
                      --ca FILE      Use a trusted PEM or DER CA with --server.
                      --auth bearer|basic|api-key   Bind RILL_MCP_TOKEN, RILL_MCP_USERNAME and RILL_MCP_PASSWORD, or RILL_MCP_API_KEY from the server process to --server. Use --scheme NAME to select one declared scheme.
                      --spec-bearer  Allow the separate RILL_MCP_SPEC_TOKEN for an explicitly confirmed exact document URL on --server.
                    For a project setup preview use \(ProjectConnection.usage).
                    """,
            "perf":
                "perf NAME_OR_ID [--workspace FILE] [--environment NAME_OR_ID] [--count N] [--concurrency N] [--ramp MS] [--dry-run [--show-origins]] [--json]\nLoad test one saved request. Count 1–10000, concurrency 1–64, ramp 0–60000 ms. Use --dry-run with --workspace to inspect before sending. JSON includes duration in seconds and the ordered samples array.",
            "install":
                "install [--bin-dir DIRECTORY] [--dry-run] [--json]\nCreate a symlink to this executable in ~/.local/bin or an explicit directory. Existing files and shell profiles are left alone. Keep the app or extracted archive in place.",
            "run-request": savedHelp("run-request NAME_OR_ID"),
            "run-folder": savedHelp("run-folder NAME_OR_ID"),
            "run-collection": savedHelp(
                "run-collection NAME_OR_ID | rill run-collection --all-saved --workspace FILE"),
            "contract-check": savedHelp("contract-check NAME_OR_ID"),
            "oauth-client":
                "oauth-client --workspace FILE --endpoint URL --client-id ID --client-secret-name NAME --save-secret TOKEN_NAME [--scope TEXT] [--oauth-client-auth basic|body] [--oauth-ca-cert FILE] [--json]\nStores a token in Keychain. For automatic renewal in memory, see rill help run.",
            "http": TerminalCommand.help + "\n" + TerminalCommand.manual,
            "https": TerminalCommand.help + "\n" + TerminalCommand.manual,
            "httpie":
                "Use rill httpie --help for optional external HTTPie runtime and update checks.",
            "project-inspect":
                "project-inspect FILE [--json]\nList structural locations in native, Postman, HTTPie Desktop, Insomnia v4 or HAR 1.2 JSON. No traffic or Keychain access. Use project-inspect FILE --targets --json to include local request, collection and environment names and exact selectors for Rill or Postman v2. Names may be private.",
            "project-diff":
                "project-diff BEFORE AFTER [--json]\nCompare like JSON formats by native or Insomnia ID, otherwise by structural position. Values are omitted. Exit 4 for changes.",
            "contract-run":
                "contract-run SOURCE_ID [--workspace FILE] [--dry-run [--show-origins]] [--server ORIGIN] [--progress auto|always|never] [--request-id UUID ...] [--environment NAME] [--continue-on-failure] [--report FILE --report-format json|markdown|junit|html|ndjson|recipe] [--comparison-output PRIVATE_FILE] [--json|--detail|--quiet]\nRun saved contract-linked requests in workspace order using their configured endpoints. Select exact request IDs or run the source's complete saved selection. Contract checks must be enabled and native hooks must keep execution sequential.",
            "openapi-review":
                "openapi-review --source FILE [--operation-id NAME | --operation-index N] [--json] [--show-messages]\nList supported local operations by zero-based position, or check one generated request and response offline. Paths and operation IDs require --show-messages. Exit 4 for failed sample checks. No workspace, network or Keychain access.\n\nrill openapi-review SOURCE_ID --source FILE [--workspace FILE] [--format examples|mock --output NEW_FILE] [--json|--quiet] [--show-messages]\nCompare a saved definition with a local candidate and list impacted request IDs and planned refresh actions. Paths are omitted unless explicitly requested. Reads workspace metadata without applying changes, accessing Keychain or sending requests.",
            "report-diff":
                "report-diff BEFORE AFTER [--evidence] [--metadata-only] [--ignore-json POINTER] [--ignore-header NAME] [--strict-headers] [--latency-percent N] [--latency-floor MS] [--raw-html-diff FILE] [--json|--quiet]\nCompare versioned reports or explicit raw snapshots. --evidence requires native IDs and writes two redacted diagnostic lines to stderr. Missing payloads are unknown; ordinary reports require --metadata-only. Exit 4 for observed drift, 2 for incomplete/invalid comparison, 0 for complete equality under selected rules. Console output omits payload/header values. Explicit raw HTML includes private JSON differences.",
            "mock-generate":
                "mock-generate FILE --output PROJECT [--seed UINT64 | --from-har] [--overwrite] [--json|--quiet]\nGenerate an editable mock project from a local OpenAPI or Swagger file. Use --from-har to build sanitized recording routes from a local HAR 1.2 file. Explicit OpenAPI examples take precedence. Seeded schema fallback is reproducible. No listener, network fetch or workspace access.",
            "mock-serve":
                "mock-serve --project FILE|--routes FILE [--port N] [--json] [--control-stdin] [--quiet]\nLoopback-only HTTP. Port 0 chooses an available port. Project version 1 is shared with the desktop. --json emits one compact readiness record. --control-stdin accepts newline-terminated status/reset/stop (64 bytes maximum); EOF stops. Ctrl+C/SIGTERM stops and exits 130. No personal workspace or Keychain access.",
            "doctor":
                "doctor [--workspace FILE] [--json|--quiet]\nChecks local installation and optional explicit workspace without network, Keychain access or mutation. Optional compiler absence is a warning; invalid workspace exits 2.",
            "completion":
                "completion bash|zsh|fish\nPrint static shell completion source. No workspace, network or credential access. Preserve the full CLI installation when adding its bin directory to PATH.",
            "run": runHelp,
            "preflight":
                "preflight FILE [--request /Folder/Name | --request-pointer /item/0/item/1] [--secret-env KEY=NAME] [--translate-scripts] [--script-inventory] [--folder /Parent/Child | --folder-pointer /item/1/item/0] [--globals FILE] [--environment-file FILE] [--env-var key=value] [--json]\nOffline Postman validation; no requests or credential hydration. Does not execute scripts, iteration data or cookie chains.\n\nrill preflight BEFORE --compare-workspace AFTER [--json|--detail|--quiet]\nCompare two explicit native snapshots for static origin, variable and profile changes. Values are omitted. Partial coverage exits 2.",
            "request":
                "request [METHOD] URL [--offline] [--header 'Name: value'] [--header-file NAME=FILE] [--data TEXT|--data-file FILE|--binary-file FILE|--form NAME=VALUE|NAME@PATH] [--multipart] [--json-field PATH=VALUE] [--env-var key=value] [--output FILE|--download FILE|--body-stdout|--pretty-json|--pretty-xml] [--session FILE --session-key-file FILE] [--no-follow] [--headers-stdout | --response-header NAME] [--save-test NEW_FILE] [--json]\nOmit METHOD for GET, or POST with a body. Use :[PORT][/PATH] for localhost or --default-scheme http|https for a bare host. Form fields repeat. File fields use multipart automatically. Use --ca-cert and scoped --ssl-client options for headless TLS. --download streams a successful GET to disk. One explicit HTTP request. Cookies persist only with an explicit encrypted session. --save-test stores a live inline request and expected status in plaintext. Raw output can contain secrets.\nFor automatic bearer tokens: --oauth-endpoint URL --oauth-origin HTTPS_ORIGIN --oauth-client-id ID --oauth-client-secret-name NAME [--oauth-ca-cert FILE]. Supply RILL_OAUTH_SECRET_NAME in the environment.",
        ]
        if let text = focused[command] {
            let review =
                CLIWorkflow.all.contains { $0.arguments.first == command }
                ? "\nReviewed JSON workflows: use rill help \(command) --json. Replace --dry-run and --show-origins with --expect-plan ID for a one-time terminal confirmation. A changed project or selection requires a fresh review."
                : ""
            try args.text(
                "rill " + text + review
                    + "\n\nExit codes: 0 success, 2 invalid input, 3 runtime/transport, 4 failed assertions, 130 cancellation."
            )
        } else {
            try args.text("Command: " + command + "\n\n" + usage)
        }
    }
    private static let runHelp = """
        run FILE [--format postman|native] [OPTIONS]

        Get started
          rill run smoke.json --dry-run --show-origins
          rill run smoke.json --request '/Accounts/Me' --secret-env token=API_TOKEN
          rill run smoke.json --server https://staging.example.test
          rill run workspace.json --format native --collection Smoke --environment QA

        Reviewed file runs
          Use --json --dry-run, then replace --dry-run with --expect-plan ID.
          Postman pointers can bind --environment-file and --iteration-data.
          Use --review-ca with --ca-cert or --choose-attachment for one local file.
          For Insomnia and HTTPie, preview collection-import first, then use
          --format insomnia|httpie --request NAME --accept-import-warnings.

        Selection and inputs
          Postman  --folder /Parent/Child | --request /Folder/Name
                   --folder-pointer /item/1 | --request-pointer /item/0/item/1
                   --secret-env KEY=NAME --globals FILE --environment-file FILE
                   --attachments FILE --translate-scripts
          Native   --collection NAME_OR_ID --environment NAME_OR_ID
          Both     --server ORIGIN --env-var key=value --iteration-data FILE --cookies
                   --iterations N --retries N --delay MS --retry-delay MS
                   --continue-on-failure --deadline SECONDS --dry-run [--show-origins]

        Trust and authentication
          --ca-cert FILE [--include-system-roots] --ssl-client-origin ORIGIN
          --ssl-client-p12 FILE --ssl-passphrase-file FILE | --ssl-client-map FILE
          --oauth-origin HTTPS_ORIGIN --oauth-endpoint URL --oauth-client-id ID
          --oauth-client-secret-name NAME [--oauth-scope TEXT] [--oauth-ca-cert FILE]
          [--oauth-client-auth basic|body]  Reads RILL_OAUTH_SECRET_NAME and renews
          expiring client credentials. See rill --help for all TLS inputs.

        Progress and output
          Watch live in a terminal. Use --detail for each attempt and check.
          --progress auto|always|never   --color auto|always|never   --json | --quiet
          --report FILE --report-format json|markdown|junit|html|ndjson|recipe --allure DIR
          --config FILE --seed N [--seed-time EPOCH] --github-annotations --overwrite
          --evidence   Redacted JSON diagnostic on stderr in place of live progress
          Private exports may contain secrets. Use --output FILE, --comparison-output
          FILE or --export-environment FILE [--export-scope environment] with care.

        Postman file attachments require explicit bindings. Unsupported scripts block
        before traffic. --translate-scripts opts into the finite native subset and
        enables --export-scope environment. No desktop workspace or Keychain access.
        """

    private static func savedHelp(_ syntax: String) -> String {
        syntax + """
             [--workspace FILE] [--environment NAME_OR_ID]
            --dry-run [--show-origins]  Plan offline with an explicit --workspace FILE
            --server ORIGIN --tls PROFILE --allow-insecure --auth-profile PROFILE --cookies
            --iterations N --retries N --delay MS --retry-delay MS --execution-limit N
            --continue-on-failure --report FILE --report-format json|ndjson|junit|html|markdown|recipe
            --detail | --json | --quiet    --progress auto|always|never    --color auto|always|never
            --evidence   Redacted JSON diagnostic on stderr in place of live progress
            Saved names must be unique. Use list --workspace FILE for IDs. Unchecked responses require HTTP 2xx.
            """
    }

    static let commandNames = [
        "project-inspect", "project-diff", "mcp", "http", "https", "httpie",
        "report-diff", "help", "version", "doctor", "install", "completion", "preflight", "request",
        "run",
        "init", "list",
        "search", "run-request", "run-collection", "run-folder", "backup", "restore", "diagnostics",
        "collection-import", "openapi-list", "openapi-import", "openapi-refresh", "openapi-review",
        "contract-check", "contract-run", "perf", "history-diff", "git-status", "git-init",
        "git-commit", "plugins", "plugin-enable",
        "plugin-disable", "plugin-template", "oauth-client", "share-serve", "share-pull", "graphql",
        "grpc", "sse", "ws", "mock-generate", "mock-serve",
    ]

    static func doctor(_ args: Arguments) throws {
        guard args.operands.isEmpty, Set(args.values.keys).isSubset(of: ["workspace"]),
            args.flags.isSubset(of: ["json", "quiet"])
        else { throw CLIError.usage("Use doctor [--workspace FILE] [--json|--quiet].") }
        struct Check: Encodable {
            let id: String
            let status: String
            let guidance: String
        }
        var checks = [
            Check(id: "platform", status: "passed", guidance: "Native macOS 15+ CLI."),
            Check(
                id: "credentials", status: "notChecked",
                guidance:
                    "No Keychain or process secrets inspected. Supply explicit inputs for file runs."
            ),
        ]
        let path = pathStatus()
        checks.append(
            Check(
                id: "commandOnPath", status: path == "active" ? "passed" : "warning",
                guidance: path == "active"
                    ? "This CLI is on PATH."
                    : path == "different"
                        ? "A different rill comes first on PATH. Check command -v rill."
                        : "Run this executable with install to create a personal rill command."))
        let compiler = try? ProtobufCompiler.bundledExecutable()
        checks.append(
            Check(
                id: "protobufCompiler", status: compiler == nil ? "warning" : "passed",
                guidance: compiler == nil
                    ? "Bundled protoc unavailable. Keep the complete CLI archive or app installation; HTTP file runs remain available."
                    : "Bundled protoc is executable. No host PATH compiler selected."))
        if args.value("workspace") != nil {
            do {
                _ = try WorkspaceFile.load(from: args.workspaceURL)
                checks.append(
                    Check(
                        id: "workspace", status: "passed",
                        guidance: "Explicit workspace decoded read-only; no credentials loaded."))
            } catch {
                checks.append(
                    Check(
                        id: "workspace", status: "failed",
                        guidance:
                            "Explicit workspace is missing, unreadable or invalid. Check file format/permissions; content and path omitted."
                    ))
            }
        }
        let passed = !checks.contains { $0.status == "failed" }
        if args.flags.contains("json") {
            struct Result: Encodable {
                let schemaVersion = 1
                let version = RillVersion.number
                let passed: Bool
                let checks: [Check]
            }
            try args.json(Result(passed: passed, checks: checks))
        } else {
            try args.text("Rill \(RillVersion.number) · local diagnostics (no network requests)")
            for check in checks {
                try args.text("\(check.id): \(check.status) · \(check.guidance)")
            }
        }
        if !passed { throw CLIError.usage("Doctor found invalid inputs; see the redacted checks.") }
    }

    static func completion(_ args: Arguments) throws {
        guard args.operands.count == 1, args.values.isEmpty, args.flags.isEmpty else {
            throw CLIError.usage(
                "Use completion bash|zsh|fish; redirect stdout to your shell's completion file.")
        }
        let commands = commandNames.joined(separator: " ")
        let terminalNames = TerminalOptions.switches.union(TerminalOptions.parameters)
        let resets = Set(terminalNames.map { "no-" + $0 })
        let flags = Arguments.booleanOptions.union(TerminalOptions.switches)
            .union(resets).union(["no-config"])
        let values = Arguments.valueOptions.union(TerminalOptions.parameters)
            .union(["runtime-dir", "origin"]).subtracting(flags)
        let options =
            (flags.union(values).sorted().map { "--" + $0 })
            .joined(separator: " ")
        let result: String
        switch args.operands[0] {
        case "bash":
            result = """
                _rill_complete() {
                  local cur="${COMP_WORDS[COMP_CWORD]}" candidate
                  COMPREPLY=()
                  if [[ "$COMP_CWORD" -eq 1 ]]; then
                    while IFS= read -r candidate; do COMPREPLY+=("$candidate"); done < <(compgen -W '\(commands)' -- "$cur")
                  elif [[ "$cur" == --* ]]; then
                    while IFS= read -r candidate; do COMPREPLY+=("$candidate"); done < <(compgen -W '\(options)' -- "$cur")
                  else
                    while IFS= read -r candidate; do COMPREPLY+=("$candidate"); done < <(compgen -f -- "$cur")
                  fi
                }
                complete -F _rill_complete -o filenames rill
                """
        case "zsh":
            let arguments =
                flags.sorted().map { "'--\($0)'" }
                + values.sorted().map { "'--\($0):value:_files'" }
            result = """
                #compdef rill
                _arguments \\
                  '1:command:(\(commands))' \\
                  \(arguments.joined(separator: " \\\n  ")) \\
                  '*:file:_files'
                """
        case "fish":
            var lines = [
                "complete -c rill -f",
                "complete -c rill -n '__fish_use_subcommand' -a '\(commands)'",
            ]
            lines += flags.sorted().map { "complete -c rill -l \($0)" }
            lines += values.sorted().map { "complete -c rill -l \($0) -r -F" }
            result = lines.joined(separator: "\n")
        default: throw CLIError.usage("Completion shell must be bash, zsh or fish.")
        }
        try args.text(result)
    }
}
