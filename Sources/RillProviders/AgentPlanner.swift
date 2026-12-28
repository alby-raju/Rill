import Foundation
import RillCore
import RillIntelligence

public enum AgentPlanner {
    /// Stable host-owned identities. Labels retain compatibility with old encrypted transcripts.
    public struct Provider: Hashable, Sendable, Identifiable {
        public let id: String
        public let rawValue: String
        public let external: Bool

        public init(id: String, name: String, external: Bool) {
            self.id = id
            self.rawValue = name
            self.external = external
        }
        public static let bob = Self(id: "ibm.bob", name: "IBM Bob", external: true)
        public static let device = Self(
            id: "apple.device", name: "Apple Intelligence", external: false)
    }

    enum Failure: LocalizedError {
        case response, executable, key, hooks, bob, device

        var errorDescription: String? {
            switch self {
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

    static func bob(
        _ prompt: String, executable: URL, key: String, team: String, home: URL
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
        let result = try await BoundedProcess.run(
            executable: executable, arguments: arguments, directory: directory,
            input: Data((instructions + "\n" + prompt + "\n").utf8),
            timeout: 8, outputLimit: 128 * 1024, diagnosticsLimit: 16 * 1024,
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
