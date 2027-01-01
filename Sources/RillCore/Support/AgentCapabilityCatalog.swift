import Foundation

/// Static, provider-independent operations. A host advertises only the operations it
/// implements. Nothing here selects a project, opens a credential or approves traffic.
public enum AgentCapabilityCatalog {
    public enum Effect: String, Encodable, Sendable {
        case network, credentials, writesFiles, changesWorkspace, listener
    }

    public enum Operation: String, Encodable, Sendable {
        case request, collection, load
    }

    public static let reviewedCount = 1...500
    public static let reviewedConcurrency = 1...10
    public static let reviewedRampMilliseconds = LoadConfiguration.rampRange

    package static func requiresFile(_ draft: RequestDraft) -> Bool {
        draft.bodyMode == .binary || draft.binaryFile != nil
            || (draft.multipartParts ?? []).contains { $0.file != nil || $0.kind == .file }
    }

    package static func supportsReview(_ draft: RequestDraft, hostAttachment: Bool = false) -> Bool
    {
        draft.preHook == nil && draft.postHook == nil && (draft.extractions ?? []).isEmpty
            && (draft.foreignScripts ?? []).isEmpty && draft.binaryFile == nil
            && !(draft.multipartParts ?? []).contains {
                $0.file != nil || (!hostAttachment && $0.kind == .file)
            }
            && (hostAttachment || draft.bodyMode != .binary)
    }

    /// The local file is chosen by the host. Only the CLI needs a file argument.
    public struct Discovery: Encodable, Sendable {
        public let id = "project-inspect"
        public let purpose =
            "List local request and collection names, membership, environment selection and exact selectors in a Rill or Postman project. Names can be private. Excludes variable values, headers and payloads."
        public let inputs = [AgentWorkflow.Input.file]
        public let effects: [Effect] = []
        public let resultKind = ProjectAudit.TargetInventory.resultKind
        public let maximumBytes = ProjectAudit.maximumBytes

        fileprivate init() {}
    }

    public static let discovery = Discovery()
    public static let workflows = AgentWorkflow.all

    /// The desktop can inspect more than a portable project file. In particular a
    /// request inspection can describe unsaved edits, while discovery lists saved names.
    public enum Inspection: String, CaseIterable, Sendable {
        case listTLSProfiles, listAuthProfiles, listMockProjects, listDefinitions
        case inspectWorkspace, inspectSettings
        case listCollections, listRequests, listEnvironments
        case inspectEnvironment, inspectCollection, inspectRequest

        public enum Target: Sendable { case environment, collection, request }

        public var target: Target? {
            switch self {
            case .listRequests, .inspectCollection: .collection
            case .inspectRequest: .request
            case .inspectEnvironment: .environment
            case .listTLSProfiles, .listAuthProfiles, .listMockProjects, .listDefinitions,
                .inspectWorkspace, .inspectSettings, .listCollections, .listEnvironments:
                nil
            }
        }

        public var detail: String {
            switch self {
            case .listTLSProfiles: "List TLS profile titles."
            case .listAuthProfiles: "List authentication profile titles."
            case .listMockProjects: "List mock projects."
            case .listDefinitions: "List API definitions."
            case .inspectWorkspace: "Workspace counts and active environment."
            case .inspectSettings: "Rill app preferences, layout and editor defaults."
            case .listCollections:
                "Discover saved collections, their names, how many exist and their sizes."
            case .listRequests:
                "List saved API requests and methods. Optional collection target."
            case .listEnvironments: "List local environment names."
            case .inspectEnvironment:
                "Target environment, inheritance and counts only. No variable values."
            case .inspectCollection:
                "Read the APIs inside one collection, including its request names, methods and count."
            case .inspectRequest: "Read one request's current settings and checks."
            }
        }
    }
}

extension AgentCapabilityCatalog.Operation {
    public var previewTool: String {
        switch self {
        case .request: "preview_request"
        case .collection: "preview_collection"
        case .load: "preview_load_test"
        }
    }

    public var executionTool: String {
        switch self {
        case .request: "execute_request"
        case .collection: "run_collection"
        case .load: "run_load_test"
        }
    }
}
