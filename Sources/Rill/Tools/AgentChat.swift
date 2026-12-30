import Foundation
import RillCore
import RillIntelligence
import RillProviders
import SwiftUI

/// Attachments are bounded local snapshots. Only their presence goes to the provider.
struct AgentAttachments: Sendable {
    struct File: Sendable {
        let name: String
        let data: Data
        var snapshot: AgentFileSnapshot?
    }

    var collection: File?
    var environment: File?

    enum Failure: LocalizedError {
        case format, count, large
        var errorDescription: String? {
            switch self {
            case .format:
                "Attach a Postman v2 collection, a Rill workspace or a Postman environment as JSON."
            case .count:
                "Attach one collection and one optional environment. Remove an attachment to replace it."
            case .large:
                "Choose readable JSON files up to 8 MB for a collection and 4 MB for an environment."
            }
        }
    }

    nonisolated func adding(_ urls: [URL]) async throws -> Self {
        guard (1...2).contains(urls.count) else { throw Failure.count }
        var result = self
        for url in urls {
            try Task.checkCancellation()
            guard url.isFileURL, url.pathExtension.lowercased() == "json" else {
                throw Failure.format
            }
            guard let data = try? BoundedFileInput.read(url, limit: 8 * 1024 * 1024) else {
                throw Failure.large
            }
            guard (try? WorkspaceFile.checkJSONBounds(data)) != nil,
                let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { throw Failure.format }
            let file = File(name: url.lastPathComponent, data: data)
            if root["item"] != nil || root["requests"] != nil {
                guard result.collection == nil else { throw Failure.count }
                guard let snapshot = try? AgentFileSnapshot(data: data) else {
                    throw Failure.format
                }
                result.collection = File(name: file.name, data: data, snapshot: snapshot)
            } else if root["values"] != nil {
                guard data.count <= 4 * 1024 * 1024 else { throw Failure.large }
                guard result.environment == nil else { throw Failure.count }
                result.environment = file
            } else {
                throw Failure.format
            }
        }
        return result
    }
}

private enum AgentChatError: LocalizedError {
    case settingsChanged
    var errorDescription: String? {
        "AI settings changed while waiting. Send the message again to use the new settings."
    }
}

private extension AgentChatTarget {
    var taskSubject: TaskContext.Subject {
        if let item { return .saved(item, serverOverride: address != nil) }
        if allCollections { return .allCollections }
        return file ? .attachment : .address
    }
}

/// A single conversation. Changing attachments invalidates the previous destination.
@MainActor
final class AgentChat: ObservableObject {
    let library: ChatLibrary
    private let facts: WorkspaceFacts
    private var scope: TaskScope
    private var publication: Task<Void, Never>?
    private var factRevision = UUID()
    private var lastTopic: String?
    private var lastAppliedTool: String?
    // Offers expire on the next message. Only a successful local review can
    // establish a mock project as the subject of a later configuration change.
    private var offer: (call: AgentToolCall, checkpoint: Checkpoint)?
    private var discussedMock: (id: UUID, revision: UUID)?
    private var proposedTool: AgentCapability?
    struct FileChoice {
        let checkpoint: Checkpoint
        let id: UUID
        let operation: Operation
    }
    @Published private(set) var fileChoice: FileChoice?

    enum SharingDuration { case once, chat }

    // Only the live chat remembers this choice. Each message still needs a new
    // checkpoint and a single-use DisclosureGrant for its own turn.
    struct SharingScope: Equatable {
        let task: TaskScope
        let session: UUID
        let provider: AgentPlanner.Provider
        let includeHistory: Bool
    }

    private var sharingScope: SharingScope {
        let settings = AgentSettings.shared
        return SharingScope(
            task: scope, session: settings.session, provider: settings.provider,
            includeHistory: settings.includeExternalHistory)
    }

    @Published private var sharedChat: SharingScope?
    var sharingForChat: Bool { sharedChat == sharingScope }

    func stopSharing() {
        guard sharingForChat else { return }
        sharedChat = nil
        if submittedDraft != nil { stop() }
    }

    struct Disclosure {
        let id = UUID()
        let message: String
        let sharing: SharingScope
        let checkpoint: Checkpoint
        let recording: UUID?
    }
    @Published private(set) var disclosure: Disclosure?
    func cancelDisclosure() { disclosure = nil }

    func confirmDisclosure(
        _ grant: Disclosure, in store: WorkbenchStore, duration: SharingDuration = .once
    ) {
        guard disclosure?.id == grant.id else { return }
        disclosure = nil
        submit(store, consent: grant, duration: duration)
    }

    init(windows: WorkspaceWindows, library: ChatLibrary) {
        self.facts = windows.facts
        self.scope = TaskScope(workspace: windows.id, window: UUID())
        self.library = library
        self.session = AgentSettings.shared.session
        newThread()
    }

    deinit {
        let prior = publication
        Task { [facts, scope] in
            await prior?.value
            await facts.end(scope)
        }
    }

    struct Message: Identifiable {
        let id = UUID()
        let text: String
        var fromUser = false
        var error = false
        var receipt: AgentReceipt?
        // Local only. Distinguish two successful runs with identical status counts.
        var receiptID: UUID?
        var files: [String] = []
        var guide: HelpSection?
    }

    @Published private(set) var attaching = false
    @Published private(set) var attachments = AgentAttachments()
    typealias Item = AgentWorkspaceContext.Target

    struct Operation {
        let turn: AgentConversation
        let action: AgentWorkspaceAction.Operation
        let intent: AgentIntent?
        var edit: AgentDraftEdit?
    }
    struct PendingRun {
        let id = UUID()
        let message: String
        let operation: Operation
        let target: AgentChatTarget
    }
    struct RequestChoice {
        let matches: [Item]
        let checkpoint: Checkpoint
        let question: String
        let proposal: Operation
        var operation: AgentWorkspaceAction.Operation { proposal.action }
    }
    @Published private(set) var choice: RequestChoice?
    // Approval belongs to the visible proposal, even if another proposal
    // replaces it in the same workspace, chat and editor revision.
    private(set) var reviewID = UUID()
    @Published private(set) var application: AgentApplication? {
        didSet { reviewID = UUID() }
    }
    private var applicationTurn: AgentConversation?
    private(set) var awaitingName: AgentApplication.Creation?
    @Published private var pendingRun: PendingRun?
    private(set) var pending: PendingRun? {
        get { session == AgentSettings.shared.session ? pendingRun : nil }
        set { pendingRun = newValue }
    }
    private var history = AgentConversation.History()
    private(set) var observations = [ToolObservation]()
    private struct LocalRead {
        let result: ToolObservation
        let checkpoint: Checkpoint
        let subject: Item?
    }
    private var lastObservation: LocalRead?
    private var reviewedSubmission: ChatLibrary.Submission?
    private var session: UUID?
    private var runTarget: AgentChatTarget?
    private var lastTarget: AgentChatTarget? {
        didSet { if lastTarget != nil { discussedMock = nil } }
    }
    private(set) var configuration: AgentRunConfiguration?
    var reviewedCollection: AgentChatTarget? { runTarget?.isCollection == true ? runTarget : nil }
    // Local receipts retain target identity across follow-ups without exposing
    // identifiers, names or server addresses to a model or the chat archive.
    private struct Outcome {
        let identity: AgentChatTarget.Identity
        let revision: UUID
        let secretRevision: UUID
        let draftRevision: UUID
        let message: Message
    }
    private var outcomes: [Outcome] = []

    func focusedTarget(in store: WorkbenchStore) -> AgentChatTarget? {
        guard session == AgentSettings.shared.session else { return nil }
        return lastTarget?.currentReference(in: store)
    }

    func focusedRequest(in store: WorkbenchStore) -> RequestDraft? {
        if let focus = focusedTarget(in: store) { return focus.original }
        return store.selected
    }
    @Published private(set) var review: AgentEditReview? {
        didSet { reviewID = UUID() }
    }
    #if DEBUG
        // Set only by the isolated screenshot and interaction tests.
        var fixtureReply: String?
        func showThinkingPreview() {
            guard RillPreview.capturing else { return }
            append(.init(text: "Which checks should I add to this request?", fromUser: true))
            status = "Thinking with Apple Intelligence…"
        }
        var evaluationThread: UUID { scope.thread }
        var evaluationTool: String? { proposedTool?.id }
        var evaluationNavigation: String? {
            guard application != nil, let tool = proposedTool, tool.effect == .navigate else {
                return nil
            }
            return tool.id
        }
    #endif
    @Published private(set) var usage: DeviceTokenUsage?
    @Published private(set) var diagnostic: TurnDiagnostics.Snapshot?
    @Published var prompt = ""
    @Published private(set) var messages: [Message] = []
    @Published private(set) var plan: AgentRun? {
        didSet { reviewID = UUID() }
    }
    @Published private(set) var status = ""
    @Published private(set) var completed = 0
    @Published private(set) var total = 0
    @Published private(set) var scrollID = UUID()

    private var attachedNames: [String] {
        [attachments.collection?.name, attachments.environment?.name].compactMap { $0 }
    }

    var hasEditablePrompt: Bool { !previous.isEmpty && prompt.isEmpty }
    private var previous = ""
    private var submittedDraft: String?
    private var generation = UUID()
    private var task: Task<Void, Never>?
    var busy: Bool { !status.isEmpty }
    var locked: Bool {
        busy || sequence != nil || fileChoice != nil || plan != nil || review != nil
            || application != nil || choice != nil || attaching
    }
    var hasConversation: Bool { !messages.isEmpty || locked || pending != nil }
    var empty: Bool { prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func append(_ message: Message, for submission: ChatLibrary.Submission? = nil) {
        offer = nil
        messages = Array(messages.suffix(19)) + [message]
        scrollID = UUID()
        guard !message.fromUser else { return }
        guard !message.error else {
            sequence = nil
            return
        }
        guard let submission, !Task.isCancelled else { return }
        if let result = message.receipt {
            // The live receipt includes the private destination and step names.
            let codes = result.statuses.keys.sorted().prefix(12).map {
                "HTTP \($0) × \(result.statuses[$0] ?? 0)"
            }
            let outcome = result.cancelled ? "Stopped" : "Completed"
            library.complete(
                "\(outcome) · \(result.passed) passed, \(result.failed) failed. "
                    + "\(result.failedChecks) of \(result.checkCount) checks failed.\n"
                    + codes.joined(separator: " · "), for: submission)
        } else {
            library.complete(message.text, for: submission)
        }
    }

    func reset() {
        library.startChat()
        newThread()
        disclosure = nil
        fileChoice = nil
        generation = UUID()
        task?.cancel()
        task = nil
        submittedDraft = nil
        attaching = false
        messages = []
        usage = nil
        clearContext()
        attachments = AgentAttachments()
        plan = nil
        review = nil
        runTarget = nil
        configuration = nil
        status = ""
        total = 0
        completed = 0
        previous = ""
        prompt = ""
    }

    func edit() {
        guard !busy else { return }
        discardReview()
        if messages.last?.fromUser == true { messages.removeLast() }
        if prompt.isEmpty { prompt = previous }
        scrollID = UUID()
    }

    func stop() {
        guard busy else { return }
        sequence = nil
        status = "Stopping…"
        task?.cancel()
    }

    private func finish() {
        submittedDraft = nil
        if usage?.complete == false { usage = nil }
        task = nil
        status = ""
        total = 0
        completed = 0
    }

    private func clearContext() {
        offer = nil
        discussedMock = nil
        sequence = nil
        disclosure = nil
        awaitingName = nil
        choice = nil
        application = nil
        applicationTurn = nil
        proposedTool = nil
        lastTarget = nil
        outcomes = []
        reviewedSubmission = nil
        previous = ""
        pending = nil
        history = .init()
        observations = []
        lastObservation = nil
    }

    func removeAttachment(collection: Bool) {
        guard !busy, !attaching else { return }
        discardReview()
        newThread()
        if collection { attachments = AgentAttachments() } else { attachments.environment = nil }
        clearContext()
    }

    func attach(_ urls: [URL]) {
        guard !busy, !attaching, !urls.isEmpty else { return }
        discardReview()
        let id = generation
        attaching = true
        task = Task {
            defer {
                if id == generation {
                    attaching = false
                    finish()
                }
            }
            do {
                let files = try await attachments.adding(urls)
                try Task.checkCancellation()
                guard id == generation else { return }
                newThread()
                attachments = files
                clearContext()
            } catch {
                if id == generation && !Task.isCancelled {
                    append(.init(text: error.localizedDescription, error: true))
                }
            }
        }
    }

    var canReviewCollection: Bool {
        empty && !locked && pending == nil
            && attachments.collection == nil && attachments.environment == nil
    }

    /// This explicit button names an exact local target. It never interprets the
    /// collection title as a prompt or reuses an origin from an earlier turn.
    func reviewCollection(_ collectionID: UUID, in store: WorkbenchStore) {
        guard store.canEdit, store.agentChat === self, store.selected == nil,
            store.editor.collectionTab(store.selection, in: store.workspace)?.id == collectionID
        else { return }
        store.openAgentChat()
        guard canReviewCollection else { return }
        synchronizeSettings()
        do {
            let target = try AgentChatTarget(store, item: .collection(collectionID))
            guard !target.requests.isEmpty else {
                append(.init(text: "Add a request to this collection before testing it."))
                return
            }
            let turn = try AgentConversation(message: "Run every request in this collection once.")
            let operation = Operation(turn: turn, action: .run, intent: AgentIntent(kind: .run))
            // There is no user-authored prompt to restore on cancellation or failure.
            previous = ""
            usage = nil
            append(.init(text: turn.display, fromUser: true))
            reviewedSubmission = .init(turn, provider: nil, recording: library.recording)
            prepareReview(operation, target: target, store: store)
        } catch {
            append(.init(text: error.localizedDescription, error: true))
        }
    }

    func choose(_ item: Item, in store: WorkbenchStore) {
        guard let choice, choice.matches.contains(item), !busy else { return }
        self.choice = nil
        guard choice.checkpoint == Checkpoint(store), session == AgentSettings.shared.session
        else {
            if prompt.isEmpty { prompt = previous }
            append(
                .init(
                    text:
                        "The workspace or AI settings changed. Send the message again to refresh the matches.",
                    error: true))
            return
        }
        do {
            let target = try AgentChatTarget(store, item: item)
            prepareReview(choice.proposal, target: target, store: store)
        } catch {
            if prompt.isEmpty { prompt = previous }
            append(.init(text: error.localizedDescription, error: true))
        }
    }

    private func prepareReview(
        _ operation: Operation, target: AgentChatTarget, store: WorkbenchStore
    ) {
        let id = generation
        status = "Checking the selection…"
        task = Task {
            defer { if id == generation { finish() } }
            do {
                try Task.checkCancellation()
                try await resolve(operation, target: target, store: store, id: id)
            } catch {
                if id == generation {
                    if prompt.isEmpty { prompt = previous }
                    append(.init(text: error.localizedDescription, error: true))
                }
            }
        }
    }

    var canInterpret: Bool { simulated || AgentSettings.shared.isConfigured }

    private var simulated: Bool {
        #if DEBUG
            RillPreview.capturing
                && (!RillPreview.checkingDeviceChat
                    || (RillPreview.checkingDeviceMocks && fixtureReply != nil))
                && !RillPreview.checkingProviderChat
        #else
            false
        #endif
    }

    /// This is also the offline entry point. The clicked identity is captured before any await.
    func reviewRequest(_ requestID: UUID, in store: WorkbenchStore) {
        guard store.canEdit, store.agentChat === self, canReviewCollection,
            store.selected?.id == requestID
        else { return }
        synchronizeSettings()
        do {
            let target = try AgentChatTarget(store, item: .request(requestID))
            let turn = try AgentConversation(message: "Review selected request")
            previous = ""
            append(.init(text: turn.display, fromUser: true))
            reviewedSubmission = .init(turn, provider: nil, recording: library.recording)
            prepareReview(
                Operation(turn: turn, action: .run, intent: .init(kind: .run)), target: target,
                store: store)
        } catch { append(.init(text: error.localizedDescription, error: true)) }
    }

    func showHelp(_ topic: String) {
        guard !busy, let section = HelpGuide.bundled.section(topic) else { return }
        lastTopic = topic
        append(.init(text: section.answer, guide: section))
    }

    func explainSelection(in store: WorkbenchStore) {
        guard !busy, let draft = store.selected else { return }
        synchronizeSettings()
        do {
            let target = try AgentChatTarget(store, item: .request(draft.id))
            let turn = try AgentConversation(message: "Explain selected request")
            prepareReview(
                Operation(turn: turn, action: .explain, intent: nil), target: target, store: store)
        } catch { append(.init(text: error.localizedDescription, error: true)) }
    }

    func recordNative(_ exchange: Exchange, revision: UUID) {
        synchronizeSettings()
        record(TaskReceipt(exchange, revision: revision))
    }

    private func record(_ receipt: TaskReceipt) {
        factRevision = UUID()
        let prior = publication
        publication = Task { [facts, scope] in
            await prior?.value
            guard !Task.isCancelled else { return }
            await facts.record(receipt, in: scope)
        }
    }

    private func newThread() {
        diagnostic = nil
        sharedChat = nil
        scope = TaskScope(workspace: scope.workspace, window: scope.window)
        let prior = publication
        publication = Task { [facts, scope] in
            await prior?.value
            await facts.begin(scope)
        }
        lastTopic = nil
        lastAppliedTool = nil
    }

    func invalidateAuthority() {
        usage = nil
        if total > 0 {
            // A transport may already have handed off a request. Drain the approved
            // run so the originating chat still sees any uncertain outcomes.
            stop()
        } else {
            if let submittedDraft {
                if prompt.isEmpty { prompt = submittedDraft }
                append(.init(text: "AI settings changed. I stopped this turn and kept your draft."))
            }
            generation = UUID()
            task?.cancel()
            attaching = false
            finish()
        }
        discardReview()
        clearContext()
        newThread()
        session = AgentSettings.shared.session
        disclosure = nil
    }

    private func synchronizeSettings() {
        if session != AgentSettings.shared.session { invalidateAuthority() }
    }

    private func discardReview() {
        offer = nil
        if let reviewedSubmission, plan != nil || review != nil || application != nil {
            history.recordWithdrawal(for: reviewedSubmission.turn)
        }
        sequence = nil
        disclosure = nil
        plan = nil
        configuration = nil
        runTarget = nil
        review = nil
        application = nil
        applicationTurn = nil
        proposedTool = nil
        choice = nil
        fileChoice = nil
        pending = nil
        awaitingName = nil
        reviewedSubmission = nil
    }

    func withdraw() {
        guard !busy else { return }
        discardReview()
        append(.init(text: "Review cancelled. Nothing was applied or sent."))
    }

    func chooseOperation(_ index: Int, in store: WorkbenchStore) {
        guard !busy, let fileChoice, let snapshot = attachments.collection?.snapshot,
            fileChoice.id == snapshot.id, snapshot.operations.indices.contains(index),
            session == AgentSettings.shared.session
        else { return }
        self.fileChoice = nil
        do {
            guard fileChoice.checkpoint == Checkpoint(store) else {
                throw AgentMessageInput.Failure.changed
            }
            let target = try AgentChatTarget(store, file: snapshot, operation: index)
            prepareReview(fileChoice.operation, target: target, store: store)
        } catch { append(.init(text: error.localizedDescription, error: true)) }
    }

    func reviewFile(in store: WorkbenchStore) {
        guard !locked, pending == nil, let snapshot = attachments.collection?.snapshot else {
            return
        }
        synchronizeSettings()
        do {
            let turn = try AgentConversation(
                message: "Review attached operation", hasCollection: true)
            reviewedSubmission = .init(turn, provider: nil, recording: nil)
            let operation = Operation(turn: turn, action: .run, intent: .init(kind: .run))
            fileChoice = FileChoice(
                checkpoint: Checkpoint(store), id: snapshot.id, operation: operation)
            if snapshot.operations.count == 1 { chooseOperation(0, in: store) }
            scrollID = UUID()
        } catch { append(.init(text: error.localizedDescription, error: true)) }
    }

    /// An explicit local server field is separate from free-text interpretation.
    func setServer(_ value: String, in store: WorkbenchStore) {
        guard !busy, let pending else { return }
        do {
            var target = pending.target
            try target.checkUnchanged(in: store)
            target.address = try AgentTarget(
                message: "Selected server", address: value, allowPath: target.standalone)
            self.pending = nil
            prepareReview(pending.operation, target: target, store: store)
        } catch { append(.init(text: error.localizedDescription, error: true)) }
    }

    func submit(_ store: WorkbenchStore) {
        guard disclosure == nil else { return }
        submit(store, consent: nil)
    }

    private var pendingReview: TaskContext.Review? {
        if let plan, let runTarget {
            return .traffic(runTarget.taskSubject, plan.intent)
        }
        if let review { return .edit(review.updated.id, review.field) }
        if let application, let proposedTool {
            return .application(proposedTool, application.subject)
        }
        return nil
    }

    private var pendingChoice: TaskContext.Choice? {
        if let choice {
            let kind = choice.matches.first?.kind
            return .workspace(
                choice.matches.count, choice.matches.allSatisfy { $0.kind == kind } ? kind : nil,
                choice.operation)
        }
        if let fileChoice { return .attachment(fileChoice.operation.action) }
        return nil
    }

    private func submit(
        _ store: WorkbenchStore, consent: Disclosure?, duration: SharingDuration = .once
    ) {
        guard !busy, !attaching, !empty, store.agentChat === self else { return }
        synchronizeSettings()
        let settings = AgentSettings.shared
        let model = settings.provider
        let needsConsent = model.external && !simulated
        let message = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let metrics = TurnDiagnostics()
        observations = []
        guard attachments.environment == nil || attachments.collection != nil else {
            diagnostic = metrics.snapshot(failure: .localContext)
            append(
                .init(
                    text: "Attach the matching collection or remove the environment file first.",
                    error: true))
            return
        }
        do { _ = try AgentConversation(message: message) } catch {
            diagnostic = metrics.snapshot(failure: error as? ProposalFailure ?? .localContext)
            append(.init(text: error.localizedDescription, error: true))
            return
        }
        guard settings.isConfigured || simulated else {
            diagnostic = metrics.snapshot(failure: .disabled)
            append(
                .init(
                    text:
                        "Your draft is still here. Enable AI chat in AI agents or use the local tools.",
                    error: true))
            return
        }
        let checkpoint = Checkpoint(store)
        let id = generation
        let recording: UUID?
        if let consent {
            recording = consent.recording
            guard needsConsent, consent.message == message,
                consent.sharing == sharingScope, consent.checkpoint == checkpoint
            else {
                append(
                    .init(
                        text: "The context changed. Review the message again before sharing.",
                        error: true))
                return
            }
            if duration == .chat { sharedChat = consent.sharing }
        } else if needsConsent && !sharingForChat {
            disclosure = Disclosure(
                message: message, sharing: sharingScope, checkpoint: checkpoint,
                recording: library.recording)
            return
        } else {
            recording = library.recording
        }
        metrics.enter(.context)
        let submitted = prompt
        let prior = publication
        status = "Thinking with \(model.displayName)…"
        task = Task {
            defer { if id == generation { finish() } }
            do {
                await prior?.value
                let receipts = await facts.snapshot(in: scope)
                try Task.checkCancellation()
                guard id == generation, checkpoint == Checkpoint(store),
                    session == settings.session, store.agentChat === self
                else { throw AgentMessageInput.Failure.changed }
                // Stop sharing may have been clicked while local facts were pending.
                // Leave the draft untouched and issue no grant for that turn.
                let approved = (consent != nil && duration == .once) || sharingForChat
                guard !needsConsent || approved else { return }
                lastTarget = focusedTarget(in: store)
                if discussedMock?.revision != checkpoint.revision { discussedMock = nil }
                let priorOffer = offer?.checkpoint == checkpoint ? offer?.call : nil
                if lastObservation?.checkpoint != checkpoint
                    || lastObservation?.subject != lastTarget?.item
                {
                    lastObservation = nil
                }
                let activeCollection =
                    store.selected == nil
                    ? store.editor.collectionTab(store.selection, in: store.workspace) : nil
                let missing = pending != nil ? "server" : awaitingName.map { $0.rawValue + " name" }
                let focus =
                    store.selected.map { Item.request($0.id) }
                    ?? activeCollection.map { Item.collection($0.id) }
                let context = TaskContext(
                    receipts: receipts, focus: attachments.collection == nil ? focus : nil,
                    discussed: lastTarget?.taskSubject, revision: checkpoint.revision,
                    topic: lastTopic, missing: missing, review: pendingReview,
                    lastAppliedTool: lastAppliedTool, choice: pendingChoice,
                    fileOperations: attachments.collection?.snapshot?.operations.count,
                    visibleCount: store.sidebarGroups.values.reduce(0) { $0 + $1.count },
                    lastObservation: lastObservation?.result,
                    awaitingStep: sequence != nil, discussedMock: discussedMock != nil)
                let turn = try AgentConversation(
                    message: message, history: history, current: store.selected,
                    response: context.currentResponse(
                        store.response, revision: checkpoint.revision),
                    hasCollection: attachments.collection != nil,
                    followingURL: lastTarget?.standalone == true,
                    workspace: store.workspace, previousRequest: lastTarget?.original,
                    previousTarget: lastTarget?.address == nil ? lastTarget?.item?.kind : nil,
                    awaitingServer: pending != nil,
                    openCollectionID: activeCollection?.id,
                    previousAllCollections: lastTarget?.allCollections == true,
                    capabilities: AgentApplication.capabilities,
                    applicationSummary: AgentApplication.summary(in: store),
                    task: context)
                guard prompt == submitted else { throw AgentMessageInput.Failure.changed }
                let submission = ChatLibrary.Submission(turn, provider: model, recording: recording)
                submittedDraft = submitted
                prompt = ""
                usage = nil
                preservePendingQuestion()
                append(.init(text: turn.display, fromUser: true, files: attachedNames))
                let reply = try await answer(
                    turn, external: approved, diagnostics: metrics,
                    store: store, checkpoint: checkpoint, offer: priorOffer)
                metrics.enter(.presentation)
                try Task.checkCancellation()
                guard id == generation, checkpoint == Checkpoint(store),
                    session == settings.session, store.agentChat === self
                else { throw AgentMessageInput.Failure.changed }
                if case .plan(let steps) = reply {
                    var queue = try AgentPlanQueue(steps)
                    guard let first = queue.next() else { throw ProposalFailure.response }
                    discardReview()
                    sequence = SequenceState(
                        queue: queue, turn: turn, message: message, submission: submission)
                    try await present(
                        first, turn: turn, message: message, store: store, id: id,
                        compound: true, submission: submission)
                } else {
                    try await present(
                        reply, turn: turn, message: message, store: store, id: id,
                        compound: false, submission: submission)
                }
                guard id == generation else { return }
                metrics.enter(.completed)
                diagnostic = metrics.snapshot()
            } catch {
                guard id == generation else { return }
                diagnostic = metrics.snapshot(
                    failure: Task.isCancelled ? nil : (error as? ProposalFailure ?? .localContext),
                    cancelled: Task.isCancelled)
                if !observations.isEmpty {
                    // A successful read is already visible. Preserve its answer, the current
                    // draft and any unrelated review when the continuation fails.
                    let note =
                        Task.isCancelled
                        ? "Stopped after the local lookup."
                        : "The local result is above. I couldn’t finish the follow-up. "
                            + model.chatError(error)
                    append(.init(text: note, error: !Task.isCancelled))
                    return
                }
                append(
                    .init(
                        text: Task.isCancelled ? "Stopped." : model.chatError(error),
                        error: !Task.isCancelled))
                if prompt.isEmpty { prompt = submitted }
            }
        }
    }

    private struct SequenceState {
        var queue: AgentPlanQueue
        let turn: AgentConversation
        let message: String
        let submission: ChatLibrary.Submission
        var checkpoint: Checkpoint?
        var sessionCheckpoint: CookieJar.Checkpoint?
        var subject: AgentChatTarget.Identity?
    }

    struct Checkpoint: Equatable {
        let revision: UUID
        let selection: UUID?
        let draftRevision: UUID
        let secrets: UUID
        let response: UUID?
        let facts: UUID

        @MainActor init(_ store: WorkbenchStore) {
            revision = store.syncGeneration
            selection = store.selection
            draftRevision = store.draftRevision
            secrets = store.secretRevision
            response = store.response?.id
            facts = store.agentChat.factRevision
        }
    }

    @Published private var sequence: SequenceState?
    var remainingSteps: Int { sequence?.queue.remaining ?? 0 }
    var canAdvance: Bool { sequence?.checkpoint != nil && !busy }

    private func completedStep(in store: WorkbenchStore, turn: AgentConversation? = nil) {
        guard let active = sequence, turn == nil || turn?.id == active.turn.id else { return }
        guard active.queue.remaining > 0 else {
            sequence = nil
            return
        }
        sequence?.checkpoint = Checkpoint(store)
        sequence?.sessionCheckpoint = store.cookieJar.checkpoint
        sequence?.subject = focusedTarget(in: store)?.identity
    }

    /// A completed step grants no authority to apply the next. Rebind each proposal
    /// after the previous receipt, and stop if any intervening local event changed scope.
    func advance(in store: WorkbenchStore) {
        guard canAdvance, var active = sequence, let step = active.queue.next() else { return }
        let validated = Checkpoint(store)
        guard session == AgentSettings.shared.session, store.agentChat === self,
            active.sessionCheckpoint == store.cookieJar.checkpoint,
            active.checkpoint == validated, active.subject == focusedTarget(in: store)?.identity
        else {
            sequence = nil
            append(
                .init(text: "The workspace changed. Review the remaining task again.", error: true))
            return
        }
        active.checkpoint = nil
        sequence = active
        let id = generation
        status = "Preparing the next step…"
        task = Task {
            defer { if id == generation { finish() } }
            do {
                try Task.checkCancellation()
                guard id == generation, session == AgentSettings.shared.session,
                    store.agentChat === self, validated == Checkpoint(store),
                    active.sessionCheckpoint == store.cookieJar.checkpoint,
                    active.subject == focusedTarget(in: store)?.identity
                else { throw AgentMessageInput.Failure.changed }
                try await present(
                    step, turn: active.turn, message: active.message, store: store, id: id,
                    compound: true, submission: active.submission)
            } catch {
                guard id == generation else { return }
                append(.init(text: error.localizedDescription, error: true))
            }
        }
    }

    private func present(
        _ reply: AgentReply, turn: AgentConversation, message: String,
        store: WorkbenchStore, id: UUID, compound: Bool, submission: ChatLibrary.Submission
    ) async throws {
        if attachments.collection != nil || attachments.environment != nil {
            switch reply {
            case .application, .offer, .edit: throw AgentMessageInput.Failure.conflict
            default: break
            }
        }
        switch reply {
        case .plan: throw ProposalFailure.response
        case .observed:
            guard !observations.isEmpty else { throw ProposalFailure.response }
        case .unverifiedAnswer:
            append(
                .init(
                    text:
                        "I couldn’t verify that reply. Nothing was changed or sent. You can revise your message below.",
                    error: true))
            if prompt.isEmpty { prompt = message }
        case .reviewPending:
            guard let pendingReview else { throw AgentMessageInput.Failure.changed }
            let button = application?.button ?? (plan != nil ? "Approve & Run" : "Apply change")
            let guidance: String
            if review?.canApply == false {
                guidance = "Choose a profile in the review below to continue."
            } else if pendingReview.affectsExecution {
                guidance =
                    "The change hasn’t been applied. Choose “\(button)” to use it or cancel to keep the current setup. Then ask me to run the test. Nothing was sent."
            } else {
                guidance =
                    "The proposal is still waiting for your approval. Choose “\(button)” in the review below to continue."
            }
            append(.init(text: guidance))
        case .clarifySubject:
            lastTarget = nil
            discussedMock = nil
            lastObservation = nil
            history.record(turn, reply: reply)
            append(
                .init(
                    text:
                        "I couldn’t verify the target. Specify a request and its collection, one collection, or all collections. Nothing was sent."
                ))
        case .outsideScope:
            append(.init(text: "I can help with APIs, testing and using Rill."))
        case .details, .review:
            throw ProposalFailure.response
        case .withdraw:
            guard hasPendingWork else { throw ProposalFailure.response }
            history.record(turn, reply: reply)
            discardReview()
            append(.init(text: "Cancelled. No new action was taken."))
        case .help(let topic):
            guard let section = HelpGuide.bundled.section(topic) else {
                throw ProposalFailure.response
            }
            lastTopic = topic
            history.record(turn, reply: reply)
            append(.init(text: section.answer, guide: section), for: submission)
            completedStep(in: store, turn: turn)
        case .evidence(let ids):
            try displayEvidence(ids, in: turn.task, store: store)
            history.record(turn, reply: reply)
            completedStep(in: store, turn: turn)
        case .resume:
            guard let pending else { throw ProposalFailure.response }
            var target = pending.target
            self.pending = nil
            try target.checkUnchanged(in: store)
            target.address = try turn.destination(allowPath: target.standalone)
            try await resolve(pending.operation, target: target, store: store, id: id)
        case .answer(let text):
            history.record(turn, reply: reply)
            let status = pendingReview == nil ? "No action taken" : "Review still pending"
            append(
                .init(text: "AI suggestion · " + status + "\n\n" + text),
                for: submission)
        case .offer(let call):
            guard !compound, !hasPendingWork else { throw ProposalFailure.response }
            // Validate the suggestion before showing it. Never retain the
            // executable review or copy its private detail into saved history.
            _ = try AgentApplication(call, in: store, instruction: turn.instruction)
            let question = AgentApplication.offerQuestion(for: call)
            history.record(turn, reply: reply)
            append(.init(text: question), for: submission)
            offer = (call, Checkpoint(store))
        case .application(let call):
            // A prevalidated sequence advances through the same local reader as a
            // single tool. A read cannot consume a pending review or grant authority.
            if let result = try observe(call, turn: turn, store: store) {
                if result.needsClarification {
                    sequence = nil
                } else {
                    completedStep(in: store, turn: turn)
                }
                return
            }
            // Only a resolved port review may replace the previous subject. A failed
            // lookup for a different project must not leave the old one as "it".
            let previousMockID = discussedMock?.id
            if call.tool != "openLocalMocks" { discussedMock = nil }
            let descriptor = AgentApplication.capabilities.first { $0.id == call.tool }
            if call.value.isEmpty, let kind = descriptor?.creation,
                kind == .workspace || kind == .collection || kind == .environment
            {
                if !compound { discardReview() }
                previous = message
                awaitingName = kind
                append(.init(text: "What should I call the \(kind.rawValue)?"))
                return
            }
            do {
                let needsAddress = !compound || call.tool == "createRequest"
                let replacement = try AgentApplication(
                    call, in: store,
                    address: needsAddress ? turn.destination(allowPath: true) : nil,
                    previousMockID: previousMockID, instruction: turn.instruction)
                // A failed revision must not erase the last valid proposal.
                if !compound { discardReview() }
                previous = message
                application = replacement
            } catch let issue as AgentApplication.Clarification {
                // The old target is no longer safe to approve while a new
                // reference is unresolved.
                if !compound { discardReview() }
                sequence = nil
                lastTarget = nil
                discussedMock = nil
                append(.init(text: issue.question))
                return
            }
            history.record(turn, reply: reply)
            applicationTurn = turn
            proposedTool = descriptor
            if let application {
                if let mock = application.mockProjectID {
                    lastTarget = nil
                    if call.tool == "setMockPort" {
                        discussedMock = (mock, store.syncGeneration)
                    }
                }
                // A proposed copy does not exist yet. Do not bind "it" to the original.
                if application.createsRequest || application.createsCollection
                    || application.createsWorkspace
                {
                    lastTarget = nil
                } else if let item = application.subject {
                    if call.reference == .previous {
                        // A saved ID alone would silently lose the discussed server override.
                        let discussed = focusedTarget(in: store)
                        lastTarget = discussed?.item == item ? discussed : nil
                    } else {
                        lastTarget = try? AgentChatTarget(store, item: item, inspection: true)
                    }
                }
            }
            reviewedSubmission = submission
            scrollID = UUID()
        case .edit(let edit):
            if !compound { discardReview() }
            previous = message
            review = try AgentEditTarget(store).review(edit, in: store)
            if let review {
                lastTarget = try AgentChatTarget(store, item: .request(review.updated.id))
            }
            reviewedSubmission = submission
            history.record(turn, reply: reply)
            scrollID = UUID()
        case .workspace(let action):
            if action.intent != nil || action.edit != nil {
                if !compound { discardReview() }
                previous = message
                reviewedSubmission = submission
            }
            status = "Checking the workspace…"
            try await route(action, turn: turn, in: store, id: id)
        }
    }

    func showRecent(in store: WorkbenchStore) {
        guard !busy else { return }
        synchronizeSettings()
        let id = generation
        let prior = publication
        status = "Reading local results…"
        task = Task {
            defer { if id == generation { finish() } }
            await prior?.value
            let receipts = await facts.snapshot(in: scope)
            guard generation == id, !Task.isCancelled else { return }
            guard !receipts.isEmpty else {
                append(.init(text: "No completed runs in this conversation."))
                return
            }
            try? displayEvidence(
                receipts.suffix(4).map(\.id), in: TaskContext(receipts: receipts), store: store)
        }
    }

    private func displayEvidence(_ ids: [UUID], in context: TaskContext, store: WorkbenchStore)
        throws
    {
        let rows = try ids.map { id -> String in
            guard let index = context.receipts.firstIndex(where: { $0.id == id }) else {
                throw ProposalFailure.response
            }
            let receipt = context.receipts[index]
            let name =
                receipt.revision == store.syncGeneration
                ? receipt.request.flatMap {
                    store.editor.request($0, in: store.workspace)?.name
                } : nil
            let title = name.map { RunConsole.label($0) } ?? "Run"
            let scope =
                receipt.revision == store.syncGeneration ? "" : " · earlier workspace revision"
            let check = receipt.nextCheck.map { "\n" + $0 } ?? ""
            return
                "\(index + 1) · \(title) · \(receipt.source.rawValue)\(scope)\n\(receipt.summary)"
                + check
        }
        // A single review receipt can also show the original local result card.
        // Match the receipt ID, never just the request or status. Historical
        // summaries and comparisons cannot borrow a current result.
        let result =
            ids.count == 1
            ? outcomes.last {
                $0.message.receiptID == ids.first && $0.revision == store.syncGeneration
                    && $0.secretRevision == store.secretRevision
                    && $0.draftRevision == store.draftRevision
            }?.message.receipt : nil
        append(
            .init(
                text: rows.joined(separator: "\n\n") + "\nServer-side causes are unknown.",
                receipt: result, receiptID: ids.count == 1 ? ids.first : nil))
    }

    private func route(
        _ action: AgentWorkspaceAction, turn: AgentConversation,
        in store: WorkbenchStore, id: UUID
    ) async throws {
        let operation = Operation(
            turn: turn, action: action.operation, intent: action.intent, edit: action.edit)
        let source = action.source
        let kind = action.targetKind
        if attachments.collection != nil || attachments.environment != nil || source == .attachment
        {
            guard let snapshot = attachments.collection?.snapshot else {
                throw AgentMessageInput.Failure.attachment
            }
            guard operation.edit == nil, source == .attachment || source == .previous else {
                throw AgentMessageInput.Failure.conflict
            }
            if source == .previous, let target = focusedTarget(in: store), target.file {
                try await resolve(operation, target: target, store: store, id: id)
            } else if source == .attachment, snapshot.operations.count == 1 {
                var target = try AgentChatTarget(store, file: snapshot, operation: 0)
                if let original = focusedTarget(in: store),
                    case .attachment(let snapshotID, 0, _) = original.identity,
                    snapshotID == snapshot.id
                {
                    target.address = original.address
                }
                try await resolve(operation, target: target, store: store, id: id)
            } else {
                fileChoice = FileChoice(
                    checkpoint: Checkpoint(store), id: snapshot.id, operation: operation)
                scrollID = UUID()
            }
            return
        }
        let open =
            store.selected.map { Item.request($0.id) }
            ?? store.editor.collectionTab(store.selection, in: store.workspace).map {
                Item.collection($0.id)
            }
        var target: AgentChatTarget?
        if source == .allCollections {
            target = try AgentChatTarget(store, allCollections: true)
        } else if source == .address {
            target = try AgentChatTarget(store)
        } else if source == .previous {
            target = focusedTarget(in: store)
            // A Workbench run can precede the first chat mention. Only a read
            // may use that unique receipt, without borrowing a tab for an action.
            if target == nil, action.operation == .results, !turn.includesAddress,
                turn.task.receipts.count == 1, let receipt = turn.task.receipts.first,
                receipt.source == .workbench, receipt.revision == store.syncGeneration,
                case .request(let id) = open, receipt.request == id
            {
                target = try AgentChatTarget(store, item: .request(id))
            }
        } else if !action.name.isEmpty {
            // A unique literal can identify the subject of a review or read.
            // Never substitute an open tab for an ambiguous or unverified title.
            if case .unique(let item) = AgentWorkspaceContext.resolve(
                action, in: turn, workspace: store.workspace)
            {
                target = try AgentChatTarget(store, item: item)
            }
        } else if source == .current, let open {
            target = try AgentChatTarget(store, item: open)
        }
        guard let target else {
            // A kind without a title narrows the picker. Only an explicit current
            // reference may bind to the open tab.
            let index = AgentWorkspaceContext(workspace: store.workspace)
            let items = index.targets.filter { kind == nil || $0.kind == kind }
            offer(items, operation: operation, store: store, named: !action.name.isEmpty)
            return
        }
        try await resolve(operation, target: target, store: store, id: id)
    }

    private func offer(_ matches: [Item], operation: Operation, store: WorkbenchStore, named: Bool)
    {
        guard !matches.isEmpty else {
            sequence = nil
            let message =
                operation.edit != nil
                ? "Which saved request should I change? Give its name and collection."
                : "I couldn’t find a matching request or collection. Check its name or create it in the workspace."
            append(.init(text: message))
            return
        }
        let question: String
        if named && matches.count == 1 {
            question = "Is this the one you meant?"
        } else {
            question =
                switch operation.action {
                case .edit: "Which request should I change?"
                case .run: "What do you want to send?"
                case .load: "What would you like to load test?"
                case .explain: "What would you like me to explain?"
                case .results: "Which results would you like to see?"
                }
        }
        choice = RequestChoice(
            matches: matches, checkpoint: Checkpoint(store),
            question: question, proposal: operation)
        scrollID = UUID()
    }

    private func showResult(_ outcome: Outcome?, turn: AgentConversation) {
        guard let outcome,
            let receipt = outcome.message.receipt
        else {
            append(
                .init(
                    text:
                        "I don’t have a completed run for that in this chat. A preview alone doesn’t send any requests."
                ))
            return
        }
        history.record(turn, reply: .answer("Retrieved the earlier run."))
        history.record(receipt, for: turn.id)
        append(
            .init(
                text: outcome.message.text, receipt: receipt, receiptID: outcome.message.receiptID))
    }

    private func resolve(
        _ operation: Operation, target initial: AgentChatTarget,
        store: WorkbenchStore, id: UUID
    ) async throws {
        guard id == generation else { return }
        guard session == AgentSettings.shared.session else { throw AgentChatError.settingsChanged }
        try initial.checkUnchanged(in: store)
        let turn = operation.turn
        var target = initial
        if let address = try turn.destination(allowPath: target.standalone) {
            target.address = address
        }
        if let edit = operation.edit {
            guard let draft = target.original, target.address == nil else {
                throw AgentMessageInput.Failure.current
            }
            review = try AgentEditTarget(store, request: draft).review(edit, in: store)
            lastTarget = target
            history.record(turn, reply: .edit(edit))
            scrollID = UUID()
            return
        }
        if operation.action == .results {
            lastTarget = target
            let outcome = outcomes.last {
                $0.identity == target.identity && $0.revision == store.syncGeneration
                    && $0.secretRevision == store.secretRevision
                    && $0.draftRevision == store.draftRevision
            }
            // Workbench sends have no chat bubble. The newest receipt for this
            // exact saved request must belong to this thread and revision.
            // A server override describes a different target.
            if target.address == nil, case .request(let requestID) = target.item,
                let receipt = turn.task.receipts.last(where: { $0.request == requestID }),
                receipt.source == .workbench, receipt.revision == store.syncGeneration
            {
                try displayEvidence([receipt.id], in: turn.task, store: store)
                history.record(turn, reply: .evidence([receipt.id]))
                completedStep(in: store, turn: turn)
                return
            }
            showResult(outcome, turn: turn)
            if outcome != nil { completedStep(in: store, turn: turn) } else { sequence = nil }
            return
        }
        target = try target.includingMembers(in: store)
        if operation.action == .explain {
            let definitions =
                target.file
                ? attachments.collection?.snapshot?.definitions ?? []
                : store.workspace.apiDefinitions ?? []
            var insight: String?
            if let draft = target.original {
                insight = await AgentRequestSummary.documentation(
                    for: draft, definitions: definitions)
            }
            try Task.checkCancellation()
            guard id == generation, session == AgentSettings.shared.session else {
                throw AgentChatError.settingsChanged
            }
            try target.checkUnchanged(in: store)
            lastTarget = target
            history.recordExplanation(for: turn)
            append(.init(text: target.explanation(insight: insight)))
            completedStep(in: store, turn: turn)
            return
        }
        guard let intent = operation.intent else { return }
        if target.isSaved && store.workspace.selectedEnvironmentID != nil
            && target.environment == nil
        {
            append(.init(text: "Resolve the selected environment in Workbench first.", error: true))
            return
        }
        if let blank = target.requests.first(where: {
            $0.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) {
            sequence = nil
            append(
                .init(
                    text:
                        "I found “\(RunConsole.label(blank.name))”, but it has no URL. Add a URL in Workbench, then ask me to run it again."
                ))
            return
        }
        let prepared: AgentRun
        do {
            prepared = try await target.prepare(intent, store: store, attachments: attachments)
        } catch AgentTarget.Failure.missing {
            try Task.checkCancellation()
            guard id == generation else { return }
            try target.checkUnchanged(in: store)
            if target.isCollection {
                sequence = nil
                let unresolved = target.requests.first {
                    AgentMessageInput.currentOrigin($0, environment: target.environment) == nil
                }
                let name = RunConsole.label(unresolved?.name ?? target.title)
                append(
                    .init(
                        text:
                            "I couldn’t resolve the server for “\(name)”. Check its URL and environment before running the collection."
                    ))
                return
            }
            pending = PendingRun(message: previous, operation: operation, target: target)
            let question =
                target.file
                ? "Which server should I use? Paste its address, including https:// and the port if needed."
                : target.standalone
                    ? "Where should I send the request? Paste the full URL, including https://."
                    : "I found “\(target.title)”, but couldn’t resolve its server. Check the URL and environment, or paste just the server address, like https://api.example.com."
            append(.init(text: question))
            return
        }
        try Task.checkCancellation()
        guard id == generation else { return }
        guard session == AgentSettings.shared.session else { throw AgentChatError.settingsChanged }
        try target.checkUnchanged(in: store)
        lastTarget = target
        runTarget = target
        configuration = target.original.map {
            AgentRunConfiguration(
                $0, workspace: store.workspace, environment: target.environment,
                origin: prepared.origin, file: target.file,
                fileEnvironment: attachments.environment?.name)
        }
        history.record(turn, reply: .review(intent))
        plan = prepared
        scrollID = UUID()
    }

    private var hasPendingWork: Bool {
        sequence != nil || plan != nil || application != nil || review != nil || choice != nil
            || fileChoice != nil || pending != nil || awaitingName != nil
    }

    /// Interactive cards belong to the live review. Keep an inert reply at the
    /// original turn when a follow-up would otherwise separate or replace the card.
    private func preservePendingQuestion() {
        guard messages.last?.fromUser == true, hasPendingWork else { return }
        if let choice {
            append(.init(text: choice.question))
        } else if let application {
            let summary =
                application.requiresNativeConfirmation
                ? application.detail
                : application.title + " · Proposed for review"
            append(.init(text: summary))
        } else if plan != nil {
            append(.init(text: "Run proposed. No request sent."))
        } else if review != nil {
            append(.init(text: "Edit proposed. No change applied."))
        } else if fileChoice != nil {
            append(.init(text: "Which operation should I use?"))
        }
    }

    private func observe(
        _ call: AgentToolCall, turn: AgentConversation, store: WorkbenchStore
    ) throws -> ToolObservation? {
        guard attachments.environment == nil, attachments.collection == nil else {
            throw ProposalFailure.disabled
        }
        let discussed = focusedTarget(in: store)
        guard
            let observation = try AgentApplication.observe(
                call, in: store, previous: discussed?.item)
        else { return nil }
        discussedMock = nil
        if let subject = observation.subject {
            if call.reference == .previous, discussed?.item == subject {
                lastTarget = discussed
            } else {
                lastTarget = try AgentChatTarget(store, item: subject, inspection: true)
            }
        } else {
            // A later reference cannot reach past a subjectless lookup to an older item.
            lastTarget = nil
        }
        observations.append(observation.result)
        lastObservation = LocalRead(
            result: observation.result, checkpoint: Checkpoint(store),
            subject: lastTarget?.item)
        history.recordObservation(observation.result, for: turn)
        // Local names may be sensitive. Keep this display out of saved chats,
        // diagnostics and any further model prompt.
        append(.init(text: observation.display))
        return observation.result
    }

    private func answer(
        _ turn: AgentConversation, external: Bool, diagnostics: TurnDiagnostics,
        store: WorkbenchStore, checkpoint: Checkpoint, offer: AgentToolCall?
    )
        async throws -> AgentReply
    {
        let settings = AgentSettings.shared
        let id = generation
        let provider: any TaskProvider
        #if DEBUG
            if simulated {
                guard let fixtureReply else { throw ProposalFailure.disabled }
                provider = ReplayProvider(raw: fixtureReply)
            } else {
                provider = try settings.adapter { [weak self] counts in
                    guard let self, id == generation, session == settings.session, !Task.isCancelled
                    else { return }
                    usage = counts
                }
            }
        #else
            provider = try settings.adapter { [weak self] counts in
                guard let self, id == generation, session == settings.session, !Task.isCancelled
                else { return }
                usage = counts
            }
        #endif
        let selection = try ProviderSelection(
            provider: provider,
            locale: settings.language,
            enabled: simulated ? Set(ModelProfile.Feature.allCases) : settings.enabledFeatures)
        let grant =
            external
            ? DisclosureGrant(
                turn: turn.id, provider: provider.profile.id,
                includeHistory: settings.includeExternalHistory) : nil
        return try await TaskAgent.shared.respond(
            to: turn, using: selection, grant: grant,
            topics: HelpGuide.bundled.sections.map(\.id), diagnostics: diagnostics, offer: offer,
            read: { @MainActor [weak self, weak store] call in
                try Task.checkCancellation()
                guard let self, let store, id == generation,
                    session == AgentSettings.shared.session,
                    store.agentChat === self, Checkpoint(store) == checkpoint,
                    let result = try observe(call, turn: turn, store: store)
                else { throw ProposalFailure.localContext }
                return result
            })
    }

    #if DEBUG
        private struct ReplayProvider: TaskProvider {
            let raw: String
            let profile = ModelProfile(
                id: "debug.replay", schema: 1, locales: ["en"], inputBytes: 16384,
                locality: .onDevice, supportsCancellation: true,
                features: Set(ModelProfile.Feature.allCases))
            func infer(_ input: ModelInput) async throws -> ModelOutput {
                .complete(input.observations.isEmpty ? raw : #"{"action":"finish"}"#)
            }
        }
    #endif

    #if DEBUG
        // Synthetic fixtures that act without a rendered control.
        func applyApplicationAction(_ store: WorkbenchStore) {
            applyApplicationAction(store, reviewing: reviewID)
        }
        func applyEdit(_ store: WorkbenchStore) { applyEdit(store, reviewing: reviewID) }
        func approve(_ store: WorkbenchStore) { approve(store, reviewing: reviewID) }
    #endif

    func applyApplicationAction(_ store: WorkbenchStore, reviewing id: UUID) {
        guard id == reviewID, let application, let turn = applicationTurn, !busy else { return }
        self.application = nil
        let submission = reviewedSubmission
        reviewedSubmission = nil
        let tool = proposedTool
        applicationTurn = nil
        proposedTool = nil
        do {
            guard session == AgentSettings.shared.session else {
                throw AgentChatError.settingsChanged
            }
            if application.createsWorkspace {
                let id = generation
                status = "Creating workspace…"
                task = Task {
                    defer { if id == generation { finish() } }
                    do {
                        try Task.checkCancellation()
                        try await application.createWorkspace(in: store)
                        // Switching stores resets this chat, including pending history.
                    } catch {
                        guard id == generation else { return }
                        append(
                            .init(
                                text: Task.isCancelled ? "Stopped." : error.localizedDescription,
                                error: true))
                    }
                }
                return
            }
            let receipt = try application.apply(in: store)
            if application.requiresNativeConfirmation {
                sequence = nil
                append(.init(text: receipt), for: submission)
                return
            }
            lastObservation = nil
            lastAppliedTool = tool?.id
            if let tool { history.recordAppliedTool(tool, for: turn.id) }
            if let mock = application.mockProjectID {
                lastTarget = nil
                discussedMock = (mock, store.syncGeneration)
            }
            if let subject = application.subject {
                lastTarget = try? AgentChatTarget(store, item: subject)
            }
            if application.createsRequest, let selected = store.selected {
                lastTarget = try? AgentChatTarget(store, item: .request(selected.id))
            }
            // The typed action and resolved subject supply the next turn. Never copy a
            // private title or the review detail into provider history.

            if let id = store.focusedCollectionID, application.createsCollection,
                store.workspace.collections.contains(where: { $0.id == id })
            {
                lastTarget = try? AgentChatTarget(store, item: .collection(id))
            }
            if application.mockProjectID != nil, sequence == nil,
                let panel = AgentApplication.capabilities.first(where: { $0.id == "openLocalMocks" }
                ),
                let call = AgentToolCall(panel: panel)
            {
                let question = AgentApplication.offerQuestion(for: call)
                append(.init(text: receipt + " " + question), for: submission)
                offer = (call, Checkpoint(store))
            } else {
                append(.init(text: receipt), for: submission)
            }
            completedStep(in: store, turn: turn)
        } catch {
            if prompt.isEmpty { prompt = previous }
            append(.init(text: error.localizedDescription, error: true))
        }
    }

    func declineEdit() {
        guard !busy else { return }
        if let reviewedSubmission { history.recordWithdrawal(for: reviewedSubmission.turn) }
        review = nil
        sequence = nil
        append(.init(text: "Kept the request unchanged."), for: reviewedSubmission)
        reviewedSubmission = nil
    }

    func applyEdit(_ store: WorkbenchStore, reviewing id: UUID) {
        guard id == reviewID, let review, !busy else { return }
        self.review = nil
        let submission = reviewedSubmission
        reviewedSubmission = nil
        do {
            guard session == AgentSettings.shared.session else {
                throw AgentChatError.settingsChanged
            }
            try store.applyAgentEdit(review)
            lastTarget = try? AgentChatTarget(store, item: .request(review.updated.id))
            if let submission { history.recordAppliedEdit(for: submission.turn) }
            completedStep(in: store)
            append(
                .init(
                    text: review.requiresWorkbenchSend
                        ? "Updated the request. Send it in Workbench to use the client certificate."
                        : "Updated the request. Nothing was sent to the API."), for: submission)
        } catch {
            append(.init(text: error.localizedDescription, error: true))
        }
    }

    private(set) var usingWorkbenchSession = false

    func approve(_ store: WorkbenchStore, reviewing proposalID: UUID) {
        guard proposalID == reviewID, let run = plan, let boundTarget = runTarget, !busy else {
            return
        }
        guard !run.usesCookieJar || (!store.running && !usingWorkbenchSession) else {
            store.error = "Wait for the active request to finish, then review the session again."
            return
        }
        let submission = reviewedSubmission
        reviewedSubmission = nil
        plan = nil
        configuration = nil
        runTarget = nil
        do {
            guard session == AgentSettings.shared.session else {
                throw AgentChatError.settingsChanged
            }
            try boundTarget.checkUnchanged(in: store)
        } catch {
            append(.init(text: error.localizedDescription, error: true))
            return
        }
        let id = generation
        let checkpoint = Checkpoint(store)
        let approvedScope = self.scope
        total = run.total
        status = "Running on \(run.origin)"
        let scope = run.steps.count == 1 ? run.steps[0] : "\(run.steps.count) steps"
        let title = boundTarget.isSaved ? boundTarget.title + " · " : ""
        let summary =
            "\(title)\(run.origin) · \(scope) × \(run.intent.count) · concurrency \(run.intent.concurrency)"
        scrollID = UUID()
        if run.usesCookieJar { usingWorkbenchSession = true }
        task = Task {
            defer {
                if run.usesCookieJar { usingWorkbenchSession = false }
                if id == generation { finish() }
            }
            do {
                let result = try await run.execute { [self] done, _ in
                    await self.update(done, id: id)
                }
                guard id == generation else { return }
                guard approvedScope == self.scope, session == AgentSettings.shared.session else {
                    // Never transfer evidence or a pending action to the new task.
                    // The cancelled exchange is visible only in the original transcript.
                    append(.init(text: summary, receipt: result))
                    return
                }
                let contextUnchanged = checkpoint == Checkpoint(store)
                // An imported file can reuse a local request UUID. Only a saved
                // request in this workspace may label a receipt with its identity.
                let requestID =
                    boundTarget.item?.kind == .request && boundTarget.address == nil
                    ? boundTarget.item?.id : nil
                let receipt = TaskReceipt(result, request: requestID, revision: checkpoint.revision)
                record(receipt)
                if let submission { history.record(result, for: submission.turn) }
                let message = Message(text: summary, receipt: result, receiptID: receipt.id)
                if contextUnchanged {
                    // A question asked during review may have focused a different item.
                    // The receipt and any following step belong to the approved target.
                    lastTarget = boundTarget
                    lastObservation = nil
                    outcomes =
                        Array(outcomes.suffix(19)) + [
                            Outcome(
                                identity: boundTarget.identity,
                                revision: checkpoint.revision,
                                secretRevision: checkpoint.secrets,
                                draftRevision: checkpoint.draftRevision, message: message)
                        ]
                }
                append(message, for: submission)
                if contextUnchanged, !result.cancelled, result.uncertain == 0,
                    result.failed == 0,
                    result.passed == result.total, result.failedChecks == 0, result.issues.isEmpty
                {
                    completedStep(in: store)
                } else {
                    sequence = nil
                }
            } catch let sessionError as AgentSessionError {
                guard id == generation else { return }
                sequence = nil
                if let submission { history.recordWithdrawal(for: submission.turn) }
                append(.init(text: sessionError.localizedDescription, error: true))
            } catch {
                guard id == generation else { return }
                sequence = nil
                append(
                    .init(
                        text: Task.isCancelled
                            ? "Stopped after \(completed) of \(total) requests."
                            : "Run interrupted after \(completed) of \(total) requests. Review the source and try again.",
                        error: !Task.isCancelled))
            }
        }
    }

    private func update(_ done: Int, id: UUID) {
        if id == generation { completed = done }
    }
}
