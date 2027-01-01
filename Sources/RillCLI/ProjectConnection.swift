import Foundation
import RillCore

/// Local proposals only. Do not echo unrelated host rules, settings or credentials.
struct ProjectConnection: Encodable {
    static let usage =
        "rill help mcp --json --project FILE [--instructions FILE] [--mcp-config FILE]"
    struct Server: Encodable {
        let command: String
        let args: [String]
        init(command: String = "rill", args: [String]) {
            self.command = command
            self.args = args
        }
    }
    let kind = "rill.connection-preview"
    let version = RillVersion.number
    let schemaVersion = 1
    let sendsRequests = false
    let writesFiles = false
    let grantsApproval = false
    let suites: [ProjectAudit.TargetInventory.Group]
    let selection =
        "Use the exact project and suite ID or pointer. Ask before proceeding if more than one matches. Never default to running everything."
    let proposedServer: Server
    let serverAction: String
    let instructionAction: String
    let proposedInstructions: String

    init(_ arguments: Arguments) throws {
        guard arguments.operands == ["mcp"], arguments.flags == ["json"],
            Set(arguments.values.keys).isSubset(of: ["project", "instructions", "mcp-config"]),
            arguments.values.values.allSatisfy({ $0.count == 1 })
        else { throw CLIError.usage(Self.usage) }
        let file = URL(fileURLWithPath: try arguments.required("project"))
        let bytes = try BoundedFileInput.read(
            file, limit: AgentCapabilityCatalog.discovery.maximumBytes)
        suites = try ProjectAudit.targets(bytes).collections
        proposedServer = Server(args: ["mcp", "--project", file.path])
        let invalid = CLIError.usage(
            "Cannot preview these local settings. Check the file format and size. No changes made.")
        if let path = arguments.value("mcp-config") {
            let data = try BoundedFileInput.read(URL(fileURLWithPath: path), limit: 1024 * 1024)
            guard let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let servers = settings["mcpServers"] as? [String: Any]
            else { throw invalid }
            if let entry = servers["rill"] {
                let server = entry as? [String: Any]
                serverAction =
                    server?["command"] as? String == proposedServer.command
                        && server?["args"] as? [String] == proposedServer.args
                    ? "alreadyConnected" : "nameConflict"
            } else {
                serverAction = "addUnderMCPServers"
            }
        } else {
            serverAction = "checkExistingSettings"
        }

        let start = "<!-- rill:begin -->"
        let end = "<!-- rill:end -->"
        proposedInstructions = """
            \(start)
            With Rill \(RillVersion.number), use the approved project connection and list_targets.
            Ask if the suite or environment is ambiguous. Preview first and wait for human approval for each action.
            Check rill help mcp --agent for the installed version's rules. Never put secrets in chat.
            \(end)
            """
        guard let path = arguments.value("instructions") else {
            instructionAction = "checkExistingInstructions"
            return
        }
        let data = try BoundedFileInput.read(URL(fileURLWithPath: path), limit: 1024 * 1024)
        guard let text = String(data: data, encoding: .utf8) else { throw invalid }
        if !text.contains(start), !text.contains(end) {
            instructionAction = "append"
        } else if text.components(separatedBy: start).count == 2,
            text.components(separatedBy: end).count == 2,
            let first = text.range(of: start), let last = text.range(of: end),
            first.upperBound <= last.lowerBound
        {
            instructionAction =
                text.contains(proposedInstructions) ? "unchanged" : "reviewMarkedBlock"
        } else {
            instructionAction = "ambiguousMarkers"
        }
    }
}
