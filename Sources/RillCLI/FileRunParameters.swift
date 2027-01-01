import Foundation
import RillCore

/// Validate the command and protect file destinations before loading run inputs.
struct FileRunParameters {
    let args: Arguments
    let format: String
    let dryRun: Bool
    let timeout: Double
    let config: RunConfiguration
    let attachments: AttachmentOptions
    let tlsOptions: FileTLSOptions

    init(_ input: Arguments) throws {
        let tlsOptions = try FileTLSOptions(input)
        let attachments = try AttachmentOptions(input)
        var resolved = input
        if !input.flags.contains("dry-run") {
            resolved.referencedRunInputs =
                tlsOptions.referencedInputs + Array(attachments.files.values)
        }
        let args = resolved
        let dryRun = args.flags.contains("dry-run")
        if let scope = args.value("export-scope") {
            guard scope == "environment", args.value("export-environment") != nil,
                args.flags.contains("translate-scripts"),
                (args.value("format") ?? "postman") == "postman"
            else {
                throw CLIError.usage(
                    "Use --export-scope environment with --translate-scripts and --export-environment FILE."
                )
            }
        }
        guard args.operands.count == 1,
            Set(args.values.keys).isSubset(
                of: FileRunOptions.values.union(["config", "secret-env", "server", "expect-plan"])
                    .union(
                        OAuthOptions.values)),
            args.flags.isSubset(of: FileRunOptions.flags.union(["show-origins", "evidence"])),
            args.value("report-format") == nil || args.value("report") != nil
        else {
            throw CLIError.usage(
                "Use run FILE with --format postman|native, supported selection/environment/data/TLS options, pacing/retry and reports. Saved-workspace options are separate."
            )
        }
        guard args.value("iteration-data-format") == nil || args.value("iteration-data") != nil,
            args.value("iteration-data") == nil || args.value("iterations") == nil
        else {
            throw CLIError.usage(
                "--iteration-data determines the iteration count and cannot be combined with --iterations. --iteration-data-format requires --iteration-data. No requests sent."
            )
        }
        guard
            ["json", "markdown", "junit", "html", "ndjson", "recipe"].contains(
                args.value("report-format") ?? "json")
        else { throw CLIError.usage("Unknown report format. No requests sent.") }
        let format = args.value("format") ?? "postman"
        guard ["postman", "native"].contains(format),
            format != "postman"
                || (args.value("collection") == nil && args.value("environment") == nil
                    && !args.flags.contains("allow-insecure")),
            format != "native"
                || (!args.folderSelected && !args.requestSelected
                    && args.value("environment-file") == nil
                    && args.value("globals") == nil && args.value("attachments") == nil
                    && !args.flags.contains("translate-scripts"))
        else {
            throw CLIError.usage(
                "Postman runs use --folder/--folder-pointer/--request/--request-pointer/--globals/--environment-file/--attachments. Native runs use --collection/--environment and optional --allow-insecure. Choose --format postman|native explicitly. No requests sent."
            )
        }
        let config = try Self.configuration(args)
        self.format = format
        self.args = args
        self.dryRun = dryRun
        self.timeout = try args.seconds()
        guard timeout >= 1 else {
            throw CLIError.usage("--timeout must be between 1 and 300 seconds.")
        }
        if !dryRun { try Self.validateFileRunOutputs(args) }
        self.attachments = attachments
        self.tlsOptions = tlsOptions
        self.config = config
    }

    private static func configuration(_ args: Arguments) throws -> RunConfiguration {
        var config = RunConfiguration()
        config.iterations = try args.integer("iterations", default: 1)
        config.retries = try args.integer("retries", default: 0)
        config.delayMilliseconds = try args.integer("delay", default: 0)
        config.retryDelayMilliseconds = try args.integer("retry-delay", default: 0)
        guard !args.flags.isSuperset(of: ["fail-fast", "continue-on-failure"]) else {
            throw CLIError.usage("Choose --fail-fast or --continue-on-failure.")
        }
        config.stopOnFailure = !args.flags.contains("continue-on-failure")
        if let value = args.value("seed") {
            guard let seed = UInt64(value) else {
                throw CLIError.usage("--seed requires an unsigned 64-bit integer.")
            }
            config.seed = seed
        }
        if let value = args.value("seed-time") {
            guard let epoch = Int64(value) else {
                throw CLIError.usage("--seed-time requires Unix epoch seconds.")
            }
            config.seedTimestamp = epoch
        }
        if let value = args.value("deadline") {
            guard let seconds = Double(value) else {
                throw CLIError.usage("--deadline requires seconds from 0.01 to 86400.")
            }
            config.totalDeadlineSeconds = seconds
        }
        if args.value("comparison-output") != nil {
            config.retainComparisonHeaders = true
            config.retentionBytes = 8 * 1024 * 1024
        }
        do { try config.validate() } catch { throw CLIError.usage("Run limits are invalid.") }
        return config
    }
    private static func validateFileRunOutputs(_ args: Arguments) throws {
        try args.validateRunOutputTypes()
        guard
            !args.flags.contains("overwrite") || args.value("report") != nil
                || args.value("output") != nil || args.value("allure") != nil
                || args.value("export-environment") != nil || args.value("comparison-output") != nil
        else {
            throw CLIError.usage("--overwrite requires a report/output destination.")
        }
        let destinations = [
            args.value("report"), args.value("output"), args.value("export-environment"),
            args.value("comparison-output"),
        ].compactMap { $0 }
        let normalized = destinations.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() }
        guard Set(normalized).count == normalized.count,
            !normalized.contains(where: args.protectsFileRunInput),
            !normalized.contains(args.workspaceURL.resolvingSymlinksInPath())
        else {
            throw CLIError.usage(
                "Outputs must be distinct and cannot replace run inputs (including data and TLS files) or the desktop workspace."
            )
        }
        for destination in destinations
        where FileManager.default.fileExists(atPath: destination)
            && !args.flags.contains("overwrite")
        {
            throw CLIError.usage("Output exists; choose a new path or --overwrite.")
        }
        if let directory = args.value("allure") {
            var isDirectory: ObjCBool = false
            guard !args.protectsFileRunInput(URL(fileURLWithPath: directory)),
                URL(fileURLWithPath: directory).resolvingSymlinksInPath()
                    != args.workspaceURL.resolvingSymlinksInPath(),
                !FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory)
                    || isDirectory.boolValue
            else {
                throw CLIError.usage("Allure output must be a directory distinct from input files.")
            }
        }
    }
}
