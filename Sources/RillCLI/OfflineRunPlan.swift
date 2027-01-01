import Foundation
import RillCore

struct OfflineRunPlan: Encodable {
    struct Step: Encodable {
        let position: Int
        let source: String
        let method: String
        let runtimeValidationDeferred: Bool
        var origins: [String]?
    }

    let schemaVersion = 1
    let kind = "rill.offline-run-plan"
    var planID: String?
    var planCheckUnavailable: String?
    let stopOnFailure: Bool
    var requiresTerminalFile: Bool?
    var passed: Bool
    let sendsRequests = false
    let inputFormat: String
    let selection: String
    let environmentSource: String
    let iterations: Int
    let baseSteps: Int
    let retries: Int
    let dynamicOrder: Bool
    let tlsInputsDeferred: Bool
    let attachments: [PostmanAttachmentSlot]?
    var steps: [Step]

    func terminal(detail: Bool) -> String {
        var lines = [
            "Rill offline run plan · \(inputFormat) · \(selection)",
            "\(steps.count) requests · \(iterations) iterations · \(baseSteps) base steps · \(retries) retries allowed per visit",
            "Environment source · \(environmentSource)",
            "No requests sent or run outputs written.",
        ]
        if tlsInputsDeferred {
            lines.append("TLS file contents and credentials are checked during execution.")
        }
        if dynamicOrder {
            lines.append("Scripts or hooks can change the execution order.")
        }
        let deferred = steps.filter(\.runtimeValidationDeferred).count
        if deferred > 0 {
            lines.append("\(deferred) requests have validation deferred until execution.")
        }
        if let attachments {
            lines.append("Attachment files are checked during execution.")
            for attachment in attachments {
                lines.append("  \(attachment.slot)  \(attachment.bound ? "bound" : "missing")")
            }
        }
        if detail || steps.contains(where: { $0.origins != nil }) {
            for step in steps {
                lines.append(
                    "\(step.position)  \(step.method)  \(step.source)"
                        + (step.origins.map { "  → " + $0.joined(separator: ", ") } ?? "")
                        + (step.runtimeValidationDeferred ? "  deferred" : ""))
            }
        }
        return lines.joined(separator: "\n")
    }
}
