import Foundation
import RillCore

public enum ProposalFailure: String, LocalizedError, Equatable {
    case response, limit, prompt, disabled, timeout, busy, disclosure, unavailable
    case authentication, rateLimited, transport, modelUnavailable
    case permissionDenied, projectSetup, dailyQuota, invalidRequest, serviceUnavailable, serverError
    case providerSetup, unsafeConfiguration, localContext, unchangedMethod, refused, mockPort
    public var errorDescription: String? {
        switch self {
        case .refused:
            "The provider declined this turn. No action was taken. You can continue with local tools."
        case .providerSetup:
            "Check the selected provider’s installation and settings in AI agents."
        case .unsafeConfiguration:
            "The provider has global hooks or unreadable settings. Review its configuration before trying again."
        case .localContext:
            "Check the selected workspace, current item and proposed change."
        case .unchangedMethod:
            "The selected request already uses that method. Nothing was changed or sent."
        case .mockPort:
            "I couldn’t verify the mock port. Give one whole port number from 1 to 65535, or 0 for a free port."
        case .authentication:
            "The provider denied access. Check your API key and account permissions."
        case .permissionDenied:
            "Access denied (HTTP 403). Check the key’s permissions and project restrictions."
        case .projectSetup:
            "Check the project’s eligibility and billing settings with the provider."
        case .dailyQuota:
            "The project reached its daily quota (HTTP 429). Wait for it to reset."
        case .invalidRequest:
            "The provider rejected the request format (HTTP 400). Check the app version."
        case .serviceUnavailable:
            "The provider is temporarily unavailable (HTTP 503). Wait a moment and try again."
        case .serverError:
            "The provider returned a server error. Try again later."
        case .rateLimited:
            "The provider reached a quota or rate limit. Check your plan before trying again."
        case .transport: "The connection failed. Check network access to the selected provider."
        case .modelUnavailable:
            "This model is unavailable. Check access with your provider or choose another provider in AI agents."
        case .response: "The proposal was incomplete or couldn’t be verified. No action was taken."
        case .limit:
            "This exceeds a tool or lookup limit. Try a smaller task. Load tests allow \(AgentCapabilityCatalog.reviewedCount.lowerBound)–\(AgentCapabilityCatalog.reviewedCount.upperBound) samples and up to \(AgentCapabilityCatalog.reviewedConcurrency.upperBound) at once."
        case .prompt: "This turn exceeds the model’s context. Try a shorter question."
        case .disabled:
            "Conversation is unavailable for this configuration. Use Help or the workbench controls."
        case .timeout: "The model took too long. Your draft and local results are still here."
        case .busy: "Another model request is still finishing."
        case .disclosure: "This turn needs permission for external processing."
        case .unavailable:
            "The selected provider could not answer. No other provider was contacted."
        }
    }
}

public struct ModelProfile: Sendable, Equatable {
    public enum Locality: Sendable { case onDevice, external }
    public enum Feature: String, Hashable, Sendable, CaseIterable {
        case conversation, help, evidence, navigation, edit, traffic
    }
    public let id: String
    public let schema: Int
    public let locales: Set<String>
    public let inputBytes: Int
    public let locality: Locality
    public let supportsCancellation: Bool
    public let features: Set<Feature>
    /// A single deadline covers the entire turn, including any lookup continuations.
    package let turnTimeoutSeconds: Int

    public init(
        id: String, schema: Int, locales: Set<String>, inputBytes: Int,
        locality: Locality, supportsCancellation: Bool, features: Set<Feature>,
        turnTimeoutSeconds: Int = 8
    ) {
        self.id = id
        self.schema = schema
        self.locales = locales
        self.inputBytes = inputBytes
        self.locality = locality
        self.supportsCancellation = supportsCancellation
        self.features = features
        self.turnTimeoutSeconds = min(30, max(1, turnTimeoutSeconds))
    }
}

private extension AgentCapability.Effect {
    var feature: ModelProfile.Feature {
        switch self {
        case .inspect: .evidence
        case .navigate: .navigation
        case .change: .edit
        }
    }
}

/// Only this projection is available to an adapter. No workspace, tools or callback to dispatch.
public struct ModelInput: Sendable {
    package struct Mention: Hashable, Sendable {
        package let kind: AgentWorkspaceContext.Kind
        package let name: String

        package init(kind: AgentWorkspaceContext.Kind, name: String) {
            self.kind = kind
            self.name = name
        }

        package func label(parent: String = "") -> String {
            // Distinguish a qualified title before the model can finish
            // generating the unqualified choice.
            if !parent.isEmpty {
                return "request in collection «" + parent + "» named «" + name + "»"
            }
            return kind.rawValue + " named «" + name + "»"
        }

        /// Budget for the longest menu, including every possible qualification.
        static func inputBytes(_ mentions: [Self]) -> Int {
            var bytes = 0
            for item in mentions {
                bytes += item.label().utf8.count + 1
                if item.kind == .request {
                    for group in mentions where group.kind == .collection && group.name != item.name
                    {
                        bytes += item.label(parent: group.name).utf8.count + 1
                    }
                }
            }
            return bytes
        }
    }

    public let data: String
    public let catalog: String
    public let details: String
    public let schema: Int
    /// Static host descriptors for constrained generation. Filtered exactly like the wire catalog.
    public let features: Set<ModelProfile.Feature>
    public let tools: [AgentCapability]
    public let topics: [String]
    package let activeItem: AgentWorkspaceContext.Kind?
    package let orientation: String
    package let runContext: String
    public let observations: [ToolObservation]
    package let canReviseRun: Bool
    package let pendingConfirmation: String?
    public let canWithdraw: Bool
    public let canResume: Bool
    public let hasEvidence: Bool
    package let latestReceiptHandle: String?
    public let hasPrevious: Bool
    package let previousItem: AgentWorkspaceContext.Kind?
    package let hasAttachment: Bool
    package let hasAddress: Bool
    package let mentions: [Mention]
    package let mockMention: String?
    private let diagnostics: TurnDiagnostics?

    /// Some adapters separate intent and arguments into two constrained generations.
    package func recordAdditionalCall(inputBytes: Int) {
        diagnostics?.sending(bytes: inputBytes)
    }

    package init(
        data: String, catalog: String, details: String, schema: Int,
        tools: [AgentCapability] = [], topics: [String] = [],
        features: Set<ModelProfile.Feature> = [], orientation: String = "", runContext: String = "",
        activeItem: AgentWorkspaceContext.Kind? = nil, diagnostics: TurnDiagnostics? = nil,
        observations: [ToolObservation] = [], canWithdraw: Bool = false,
        canResume: Bool = false, hasEvidence: Bool = false, hasPrevious: Bool = false,
        previousItem: AgentWorkspaceContext.Kind? = nil, hasAttachment: Bool = false,
        hasAddress: Bool = false, mentions: [Mention] = [], canReviseRun: Bool = false,
        pendingConfirmation: String? = nil, latestReceiptHandle: String? = nil,
        mockMention: String? = nil
    ) {
        self.data = data
        self.catalog = catalog
        self.details = details
        self.activeItem = activeItem
        self.observations = observations
        self.pendingConfirmation = pendingConfirmation
        self.canWithdraw = canWithdraw
        self.canResume = canResume
        self.hasEvidence = hasEvidence
        self.latestReceiptHandle = hasEvidence ? latestReceiptHandle : nil
        self.hasPrevious = hasPrevious
        self.previousItem = previousItem
        self.hasAttachment = hasAttachment
        self.hasAddress = hasAddress
        self.mentions = mentions
        self.mockMention = mockMention
        self.canReviseRun = canReviseRun
        self.orientation = orientation
        self.runContext = runContext
        self.schema = schema
        self.features = features
        self.tools = tools
        self.topics = topics
        self.diagnostics = diagnostics
    }
}

public enum ModelOutput: Sendable {
    case complete(String), refused, incomplete
}

public protocol TaskProvider: Sendable {
    var profile: ModelProfile { get }
    func infer(_ input: ModelInput) async throws -> ModelOutput
}

/// Permission is scoped to a single logical turn and the selected adapter. Neither a
/// stored preference nor a previous turn satisfies this condition.
public actor DisclosureGrant {
    private let turn: UUID
    private let provider: String
    private var available = true
    let includeHistory: Bool
    public init(turn: UUID, provider: String, includeHistory: Bool = false) {
        self.includeHistory = includeHistory
        self.turn = turn
        self.provider = provider
    }
    func consume(_ turn: UUID, _ provider: String) throws {
        guard available, self.turn == turn, self.provider == provider else {
            throw ProposalFailure.disclosure
        }
        available = false
    }
}

public struct ProviderSelection: Sendable {
    let provider: any TaskProvider
    let profile: ModelProfile
    let enabled: Set<ModelProfile.Feature>

    /// The host supplies its own qualification decisions, independently of provider claims.
    public init(provider: any TaskProvider, locale: String, enabled: Set<ModelProfile.Feature>)
        throws
    {
        let profile = provider.profile
        guard !profile.id.isEmpty, profile.schema == 1, profile.locales.contains(locale),
            profile.supportsCancellation, profile.inputBytes >= 1024,
            enabled.contains(.conversation), enabled.isSubset(of: profile.features)
        else { throw ProposalFailure.disabled }
        self.provider = provider
        self.profile = profile
        self.enabled = enabled
    }
}

public actor TaskAgent {
    public static let shared = TaskAgent()
    private var running = false
    public init() {}

    public func respond(
        to turn: AgentConversation, using selection: ProviderSelection,
        grant: DisclosureGrant? = nil, deadline: Duration? = nil,
        topics: [String] = [], diagnostics: TurnDiagnostics? = nil,
        offer: AgentToolCall? = nil, read: ToolReader? = nil
    ) async throws -> AgentReply {
        try Task.checkCancellation()
        guard !running else { throw ProposalFailure.busy }
        running = true
        let budget = Duration.seconds(selection.profile.turnTimeoutSeconds)
        let end = ContinuousClock.now.advanced(by: min(budget, deadline ?? budget))
        // Race against a monotonic deadline even if an SDK ignores cancellation.
        // Keep the slot occupied until the original worker actually exits.
        let (stream, continuation) = AsyncStream<Result<AgentReply, ProposalFailure>>.makeStream(
            bufferingPolicy: .bufferingOldest(1))
        let worker = Task {
            defer { running = false }
            do {
                let reply = try await Self.interpret(
                    turn, selection, grant, topics, end, diagnostics, offer, read)
                continuation.yield(.success(reply))
            } catch let failure as ProposalFailure {
                continuation.yield(.failure(failure))
            } catch {
                continuation.yield(.failure(.unavailable))
            }
        }
        let timer = Task {
            try await Task.sleep(until: end, clock: .continuous)
            continuation.yield(.failure(.timeout))
        }
        defer {
            continuation.finish()
            timer.cancel()
            worker.cancel()
        }
        for await result in stream {
            try Task.checkCancellation()
            guard ContinuousClock.now < end else { throw ProposalFailure.timeout }
            return try result.get()
        }
        throw CancellationError()
    }

    private static func interpret(
        _ turn: AgentConversation, _ selection: ProviderSelection,
        _ grant: DisclosureGrant?, _ topics: [String], _ end: ContinuousClock.Instant,
        _ diagnostics: TurnDiagnostics?, _ offer: AgentToolCall?, _ read: ToolReader?
    ) async throws -> AgentReply {
        diagnostics?.enter(.context)
        let profile = selection.profile
        let enabled = selection.enabled
        let external = profile.locality == .external
        guard turn.guide == nil || enabled.contains(.help) else { throw ProposalFailure.disabled }
        if external {
            guard let grant else { throw ProposalFailure.disclosure }
            try await grant.consume(turn.id, profile.id)
        }
        let tools = turn.capabilities.filter {
            enabled.contains($0.effect.feature) && !turn.hasAttachment
        }
        let availableTopics = enabled.contains(.help) ? topics : []
        let budget = min(profile.inputBytes, 16384)
        let catalog = AgentCapability.advertise(
            tools, features: enabled, topics: availableTopics,
            compact: budget <= 8192)
        // Earlier replies can include receipt summaries. Restrict those at the same
        // boundary as current evidence. A read-only Help turn has no workspace context.
        let evidence = enabled.contains(.evidence)
        // Accepting a frozen action cannot account for a supplied setting or
        // quantity. Let the model propose a fresh action with those arguments.
        let availableOffer =
            evidence && !turn.includesAddress && !turn.task.canWithdraw
                && offer?.canOffer(in: tools) == true
                && AgentWorkspaceAction.methodLiterals(in: turn.literals).isEmpty
                && !turn.literals.utf8.contains(where: { (48...57).contains($0) }) ? offer : nil
        // Validate scope locally for every adapter. Only on-device inference
        // with workspace access may see bounded title hints.
        let localMentions = turn.mentions
        let mentions = evidence && !external ? localMentions : []
        let mentionBytes = ModelInput.Mention.inputBytes(mentions)
        let mockMention =
            evidence && !external && tools.contains(where: { $0.id == "setMockPort" })
            ? turn.mockMention : nil
        let data = try turn.input(
            limit: max(512, min(3200, budget - catalog.utf8.count - 512)),
            includeHistory: evidence && (!external || grant?.includeHistory == true),
            includeEvidence: evidence || turn.guide != nil, includeEdits: enabled.contains(.edit),
            offeredTool: availableOffer?.tool)
        var details = ""
        var observations = [ToolObservation]()
        var reads = [AgentToolCall]()
        var pages = Set<String>()
        let canWithdraw = evidence && turn.task.canWithdraw
        let pendingConfirmation: String?
        if canWithdraw, case .application(let tool, _) = turn.task.review,
            tool.confirmationPurpose != nil, tools.contains(tool)
        {
            pendingConfirmation = tool.id
        } else {
            pendingConfirmation = nil
        }
        if enabled.contains(.help), let topic = turn.task.topic, topics.contains(topic),
            let guide = HelpGuide.bundled.section(topic)
        {
            let reference = guide.answer.replacingOccurrences(of: "@", with: "\\u0040")
            let available = min(profile.inputBytes, 16384) - data.utf8.count - catalog.utf8.count
            if reference.utf8.count + 512 <= available {
                details = "Earlier published Help topic (reference only):\n" + reference
            }
        }
        for round in 0...2 {
            try Task.checkCancellation()
            guard ContinuousClock.now < end else { throw ProposalFailure.timeout }
            let continuing = !observations.isEmpty
            let offered = continuing ? tools.filter { $0.effect == .inspect } : tools
            let features = continuing ? enabled.intersection([.conversation, .evidence]) : enabled
            let advertised =
                continuing
                ? AgentCapability.advertise(offered, features: features, topics: [], compact: false)
                : catalog
            let used = data.utf8.count + advertised.utf8.count + details.utf8.count
            guard used <= budget
            else { throw ProposalFailure.prompt }
            let request = ModelInput(
                data: data, catalog: advertised, details: details, schema: 1, tools: offered,
                topics: continuing ? [] : availableTopics, features: features,
                orientation: evidence ? turn.task.orientation : "",
                runContext: evidence && features.contains(.traffic) ? turn.task.runContext : "",
                activeItem: evidence ? turn.activeItem : nil, diagnostics: diagnostics,
                observations: observations, canWithdraw: !continuing && canWithdraw,
                canResume: features.contains(.traffic) && turn.includesAddress
                    && turn.task.missing == "server",
                hasEvidence: evidence && !turn.task.receipts.isEmpty,
                hasPrevious: evidence
                    && (continuing ? observations.last?.subject != nil : turn.task.hasPrevious),
                previousItem: evidence
                    ? (continuing ? observations.last?.subject : turn.task.discussedKind) : nil,
                hasAttachment: evidence && turn.hasAttachment,
                hasAddress: features.contains(.traffic) && turn.includesAddress,
                mentions: mentionBytes <= budget - used ? mentions : [],
                canReviseRun: evidence && turn.task.canReviseRun && features.contains(.traffic),
                pendingConfirmation: continuing ? nil : pendingConfirmation,
                latestReceiptHandle: evidence ? turn.task.latestReceiptHandle : nil,
                mockMention: !continuing
                    && (mockMention?.utf8.count ?? 0) <= budget - used - mentionBytes
                    ? mockMention : nil)
            diagnostics?.sending(request)
            let raw: String
            switch try await selection.provider.infer(request) {
            case .complete(let response): raw = response
            case .refused: throw ProposalFailure.refused
            case .incomplete: throw ProposalFailure.response
            }
            try Task.checkCancellation()
            diagnostics?.enter(.validation)
            let reply = try turn.interpret(raw, accepting: continuing ? nil : availableOffer)
            if case .observed = reply {
                guard !observations.isEmpty else { throw ProposalFailure.response }
                return .observed
            }
            if case .withdraw = reply, !canWithdraw { throw ProposalFailure.response }
            if case .reviewPending = reply, !canWithdraw { throw ProposalFailure.response }
            if case .details(let section, let page) = reply {
                guard !continuing else { return .observed }
                guard round < 2, pages.insert("\(section)/\(page)").inserted else {
                    throw ProposalFailure.limit
                }
                switch section {
                case "actions" where !tools.isEmpty:
                    let items = tools.dropFirst(page * 12).prefix(12)
                    guard !items.isEmpty else { throw ProposalFailure.response }
                    details += "\n" + AgentCapability.catalog(Array(items))
                case "receipts" where enabled.contains(.evidence):
                    details += "\n" + (try turn.task.page(page))
                case "help" where enabled.contains(.help):
                    let entries = topics.dropFirst(page * 12).prefix(12)
                    guard !entries.isEmpty else { throw ProposalFailure.response }
                    details += "\n" + entries.joined(separator: "\n")
                default: throw ProposalFailure.disabled
                }
                continue
            }
            if case .application(let call) = reply, let read,
                offered.contains(where: { $0.id == call.tool && $0.effect == .inspect })
            {
                if turn.conflictsWithImplicitSubject(reply, mentions: localMentions)
                    || reply.needsSubjectClarification(mentions: localMentions, tools: offered)
                {
                    if continuing { return .observed }
                    diagnostics?.selected(.clarifySubject, tools: offered)
                    return .clarifySubject
                }
                guard !reads.contains(call), round < 2 else {
                    if !observations.isEmpty { return .observed }
                    throw ProposalFailure.limit
                }
                guard !turn.hasAttachment else { throw ProposalFailure.disabled }
                try Task.checkCancellation()
                guard ContinuousClock.now < end else { throw ProposalFailure.timeout }
                diagnostics?.reading()
                let result = try await read(call)
                try Task.checkCancellation()
                guard result.tool == call.tool, result.count.map({ $0 >= 0 }) ?? true else {
                    throw ProposalFailure.response
                }
                reads.append(call)
                observations.append(result)
                if result.needsClarification || reads.count == 2 { return .observed }
                details += try result.feedback()
                continue
            }
            // A tool result is authoritative. Never replace a local result with generated
            // inventory, or let an inspection silently turn into a send or mutation.
            if !observations.isEmpty { return .observed }
            let steps: [AgentReply]
            if case .plan(let plan) = reply { steps = plan } else { steps = [reply] }
            for step in steps {
                try validate(step, enabled: enabled, tools: tools, topics: topics)
            }
            // Replacing a pending change with a run would test the unchanged
            // request, or even a different tab if the draft does not yet exist.
            // Preserve the review. Never queue that test for automatic execution.
            if turn.task.review?.affectsExecution == true,
                steps.contains(where: {
                    if case .workspace(let action) = $0 { return action.intent != nil }
                    return false
                })
            {
                guard canWithdraw else { throw ProposalFailure.disabled }
                diagnostics?.selected(.reviewPending, tools: tools)
                return .reviewPending
            }
            try turn.validateRunQuantities(steps)
            if let first = steps.first { try validateMethod(first, in: turn) }
            if turn.conflictsWithImplicitSubject(reply, mentions: localMentions)
                || reply.needsSubjectClarification(
                    mentions: localMentions, tools: tools,
                    discussedAllCollections: turn.task.discussedAllCollections)
            {
                diagnostics?.selected(.clarifySubject, tools: tools)
                return .clarifySubject
            }
            diagnostics?.selected(reply, tools: tools)
            return reply
        }
        throw ProposalFailure.limit
    }

    // A provider may ignore the offered method choices. Reject a redundant edit
    // before it can replace a pending review. Never reinterpret an edit as a send.
    // Other targets and later steps need their own draft at local resolution time.
    private static func validateMethod(_ reply: AgentReply, in turn: AgentConversation) throws {
        guard let method = turn.activeMethod else { return }
        let edit: AgentDraftEdit?
        switch reply {
        case .edit(let change): edit = change
        case .workspace(let action) where action.source == .current: edit = action.edit
        default: return
        }
        if edit?.change == .method(method) { throw ProposalFailure.unchangedMethod }
    }

    /// Apply the same negotiated capability policy to individual and queued proposals.
    private static func validate(
        _ reply: AgentReply, enabled: Set<ModelProfile.Feature>,
        tools: [AgentCapability], topics: [String]
    ) throws {
        let required: ModelProfile.Feature
        switch reply {
        case .observed, .plan, .details, .clarifySubject: throw ProposalFailure.response
        case .help(let topic):
            guard topics.contains(topic) else { throw ProposalFailure.response }
            required = .help
        case .application(let call), .offer(let call):
            guard let tool = tools.first(where: { $0.id == call.tool }) else {
                throw ProposalFailure.disabled
            }
            required = tool.effect.feature
        case .workspace(let action):
            switch action.operation {
            case .run, .load: required = .traffic
            case .explain, .results: required = .evidence
            case .edit: required = .edit
            }
        case .resume, .review: required = .traffic
        case .edit: required = .edit
        case .evidence: required = .evidence
        case .answer, .outsideScope, .withdraw, .reviewPending, .unverifiedAnswer:
            required = .conversation
        }
        guard enabled.contains(required) else { throw ProposalFailure.disabled }
    }
}
