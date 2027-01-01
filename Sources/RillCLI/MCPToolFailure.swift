import Foundation
import RillCore

/// Map errors to safe client actions. Never turn an uncertain send into a retry.
struct MCPToolFailure: Encodable {
    let kind = "rill.tool-error"
    let schemaVersion = 1
    let code: String
    let recovery: String
    let message: String
    var confirmation: ConfirmationDenied.Reason?
    var requestID: UUID?
    var location: String?
    var name: String?
    var inputs: [ReviewedInputDescriptor]?
    var requestsSent: Int?
    var pendingReviewCount: Int?
    var unchangedReviewIDs: [UUID]?
    var inputsApplied: Bool?

    static let changedProject = MCPToolFailure(
        code: "changed", recovery: "reloadProject",
        message:
            "The project changed or is unavailable. No requests sent. Use reload_project once for the same file. If the format or environment support changed, reconnect the Rill MCP server. list_targets cannot reload this session. Preview the destination and get fresh approval."
    )

    static let changedMock = MCPToolFailure(
        code: "changed", recovery: "inspectMock",
        message:
            "The mock changed or is no longer listening. No requests sent. Inspect the mock in this session before requesting a fresh preview."
    )

    static let busy = MCPToolFailure(
        code: "busy", recovery: "waitForTool",
        message:
            "This call did not start. Wait for the active tool to finish, then inspect the current state. Do not reconnect or automatically repeat an action."
    )

    static func describe(_ error: Error, offline: Bool) -> Self {
        let failure: MCPToolFailure
        if let denied = error as? ConfirmationDenied {
            failure = MCPToolFailure(
                code: "denied", recovery: "stop", message: denied.message,
                confirmation: denied.reason)
        } else if let error = error as? ReviewError {
            failure = MCPToolFailure(
                code: error.rawValue, recovery: error.recovery, message: error.message)
        } else if let unavailable = error as? MCPInputUnavailable {
            failure = MCPToolFailure(
                code: "inputUnavailable", recovery: "inspectInputs",
                message:
                    "This request has no such editable binding. No override applied or request sent. Earlier pending reviews cover only the old inputs. Never execute one for this change. Cancel the obsolete plan and stop. Use only declared inputs. A path comparison cannot verify a named field.",
                requestID: unavailable.request.id,
                inputs: ReviewedInputDescriptor.describe(
                    [unavailable.request], environment: unavailable.environment))
        } else if let missing = error as? MissingReviewedInput,
            MissingReviewedInput.canRequest(missing.name)
        {
            failure = MCPToolFailure(
                code: "missingInput", recovery: "provideInput",
                message:
                    "Ask for the non-secret value and preview again with inputs. Never request credentials. No requests sent.",
                requestID: missing.requestID, location: missing.location, name: missing.name)
        } else if let issue = error as? ReviewedSessionError {
            let recovery =
                switch issue {
                case .credentials: "configureCredentials"
                case .contract: "checkContract"
                case .session: "checkLogin"
                case .readTransport, .unsupported: "reviewLocally"
                }
            failure = MCPToolFailure(
                code: issue.rawValue, recovery: recovery,
                message: issue.guidance + " No requests sent.")
        } else if let identity = error as? ReviewedIdentityUnavailable {
            failure = MCPToolFailure(
                code: TLSFailure.identityUnavailable.rawValue, recovery: "checkTrust",
                message: identity.message, requestID: identity.requestID, requestsSent: 0)
        } else if let tls = TLSFailure.classify(error) {
            failure = MCPToolFailure(
                code: tls.rawValue, recovery: "checkTrust", message: tls.message)
        } else if offline {
            failure = MCPToolFailure(
                code: "preflight", recovery: "reviewLocally",
                message:
                    "Check the selected project, variables, credentials and request configuration locally. No requests sent."
            )
        } else {
            failure = MCPToolFailure(
                code: "unknown", recovery: "verifyOutcome",
                message:
                    "Rill could not verify the outcome. Traffic may have occurred. Check locally before any new run."
            )
        }
        return failure
    }
}
