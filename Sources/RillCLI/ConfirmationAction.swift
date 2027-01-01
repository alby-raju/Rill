/// Labels come from the selected operation. Never infer the action from
/// project names or other text in the review.
enum ConfirmationAction: String, Sendable {
    case downloadSpec = "Load this API spec"
    case request = "Send this request once"
    case collection = "Send these requests once"
    case load = "Start this load test once"
    case comparePath = "Compare saved paths offline"
    case saveDraft = "Save this request locally"
    case createMock = "Create this mock"
    case updateMock = "Update this mock"
    case configureRoute = "Configure this route"
    case moveRoute = "Move this route"
    case deleteRoute = "Delete this route"
    case startMock = "Start this mock"
    case restartMock = "Restart this mock"
    case resetMock = "Reset this mock"
    case stopMock = "Stop this mock"
    case deleteMock = "Delete this mock"

    var button: String {
        switch self {
        case .downloadSpec: "Load spec"
        case .request, .collection: "Send once"
        case .load: "Start test"
        case .comparePath: "Compare paths"
        case .saveDraft: "Save request"
        case .createMock: "Create mock"
        case .updateMock: "Update mock"
        case .configureRoute: "Configure route"
        case .moveRoute: "Move route"
        case .deleteRoute: "Delete route"
        case .startMock: "Start mock"
        case .restartMock: "Restart mock"
        case .resetMock: "Reset mock"
        case .stopMock: "Stop mock"
        case .deleteMock: "Delete mock"
        }
    }

    func require(_ decision: ConfirmationResult) throws {
        if case .failure(let reason) = decision {
            throw ConfirmationDenied(action: self, reason: reason)
        }
    }
}

typealias ConfirmationResult = Result<Void, ConfirmationDenied.Reason>

struct ConfirmationDenied: Error {
    // The result describes the host response. It cannot identify who made the decision.
    enum Reason: String, Error, Encodable {
        case declined, dismissed, timedOut, unavailable

        var explanation: String {
            switch self {
            case .declined:
                "The confirmation was declined. The client may have blocked it before showing a form. Rill cannot identify who decided."
            case .dismissed: "The confirmation was dismissed."
            case .timedOut: "The confirmation timed out."
            case .unavailable: "Rill received no valid confirmation."
            }
        }
    }

    let action: ConfirmationAction
    let reason: Reason

    var message: String {
        let effect: String
        switch action {
        case .downloadSpec: effect = "No spec download started."
        case .request, .collection, .load: effect = "No requests sent. The review was consumed."
        case .comparePath: effect = "No paths compared or matches shared."
        case .saveDraft: effect = "No request saved. The save action sent no traffic."
        default: effect = "No mock change made."
        }
        return "\(reason.explanation) \(effect) Stop here. Do not retry or offer another attempt."
    }
}
