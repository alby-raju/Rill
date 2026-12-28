import Combine
import Foundation
import FoundationModels
import RillCore
import RillIntelligence
import RillProviders

extension AgentPlanner.Provider {
    var displayName: String { rawValue }
}

/// Shared by Settings and Ask Rill. Only nonsecret choices survive a relaunch.
@MainActor
final class AgentSettings: ObservableObject {
    static let shared = AgentSettings()

    private enum Preference {
        // Older versions also wrote their automatic default to "agent.provider". Only a
        // deliberate selection in this version can opt a workspace into IBM processing.
        static let provider = "agent.selectedProvider"
        static let program = "agent.bob.executable"
        static let team = "agent.bob.team"
    }

    @Published private(set) var session = UUID() {
        didSet {
            // Settings outlive individual views. Revoke even when a panel is hidden.
            for store in WorkspaceWindows.allStores { store.agentChat.invalidateAuthority() }
        }
    }

    // Production eligibility stays independent of the explicit development preview.
    // Never restore an activation or permission from previous application launches.
    @Published private(set) var evaluationEnabled = false
    @Published var includeExternalHistory = false {
        didSet { if oldValue != includeExternalHistory { session = UUID() } }
    }
    @Published private var configurations = [String: ChatAPIConfiguration]()
    private var apiEnvironment = [String: String]()

    var allowsEvaluation: Bool { RillVersion.developmentSequence != nil }

    func enableEvaluation() {
        guard allowsEvaluation, configuredAdapter, !evaluationEnabled else { return }
        evaluationEnabled = true
        session = UUID()
    }

    func disableEvaluation() {
        evaluationEnabled = false
        if includeExternalHistory { includeExternalHistory = false } else { session = UUID() }
    }

    func configuration(for api: ChatAPI) -> ChatAPIConfiguration {
        configurations[api.identity.id] ?? .init()
    }

    func update(_ configuration: ChatAPIConfiguration, for api: ChatAPI) {
        guard configuration != self.configuration(for: api) else { return }
        configurations[api.identity.id] = configuration
        if provider == api.identity { disableEvaluation() }
    }

    func usesEnvironmentKey(for api: ChatAPI) -> Bool {
        configuration(for: api).key.isEmpty && apiEnvironment[api.keyVariable] != nil
    }

    func ready(_ api: ChatAPI) -> Bool {
        let config = configuration(for: api)
        return api.acceptsKey(config.resolvedKey(for: api, environment: apiEnvironment))
            && api.acceptsModel(config.modelID(for: api))
    }

    private func registration(for api: ChatAPI) -> Registration {
        Registration(
            identity: api.identity, enabled: [],
            isReady: { [weak self] in
                self?.ready(api) == true
            }
        ) { [weak self] _ in
            guard let self, ready(api) else { throw ProposalFailure.unavailable }
            let config = configuration(for: api)
            let key = config.resolvedKey(for: api, environment: apiEnvironment)
            let model = config.modelID(for: api)
            #if DEBUG
                if RillPreview.checkingProviderChat {
                    switch api.identity.id {
                    case OpenAIModel.providerID:
                        return OpenAIModel(
                            key: key, model: model, interceptor: ProviderPreviewProtocol.self)
                    case GeminiModel.providerID:
                        return GeminiModel(
                            key: key, model: model, interceptor: ProviderPreviewProtocol.self)
                    default: throw ProposalFailure.disabled
                    }
                }
            #endif
            guard !RillPreview.isRendering, !InstallationCheck.enabled else {
                throw ProposalFailure.disabled
            }
            return api.make(key, model)
        }
    }

    @Published var provider: AgentPlanner.Provider = .device {
        didSet {
            guard oldValue != provider else { return }
            disableEvaluation()
            preferences?.set(provider.id, forKey: Preference.provider)
        }
    }
    @Published var program: URL? = nil {
        didSet {
            bobConfigurationChanged()
            preferences?.set(program?.path ?? "", forKey: Preference.program)
        }
    }
    @Published var team = "" {
        didSet {
            bobConfigurationChanged()
            preferences?.set(team, forKey: Preference.team)
        }
    }

    // Never put a provider key in preferences, the workspace or an editor checkpoint.
    @Published var key = "" { didSet { bobConfigurationChanged() } }

    private var preferences: UserDefaults?
    let hasEnvironmentKey: Bool
    let hasEnvironmentTeam: Bool

    var bobReady: Bool {
        program != nil
            && (!key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasEnvironmentKey)
    }

    private func bobConfigurationChanged() {
        // Inspecting Bob setup while using Apple must not invalidate the conversation.
        guard provider == .bob else { return }
        disableEvaluation()
    }

    /// Registration is a host decision. No adapter can grant its own permissions,
    /// change its declared audience or cause a fallback to another endpoint.
    struct Registration {
        let identity: AgentPlanner.Provider
        let enabled: Set<ModelProfile.Feature>
        let isReady: @MainActor () -> Bool
        let make: @MainActor (DeviceTokenUsage.Observer?) throws -> any TaskProvider
    }

    private(set) lazy var registrations: [Registration] = {
        return [
            Registration(
                identity: .device, enabled: [], isReady: { Self.deviceIssue == nil }
            ) {
                AgentDeviceModel(usage: $0)
            },
            Registration(
                identity: .bob, enabled: [], isReady: { [weak self] in self?.bobReady == true }
            ) { [weak self] _ in
                guard let self, bobReady else { throw ProposalFailure.unavailable }
                #if DEBUG
                    if RillPreview.checkingProviderChat, let program {
                        return BobModel(
                            executable: program, key: key, team: team,
                            home: program.deletingLastPathComponent())
                    }
                #endif
                guard !RillPreview.isRendering, !InstallationCheck.enabled else {
                    throw ProposalFailure.disabled
                }
                return BobModel(executable: program, key: key, team: team, useEnvironment: true)
            },
        ] + ChatAPI.supported.map { registration(for: $0) }
    }()

    private var selected: Registration? {
        let matches = registrations.filter { $0.identity.id == provider.id }
        guard matches.count == 1, matches.first?.identity == provider else { return nil }
        return matches.first
    }

    var enabledFeatures: Set<ModelProfile.Feature> {
        guard let selected else { return [] }
        if allowsEvaluation && evaluationEnabled { return Set(ModelProfile.Feature.allCases) }
        return selected.enabled
    }

    func adapter(usage: DeviceTokenUsage.Observer?) throws -> any TaskProvider {
        guard let selected, isConfigured else { throw ProposalFailure.disabled }
        let adapter = try selected.make(usage)
        guard adapter.profile.id == provider.id,
            (adapter.profile.locality == .external) == provider.external
        else { throw ProposalFailure.disabled }
        return adapter
    }

    var isConfigured: Bool {
        enabledFeatures.contains(.conversation) && configuredAdapter
    }

    var language: String {
        RillPreview.isRendering ? "en" : Locale.current.language.languageCode?.identifier ?? ""
    }

    func ready(_ identity: AgentPlanner.Provider) -> Bool {
        language == "en" && registrations.first { $0.identity == identity }?.isReady() == true
    }

    var configuredAdapter: Bool { selected != nil && ready(provider) }

    static var deviceCapacity: Int? {
        #if compiler(>=6.3)
            if #available(macOS 26.0, *), deviceIssue == nil {
                let size = SystemLanguageModel.default.contextSize
                return size > 0 ? size : nil
            }
        #endif
        return nil
    }

    static var deviceIssue: String? {
        guard #available(macOS 26.0, *) else {
            return "The on-device model requires macOS 26 or later."
        }
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: return "This Mac doesn’t support Apple Intelligence."
            case .appleIntelligenceNotEnabled:
                return "Turn on Apple Intelligence in System Settings → Apple Intelligence & Siri."
            case .modelNotReady:
                return
                    "The model is still getting ready. Allow the download to finish, then try again."
            @unknown default: return "The on-device model is currently unavailable."
            }
        }
    }

    private init() {
        // Never discover a local installation or credentials in the synthetic workspace.
        guard !RillPreview.isRendering, !InstallationCheck.enabled else {
            preferences = nil
            hasEnvironmentKey = false
            hasEnvironmentTeam = false
            return
        }
        let environment = ProcessInfo.processInfo.environment
        for api in ChatAPI.supported {
            if let value = environment[api.keyVariable], api.acceptsKey(value) {
                apiEnvironment[api.keyVariable] = value
            }
        }
        hasEnvironmentKey = !(environment["BOB_API_KEY"] ?? "").isEmpty
        hasEnvironmentTeam = !(environment["BOB_TEAM_ID"] ?? "").isEmpty
        let defaults = RillPreview.preferences
        team = defaults.string(forKey: Preference.team) ?? ""
        let executable: URL?
        if let path = defaults.string(forKey: Preference.program) {
            // An empty path is an explicit Clear. Never discover another executable for a saved key.
            let file = URL(fileURLWithPath: path)
            executable = path.hasPrefix("/") && AgentPlanner.isBobExecutable(file) ? file : nil
        } else {
            executable = nil
        }
        program = executable
        // Preserve the explicit choice even if a credential expired or the adapter was
        // removed. An unavailable configuration must never route to a different model.
        if let saved = defaults.string(forKey: Preference.provider) {
            preferences = nil
            provider =
                registrations.first { $0.identity.id == saved || $0.identity.rawValue == saved }?
                .identity
                ?? .init(id: saved, name: "Unavailable provider", external: true)
        }
        // Finish initialization after restoring the fields so their observers only
        // write subsequent selections, never discovery or fallback values.
        preferences = defaults
    }
}
