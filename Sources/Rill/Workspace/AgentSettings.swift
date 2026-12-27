import Combine
import Foundation
import FoundationModels
import RillCore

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

    private(set) var session = UUID()

    @Published var provider: AgentPlanner.Provider = .device {
        didSet {
            guard oldValue != provider else { return }
            session = UUID()
            preferences?.set(provider.rawValue, forKey: Preference.provider)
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

    private let preferences: UserDefaults?
    let hasEnvironmentKey: Bool
    let hasEnvironmentTeam: Bool

    var bobReady: Bool {
        program != nil
            && (!key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || hasEnvironmentKey)
    }

    private func bobConfigurationChanged() {
        // Inspecting Bob setup while using Apple must not invalidate the conversation.
        guard provider == .bob else { return }
        if bobReady { session = UUID() } else { provider = .device }
    }

    var isConfigured: Bool {
        switch provider {
        case .bob: bobReady
        case .device: Self.deviceIssue == nil
        }
    }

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
            executable = AgentPlanner.detectedBob
        }
        program = executable
        // A key entered in Settings expires on quit. Do not strand chat in setup mode.
        if defaults.string(forKey: Preference.provider) == AgentPlanner.Provider.bob.rawValue,
            executable != nil, hasEnvironmentKey
        {
            provider = .bob
        }
        // Finish initialization after restoring the fields so their observers only
        // write subsequent selections, never discovery or fallback values.
        preferences = defaults
    }
}
