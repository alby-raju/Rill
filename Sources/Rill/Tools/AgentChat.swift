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
    }

    @Published private(set) var attaching = false
    @Published private(set) var attachments = AgentAttachments()
    struct PendingRun {
        let message: String
        let turn: AgentConversation
        let intent: AgentIntent
        let target: AgentEditTarget?
    }
    @Published private var pendingRun: PendingRun?
    // Hide a previous provider's address prompts as soon as the session changes.
    private(set) var pending: PendingRun? {
        get { session == AgentSettings.shared.session ? pendingRun : nil }
        set { pendingRun = newValue }
    }
    private var history = AgentConversation.History()
    private var session: UUID?
    private var runTarget: AgentEditTarget?
    @Published private(set) var review: AgentEditReview?
    #if DEBUG
        // Set only by the isolated screenshot and interaction tests.
        var fixtureReply: String?
    #endif
    @Published private(set) var usage: DeviceTokenUsage?
    @Published private(set) var unsent: String?
    @Published var prompt = ""
    private var last: AgentMessageInput?
    var lastGETOrigin: String? {
        guard session == AgentSettings.shared.session, last?.source == .address else { return nil }
        return last?.target.origin
    }
    @Published private(set) var messages: [Message] = []
    @Published private(set) var plan: AgentRun?
    @Published private(set) var status = ""
    @Published private(set) var completed = 0
    @Published private(set) var total = 0
    @Published private(set) var scrollID = UUID()

    private var attachedNames: [String] {
        [attachments.collection?.name, attachments.environment?.name].compactMap { $0 }
    }

    private var previous = ""
    private var generation = UUID()
    private var task: Task<Void, Never>?
    var busy: Bool { !status.isEmpty }
    var locked: Bool { busy || plan != nil || review != nil || attaching }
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
        last = nil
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

    func submit(_ store: WorkbenchStore) {
        guard !locked, !empty else { return }
        let settings = AgentSettings.shared
        let model = settings.provider
        if session != settings.session {
            clearContext()
            session = settings.session
        }
        #if DEBUG
            let simulated = RillPreview.capturing && !RillPreview.checkingDeviceChat
        #else
            let simulated = false
        #endif
        let message = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let turn: AgentConversation
        do {
            turn = try AgentConversation(
                message: message, history: history, current: store.selected,
                response: store.response, hasCollection: attachments.collection != nil,
                followingURL: last?.source == .address)
        } catch {
            append(.init(text: error.localizedDescription, error: true))
            return
        }
        let resumed = turn.addressOnly ? pending : nil
        let target = AgentEditTarget(store)
        let id = generation
        let selected = store.selected
        let source = attachments
        let environment = store.environment
        let hasEnvironment = store.workspace.selectedEnvironmentID != nil
        let profiles = store.workspace.authProfiles ?? []
        let tlsProfiles = store.workspace.tlsProfiles ?? []
        let definitions = store.workspace.apiDefinitions ?? []

        previous = resumed.map { $0.message + " " + message } ?? message
        prompt = ""
        append(
            .init(text: turn.display, fromUser: true, files: resumed != nil ? [] : attachedNames))
        unsent = nil
        guard settings.isConfigured || simulated else {
            // Keep the user's turn visible, separate from the model's history. Repeating
            // Send should always give feedback even when the provider is unavailable.
            unsent = message
            let issue =
                model == .bob
                ? "Finish IBM Bob setup or select Apple Intelligence in AI settings."
                : AgentSettings.deviceIssue ?? "Choose a provider in AI settings."
            append(.init(text: "Message not sent. " + issue, error: true))
            return
        }
        library.begin(turn, provider: model)
        if resumed == nil { usage = nil }
        status = "Thinking with \(model.displayName)…"
        task = Task {
            [program = settings.program, key = settings.key, team = settings.team] in
            defer { if id == generation { finish() } }
            do {
                try Task.checkCancellation()
                let reply: AgentReply
                if let resumed {
                    // The user supplied the missing URL. No second inference or URL disclosure.
                    try resumed.target?.checkUnchanged(in: store)
                    reply = .review(resumed.intent)
                } else {
                    pending = nil
                    reply = try await answer(
                        turn, model: model, program: program,
                        key: key, team: team)
                }
                try Task.checkCancellation()
                guard id == generation else { return }
                guard session == settings.session else {
                    throw AgentChatError.settingsChanged
                }
                switch reply {
                case .outsideScope:
                    append(
                        .init(
                            text:
                                "I can help with APIs, testing and using Rill. What would you like to explore about your request?"
                        ))
                case .answer(let text):
                    // A question about a pasted URL may be followed by "try it". Never carry
                    // an older destination forward after a different URL was mentioned.
                    if turn.includesAddress {
                        let mentioned = try? AgentMessageInput(
                            message: message, hasCollection: source.collection != nil,
                            current: selected, environment: environment)
                        last = mentioned?.source == .address ? mentioned : nil
                    }
                    history.record(turn, reply: reply)
                    append(.init(text: text))
                case .edit(let edit):
                    review = try target.review(edit, in: store)
                    history.record(turn, reply: reply)
                    scrollID = UUID()
                case .review(let intent):
                    status = "Checking requests locally…"
                    guard source.environment == nil || source.collection != nil else {
                        append(
                            .init(
                                text: "I have the environment. Attach its collection to continue."))
                        return
                    }
                    let parsed: AgentMessageInput
                    do {
                        parsed = try AgentMessageInput(
                            message: message, hasCollection: source.collection != nil,
                            current: selected, environment: environment, pending: resumed?.message,
                            last: last)
                    } catch AgentTarget.Failure.missing {
                        pending = PendingRun(
                            message: message, turn: turn, intent: intent,
                            target: selected != nil && source.collection == nil ? target : nil)
                        append(
                            .init(
                                text: source.collection != nil
                                    ? "Which server should I use? Paste its address, including https:// and the port if needed."
                                    : "Where should I send the request? Paste the full URL, including https://."
                            ))
                        return
                    }
                    let input: AgentSource
                    switch parsed.source {
                    case .current:
                        try target.checkUnchanged(in: store)
                        guard let draft = selected else { throw AgentMessageInput.Failure.current }
                        guard !hasEnvironment || environment != nil else {
                            append(
                                .init(
                                    text: "Resolve the selected environment in Workbench first.",
                                    error: true))
                            return
                        }
                        input = .request(
                            draft, environment: environment, profiles: profiles,
                            tlsProfiles: tlsProfiles, definitions: definitions)
                    case .address:
                        var request = RequestDraft()
                        request.name = "URL"
                        request.url = parsed.target.address
                        input = .request(request, environment: nil)
                    case .file:
                        guard let file = source.collection else {
                            throw AgentMessageInput.Failure.attachment
                        }
                        input = .json(file.data, environment: source.environment?.data)
                    }
                    let prepared = try await AgentRun.prepare(
                        source: input, origin: parsed.target.origin, intent: intent)
                    try Task.checkCancellation()
                    guard id == generation else { return }
                    guard session == settings.session else { throw AgentChatError.settingsChanged }
                    pending = nil
                    last = parsed
                    runTarget = parsed.source == .current ? target : nil
                    history.record(resumed?.turn ?? turn, reply: reply)
                    plan = prepared
                    scrollID = UUID()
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

    func declineEdit() {
        review = nil
        append(.init(text: "Kept the request unchanged."))
    }

    func applyEdit(_ store: WorkbenchStore) {
        guard let review, !busy else { return }
        self.review = nil
        do {
            try store.applyAgentEdit(review)
            last = nil
            history.recordAppliedEdit()
            append(.init(text: "Updated the request. Nothing was sent to the API."))
        } catch {
            append(.init(text: error.localizedDescription, error: true))
        }
    }

    func approve(_ store: WorkbenchStore) {
        guard let run = plan, !busy else { return }
        plan = nil
        let boundTarget = runTarget
        runTarget = nil
        do {
            try boundTarget?.checkUnchanged(in: store)
        } catch {
            append(.init(text: error.localizedDescription, error: true))
            return
        }
        let id = generation
        total = run.total
        status = "Running on \(run.origin)"
        let scope = run.steps.count == 1 ? run.steps[0] : "\(run.steps.count) steps"
        let summary =
            "\(run.origin) · \(scope) × \(run.intent.count) · concurrency \(run.intent.concurrency)"
        scrollID = UUID()
        task = Task {
            defer { if id == generation { finish() } }
            do {
                let result = try await run.execute { [self] done, _ in
                    await self.update(done, id: id)
                }
                guard id == generation else { return }
                history.record(result)
                append(.init(text: summary, receipt: result))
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
