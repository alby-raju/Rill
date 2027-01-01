import Foundation
import RillCore

/// One window owns either sample startup or the current send. Cancellation gives up
/// ownership synchronously. A late completion cannot clear a successor's running state.
@MainActor final class WorkbenchExecution {
    private struct Active {
        let id: UUID
        let secretRevision: UUID
        let task: Task<Void, Never>
    }

    private let runningChanged: (Bool) -> Void
    private var active: Active? {
        didSet { runningChanged(active != nil) }
    }

    init(runningChanged: @escaping (Bool) -> Void) {
        self.runningChanged = runningChanged
    }

    func owns(_ id: UUID, revision: UUID) -> Bool {
        active?.id == id && active?.secretRevision == revision
    }

    func start(_ id: UUID, revision: UUID, run: @escaping @MainActor () async -> Void) {
        guard active == nil else { return }
        let task = Task {
            defer { finish(id) }
            await run()
        }
        active = Active(id: id, secretRevision: revision, task: task)
    }

    func finish(_ id: UUID) {
        if active?.id == id { active = nil }
    }

    func cancel() -> Bool {
        guard let active else { return false }
        active.task.cancel()
        self.active = nil
        return true
    }
}

/// Capture the operation's inputs before suspension. Keep the rest of the workspace,
/// response history and UI state out of the transport.
struct WorkbenchRequest: Sendable {
    let context: ExecutionContext
    private let settings: ResponseSettings
    private let profiles: [AuthenticationProfile]
    private let tlsProfiles: [TLSProfile]
    private let definitions: [APIDefinitionSource]
    private let secrets: NamedSecretResolver
    private let demo: WelcomeDemo?
    private let retry: TLSRetryTarget?
    private let followRedirects: Bool

    init(
        context: ExecutionContext, settings: ResponseSettings, workspace: Workspace,
        credentials: WorkspaceCredentials, demo: WelcomeDemo?, retry: TLSRetryTarget?,
        followRedirects: Bool
    ) {
        self.context = context
        self.settings = settings
        self.profiles = workspace.authProfiles ?? []
        self.tlsProfiles = workspace.tlsProfiles ?? []
        self.definitions = workspace.apiDefinitions ?? []
        self.secrets = credentials.resolver(for: workspace)
        self.demo = demo
        self.retry = retry
        self.followRedirects = followRedirects
    }

    func execute(
        using sessions: MockSessions, cookies: CookieJar,
        approveInsecureTLS: @escaping WorkflowEngine.InsecureTLSApproval
    ) async throws -> Exchange {
        try Task.checkCancellation()
        let budget = try ResponseBudget(
            downloadBytes: settings.downloadBytes, previewBytes: settings.previewBytes)
        let draft = context.request
        if let demo, demo.matches(draft) {
            return try await demo.execute(draft, using: sessions, budget: budget)
        }
        try await demo?.checkEditedDestination(draft, using: sessions)
        return try await WorkflowEngine.execute(
            draft, variables: WorkflowEngine.variables(in: context.environment),
            environmentID: context.environment?.id, budget: budget,
            profiles: profiles, secrets: secrets, tlsProfiles: tlsProfiles,
            definitions: definitions, fileTLS: try retry?.configuration(),
            cookieJar: cookies, followRedirects: followRedirects,
            recordEvidence: true, approveInsecureTLS: approveInsecureTLS
        ).exchange
    }
}
