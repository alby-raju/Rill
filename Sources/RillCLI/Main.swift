import Darwin
import Foundation
import RillCore

@main struct RillCLI {
    static func main() async {
        signal(SIGPIPE, SIG_IGN)
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        let task = Task { () -> Int32 in
            do {
                let raw = Array(CommandLine.arguments.dropFirst())
                if raw == ["web-tools"] {
                    try WebTools.run()
                    return 0
                }
                if let command = raw.first, ["http", "https", "httpie"].contains(command) {
                    return try await TerminalCommand.run(command, Array(raw.dropFirst()))
                }
                if raw.first == "mcp" {
                    try await MCPProject.serve(Array(raw.dropFirst()))
                    return 0
                }
                let arguments = try Arguments(raw)
                if arguments.value("expect-plan") != nil {
                    let selection = try RunServer.$current.withValue(arguments.serverOverride()) {
                        try arguments.reviewedSelection()
                    }
                    let result = try await selection.execute(
                        chooseFile: LocalRunConsent.chooseFile, confirm: LocalRunConsent.terminal)
                    let (data, _) = try result.output()
                    try FileHandle.standardOutput.write(contentsOf: data + Data([10]))
                    switch result {
                    case .run(let report): try requireSuccessfulRun(report)
                    case .load(let report):
                        if report.cancelled { throw CancellationError() }
                        if !report.passed { throw CLIError.assertion }
                    }
                    return 0
                }
                let server = try arguments.serverOverride()
                try await RunServer.$current.withValue(server) {
                    try await OAuthOptions.withAuthorization(arguments) { @Sendable in
                        if arguments.flags.contains("evidence") {
                            try await RunEvidence.recording { try await execute(arguments) }
                        } else {
                            try await execute(arguments)
                        }
                    }
                }
                return Task.isCancelled ? 130 : 0
            } catch is CancellationError { return 130 } catch CLIError.assertion {
                return 4
            } catch let error as ReviewError {
                let hint =
                    error == .denied
                    ? " Run --expect-plan in an interactive terminal or use rill mcp." : ""
                try? FileHandle.standardError.write(
                    contentsOf: Data((error.message + hint + "\n").utf8))
                return 2
            } catch CLIError.usage(let text) {
                try? FileHandle.standardError.write(contentsOf: Data((text + "\n").utf8))
                return 2
            } catch let identity as ReviewedIdentityUnavailable {
                try? FileHandle.standardError.write(
                    contentsOf: Data((identity.message + "\n").utf8))
                return 3
            } catch let issue as ReviewedSessionError {
                try? FileHandle.standardError.write(contentsOf: Data((issue.guidance + "\n").utf8))
                return 3
            } catch CLIError.runtime {
                if Task.isCancelled { return 130 }
                try? FileHandle.standardError.write(
                    contentsOf: Data(
                        "Execution failed. Check the redacted result summary and endpoint; runtime content omitted.\n"
                            .utf8))
                return 3
            } catch {
                if Task.isCancelled { return 130 }
                if let failure = TLSFailure.classify(error) {
                    try? FileHandle.standardError.write(
                        contentsOf: Data((failure.message + "\n").utf8))
                    return 3
                }
                try? FileHandle.standardError.write(
                    contentsOf: Data(
                        ("Operation failed (" + DiagnosticFailure.classify(error).rawValue
                            + "). Check inputs, credentials and endpoint; runtime content omitted.\n")
                            .utf8))
                return 3
            }
        }
        let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        let terminate = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        interrupt.setEventHandler { task.cancel() }
        terminate.setEventHandler { task.cancel() }
        interrupt.resume()
        terminate.resume()
        let status = await task.value
        interrupt.cancel()
        terminate.cancel()
        Darwin.exit(status)
    }
    static func execute(_ args: Arguments) async throws {
        switch args.command {
        case "help": try help(args)
        case "doctor": try doctor(args)
        case "install": try install(args)
        case "completion": try completion(args)
        case "preflight": try await preflight(args)
        case "openapi-review": try reviewOpenAPI(args)
        case "request": try await request(args)
        case "contract-run": try await runContracts(args)
        case "run": try await runFile(args)
        case "report-diff": try reportDiff(args)
        case "project-inspect", "project-diff": try project(args)
        case "mock-generate": try generateMock(args)
        case "version": try args.text(RillVersion.number)
        case "init":
            guard !FileManager.default.fileExists(atPath: args.workspaceURL.path) else {
                throw CLIError.usage("Workspace already exists.")
            }
            try WorkspaceFile.create(Workspace(), at: args.workspaceURL)
            if args.flags.contains("json") {
                try args.json(["created": true])
            } else {
                try args.text("Workspace created")
            }
        case "graphql", "grpc", "sse", "ws", "mock-serve", "share-pull":
            try await protocolCommand(args)
        default: try await workspaceCommand(args)
        }
    }
    static func waitForCancellation() async throws {
        while true { try await Task.sleep(for: .seconds(1)) }
    }
}
