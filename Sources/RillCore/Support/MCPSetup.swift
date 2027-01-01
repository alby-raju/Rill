import Darwin
import Foundation

/// Project-local stdio settings for the two supported desktop clients. No user-wide
/// configuration, trust decisions, API credentials or network calls during setup.
package struct MCPSetup: Sendable {
    package static var defaultFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Rill API Tests", isDirectory: true)
    }
    package static let prompt =
        "Use Rill to find the API at https://your-app.example. Show me the available checks, then review my selected GET requests together. Keep sign-in local."
    package var examplePrompt: String {
        Self.prompt.replacingOccurrences(
            of: "https://your-app.example", with: origin ?? "https://your-app.example")
    }
    package static let arguments = ["mcp", "--api", "--native-approval"]

    package enum Problem: LocalizedError {
        case command, folder, conflict, server, certificate
        package var errorDescription: String? {
            switch self {
            case .command:
                "Rill’s command-line helper is missing or unavailable. Check the installation."
            case .folder: "Choose a new folder in a writable location on this Mac."
            case .conflict:
                "This folder already exists with different settings. Choose a new folder. Existing files were left alone."
            case .server:
                "Use an HTTPS address without credentials, a query or a fragment. A private CA requires a server."
            case .certificate:
                "Choose a readable PEM or DER CA certificate. Keep the file in place for future chats."
            }
        }
    }

    package let folder: URL
    package let origin: String?
    package let stdioConfiguration: Data
    private let desktop: Data

    package var bobCommand: String {
        "cd " + quotedFolder + " && bob chat"
    }
    package var desktopCommand: String { "open -a ChatGPT " + quotedFolder }
    private var quotedFolder: String {
        "'" + folder.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    package init(executable: URL, folder: URL, server: String? = nil, ca: URL? = nil) throws {
        let manager = FileManager.default
        let binary = executable.resolvingSymlinksInPath()
        guard binary.isFileURL, manager.isExecutableFile(atPath: binary.path),
            (try? binary.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        else { throw Problem.command }
        guard folder.isFileURL, !folder.lastPathComponent.isEmpty, folder.path != "/",
            [binary.path, folder.path, ca?.path ?? ""].allSatisfy({
                $0.rangeOfCharacter(from: .controlCharacters) == nil
                    && !$0.contains(where: \.isNewline)
            })
        else { throw Problem.folder }
        self.folder = folder.standardizedFileURL
        var args = Self.arguments
        if let server {
            guard !server.contains("#"),
                let location = try? APISpecLocation(server, mode: .document),
                location.secure, (try? RunServer(location.origin)) != nil
            else { throw Problem.server }
            origin = location.origin
            args += ["--server", location.origin]
        } else {
            guard ca == nil else { throw Problem.server }
            origin = nil
        }
        if let ca {
            guard ca.isFileURL, let bytes = try? TLSProfiles.readFile(ca, maximum: 1024 * 1024),
                (try? TLSProfiles.certificateData(bytes)) != nil
            else { throw Problem.certificate }
            args += ["--ca", ca.path]
        }

        let entry: [String: Any] = ["command": binary.path, "args": args]
        stdioConfiguration =
            try JSONSerialization.data(
                withJSONObject: ["mcpServers": ["rill": entry]],
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) + Data([10])
        // JSON strings without escaped slashes are TOML basic strings for these validated paths.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let command = String(decoding: try encoder.encode(binary.path), as: UTF8.self)
        let arguments = String(decoding: try encoder.encode(args), as: UTF8.self)
        desktop = Data("[mcp_servers.rill]\ncommand = \(command)\nargs = \(arguments)\n".utf8)
    }

    /// Publish both files together, or leave the destination untouched. Repeating setup
    /// for an existing matching project is read-only, including when the user added files.
    package func install() throws {
        let files = [(".bob", "mcp.json", stdioConfiguration), (".codex", "config.toml", desktop)]
        let manager = FileManager.default
        let stage = folder.deletingLastPathComponent().appendingPathComponent(
            ".rill-\(UUID().uuidString)")
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        do {
            try manager.createDirectory(
                at: stage, withIntermediateDirectories: false, attributes: attributes)
            defer { try? manager.removeItem(at: stage) }
            for (directory, name, data) in files {
                let parent = stage.appendingPathComponent(directory)
                try manager.createDirectory(
                    at: parent, withIntermediateDirectories: false, attributes: attributes)
                try data.write(
                    to: parent.appendingPathComponent(name), options: .withoutOverwriting)
            }
            try Task.checkCancellation()
            if renamex_np(stage.path, folder.path, UInt32(RENAME_EXCL)) == 0 { return }
            guard errno == EEXIST else { throw Problem.folder }
            func ownedDirectory(_ url: URL) -> Bool {
                var info = stat()
                return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
                    && info.st_uid == geteuid() && info.st_mode & 0o022 == 0
            }
            guard ownedDirectory(folder) else { throw Problem.conflict }
            for (directory, name, data) in files {
                let parent = folder.appendingPathComponent(directory)
                guard ownedDirectory(parent),
                    (try? BoundedFileInput.read(
                        parent.appendingPathComponent(name), limit: data.count)) == data
                else { throw Problem.conflict }
            }
        } catch let problem as Problem { throw problem } catch is CancellationError {
            throw CancellationError()
        } catch { throw Problem.folder }
    }
}
