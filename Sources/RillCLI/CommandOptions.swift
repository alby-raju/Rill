import Foundation
import RillCore

extension Arguments {
    static let postmanSelectors: Set<String> = [
        "folder", "folder-pointer", "request", "request-pointer",
    ]
    static let savedCommands: Set<String> = [
        "run-request", "run-collection", "run-folder", "contract-check",
    ]

    /// Older commands share the parser. Reject unused inputs before opening any workspace or sending.
    func validateCommandOptions() throws {
        let saved = Self.savedCommands.contains(command)
        let run = command == "run"
        let plannable = run || saved || command == "perf" || command == "contract-run"
        if flags.contains("show-origins") && !(plannable && flags.contains("dry-run")) {
            throw CLIError.usage("--show-origins requires a file or saved run with --dry-run.")
        }
        if value("server") != nil && !(saved || run || command == "contract-run") {
            throw CLIError.usage("--server requires a file or saved run.")
        }
        if let mode = value("progress") {
            guard saved || run || command == "contract-run",
                ["always", "auto", "never"].contains(mode)
            else {
                throw CLIError.usage("Use --progress auto|always|never for collection runs.")
            }
        }
        if requestSelected || value("secret-env") != nil || folderSelected {
            guard
                (run && (value("format") ?? "postman") == "postman") || command == "preflight"
                    || (foreignReview && supportsPlanCheck),
                Self.postmanSelectors.intersection(values.keys).count <= 1
            else {
                throw CLIError.usage(
                    "Use --secret-env with Postman files only. Select at most one folder or request by path or pointer."
                )
            }
        }
        func allow(
            _ count: Int, _ options: Set<String> = [], _ switches: Set<String> = [],
            workspace: Bool = true
        ) throws {
            let accepted = workspace ? options.union(["workspace"]) : options
            let extra = Set(values.keys).subtracting(accepted).union(
                flags.subtracting(switches.union(["quiet"])))
            if let invalid = extra.sorted().first {
                throw CLIError.usage(
                    "Unsupported --\(invalid) for \(command). Use rill help \(command). No requests sent."
                )
            }
            guard operands.count == count else {
                throw CLIError.usage(
                    "Unexpected number of inputs for \(command). Use rill help \(command).")
            }
        }
        let transport: Set<String> = ["environment", "tls", "auth-profile"]
        let display: Set<String> = ["detail", "json", "allow-insecure"]
        if saved {
            try allow(
                flags.contains("all-saved") ? 0 : 1,
                transport.union([
                    "iterations", "delay", "retries", "retry-delay", "execution-limit",
                    "expect-plan", "report",
                    "report-format", "allure", "output", "color", "progress", "server",
                ]),
                display.union([
                    "continue-on-failure", "cookies", "overwrite", "all-saved", "evidence",
                    "dry-run", "show-origins",
                ]))
            guard value("report-format") == nil || value("report") != nil,
                !flags.contains("overwrite")
                    || ["report", "allure", "output"].contains(where: { value($0) != nil })
            else {
                throw CLIError.usage(
                    "Use --report-format with --report and --overwrite only with an output.")
            }
            try validateRunOutputTypes()
            let paths = ["report", "allure", "output"].compactMap { value($0) }.map {
                URL(fileURLWithPath: $0).resolvingSymlinksInPath()
            }
            for (index, url) in paths.enumerated() {
                guard
                    !Self.aliasesInput(
                        url,
                        among: [workspaceURL.resolvingSymlinksInPath()] + Array(paths.prefix(index))
                    )
                else {
                    throw CLIError.usage(
                        "Keep report and output paths separate from each other and the workspace.")
                }
            }
            for key in ["report", "output"] {
                if let path = value(key) { _ = try outputDestination(path) }
            }
            return
        }
        switch command {
        case "init": try allow(0, [], ["json"])
        case "list", "openapi-list": try allow(0, [], ["json"])
        case "search": try allow(1, [], ["json"])
        case "perf":
            try allow(
                1, transport.union(["count", "concurrency", "ramp", "color", "expect-plan"]),
                display.union(["dry-run", "show-origins"]))
        case "backup", "diagnostics": try allow(0, ["output"], ["overwrite"])
        case "restore": try allow(1, [], ["apply"])
        case "collection-import":
            try allow(1, ["format", "space-metadata"], ["json", "apply", "save-drafts"])
        case "openapi-import": try allow(1, [], ["json", "apply"])
        case "openapi-refresh": try allow(1, ["source"], ["json", "apply"])
        case "history-diff": try allow(2, [], ["json", "show-messages"])
        case "git-init", "git-status": try allow(0, ["repo"])
        case "git-commit": try allow(0, ["repo", "message"])
        case "plugins": try allow(0, ["plugins-dir", "trust-file"], ["json"])
        case "plugin-enable": try allow(1, ["plugins-dir", "trust-file"], ["apply"])
        case "plugin-disable": try allow(1, ["plugins-dir", "trust-file"], ["apply"])
        case "plugin-template":
            try allow(0, ["plugin", "service", "plugins-dir", "trust-file"], ["apply"])
        case "oauth-client":
            try allow(
                0,
                [
                    "endpoint", "client-id", "client-secret-name", "scope", "save-secret",
                    "oauth-ca-cert", "oauth-client-auth",
                ], ["json"])
        case "share-serve": try allow(0, ["token-file", "port"], ["allow-lan"])
        case "share-pull":
            try allow(1, ["token-file", "destination"], ["allow-lan"], workspace: false)
        case "graphql":
            try allow(
                0,
                transport.union([
                    "endpoint", "header", "timeout", "query", "query-file", "variables", "output",
                ]), ["json", "overwrite", "allow-insecure"])
            guard (value("query") == nil) != (value("query-file") == nil) else {
                throw CLIError.usage("Choose --query or --query-file.")
            }
        case "ws", "sse":
            var inputs = transport.union(["endpoint", "header", "timeout"])
            if command == "ws" { inputs.formUnion(["wait", "send"]) }
            try allow(0, inputs, ["json", "show-messages", "allow-insecure"])
        case "grpc":
            try allow(
                0,
                [
                    "endpoint", "environment", "timeout", "proto", "proto-include", "descriptor",
                    "method", "metadata", "data", "data-file", "output",
                ], ["json", "overwrite", "show-messages"])
            guard value("data") == nil || value("data-file") == nil,
                value("proto") == nil || value("descriptor") == nil,
                value("proto-include") == nil || value("proto") != nil
            else {
                throw CLIError.usage(
                    "Choose one schema and one message input. --proto-include requires --proto.")
            }
        default: break  // Dedicated commands validate their own full option sets.
        }
        if command == "graphql" || command == "grpc" {
            guard let path = value("output") else {
                if flags.contains("overwrite") {
                    throw CLIError.usage("--overwrite requires --output.")
                }
                return
            }
            try validateRunOutputTypes()
            let destination = try outputDestination(path)
            let inputs =
                [workspaceURL]
                + ["query-file", "proto", "descriptor", "data-file"].compactMap { key in
                    value(key).map { URL(fileURLWithPath: $0) }
                }
            guard
                !Self.aliasesInput(destination, among: inputs.map { $0.resolvingSymlinksInPath() })
            else {
                throw CLIError.usage(
                    "Keep --output separate from the workspace and protocol inputs.")
            }
        }
    }

    func validateRunOutputTypes() throws {
        for name in ["report", "output", "allure", "export-environment", "comparison-output"] {
            guard let path = value(name) else { continue }
            var directory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: path, isDirectory: &directory)
            guard !path.isEmpty, !exists || directory.boolValue == (name == "allure") else {
                throw CLIError.usage(
                    "Choose a directory for --allure and file paths for other run outputs. No requests sent."
                )
            }
        }
    }

    func serverOverride() throws -> RunServer? {
        guard command != "help", command != "version", let text = value("server") else {
            return nil
        }
        do { return try RunServer(text) } catch {
            throw CLIError.usage(
                "--server requires an exact HTTP(S) origin with optional port, without credentials, path, query or fragment."
            )
        }
    }
}
