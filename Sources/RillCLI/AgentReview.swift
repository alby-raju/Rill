import Foundation
import RillCore

enum ReviewError: String, Error {
    case denied, changed, unavailable, unsupported, expired, input

    var recovery: String {
        switch self {
        case .denied: "stop"
        case .changed: "reloadProject"
        case .unavailable: "configureConfirmation"
        case .unsupported: "reviewLocally"
        case .expired: "previewAgain"
        case .input: "listTargets"
        }
    }

    var message: String {
        switch self {
        case .denied:
            "Action not approved. No requests sent or changes made. Stop here. Do not retry or offer another review."
        case .changed:
            "Project or options changed. Reload the project and preview again. No requests sent."
        case .unavailable:
            "Use a trusted client with form elicitation or start Rill with --native-approval on a Mac. No requests sent."
        case .unsupported:
            ReviewedSessionError.unsupported.guidance + " No requests sent."
        case .expired:
            "Review expired, already used or for a different operation. Preview again. No requests sent."
        case .input:
            "Check list_targets and the tool's required fields. Use exact selectors and omit extra fields. No requests sent."
        }
    }
}

struct AgentReview: Sendable {
    let planID: String
    let message: String
    let traffic: ReviewedTraffic
    let action: ConfirmationAction

    // Names are untrusted. Only show short, single-line labels next to the
    // canonical selectors. Omit paths, templates, query strings and payloads.
    static func label(_ value: String, _ id: UUID) -> String {
        guard (1...64).contains(value.utf8.count),
            value.unicodeScalars.allSatisfy({
                CharacterSet.alphanumerics.contains($0) || " ._-".unicodeScalars.contains($0)
            })
        else { return id.uuidString }
        return "“" + value + "” " + id.uuidString
    }

    init(
        planID: String, postmanPointer: String? = nil, isFolder: Bool = false,
        requests: [RequestDraft], origins: [String?],
        environment: RillCore.Environment?, collection: RequestCollection? = nil, attempts: Int,
        concurrency: Int = 1, ramp: Int = 0,
        stopOnFailure: Bool? = nil, load: Bool = false, hostAttachment: Bool = false,
        details: [String] = []
    ) throws {
        guard requests.count == origins.count,
            AgentCapabilityCatalog.reviewedConcurrency.contains(concurrency),
            AgentCapabilityCatalog.reviewedRampMilliseconds.contains(ramp),
            requests.allSatisfy({ draft in
                AgentCapabilityCatalog.supportsReview(draft, hostAttachment: hostAttachment)
                    && !draft.headers.contains(where: {
                        $0.enabled && ReviewedTraffic.blockedHeaders.contains($0.name.lowercased())
                    })
            })
        else { throw ReviewError.unsupported }
        self.planID = planID
        let steps = zip(requests, origins).map { ($0.id, $0.method.rawValue, $1 ?? "") }
        do {
            traffic = try ReviewedTraffic(steps: steps, limit: attempts, load: load)
        } catch { throw ReviewError.unsupported }

        let group = requests.count > 1 && collection == nil && postmanPointer == nil
        action = load ? .load : (group || collection != nil || isFolder ? .collection : .request)
        var lines = [
            "\(action.rawValue)? Rill may read credentials and change server data."
        ]
        if let selector = postmanPointer {
            guard selector.hasPrefix("/item/"),
                selector.split(separator: "/").allSatisfy({ $0 == "item" || Int($0) != nil })
            else { throw ReviewError.unsupported }
            lines.append("Postman \(isFolder ? "folder" : "request") \(selector)")
        } else if group {
            lines.append("\(requests.count) API checks in order, once each.")
            for (index, request) in requests.enumerated() {
                let access = request.auth == .none ? "public" : "local sign-in"
                lines.append(
                    "\(index + 1). \(request.method.rawValue) \(Self.label(request.name, request.id)) · \(access)"
                )
            }
        } else {
            if let collection {
                lines.append("Collection \(Self.label(collection.name, collection.id))")
            } else if let request = requests.first {
                lines.append("Request \(Self.label(request.name, request.id))")
            }
            lines.append("Environment \(environment.map { Self.label($0.name, $0.id) } ?? "none")")
        }
        let groups = Dictionary(grouping: steps) { "\($0.1) \($0.2)" }
        for (key, group) in groups.sorted(by: { $0.key < $1.key }) {
            lines.append(
                "\(load ? attempts : group.count * (postmanPointer == nil ? 1 : attempts / requests.count)) × \(key)"
            )
        }
        let limit = attempts == 1 ? "One attempt." : "Up to \(attempts) attempts."
        lines.append("\(limit) Redirects disabled.")
        if load { lines.append("Concurrency \(concurrency), ramp \(ramp) ms.") }
        if let stopOnFailure {
            lines.append(stopOnFailure ? "Stop on failure." : "Continue after failure.")
        }
        lines += details
        lines.append("Plan \(planID.prefix(12))")
        message = lines.joined(separator: "\n")
        guard message.utf8.count <= 4096 else { throw ReviewError.unsupported }
    }
}

extension AgentReview {
    init(native plan: ReviewedNativeRun, planID: String, changes: [String] = []) throws {
        let config = plan.configuration
        var details = changes + plan.trust
        if config.cookieSession == true {
            details.append(
                "Use login cookies only in this collection on the same origin. Discard when finished."
            )
        }
        if plan.session.usesBearerCapture {
            details.append(
                "Use the login response as a Bearer credential for declared steps on the same origin. Discard when finished."
            )
        }
        try self.init(
            planID: planID, requests: plan.session.reviewRequests,
            origins: plan.session.preview.steps.map { $0.origin },
            environment: plan.environment, collection: plan.collection,
            attempts: plan.load?.count ?? config.executionLimit,
            concurrency: plan.load?.concurrency ?? 1, ramp: plan.load?.rampMilliseconds ?? 0,
            stopOnFailure: plan.load == nil ? config.stopOnFailure : nil, load: plan.load != nil,
            details: details)
    }
}
