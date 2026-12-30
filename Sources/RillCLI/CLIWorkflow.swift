import Foundation
import RillCore

/// The terminal owns its spelling and preserves the versioned JSON guide.
struct CLIWorkflow: Encodable, Sendable {
    static let all = AgentCapabilityCatalog.workflows.map(Self.init)
    let operation: AgentCapabilityCatalog.Operation
    let arguments: [String]
    let previewArguments: [String]
    private let descriptor: AgentWorkflow
    var purpose: String { descriptor.purpose }
    var id: String { descriptor.id }
    var resultKind: String { descriptor.resultKind }

    init(_ workflow: AgentWorkflow) {
        descriptor = workflow
        operation = workflow.operation
        var command: [String]
        if workflow.format == "postman" {
            let flag = workflow.operation == .request ? "--request-pointer" : "--folder-pointer"
            command = ["run", "{file}", flag, "{pointer}"]
        } else {
            switch workflow.operation {
            case .request: command = ["run-request", "{requestID}"]
            case .collection: command = ["run-collection", "{collectionID}"]
            case .load: command = ["perf", "{requestID}"]
            }
            command += ["--workspace", "{file}", "--environment", "{environmentID}"]
            if workflow.operation == .load {
                command += [
                    "--count", "{count}", "--concurrency", "{concurrency}", "--ramp",
                    "{rampMilliseconds}",
                ]
            }
        }
        command.append("--json")
        previewArguments = command + ["--dry-run"]
        arguments = command + ["--expect-plan", "{planID}"]
    }

    private enum Key: CodingKey { case arguments, previewArguments }

    func encode(to encoder: Encoder) throws {
        try descriptor.encode(to: encoder)
        var fields = encoder.container(keyedBy: Key.self)
        try fields.encode(arguments, forKey: .arguments)
        try fields.encode(previewArguments, forKey: .previewArguments)
    }
}
