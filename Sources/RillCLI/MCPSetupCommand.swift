import Foundation
import RillCore

extension MCPProject {
    static func setup(_ options: ArraySlice<String>) throws {
        var args = options
        var values = [String: String]()
        while let flag = args.popFirst() {
            guard ["--folder", "--server", "--ca"].contains(flag), values[flag] == nil,
                let value = args.popFirst(), !value.isEmpty, !value.hasPrefix("-")
            else {
                throw CLIError.usage(
                    "Use rill mcp --setup [--folder NEW_FOLDER] [--server HTTPS_URL [--ca FILE]]. Sign in locally after reviewing API requests."
                )
            }
            values[flag] = value
        }
        do {
            let setup = try MCPSetup(
                executable: RillCLI.executableURL(),
                folder: values["--folder"].map { URL(fileURLWithPath: $0, isDirectory: true) }
                    ?? MCPSetup.defaultFolder,
                server: values["--server"], ca: values["--ca"].map { URL(fileURLWithPath: $0) })
            try setup.install()
            print(
                """
                Rill API testing is ready in \(setup.folder.path)
                Open this folder and review the project trust prompt. If Rill is missing, check that the project is trusted and start a new local chat.
                Bob Shell       \(setup.bobCommand)
                ChatGPT desktop \(setup.desktopCommand)  (choose a local Codex chat)

                Replace the example address with your application URL.
                \(setup.examplePrompt)
                Review the spec lookup and each selected group. Enter credentials only in the local Rill dialog.
                Matching operations share sign-in for this spec during this session. No API calls made during setup.
                """)
        } catch let issue as MCPSetup.Problem {
            throw CLIError.usage(issue.localizedDescription)
        }
    }
}
