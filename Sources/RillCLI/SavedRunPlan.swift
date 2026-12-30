import Foundation
import RillCore

extension RillCLI {
    static func previewSavedRun(
        _ args: Arguments, requests: [RequestDraft], workspace: Workspace,
        environment: Environment?, configuration: RunConfiguration = RunConfiguration(),
        load: LoadConfiguration? = nil, planID: String? = nil
    ) throws {
        // A supported review already validated the entire selection. Only build
        // the general dry-run projection for commands outside that narrower scope.
        var reviewed: SavedRunPreview?
        let validation = try args.validateReview(planID) { id in
            let collection =
                ["run-collection", "run-folder"].contains(args.command)
                ? workspace.collections.first { $0.id == requests.first?.collectionID } : nil
            let operation = try ReviewedNativeRun(
                workspace: workspace, requests: requests,
                environment: environment, collection: collection, configuration: configuration,
                load: load)
            let review = try AgentReview(native: operation, planID: id)
            reviewed = operation.session.preview
            return review
        }
        var selection: SavedRunPreview
        if let reviewed {
            selection = reviewed
        } else {
            do {
                try configuration.validate()
                try load?.validate()
                guard requests.count <= 10_000 / configuration.iterations else {
                    throw WorkflowError.invalidConfiguration
                }
                selection = try SavedRunPreview(
                    requests: requests, workspace: workspace, environment: environment,
                    showOrigins: args.flags.contains("show-origins"))
            } catch is CancellationError { throw CancellationError() } catch {
                if planID != nil, let reason = validation.reason {
                    throw CLIError.usage(reason)
                }
                throw CLIError.usage(
                    "Could not plan the saved run. Check the selection, variables, profiles, checks and run limits. No requests sent."
                )
            }
        }
        if !args.flags.contains("show-origins") { selection.hideOrigins() }
        let plan = SavedPlan(
            command: args.command, selection: selection, configuration: configuration, load: load,
            id: validation.id, reason: validation.reason)
        if args.flags.contains("json") {
            try args.json(plan)
        } else {
            try args.text(
                "Rill saved run plan · \(plan.baseSteps) base steps · \(plan.executionLimit) attempt limit · \(plan.retries) retries · \(plan.concurrency) concurrent · \(plan.rampMilliseconds) ms ramp"
            )
            for step in selection.steps {
                try args.text(
                    "\(step.method)  \(step.requestID)"
                        + (step.origin.map { "  → " + $0 } ?? "")
                        + (step.runtimeValidationDeferred ? "  deferred" : "")
                        + (step.insecureTLS ? "  insecure TLS" : ""))
            }
            try args.text(
                "No requests sent, credentials read or reports written. Review deferred steps before execution."
            )
        }
    }
}

struct SavedPlan: Encodable, Sendable {
    let kind = "rill.saved-run-plan"
    let schemaVersion = 1
    let sendsRequests = false
    let planID: String?
    let planCheckUnavailable: String?
    let stopOnFailure: Bool?
    let command: String
    let selection: SavedRunPreview
    let baseSteps: Int
    let executionLimit: Int
    let retries: Int
    let concurrency: Int
    let rampMilliseconds: Int
    let cookies: Bool
    var inputs: [ReviewedInputDescriptor]?

    init(
        command: String, selection: SavedRunPreview, configuration: RunConfiguration,
        load: LoadConfiguration?, id: String?, reason: String? = nil
    ) {
        self.command = command
        self.selection = selection
        self.planID = id
        planCheckUnavailable = reason
        stopOnFailure = load == nil ? configuration.stopOnFailure : nil
        baseSteps = load?.count ?? selection.steps.count * configuration.iterations
        executionLimit = load?.count ?? configuration.executionLimit
        retries = configuration.retries
        concurrency = load?.concurrency ?? 1
        rampMilliseconds = load?.rampMilliseconds ?? 0
        cookies = configuration.cookieSession == true
    }
}
