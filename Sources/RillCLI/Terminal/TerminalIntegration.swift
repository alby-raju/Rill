import Darwin
import Foundation
import RillCore

/// The native HTTP commands never load Python, discover executables or run
/// plugins. Only this explicit command can hand control to a trusted runtime.
enum TerminalIntegration {
    private static let usage = """
        rill httpie cli export-args
        rill httpie cli check-updates
        rill httpie cli sessions inspect|import|set-header|remove-header|set-cookie|remove-cookie
          --origin https://HOST --session NAME|PATH [--name NAME] [--file FILE] [--path /]
        rill httpie --runtime-dir /absolute/trusted/venv/bin http|https|httpie [ARG ...]

        check-updates checks Rill releases on GitHub. It never installs an update.
        --runtime-dir replaces this process with an external HTTPie executable.
        Its interpreter, plugins and settings run with your account privileges.
        HTTPie receives the remaining arguments, standard streams and environment,
        including proxy and authentication settings. HTTPie may print or save secrets.
        Choose an isolated HTTPie profile with HTTPIE_CONFIG_DIR.
        """
    private static let unsafe = CLIError.usage(
        "Choose a trusted absolute runtime directory and a regular http, https or httpie executable. Symlinks, untrusted ownership and shared write access are unsupported."
    )

    static func run(_ arguments: [String]) async throws -> Int32 {
        if arguments.isEmpty || arguments == ["--help"] || arguments == ["help"] {
            print(usage)
            return 0
        }
        if arguments.starts(with: ["cli", "sessions"]) {
            return try await TerminalSessionEditor.run(Array(arguments.dropFirst(2)))
        }
        if arguments == ["cli", "check-updates"] {
            let release = try await RillUpdates.latest()
            try Task.checkCancellation()
            print("Current Rill build \(RillUpdates.currentTag)")
            guard let release else {
                print("No matching public release found. \(RillUpdates.releases.absoluteString)")
                return 0
            }
            let channel = release.isPreview ? "development" : "stable"
            let status = release.isNewer ? "Update available" : "No newer release found"
            print("\(status). Latest \(channel) release \(release.tag)")
            print(release.url.absoluteString)
            return 0
        }
        guard arguments.count >= 3, arguments[0] == "--runtime-dir",
            ["http", "https", "httpie"].contains(arguments[2])
        else { throw CLIError.usage(usage) }

        let directory = try trustedDirectory(arguments[1])
        let executable = directory + "/" + arguments[2]
        var attributes = stat()
        guard lstat(executable, &attributes) == 0, owned(attributes),
            (attributes.st_mode & S_IFMT) == S_IFREG,
            attributes.st_mode & 0o6022 == 0, access(executable, X_OK) == 0
        else { throw unsafe }

        // Avoid accidental imports from PYTHONPATH or an unrelated active
        // venv. Preserve the user's plugin settings and network environment.
        var environment = ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("PYTHON") && !$0.key.hasPrefix("DYLD_") && $0.key != "VIRTUAL_ENV"
        }
        environment["PATH"] = directory + ":/usr/bin:/bin:/usr/sbin:/sbin"
        environment["PYTHONNOUSERSITE"] = "1"
        environment["PYTHONDONTWRITEBYTECODE"] = "1"
        environment["PYTHONSAFEPATH"] = "1"
        let argv = [executable] + arguments.dropFirst(3)
        let env = environment.map { "\($0.key)=\($0.value)" }
        try replaceProcess(executable, argv: argv, environment: env)
    }

    private static func owned(_ attributes: stat) -> Bool {
        attributes.st_uid == getuid() || attributes.st_uid == 0
    }

    private static func trustedDirectory(_ value: String) throws -> String {
        guard getuid() == geteuid(), getgid() == getegid(), value.hasPrefix("/"),
            !value.contains(":"), !value.contains("\0"), value.utf8.count < Int(PATH_MAX)
        else { throw unsafe }
        let components = value.split(separator: "/")
        guard !components.isEmpty else { throw unsafe }
        var directory = ""
        // Check in order so an untrusted ancestor cannot redirect a later lookup.
        // A root-owned sticky parent such as /private/tmp protects an owned
        // child from replacement. The selected runtime itself must be private.
        for (index, component) in components.enumerated() {
            guard component != ".", component != ".." else { throw unsafe }
            directory += "/" + component
            var attributes = stat()
            guard lstat(directory, &attributes) == 0, owned(attributes),
                (attributes.st_mode & S_IFMT) == S_IFDIR
            else { throw unsafe }
            let stickyParent =
                attributes.st_uid == 0 && attributes.st_mode & S_ISVTX != 0
                && index + 1 < components.count
            guard attributes.st_mode & 0o022 == 0 || stickyParent else { throw unsafe }
        }
        return directory
    }

    private static func replaceProcess(_ executable: String, argv: [String], environment: [String])
        throws -> Never
    {
        var arguments = argv.map { strdup($0) }
        var variables = environment.map { strdup($0) }
        defer {
            arguments.forEach { free($0) }
            variables.forEach { free($0) }
        }
        guard !arguments.contains(nil), !variables.contains(nil) else { throw CLIError.runtime }
        arguments.append(nil)
        variables.append(nil)
        try Task.checkCancellation()

        // Keep the PID, controlling terminal, three streams and exit status.
        // Undo the native CLI's signal handling before exec, including the
        // dispatch worker thread's signal mask. No subprocess or shell remains.
        var unblocked = sigset_t()
        sigemptyset(&unblocked)
        for number in [SIGINT, SIGTERM, SIGPIPE] {
            signal(number, SIG_DFL)
            sigaddset(&unblocked, number)
        }
        guard pthread_sigmask(SIG_UNBLOCK, &unblocked, nil) == 0 else { throw CLIError.runtime }
        _ = execve(executable, &arguments, &variables)
        throw CLIError.runtime
    }
}
