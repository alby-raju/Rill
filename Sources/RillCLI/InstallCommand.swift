import Darwin
import Foundation
import MachO

extension RillCLI {
    static func executableURL() throws -> URL {
        var capacity: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &capacity)
        guard (1...65536).contains(capacity) else {
            throw CLIError.usage("Could not locate this CLI.")
        }
        var path = [CChar](repeating: 0, count: Int(capacity))
        guard _NSGetExecutablePath(&path, &capacity) == 0 else {
            throw CLIError.usage("Could not locate this CLI.")
        }
        return URL(fileURLWithFileSystemRepresentation: path, isDirectory: false, relativeTo: nil)
            .resolvingSymlinksInPath()
    }

    static func pathStatus() -> String {
        let executable = try? executableURL()
        for item in (ProcessInfo.processInfo.environment["PATH"] ?? "").split(
            separator: ":", omittingEmptySubsequences: false)
        {
            let candidate = URL(fileURLWithPath: item.isEmpty ? "." : String(item))
                .appendingPathComponent("rill")
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
                !isDirectory.boolValue, FileManager.default.isExecutableFile(atPath: candidate.path)
            {
                return candidate.resolvingSymlinksInPath() == executable ? "active" : "different"
            }
        }
        return "missing"
    }

    /// Link the intact installation. Never edit shell profiles or replace an existing path.
    static func install(_ args: Arguments) throws {
        guard args.operands.isEmpty, Set(args.values.keys).isSubset(of: ["bin-dir"]),
            args.flags.isSubset(of: ["quiet", "dry-run", "json"]), args.value("bin-dir") != ""
        else { throw CLIError.usage("Use install [--bin-dir DIRECTORY] [--dry-run] [--json].") }
        let manager = FileManager.default
        let directory =
            args.value("bin-dir").map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? manager.homeDirectoryForCurrentUser.appendingPathComponent(
                ".local/bin", isDirectory: true)
        let path = directory.standardizedFileURL.path
        var isDirectory: ObjCBool = false
        guard !path.contains(":"),
            path.unicodeScalars.allSatisfy({
                !CharacterSet.controlCharacters.contains($0)
                    && !CharacterSet.illegalCharacters.contains($0)
                    && !CharacterSet.newlines.contains($0)
                    && $0.properties.generalCategory != .format
            }),
            !manager.fileExists(atPath: path, isDirectory: &isDirectory) || isDirectory.boolValue
        else {
            throw CLIError.usage(
                "Use a directory without colons or control characters for --bin-dir.")
        }
        let link = directory.appendingPathComponent("rill")
        let executable = try executableURL()
        let dry = args.flags.contains("dry-run")
        let existing =
            (try? manager.destinationOfSymbolicLink(atPath: link.path)) != nil
            || manager.fileExists(atPath: link.path)
        if existing && link.resolvingSymlinksInPath() != executable {
            throw CLIError.usage(
                "Another rill already exists there. Choose a different --bin-dir. Nothing replaced."
            )
        }
        if !dry && !existing {
            do {
                try manager.createDirectory(at: directory, withIntermediateDirectories: true)
                try manager.createSymbolicLink(at: link, withDestinationURL: executable)
            } catch {
                throw CLIError.usage(
                    "Cannot create a new rill link. Select a writable --bin-dir without an existing rill."
                )
            }
        }
        let state = existing ? "alreadyInstalled" : dry ? "wouldInstall" : "installed"
        if args.flags.contains("json") {
            struct Receipt: Encodable {
                let schemaVersion = 1
                let state: String
                let pathStatus: String
            }
            try args.json(Receipt(state: state, pathStatus: pathStatus()))
        } else {
            try args.text(
                existing
                    ? "This CLI is already installed."
                    : dry ? "Would create the rill command." : "Installed the rill command.")
            if pathStatus() != "active" {
                let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
                try args.text(
                    "Add this directory first on PATH in zsh or bash. No shell files were changed.\n  export PATH=\(quoted):\"$PATH\""
                )
            }
            try args.text("Keep the original installation in place. Verify with rill doctor.")
        }
    }
}
