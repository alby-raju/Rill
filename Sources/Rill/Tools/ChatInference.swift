import RillCore
import RillIntelligence

/// Freeze the provider, enabled features and disclosure for one approved turn.
/// This boundary receives no store, raw attachments, or credential resolver.
@MainActor struct ChatInference {
    private let turn: AgentConversation
    private let selection: ProviderSelection
    private let grant: DisclosureGrant?

    init(
        turn: AgentConversation, provider: any TaskProvider, settings: AgentSettings,
        approved: Bool, simulated: Bool
    ) throws {
        self.turn = turn
        selection = try ProviderSelection(
            provider: provider,
            locale: settings.language,
            enabled: simulated ? Set(ModelProfile.Feature.allCases) : settings.enabledFeatures)
        if provider.profile.locality == .external {
            guard approved, !simulated else { throw ProposalFailure.disclosure }
            grant = DisclosureGrant(
                turn: turn.id, provider: provider.profile.id,
                includeHistory: settings.includeExternalHistory)
        } else {
            grant = nil
        }
    }

    func respond(
        using agent: TaskAgent, diagnostics: TurnDiagnostics, offer: AgentToolCall?,
        read: @escaping ToolReader
    ) async throws -> AgentReply {
        try await agent.respond(
            to: turn, using: selection, grant: grant,
            topics: HelpGuide.bundled.sections.map(\.id), diagnostics: diagnostics,
            offer: offer, read: read)
    }
}
