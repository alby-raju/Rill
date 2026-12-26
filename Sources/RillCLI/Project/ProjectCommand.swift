import Foundation
import RillCore

private enum ProjectCommand {
    static func inspect(_ command: String, _ paths: [String]) throws -> ProjectAudit.Report {
        guard paths.count == (command == "project-inspect" ? 1 : 2),
            ["project-inspect", "project-diff"].contains(command)
        else { throw ComparisonError.unsupported }
        func read(_ path: String) throws -> Data {
            let url = URL(fileURLWithPath: path)
            #if os(macOS) && !RILL_PORTABLE
                return try BoundedFileInput.read(url, limit: 8 * 1024 * 1024)
            #else
                guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
                else { throw ComparisonError.unsupported }
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                let limit = 8 * 1024 * 1024
                var data = Data()
                while let part = try file.read(upToCount: min(65536, limit + 1 - data.count)),
                    !part.isEmpty
                {
                    data.append(part)
                    guard data.count <= limit else { throw ComparisonError.limit }
                }
                return data
            #endif
        }
        return try ProjectAudit.inspect(
            read(paths[0]), comparing: paths.count == 2 ? read(paths[1]) : nil)
    }
    static func text(_ report: ProjectAudit.Report) -> String {
        let rows = report.findings.map { row in
            let point = row.after ?? row.before!
            return
                "\(point.pointer.isEmpty ? "/" : point.pointer) · line \(point.line), byte \(point.byteColumn) · \(row.kind) \(row.state) "
                + row.fields.joined(separator: ", ")
        }
        return (["\(report.format) · \(report.requests) requests"] + rows).joined(separator: "\n")
    }
    static func message(_ error: Error) -> String {
        if let invalid = error as? ProjectAudit.Invalid {
            return
                "Invalid project input \(invalid.file), line \(invalid.line), byte \(invalid.byteColumn)."
        }
        return
            "Use project-inspect FILE or project-diff BEFORE AFTER with matching native, Postman, HTTPie Desktop, Insomnia v4 or HAR 1.2 JSON (up to 8 MiB per file)."
    }
}

#if os(macOS) && !RILL_PORTABLE
    extension RillCLI {
        static func project(_ args: Arguments) throws {
            guard args.values.isEmpty, args.flags.isSubset(of: ["json", "quiet"]) else {
                throw CLIError.usage("Project discovery accepts --json or --quiet.")
            }
            let report: ProjectAudit.Report
            do {
                report = try ProjectCommand.inspect(args.command, args.operands)
            } catch is CancellationError { throw CancellationError() } catch {
                throw CLIError.usage(ProjectCommand.message(error))
            }
            if args.flags.contains("json") {
                try args.json(report)
            } else {
                try args.text(ProjectCommand.text(report))
            }
            if report.changed { throw CLIError.assertion }
        }
    }
#else
    /// Only these read-only commands are available on the portability target.
    @main struct ProjectTool {
        static func main() {
            let args = Array(CommandLine.arguments.dropFirst())
            if args == ["--help"] || args.isEmpty {
                print(
                    "Rill project tools\nproject-inspect FILE [--json]\nproject-diff BEFORE AFTER [--json]"
                )
                return
            }
            do {
                let json = args.contains("--json")
                let report = try ProjectCommand.inspect(
                    args[0], args.dropFirst().filter { $0 != "--json" })
                if json {
                    print(String(decoding: try JSONEncoder().encode(report), as: UTF8.self))
                } else {
                    print(ProjectCommand.text(report))
                }
                if report.changed { exit(4) }
            } catch {
                try? FileHandle.standardError.write(
                    contentsOf: Data((ProjectCommand.message(error) + "\n").utf8))
                exit(2)
            }
        }
    }
#endif
