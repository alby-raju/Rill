import Foundation
import RillCore
import SwiftUI

/// Attachments are bounded local snapshots. Only their presence goes to the provider.
struct AgentAttachments: Sendable {
    struct File: Sendable {
        let name: String
        let data: Data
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
                result.collection = file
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

/// A single conversation. Changing attachments invalidates the previous destination.
@MainActor
final class AgentChat: ObservableObject {
    let library: ChatLibrary
    init(library: ChatLibrary) { self.library = library }

    struct Message: Identifiable {
        let id = UUID()
        let text: String
        var fromUser = false
        var error = false
        var receipt: AgentReceipt?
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
        let message: String
        let operation: Operation
        let target: AgentChatTarget
    }
    struct RequestChoice {
        let matches: [Item]
        let generation: UUID
        let question: String
        let proposal: Operation
        var operation: AgentWorkspaceAction.Operation { proposal.action }
    }
    @Published private(set) var choice: RequestChoice?
    @Published private(set) var application: AgentApplication?
    private var applicationTurn: AgentConversation?
    private var localCreation = false
    private(set) var awaitingName: AgentApplication.Creation?
    @Published private var pendingRun: PendingRun?
    private(set) var pending: PendingRun? {
        get { session == AgentSettings.shared.session ? pendingRun : nil }
        set { pendingRun = newValue }
    }
    private var history = AgentConversation.History()
    private var session: UUID?
    private var runTarget: AgentChatTarget?
    private var lastTarget: AgentChatTarget?
    private(set) var configuration: AgentRunConfiguration?
    var reviewedCollection: AgentChatTarget? { runTarget?.isCollection == true ? runTarget : nil }
    // Local receipts retain target identity across follow-ups without exposing
    // identifiers, names or server addresses to a model or the chat archive.
    private struct Outcome {
        let identity: AgentChatTarget.Identity
        let message: Message
    }
    private var outcomes: [Outcome] = []

    func focusedTarget(in store: WorkbenchStore) -> AgentChatTarget? {
        guard session == AgentSettings.shared.session, let lastTarget,
            (try? lastTarget.checkUnchanged(in: store)) != nil
        else { return nil }
        return lastTarget
    }

    func focusedRequest(in store: WorkbenchStore) -> RequestDraft? {
        if let focus = focusedTarget(in: store) { return focus.original }
        return store.selected
    }
    @Published private(set) var review: AgentEditReview?
    #if DEBUG
        // Set only by the isolated screenshot and interaction tests.
        var fixtureReply: String?
    #endif
    @Published private(set) var usage: DeviceTokenUsage?
    @Published private(set) var unsent: String?
    @Published var prompt = ""
    @Published private(set) var messages: [Message] = []
    @Published private(set) var plan: AgentRun?
    @Published private(set) var status = ""
    @Published private(set) var completed = 0
    @Published private(set) var total = 0
    @Published private(set) var scrollID = UUID()

    private var attachedNames: [String] {
        [attachments.collection?.name, attachments.environment?.name].compactMap { $0 }
    }

    var hasEditablePrompt: Bool { !previous.isEmpty }
    private var previous = ""
    private var generation = UUID()
    private var task: Task<Void, Never>?
    var busy: Bool { !status.isEmpty }
    var locked: Bool {
        busy || plan != nil || review != nil || application != nil || choice != nil || attaching
    }
    var empty: Bool { prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func append(_ message: Message) {
        messages = Array(messages.suffix(19)) + [message]
        scrollID = UUID()
        guard !message.fromUser else { return }
        guard !message.error else {
            library.discardPending()
            return
        }
        if let result = message.receipt {
            // The live receipt includes the private destination and step names.
            let codes = result.statuses.keys.sorted().prefix(12).map {
                "HTTP \($0) × \(result.statuses[$0] ?? 0)"
            }
            let outcome = result.cancelled ? "Stopped" : "Completed"
            library.complete(
                "\(outcome) · \(result.passed) passed, \(result.failed) failed. "
                    + "\(result.failedChecks) of \(result.checkCount) checks failed.\n"
                    + codes.joined(separator: " · "))
        } else {
            library.complete(message.text)
        }
    }

    func reset() {
        library.startChat()
        generation = UUID()
        task?.cancel()
        task = nil
        attaching = false
        messages = []
        usage = nil
        unsent = nil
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
        library.discardPending()
        plan = nil
        choice = nil
        if localCreation, let application, let applicationTurn,
            GuideCreation(applicationTurn) == nil
        {
            awaitingName = application.createsWorkspace ? .workspace : .collection
        }
        application = nil
        applicationTurn = nil
        configuration = nil
        runTarget = nil
        if messages.last?.fromUser == true { messages.removeLast() }
        prompt = previous
        scrollID = UUID()
    }

    func stop() {
        guard busy else { return }
        // Keep the stop notice in the live chat without archiving an unfinished exchange.
        library.discardPending()
        status = "Stopping…"
        task?.cancel()
    }

    private func finish() {
        if usage?.complete == false { usage = nil }
        task = nil
        status = ""
        total = 0
        completed = 0
    }

    private func clearContext() {
        awaitingName = nil
        localCreation = false
        choice = nil
        application = nil
        applicationTurn = nil
        lastTarget = nil
        outcomes = []
        previous = ""
        pending = nil
        history = .init()
    }

    func removeAttachment(collection: Bool) {
        guard !locked else { return }
        if collection { attachments = AgentAttachments() } else { attachments.environment = nil }
        clearContext()
    }

    func attach(_ urls: [URL]) {
        guard !locked, !urls.isEmpty else { return }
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
        empty && !locked && pending == nil && unsent == nil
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
        let settings = AgentSettings.shared
        if session != settings.session {
            clearContext()
            session = settings.session
        }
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
            library.begin(turn, provider: nil)
            prepareReview(operation, target: target, store: store)
        } catch {
            append(.init(text: error.localizedDescription, error: true))
        }
    }

    func choose(_ item: Item, in store: WorkbenchStore) {
        guard let choice, choice.matches.contains(item), !busy else { return }
        self.choice = nil
        guard choice.generation == store.syncGeneration, session == AgentSettings.shared.session
        else {
            prompt = previous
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
            prompt = previous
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
                    prompt = previous
                    append(.init(text: error.localizedDescription, error: true))
                }
            }
        }
    }

    private var simulated: Bool {
        #if DEBUG
            RillPreview.capturing && !RillPreview.checkingDeviceChat
        #else
            false
        #endif
    }

    /// These turns are answered entirely on this Mac. Keep both local names and
    /// examples from the guide out of subsequent provider-bound chat history.
    private func handleGuide(_ turn: AgentConversation, in store: WorkbenchStore) -> Bool {
        let waiting = awaitingName
        awaitingName = nil
        localCreation = false
        guard !turn.includesAddress, attachedNames.isEmpty else { return false }
        let guide = HelpGuide.bundled
        let text = turn.instruction
        let previousTopic = messages.dropLast().last?.guide?.id
        let creation = GuideCreation(turn)
        let followUp = text.lowercased().trimmingCharacters(in: .punctuationCharacters)
        let perform =
            [
                "do it for me", "can you do it for me", "can you do that for me", "do that for me",
                "create it for me",
            ].contains(followUp)
            ? previousTopic.flatMap(AgentApplication.Creation.init(rawValue:)) : nil
        func answer(_ message: String, topic: HelpSection? = nil) {
            library.begin(turn, provider: nil)
            append(.init(text: message, guide: topic))
        }
        if let waiting,
            ["cancel", "never mind", "nevermind", "stop", "no"].contains(text.lowercased())
        {
            answer("Cancelled. No \(waiting.rawValue) was created.")
            return true
        }
        if creation == nil, perform == nil, waiting == nil || text.contains("?"),
            let topic = guide.guidance(for: text, following: previousTopic)
        {
            answer(topic.answer, topic: topic)
            return true
        }
        if creation == nil && waiting == nil && store.selected == nil
            && [
                "what does this mean?", "how do i do this?", "what does this mean",
                "how do i do this",
            ].contains(text.lowercased())
        {
            answer(
                "Which part of Rill are you looking at? Name the control or feature, for example “How do I set up an environment?” Leave out credentials and private URLs.",
                topic: guide.section("welcome"))
            return true
        }
        guard
            let kind = creation.flatMap({ AgentApplication.Creation(rawValue: $0.kind) }) ?? perform
                ?? waiting
        else { return false }
        let name =
            creation == nil && perform == nil ? GuideCreation.followUpName(text) : creation?.name
        guard let name else {
            awaitingName = kind
            answer(
                "What should I call the \(kind.rawValue)? Reply with a name, or type Cancel. You’ll review it before anything changes.",
                topic: guide.section(kind.rawValue))
            return true
        }
        do {
            application = try AgentApplication(creating: kind, named: name, in: store)
            applicationTurn = turn
            localCreation = true
            library.begin(turn, provider: nil)
            scrollID = UUID()
        } catch {
            append(
                .init(
                    text: error.localizedDescription, error: true,
                    guide: guide.section(kind.rawValue)))
        }
        return true
    }

    func submit(_ store: WorkbenchStore) {
        guard !locked, !empty else { return }
        let settings = AgentSettings.shared
        let model = settings.provider
        if session != settings.session {
            clearContext()
            session = settings.session
        }
        let message = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        lastTarget = focusedTarget(in: store)
        let turn: AgentConversation
        let activeCollection =
            store.selected == nil
            ? store.editor.collectionTab(store.selection, in: store.workspace) : nil
        do {
            if let topic = messages.last?.guide, awaitingName == nil, attachedNames.isEmpty,
                settings.isConfigured, !message.contains("://"),
                HelpGuide.isFollowUp(message)
            {
                turn = try AgentConversation(question: message, about: topic)
            } else {
                turn = try AgentConversation(
                    message: message, history: history, current: store.selected,
                    response: store.response, hasCollection: attachments.collection != nil,
                    followingURL: lastTarget?.standalone == true,
                    workspace: store.workspace, previousRequest: lastTarget?.original,
                    previousTarget: lastTarget?.item?.kind, awaitingServer: pending != nil,
                    openCollectionID: activeCollection?.id,
                    previousAllCollections: lastTarget?.allCollections == true,
                    capabilities: AgentApplication.capabilities,
                    applicationSummary: AgentApplication.summary(in: store))
            }
        } catch {
            append(.init(text: error.localizedDescription, error: true))
            return
        }
        let resumed = turn.addressOnly ? pending : nil
        pending = nil
        let id = generation
        let revision = store.syncGeneration
        let selection = store.selection
        let drafts = store.editor.drafts
        let editTarget = AgentEditTarget(store)
        previous = resumed.map { $0.message + " " + message } ?? message
        prompt = ""
        append(
            .init(text: turn.display, fromUser: true, files: resumed != nil ? [] : attachedNames))
        unsent = nil
        if resumed == nil {
            usage = nil
            if turn.guide == nil && handleGuide(turn, in: store) { return }
        }
        guard settings.isConfigured || simulated || resumed != nil else {
            unsent = message
            let issue =
                model == .bob
                ? "Finish IBM Bob setup or select Apple Intelligence in AI settings."
                : AgentSettings.deviceIssue ?? "Choose a provider in AI settings."
            append(.init(text: "Message not sent. " + issue, error: true))
            return
        }
        library.begin(resumed?.operation.turn ?? turn, provider: model)
        status = resumed == nil ? "Thinking with \(model.displayName)…" : "Checking the server…"
        task = Task { [program = settings.program, key = settings.key, team = settings.team] in
            defer { if id == generation { finish() } }
            do {
                try Task.checkCancellation()
                if let resumed {
                    do {
                        try resumed.target.checkUnchanged(in: store)
                    } catch {
                        prompt = resumed.message
                        append(
                            .init(
                                text:
                                    "The request changed while I was waiting for a server. Review the original message and send it again.",
                                error: true))
                        return
                    }
                    var target = resumed.target
                    target.address = try turn.destination(allowPath: target.standalone)
                    try await resolve(resumed.operation, target: target, store: store, id: id)
                    return
                }
                let reply = try await answer(
                    turn, model: model, program: program, key: key, team: team)
                try Task.checkCancellation()
                guard id == generation else { return }
                guard session == settings.session else { throw AgentChatError.settingsChanged }
                if attachments.collection != nil || attachments.environment != nil {
                    switch reply {
                    case .application, .edit: throw AgentMessageInput.Failure.conflict
                    default: break
                    }
                }
                switch reply {
                case .outsideScope:
                    append(
                        .init(
                            text:
                                "I can help with APIs, testing and using Rill. What would you like to explore about your request?"
                        ))
                case .answer(let text):
                    if let address = try turn.destination(allowPath: true) {
                        var target = try AgentChatTarget(store)
                        target.address = address
                        lastTarget = target
                    }
                    if turn.guide == nil { history.record(turn, reply: reply) }
                    append(.init(text: text, guide: turn.guide))
                case .application(let call):
                    guard revision == store.syncGeneration, selection == store.selection,
                        drafts == store.editor.drafts
                    else { throw AgentMessageInput.Failure.changed }
                    if call.tool == "createRequest" {
                        try AgentMessageInput.validateMethod(in: turn.instruction, for: nil)
                    }
                    application = try AgentApplication(
                        call, in: store, address: turn.destination(allowPath: true))
                    applicationTurn = turn
                    scrollID = UUID()
                case .edit(let edit):
                    review = try editTarget.review(edit, in: store)
                    history.record(turn, reply: reply)
                    scrollID = UUID()
                case .workspace, .review:
                    guard revision == store.syncGeneration, selection == store.selection,
                        drafts == store.editor.drafts
                    else {
                        throw AgentMessageInput.Failure.changed
                    }
                    status = "Checking the workspace…"
                    try await route(reply, turn: turn, in: store, id: id)
                }
            } catch {
                guard id == generation else { return }
                append(
                    .init(
                        text: Task.isCancelled ? "Stopped." : error.localizedDescription,
                        error: !Task.isCancelled))
                if !Task.isCancelled { prompt = message }
            }
        }
    }

    /// Resolve the provider's structured reference. No user prose is classified here.
    private func route(
        _ reply: AgentReply, turn: AgentConversation, in store: WorkbenchStore, id: UUID
    ) async throws {
        let operation: Operation
        let source: AgentWorkspaceAction.Source
        let name: String
        let group: String?
        let grounded: Bool
        switch reply {
        case .workspace(let action):
            operation = Operation(
                turn: turn, action: action.operation, intent: action.intent, edit: action.edit)
            source = action.source
            grounded = action.hasGroundedName(in: turn.instruction)
            name = action.name
            group = action.collection.isEmpty ? nil : action.collection
        case .review(let intent):
            // Legacy provider responses have no saved-item reference.
            operation = Operation(
                turn: turn, action: intent.kind == .load ? .load : .run, intent: intent)
            source =
                attachments.collection != nil
                ? .attachment
                : turn.includesAddress
                    ? .address : focusedTarget(in: store) == nil ? .current : .previous
            grounded = false
            name = ""
            group = nil
        default: return
        }
        if operation.action == .results && source == .unspecified && !turn.includesAddress {
            showResult(outcomes.last, turn: turn)
            return
        }
        if attachments.collection != nil || attachments.environment != nil {
            guard operation.edit == nil, name.isEmpty, source != .current, source != .request,
                source != .allCollections
            else {
                throw AgentMessageInput.Failure.conflict
            }
            guard attachments.collection != nil else {
                append(.init(text: "I have the environment. Attach its collection to continue."))
                return
            }
            var target = try AgentChatTarget(store, file: true)
            if lastTarget?.file == true { target.address = lastTarget?.address }
            try await resolve(operation, target: target, store: store, id: id)
            return
        }

        var target: AgentChatTarget?
        let open =
            store.selected.map { Item.request($0.id) }
            ?? store.editor.collectionTab(store.selection, in: store.workspace).map {
                Item.collection($0.id)
            }
        let kind: AgentWorkspaceContext.Kind? =
            operation.edit != nil || source == .request
            ? .request : source == .collection ? .collection : nil
        if source == .allCollections {
            target = try AgentChatTarget(store, allCollections: true)
        } else if !name.isEmpty {
            let index = AgentWorkspaceContext(workspace: store.workspace)
            let matches = index.matches(name: name, kind: kind, collection: group)
            // A missing or invented title must never turn a collection into an
            // individual request. Keep uncertainty and the proposed scope visible.
            if !grounded || matches.isEmpty {
                let candidates =
                    group == nil
                    ? index.targets.filter { kind == nil || $0.kind == kind } : []
                offer(candidates, operation: operation, store: store, named: false)
                return
            }
            if matches.count == 1, let item = matches.first, index.isExact(item, name: name) {
                target = try AgentChatTarget(store, item: item)
            } else {
                offer(matches, operation: operation, store: store, named: true)
                return
            }
        } else if turn.addressOnly || source == .address
            || (turn.includesAddress && source == .unspecified)
        {
            target = try AgentChatTarget(store)
        } else if source == .attachment {
            throw AgentMessageInput.Failure.attachment
        } else if source == .previous, let previous = focusedTarget(in: store) {
            target = previous
        } else if let open, (source == .current || source == .request || source == .collection),
            kind == nil || kind == open.kind
        {
            target = try AgentChatTarget(store, item: open)
        } else if source == .collection, let parent = store.selected?.collectionID {
            target = try AgentChatTarget(store, item: .collection(parent))
        }
        guard let target else {
            let index = AgentWorkspaceContext(workspace: store.workspace)
            let items = index.targets.filter { kind == nil || $0.kind == kind }
            if source == .collection, items.count == 1, let only = items.first {
                let sole = try AgentChatTarget(store, item: only)
                try await resolve(operation, target: sole, store: store, id: id)
                return
            }
            offer(items, operation: operation, store: store, named: false)
            return
        }
        try await resolve(operation, target: target, store: store, id: id)
    }

    private func offer(_ matches: [Item], operation: Operation, store: WorkbenchStore, named: Bool)
    {
        guard !matches.isEmpty else {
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
            matches: matches, generation: store.syncGeneration,
            question: question, proposal: operation)
        scrollID = UUID()
    }

    private func showResult(_ outcome: Outcome?, turn: AgentConversation) {
        library.discardPending()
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
        history.record(receipt)
        append(.init(text: outcome.message.text, receipt: receipt))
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
            history.record(turn, reply: .edit(edit))
            scrollID = UUID()
            return
        }
        if operation.action == .results {
            lastTarget = target
            showResult(outcomes.last(where: { $0.identity == target.identity }), turn: turn)
            return
        }
        if operation.action == .explain {
            library.discardPending()
            var insight: String?
            if AgentSettings.shared.provider == .device && !simulated {
                status = "Explaining the selected configuration…"
                insight = try? await turn.explainOnDevice(target.requests) { [weak self] counts in
                    guard let self, id == generation, session == AgentSettings.shared.session,
                        !Task.isCancelled
                    else { return }
                    usage = counts
                }
                try Task.checkCancellation()
                guard id == generation else { return }
                guard session == AgentSettings.shared.session else {
                    throw AgentChatError.settingsChanged
                }
                try target.checkUnchanged(in: store)
            }
            lastTarget = target
            history.record(
                turn, reply: .answer(insight ?? "Explained the selected API configuration locally.")
            )
            append(.init(text: target.explanation(insight: insight)))
            return
        }
        guard let intent = operation.intent else { return }
        if target.standalone || target.original != nil {
            try AgentMessageInput.validateMethod(in: turn.instruction, for: target.original)
        }
        if target.isSaved && store.workspace.selectedEnvironmentID != nil
            && target.environment == nil
        {
            append(.init(text: "Resolve the selected environment in Workbench first.", error: true))
            return
        }
        if let blank = target.requests.first(where: {
            $0.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) {
            library.discardPending()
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
            library.discardPending()
            if target.isCollection {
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
                origin: prepared.origin)
        }
        history.record(turn, reply: .review(intent))
        plan = prepared
        scrollID = UUID()
    }

    private func answer(
        _ turn: AgentConversation, model: AgentPlanner.Provider, program: URL?,
        key: String, team: String
    ) async throws -> AgentReply {
        #if DEBUG
            if RillPreview.capturing && !(RillPreview.checkingDeviceChat && model == .device) {
                guard let fixtureReply else { throw CocoaError(.coderInvalidValue) }
                return try turn.interpret(fixtureReply)
            }
        #endif
        let id = generation
        return try await AgentPlanner.respond(
            to: turn, provider: model, executable: program, bobKey: key, teamID: team,
            useEnvironment: !RillPreview.isRendering
        ) { [weak self] counts in
            guard let self, id == generation, session == AgentSettings.shared.session,
                !Task.isCancelled
            else { return }
            usage = counts
        }
    }

    func applyApplicationAction(_ store: WorkbenchStore) {
        guard let application, let turn = applicationTurn, !busy else { return }
        self.application = nil
        applicationTurn = nil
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
            if application.createsRequest, let selected = store.selected {
                lastTarget = try? AgentChatTarget(store, item: .request(selected.id))
            }
            if !localCreation { history.record(turn, reply: .answer(receipt)) }
            append(.init(text: receipt))
        } catch {
            prompt = previous
            append(.init(text: error.localizedDescription, error: true))
        }
    }

    func declineEdit() {
        review = nil
        append(.init(text: "Kept the request unchanged."))
    }

    func applyEdit(_ store: WorkbenchStore) {
        guard let review, !busy else { return }
        self.review = nil
        do {
            guard session == AgentSettings.shared.session else {
                throw AgentChatError.settingsChanged
            }
            try store.applyAgentEdit(review)
            lastTarget = try? AgentChatTarget(store, item: .request(review.updated.id))
            history.recordAppliedEdit()
            append(
                .init(
                    text: review.requiresWorkbenchSend
                        ? "Updated the request. Send it in Workbench to use the client certificate."
                        : "Updated the request. Nothing was sent to the API."))
        } catch {
            append(.init(text: error.localizedDescription, error: true))
        }
    }

    func approve(_ store: WorkbenchStore) {
        guard let run = plan, let boundTarget = runTarget, !busy else { return }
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
        total = run.total
        status = "Running on \(run.origin)"
        let scope = run.steps.count == 1 ? run.steps[0] : "\(run.steps.count) steps"
        let title = boundTarget.isSaved ? boundTarget.title + " · " : ""
        let summary =
            "\(title)\(run.origin) · \(scope) × \(run.intent.count) · concurrency \(run.intent.concurrency)"
        scrollID = UUID()
        task = Task {
            defer { if id == generation { finish() } }
            do {
                let result = try await run.execute { [self] done, _ in
                    await self.update(done, id: id)
                }
                guard id == generation else { return }
                history.record(result)
                let message = Message(text: summary, receipt: result)
                if session == AgentSettings.shared.session {
                    outcomes =
                        Array(outcomes.suffix(19)) + [
                            Outcome(identity: boundTarget.identity, message: message)
                        ]
                }
                append(message)
            } catch {
                guard id == generation else { return }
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
