import Foundation
import RillCore
import RillIntelligence

/// A local, single-use review. Only the static catalog and the allowlisted settings summary
/// can be sent to a provider. The detail belongs to the review UI, never the transcript.
@MainActor
struct AgentApplication {
    typealias Creation = AgentCapability.Creation

    let title: String
    let detail: String
    let button: String
    var impact: ImpactChange? { plan.impact }
    typealias Subject = AgentWorkspaceContext.Target
    let subject: Subject?
    /// Local identity for a follow-up after Apply. A mock can never become a request target.
    var mockProjectID: UUID? { plan.mockProjectID }
    static func offerQuestion(for call: AgentToolCall) -> String {
        if let destination = destinations.first(where: { $0.capability.id == call.tool }) {
            return "Would you like me to open \(destination.title)?"
        }
        guard let kind = capabilities.first(where: { $0.id == call.tool })?.creation else {
            return "Would you like to review this change?"
        }
        let item =
            switch kind {
            case .mock: "local mock project"
            case .request: (call.draftMethod ?? .GET).rawValue + " request"
            case .workspace, .collection, .environment: kind.rawValue
            }
        return "Would you like to review the new \(item) before creating it?"
    }
    let createsRequest: Bool
    let createsCollection: Bool
    var createsWorkspace: Bool {
        if case .workspace = plan.operation { return true }
        return false
    }
    var requiresNativeConfirmation: Bool {
        if case .reviewDeletion = plan.operation { return true }
        return false
    }
    private let snapshot: Snapshot
    private let plan: Plan

    struct Clarification: LocalizedError {
        let question: String
        var errorDescription: String? { question }
    }

    static let collectionQuestion =
        "Which collection do you mean? Give its full, unique name or open its tab and refer to the current collection."

    private enum Failure: String, LocalizedError {
        case input = "Specify one supported action and the exact names you want to use."
        case missing = "I couldn't find that exact name in this workspace."
        case ambiguous =
            "More than one item has that name. Give it a unique name in Workbench first."
        case duplicate = "That name is already in use. Choose a different name."
        case unchanged = "That setting is already in effect."
        case busy = "Finish the current action in Workbench, then try again."
        case saving = "Resolve the workspace save issue before making this change."
        case profile =
            "Use Auth in Workbench to review the server and authentication for this request."
        case transfer = "Use the sidebar for this transfer so you can review its authentication."
        case request = "Open a request in Workbench first."
        case space = "Creating a workspace requires the full Rill app."
        case switchFailed = "I couldn’t create the workspace. Your current workspace is still open."
        case name = "Give the new item a short, plain name in your message."

        var errorDescription: String? { rawValue }
    }

    private struct Snapshot: Equatable {
        let owner: ObjectIdentifier
        let generation: UUID
        let session: UUID
        let selection: UUID?
        let focus: UUID?
        let editor: EditorSessionState
        let secrets: UUID
        let settings: String
        let limits: ResponseSettings

        @MainActor init(_ store: WorkbenchStore) {
            owner = ObjectIdentifier(store)
            generation = store.syncGeneration
            session = AgentSettings.shared.session
            selection = store.selection
            focus = store.focusedCollectionID
            editor = store.editor
            secrets = store.secretRevision
            settings = AgentApplication.summary(in: store)
            limits = store.responseSettings
        }
    }

    private struct Plan {
        enum Operation {
            case apply(String, @MainActor (WorkbenchStore) throws -> Void)
            case workspace(String)
            case reviewDeletion(UUID)
        }

        let title: String
        let detail: String
        let button: String
        let operation: Operation
        let impact: ImpactChange?
        let mockProjectID: UUID?

        init(
            _ title: String, _ detail: String, button: String = "Apply change",
            receipt: String, impact: ImpactChange? = nil, mockProjectID: UUID? = nil,
            perform: @escaping @MainActor (WorkbenchStore) throws -> Void
        ) {
            self.title = title
            self.detail = detail
            self.button = button
            self.impact = impact
            self.mockProjectID = mockProjectID
            operation = .apply(receipt, perform)
        }

        init(workspace name: String) {
            impact = nil
            mockProjectID = nil
            title = "Create local workspace"
            detail = """
                \(name)
                Save this workspace and switch to an empty one on this Mac. This chat will close and local mocks will stop. Requests, cookies and history stay here.
                """
            button = "Create and switch"
            operation = .workspace(name)
        }

        init(reviewingDeletion group: RequestCollection, members: Int) {
            impact = nil
            mockProjectID = nil
            title = "Review collection deletion"
            let count = members == 1 ? "1 request" : "\(members) requests"
            detail = """
                “\(RunConsole.label(group.name))” contains \(count).
                You can delete this collection in Workbench. You’ll have a chance to confirm or cancel there. Nothing has been deleted.
                """
            button = "Review in Workbench…"
            operation = .reviewDeletion(group.id)
        }
    }

    private final class Approval { var consumed = false }
    private let approval = Approval()

    init(
        _ call: AgentToolCall, in store: WorkbenchStore, address: AgentTarget? = nil,
        previousMockID: UUID? = nil, instruction: String? = nil
    ) throws {
        try Self.checkAvailability(store)
        let creation = Self.capabilities.first(where: { $0.id == call.tool })?.creation
        guard address == nil || creation == .request else { throw Failure.input }
        let subject: Subject?
        do {
            subject = try Self.resolveSubject(
                call, in: store,
                previous: call.reference == .previous
                    ? store.agentChat.focusedTarget(in: store)?.item : nil)
            if call.tool == "reviewDeleteCollection", subject == nil { throw Failure.missing }
        } catch  where call.tool == "reviewDeleteCollection" {
            throw Clarification(question: Self.collectionQuestion)
        }
        let proposed = try Self.propose(
            call, in: store, address: address, subject: subject,
            previousMockID: previousMockID, instruction: instruction)
        self.init(
            proposed, in: store,
            createsRequest: creation == .request || call.tool == "duplicateRequest",
            createsCollection: creation == .collection, subject: subject)
    }

    /// The title comes directly from local user input, never an inferred provider response.
    init(creating kind: Creation, named name: String, in store: WorkbenchStore) throws {
        try Self.checkAvailability(store)
        try self.init(
            Self.creation(kind, named: name, in: store), in: store,
            createsCollection: kind == .collection)
    }

    private init(
        _ proposed: Plan, in store: WorkbenchStore, createsRequest: Bool = false,
        createsCollection: Bool = false, subject: Subject? = nil
    ) {
        self.subject = subject
        snapshot = Snapshot(store)
        self.createsRequest = createsRequest
        self.createsCollection = createsCollection
        plan = proposed
        title = proposed.title
        detail = proposed.detail
        button = proposed.button
    }

    private static func checkAvailability(_ store: WorkbenchStore) throws {
        guard store.canEdit, !store.running, store.composingDescription == nil,
            store.settingsSection == nil,
            store.localSpaces == nil || store.localSpaces?.store === store
        else { throw Failure.busy }
    }

    private func consume(in store: WorkbenchStore) throws {
        guard !approval.consumed else { throw AgentMessageInput.Failure.changed }
        approval.consumed = true
        guard snapshot == Snapshot(store) else { throw AgentMessageInput.Failure.changed }
        try Self.checkAvailability(store)
    }

    func apply(in store: WorkbenchStore) throws -> String {
        switch plan.operation {
        case .apply(let receipt, let perform):
            try consume(in: store)
            try perform(store)
            return receipt
        case .reviewDeletion(let id):
            try consume(in: store)
            guard store.persistenceAvailable, store.failedSave == nil else { throw Failure.saving }
            guard store.deletion == nil,
                let group = store.workspace.collections.first(where: { $0.id == id })
            else { throw AgentMessageInput.Failure.changed }
            guard !store.hasEditedMembers(in: id) else { throw EditingError.unsavedChanges }
            store.deleteCollection(group, fromChat: true)
            guard store.deletion?.collectionID == id else { throw Failure.busy }
            return "Opened the Workbench confirmation. No deletion was performed by chat."
        case .workspace: throw Failure.input
        }
    }

    /// A successful space switch resets this chat. Never return a receipt to the new workspace.
    func createWorkspace(in store: WorkbenchStore) async throws {
        guard case .workspace(let name) = plan.operation else { throw Failure.input }
        try consume(in: store)
        guard let spaces = store.localSpaces, store.allowsLocalSpaces else { throw Failure.space }
        guard store.persistenceAvailable, store.failedSave == nil else { throw Failure.saving }
        do {
            try await spaces.createAndSwitch(to: name, from: store) {
                guard snapshot == Snapshot(store), store.localSpaces === spaces,
                    store.settingsSection == nil, store.composingDescription == nil
                else { throw AgentMessageInput.Failure.changed }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let issue as AgentMessageInput.Failure {
            throw issue
        } catch {
            // A filesystem error may include a private path. Keep it out of chat.
            throw Failure.switchFailed
        }
    }

    private struct Destination {
        let capability: AgentCapability
        let title: String
        let open: @MainActor (WorkbenchStore) throws -> Void

        init(
            _ id: String, _ title: String, _ detail: String,
            open: @escaping @MainActor (WorkbenchStore) throws -> Void
        ) {
            capability = AgentCapability(id, detail, effect: .navigate)
            self.title = title
            self.open = open
        }
    }

    private static let destinations: [Destination] = {
        var result = WorkspaceTool.groups.flatMap(\.tools).map { tool in
            return Destination(tool.id, tool.title, "Open the " + tool.title + " panel.") { store in
                guard tool.isAvailable(in: store) else { throw Failure.request }
                if tool.id != "openAskRill" { store.closeAgentChat() }
                tool.open(store)
            }
        }
        for section in RillSettingsSection.allCases {
            let id =
                switch section {
                case .general: "openSettings"
                case .agents: "openAISettings"
                case .limits: "openResponseLimits"
                case .snapshots: "openSnapshots"
                }
            result.append(
                Destination(id, section.rawValue, "Settings · " + section.rawValue) {
                    $0.settingsSection = section
                })
        }
        result += [
            Destination("openHome", "Home", "Return to Home.") {
                $0.closeAgentChat()
                $0.selection = nil
                $0.focusedCollectionID = nil
            },
            Destination("openLibrary", "Library", "Browse saved requests and collections.") {
                $0.selection = try $0.editor.openSpace()
                $0.focusedCollectionID = nil
                $0.closeAgentChat()
            },
            Destination("openHelp", "Help", "Browse the offline guide.") { $0.showHelp = true },
            Destination("openWorkspaceTools", "Workspace tools", "Browse all workspace tools.") {
                $0.showToolBrowser = true
            },
            Destination("openSearch", "Find Request", "Search the workspace.") {
                $0.showPalette = true
            },
            Destination("openNewRequest", "New request", "Choose a blank request or template.") {
                $0.chooseNewRequest()
            },
            Destination("openRequestImport", "Import request", "Review cURL, HTTPie or HAR.") {
                $0.showCommandImport = true
            },
            Destination(
                "openCommandExport", "Generate command", "Export the current request as a command."
            ) {
                guard $0.selected != nil else { throw Failure.request }
                $0.showCommandExport = true
            },
            Destination("openForeignScripts", "Imported scripts", "Review disabled script source.")
            {
                guard $0.selected?.foreignScripts?.isEmpty == false else { throw Failure.request }
                $0.showForeignScripts = true
            },
            Destination(
                "openPostmanImport", "Import Postman", "Choose a Postman JSON or ZIP to preview."
            ) {
                $0.importForeign(.postman)
            },
            Destination(
                "openInsomniaImport", "Import Insomnia", "Preview Insomnia JSON, YAML or ZIP."
            ) {
                $0.importForeign(.insomnia)
            },
            Destination("openBrunoImport", "Import Bruno", "Preview a Bruno file, folder or ZIP.") {
                $0.importForeign(.bruno)
            },
            Destination("openHTTPieImport", "Import HTTPie Desktop", "Preview HTTPie Desktop JSON.")
            {
                $0.importForeign(.httpieDesktop)
            },
        ]
        return result
    }()

    static let capabilities: [AgentCapability] =
        destinations.map(\.capability) + [
            .init("listTLSProfiles", "List TLS profile titles.", effect: .inspect),
            .init("listAuthProfiles", "List authentication profile titles.", effect: .inspect),
            .init("listMockProjects", "List mock projects.", effect: .inspect),
            .init("listDefinitions", "List API definitions.", effect: .inspect),
            .init(
                "createMockProject", "Create a local mock. Value optional name. No server starts.",
                arguments: .value),
            .init(
                "createMockProjectOnPort",
                "Create a local mock. Target optional new name, value port. No server starts.",
                arguments: .targetAndValue, valueFormat: .integer),
            .init(
                "setMockPort",
                "Set a local mock's port. Target project name or empty for the last mock. Value port.",
                arguments: .targetAndValue, valueFormat: .integer),
            .init(
                "createRequest",
                "Draft only. Value optional name, target optional collection. Requested method or GET. Rill supplies URL.",
                arguments: .targetAndValue, referenceKind: .collection, draftSource: .blank),
            .init(
                "setTimeout", "Change a request timeout. Value 1 to 300 whole seconds.",
                arguments: .targetAndValue, referenceKind: .request, valueFormat: .integer,
                integerUnit: .seconds),
            .init(
                "setExpectedStatus",
                "Set the expected HTTP status check on a request. Value numeric code.",
                arguments: .targetAndValue, referenceKind: .request, valueFormat: .integer),
            .init("inspectWorkspace", "Workspace counts and active environment.", effect: .inspect),
            .init(
                "inspectSettings", "Rill app preferences, layout and editor defaults.",
                effect: .inspect),
            .init(
                "listCollections",
                "Discover saved collections, their names, how many exist and their sizes.",
                effect: .inspect),
            .init(
                "listRequests", "List saved API requests and methods. Optional collection target.",
                arguments: .target,
                effect: .inspect, referenceKind: .collection),
            .init("listEnvironments", "List local environment names.", effect: .inspect),
            .init(
                "inspectEnvironment", "Target environment, counts only.", arguments: .target,
                effect: .inspect),
            .init(
                "inspectCollection",
                "Read the APIs inside one collection, including its request names, methods and count.",
                arguments: .target,
                effect: .inspect, referenceKind: .collection),
            .init(
                "inspectRequest", "Read one request's current settings and checks.",
                arguments: .target,
                effect: .inspect, referenceKind: .request),
            .init("setAppearance", "Value light, dark or system.", arguments: .value),
            .init(
                "setRequestLayout",
                "Value horizontal (side by side), vertical (stacked) or automatic.",
                arguments: .value),
            .init(
                "setFollowRedirects", "Same-origin redirects, value on or off.", arguments: .value),
            .init("setEditorWrap", "Line wrapping, value on or off.", arguments: .value),
            .init(
                "setEditorFontSize", "Value 10 to 26 points.", arguments: .value,
                valueFormat: .integer),
            .init("selectEnvironment", "Target exact environment name.", arguments: .target),
            .init("clearEnvironment", "Deselect the active environment."),
            .init(
                "createWorkspace",
                "Create and switch to a separate local workspace. Value new workspace name, empty if missing.",
                arguments: .value),
            .init(
                "createCollection",
                "Group requests inside the current workspace. Value new collection name, empty if missing.",
                arguments: .value),
            .init(
                "createEnvironment", "Value new local environment name, empty if missing.",
                arguments: .value),
            .init(
                "renameCollection", "Target collection, value new name.",
                arguments: .targetAndValue, referenceKind: .collection),
            .init(
                "reviewDeleteCollection",
                "Review removal of a saved collection in Workbench. Only a separate native confirmation can delete it.",
                arguments: .target, effect: .change, referenceKind: .collection,
                confirmationPurpose: "delete a collection"),
            .init(
                "renameEnvironment", "Target environment, value new name.",
                arguments: .targetAndValue),
            .init(
                "renameRequest", "Rename a request. Value new name.", arguments: .targetAndValue,
                referenceKind: .request),
            .init(
                "openCollection", "Navigate to a saved collection tab by title or reference.",
                arguments: .target,
                effect: .navigate, referenceKind: .collection),
            .init(
                "openRequest", "Navigate to a saved request tab by title or reference.",
                arguments: .target, effect: .navigate,
                referenceKind: .request),
            .init(
                "duplicateRequest", "Copy a saved request into the same collection.",
                arguments: .target,
                referenceKind: .request, draftSource: .copy),
            .init(
                "moveRequest", "Move a saved request. Value destination collection.",
                arguments: .targetAndValue, referenceKind: .request),
            .init(
                "setAuthProfile", "Target HTTPS request, value existing auth profile name.",
                arguments: .targetAndValue, referenceKind: .request),
        ]

    static func summary(in store: WorkbenchStore) -> String {
        let defaults = RillPreview.preferences
        let theme = defaults.string(forKey: "appearance") ?? ""
        let layout = defaults.string(forKey: "requestLayout") ?? ""
        let size = defaults.integer(forKey: "editorFontSize")
        let wrap =
            defaults.object(forKey: "editorWrap") == nil || defaults.bool(forKey: "editorWrap")
        return [
            "Appearance " + (["light", "dark"].contains(theme) ? theme : "system"),
            "layout " + (["horizontal", "vertical"].contains(layout) ? layout : "automatic"),
            "editor \((10...26).contains(size) ? size : 12) pt",
            "wrap " + (wrap ? "on" : "off"),
            "same-origin redirects " + (store.followSameOriginRedirects ? "on" : "off"),
            "default scheme " + (store.defaultRequestScheme == "http" ? "HTTP" : "HTTPS"),
            "snapshots " + (store.responseSettings.recordSnapshots ? "on" : "off"),
            "environment " + (store.workspace.selectedEnvironmentID == nil ? "off" : "selected"),
        ].joined(separator: ", ")
    }

    /// Labels from the provider must be literal user choices. Never normalize a partial or
    /// ambiguous title into a match, or substitute the open request for a missing target.
    static func index<T>(_ name: String, in items: [T], by title: KeyPath<T, String>) throws
        -> Int
    {
        guard !name.isEmpty, RunConsole.label(name, limit: 128) == name else { throw Failure.input }
        let matches = items.indices.filter {
            items[$0][keyPath: title].caseInsensitiveCompare(name) == .orderedSame
        }
        guard let match = matches.first else { throw Failure.missing }
        guard matches.count == 1 else { throw Failure.ambiguous }
        let actual = items[match][keyPath: title]
        guard RunConsole.label(actual, limit: 128) == actual else { throw Failure.input }
        return match
    }

    private static func label(_ call: AgentToolCall) throws -> String {
        guard call.valueIsGrounded else { throw Failure.input }
        return try label(call.value)
    }

    private static func label(_ name: String) throws -> String {
        guard !name.isEmpty, name.count <= 100, name.utf8.count <= 256,
            name == name.trimmingCharacters(in: .whitespacesAndNewlines),
            !name.contains("{{"), !name.contains("://"),
            RunConsole.label(name, limit: 100) == name
        else { throw Failure.name }
        return name
    }

    /// A missing title can use a local default. An unverified supplied title cannot.
    private static func defaultName(_ base: String, among names: [String]) -> String {
        let reserved = Set(names.map { $0.folding(options: .caseInsensitive, locale: nil) })
        var name = base
        var suffix = 2
        while reserved.contains(name.folding(options: .caseInsensitive, locale: nil)) {
            name = "\(base) \(suffix)"
            suffix += 1
        }
        return name
    }

    private static func creation(_ kind: Creation, named value: String, in store: WorkbenchStore)
        throws -> Plan
    {
        let name = try label(value)
        switch kind {
        case .workspace:
            guard let spaces = store.localSpaces, store.allowsLocalSpaces else {
                throw Failure.space
            }
            guard !spaces.hasWorkspace(named: name) else { throw Failure.duplicate }
            return Plan(workspace: name)
        case .collection:
            guard
                !store.workspace.collections.contains(where: {
                    $0.name.caseInsensitiveCompare(name) == .orderedSame
                })
            else { throw Failure.duplicate }
            return change("Create collection", name, "Created a collection.") { store in
                try store.saveCollection(
                    .init(creating: true, collection: RequestCollection(name: name)))
            }
        case .environment:
            guard
                !store.workspace.environments.contains(where: {
                    $0.name.caseInsensitiveCompare(name) == .orderedSame
                })
            else { throw Failure.duplicate }
            return change(
                "Create local environment",
                "\(name)\nInherits workspace defaults when available. The active environment stays the same.",
                "Created a local environment."
            ) {
                try SharedVariables.createEnvironment(named: name, in: &$0.workspace)
            }
        case .request, .mock:
            // A title alone cannot carry the reviewed method, parent, URL or port.
            throw Failure.input
        }
    }

    private static func change(
        _ title: String, _ detail: String, _ receipt: String, impact: ImpactChange? = nil,
        mockProjectID: UUID? = nil,
        perform: @escaping @MainActor (WorkbenchStore) throws -> Void
    ) -> Plan {
        Plan(title, detail, receipt: receipt, impact: impact, mockProjectID: mockProjectID) {
            store in
            guard store.persistenceAvailable, store.failedSave == nil else { throw Failure.saving }
            try perform(store)
        }
    }

    /// Resolve an explicit role to an ID in this window. A missing, stale or wrong-kind
    /// reference never falls through to a title lookup or a different selected item.
    static func resolveSubject(
        _ call: AgentToolCall, in store: WorkbenchStore, previous: Subject?
    ) throws -> Subject? {
        guard let kind = capabilities.first(where: { $0.id == call.tool })?.referenceKind else {
            guard call.reference == nil else { throw Failure.input }
            return nil
        }
        if let reference = call.reference {
            let item: Subject?
            switch reference {
            case .current:
                item =
                    store.selected.map { Subject.request($0.id) }
                    ?? store.editor.collectionTab(store.selection, in: store.workspace).map {
                        .collection($0.id)
                    }
            case .previous:
                item = previous
            }
            guard let item, item.kind == kind else { throw AgentMessageInput.Failure.changed }
            return item
        }
        guard !call.target.isEmpty else { return nil }
        switch AgentWorkspaceContext.resolve(call, kind: kind, in: store.workspace) {
        case .invalid: throw Failure.input
        case .missing: throw Failure.missing
        case .ambiguous: throw Failure.ambiguous
        case .unique(let target): return target
        }
    }

    private static func propose(
        _ call: AgentToolCall, in store: WorkbenchStore, address: AgentTarget?, subject: Subject?,
        previousMockID: UUID?, instruction: String?
    ) throws -> Plan {
        let target = call.target
        let value = call.value
        let workspace = store.workspace
        let collections = workspace.collections
        let requests = workspace.requests
        func scopedCollection() throws -> RequestCollection {
            guard case .collection(let id) = subject,
                let group = collections.first(where: { $0.id == id })
            else { throw Failure.missing }
            return group
        }
        let environments = workspace.environments

        if let destination = destinations.first(where: { $0.capability.id == call.tool }) {
            guard target.isEmpty, value.isEmpty else { throw Failure.input }
            let reveal = call.tool == "openLocalMocks" ? previousMockID : nil
            var detail = destination.capability.detail
            if let reveal {
                let project = try mockProject(
                    target, in: workspace.mockProjects ?? [], previous: reveal,
                    instruction: instruction)
                detail = "Show “\(project.name)” in Local Mocks."
            }
            return Plan(
                "Open " + destination.title,
                detail + "\nContinue in the app to make changes.",
                button: "Open", receipt: "Opened the requested controls."
            ) { store in
                if let reveal { store.mockProjectToReveal = reveal }
                try destination.open(store)
            }
        }
        switch call.tool {
        case "createMockProject", "createMockProjectOnPort", "setMockPort":
            return try mockAction(
                call, projects: workspace.mockProjects ?? [], previous: previousMockID,
                instruction: instruction)
        case "createRequest":
            let parent = try target.isEmpty ? nil : scopedCollection()
            if let parent {
                guard !parent.name.isEmpty, RunConsole.label(parent.name, limit: 128) == parent.name
                else { throw Clarification(question: collectionQuestion) }
            }
            let names = [requests, store.editor.drafts].flatMap { items in
                items.compactMap { $0.collectionID == parent?.id ? $0.name : nil }
            }
            let name: String
            if call.value.isEmpty {
                name = defaultName("New request", among: names)
            } else {
                name = try label(call)
                guard !names.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame })
                else { throw Failure.duplicate }
            }
            var draft = RequestDraft(collectionID: parent?.id)
            draft.bodyMode = RequestBodyMode.none
            draft.name = name
            draft.method = call.draftMethod ?? .GET
            draft.url = address?.address ?? ""
            draft.updateInheritedProfile(parent?.authProfileID)
            let detail = [
                "\(parent?.name ?? "Unfiled") / \(name)",
                draft.method.rawValue + " · " + (address?.address ?? "No URL"),
                draft.authProfileID == nil
                    ? "Nothing will be sent."
                    : "Inherits collection authentication. Nothing will be sent.",
            ]
            return change(
                "Create request", detail.joined(separator: "\n"),
                "Created the \(draft.method.rawValue) request. Nothing was sent."
            ) {
                try $0.addRequest(draft)
            }
        case "reviewDeleteCollection":
            let group = try scopedCollection()
            guard !group.name.isEmpty, RunConsole.label(group.name, limit: 128) == group.name
            else { throw Clarification(question: collectionQuestion) }
            guard store.deletion == nil else { throw Failure.busy }
            guard !store.hasEditedMembers(in: group.id) else { throw EditingError.unsavedChanges }
            return Plan(
                reviewingDeletion: group, members: requests.count { $0.collectionID == group.id })
        case "openCollection":
            guard value.isEmpty else { throw Failure.input }
            let group = try scopedCollection()
            return Plan(
                "Open collection", group.name, button: "Open", receipt: "Opened the collection."
            ) { store in
                store.selection = try store.editor.openCollection(group.id, in: store.workspace)
                store.focusedCollectionID = group.id
                store.closeAgentChat()
            }
        case "setAppearance", "setRequestLayout", "setFollowRedirects", "setEditorWrap",
            "setEditorFontSize":
            guard target.isEmpty else { throw Failure.input }
            return try setting(call, in: store)
        case "createWorkspace", "createCollection", "createEnvironment":
            guard target.isEmpty, call.valueIsGrounded,
                let kind = capabilities.first(where: { $0.id == call.tool })?.creation
            else { throw Failure.name }
            return try creation(kind, named: value, in: store)
        case "clearEnvironment", "selectEnvironment":
            guard value.isEmpty, target.isEmpty == (call.tool == "clearEnvironment") else {
                throw Failure.input
            }
            let environment =
                try target.isEmpty ? nil : environments[index(target, in: environments, by: \.name)]
            let id = environment?.id
            guard id != workspace.selectedEnvironmentID else { throw Failure.unchanged }
            let old =
                environments.first { $0.id == workspace.selectedEnvironmentID }
                .map { RunConsole.label($0.name) } ?? "None"
            let next = environment?.name ?? "None"
            return change(
                "Change active environment",
                "\(old) → \(next)\nFuture requests may use different servers and credentials.",
                "Updated the active environment.", impact: .environment(id)
            ) {
                $0.workspace.selectedEnvironmentID = id
            }
        case "renameEnvironment":
            let position = try index(target, in: environments, by: \.name)
            let item = environments[position]
            let name = try label(call)
            guard item.name != name else { throw Failure.unchanged }
            guard
                !environments.contains(where: {
                    $0.id != item.id && $0.name.caseInsensitiveCompare(name) == .orderedSame
                })
            else { throw Failure.duplicate }
            return change(
                "Rename environment", "\(item.name) → \(name)", "Renamed the environment."
            ) {
                $0.workspace.environments[position].name = name
            }
        case "renameCollection":
            var group = try scopedCollection()
            let name = try label(call)
            guard group.name != name else { throw Failure.unchanged }
            guard
                !collections.contains(where: {
                    $0.id != group.id && $0.name.caseInsensitiveCompare(name) == .orderedSame
                })
            else { throw Failure.duplicate }
            let previous = group.name
            group.name = name
            return change("Rename collection", "\(previous) → \(name)", "Renamed the collection.") {
                try $0.saveCollection(.init(creating: false, collection: group))
            }
        case "openRequest", "renameRequest", "duplicateRequest", "moveRequest",
            "setAuthProfile", "setTimeout", "setExpectedStatus":
            guard case .request(let id) = subject else { throw Failure.input }
            return try requestAction(call, requestID: id, in: store)
        default: throw Failure.input
        }
    }

    /// A named mock must resolve on its own. Never substitute the last discussed project,
    /// or whichever project happens to be first in Local Mocks.
    private static func mockProject(
        _ target: String, in projects: [MockProject], previous: UUID?, instruction: String?
    ) throws -> MockProject {
        let question = Clarification(
            question: "Which local mock project do you mean? Give its exact name.")
        guard let instruction else { throw question }
        let name: String
        if !target.isEmpty {
            name = target
        } else if let project = projects.first(where: { $0.id == previous }) {
            name = project.name
        } else {
            throw question
        }
        let project: MockProject
        do {
            project = try projects[index(name, in: projects, by: \.name)]
        } catch Failure.missing {
            throw Clarification(
                question: "I couldn’t find a local mock with that name. Which project do you mean?")
        }
        for other in projects where other.id != project.id {
            // Reject an omitted or shortened title that would silently switch projects.
            // A shorter name inside the supplied full title isn't a second mention.
            let reserve = !target.isEmpty && other.name.count < name.count
            if AgentWorkspaceAction.maskingTitles(
                in: instruction, first: other.name, second: reserve ? name : "") != nil
            {
                throw question
            }
        }
        return project
    }

    /// Edit the stored project only. Running servers keep their snapshot until Restart.
    private static func mockAction(
        _ call: AgentToolCall, projects: [MockProject], previous: UUID?, instruction: String?
    ) throws -> Plan {
        let port: UInt16
        if call.tool == "createMockProject" {
            port = 0
        } else {
            guard call.valueIsGrounded, let number = UInt16(call.value) else {
                throw Clarification(
                    question: "Which port should I use? Choose 1–65535 or 0 for a free port.")
            }
            port = number
        }
        func portLabel(_ value: UInt16) -> String {
            value == 0 ? "Automatic (0)" : String(value)
        }
        if call.tool == "setMockPort" {
            let project = try mockProject(
                call.target, in: projects, previous: previous, instruction: instruction)
            guard project.port != port else { throw Failure.unchanged }
            return change(
                "Set mock port",
                """
                \(project.name)
                Port · \(portLabel(project.port)) → \(portLabel(port))
                The new port takes effect the next time you start or restart this server.
                """,
                "Saved the mock port. Choose Start or Restart in Local Mocks to use it.",
                mockProjectID: project.id
            ) { store in
                guard
                    let position = store.workspace.mockProjects?.firstIndex(where: {
                        $0.id == project.id
                    })
                else {
                    throw AgentMessageInput.Failure.changed
                }
                store.workspace.mockProjects?[position].port = port
            }
        }

        var project = MockProject()
        if call.tool == "createMockProject", !call.value.isEmpty {
            project.name = try label(call)
        } else if !call.target.isEmpty {
            project.name = try label(call.target)
        } else {
            project.name = defaultName(project.name, among: projects.map(\.name))
        }
        guard
            !projects.contains(where: {
                $0.name.caseInsensitiveCompare(project.name) == .orderedSame
            })
        else { throw Failure.duplicate }
        project.port = port
        let updated = projects + [project]
        try MockProject.validateStorage(updated)
        return change(
            "Create mock project",
            "\(project.name)\nPort · \(portLabel(port))\nNo server will start.",
            "Created a local mock project. Choose Start in Local Mocks to run it.",
            mockProjectID: project.id
        ) {
            $0.workspace.mockProjects = updated
        }
    }

    private static func setting(_ call: AgentToolCall, in store: WorkbenchStore) throws -> Plan {
        let value = call.value.lowercased()
        let defaults = RillPreview.preferences
        let key: String
        let title: String
        let detail: String
        switch call.tool {
        case "setAppearance":
            guard ["system", "dark", "light"].contains(value) else { throw Failure.input }
            key = "appearance"
            title = "Change appearance"
            detail = value == "system" ? "Follow macOS." : "Use \(value) mode."
        case "setRequestLayout":
            guard ["automatic", "horizontal", "vertical"].contains(value) else {
                throw Failure.input
            }
            key = "requestLayout"
            title = "Change request layout"
            detail =
                switch value {
                case "horizontal": "Show the request and response side by side."
                case "vertical": "Stack the response below the request."
                default: "Choose the layout automatically based on window width."
                }
        case "setEditorFontSize":
            guard call.valueIsGrounded, let size = Int(value), (10...26).contains(size) else {
                throw Failure.input
            }
            return Plan(
                "Change editor text size", "\(size) points",
                receipt: "Updated the editor text size."
            ) { _ in
                defaults.set(Double(size), forKey: "editorFontSize")
            }
        case "setFollowRedirects", "setEditorWrap":
            guard value == "on" || value == "off" else { throw Failure.input }
            let enabled = value == "on"
            if call.tool == "setFollowRedirects" {
                guard store.followSameOriginRedirects != enabled else { throw Failure.unchanged }
                return Plan(
                    "Change redirect handling",
                    enabled
                        ? "Follow redirects to the same origin for future sends."
                        : "Stop at the first redirect for future sends.",
                    receipt: "Updated redirect handling."
                ) {
                    $0.followSameOriginRedirects = enabled
                }
            }
            return Plan(
                "Change editor wrapping", "Turn line wrapping \(value).",
                receipt: "Updated editor wrapping."
            ) { _ in
                defaults.set(enabled, forKey: "editorWrap")
            }
        default: throw Failure.input
        }
        return Plan(title, detail, receipt: "Updated the display settings.") { _ in
            defaults.set(value, forKey: key)
        }
    }

    private static func requestAction(
        _ call: AgentToolCall, requestID: UUID, in store: WorkbenchStore
    ) throws
        -> Plan
    {
        let requests = store.workspace.requests
        guard let position = requests.firstIndex(where: { $0.id == requestID }) else {
            throw Failure.missing
        }
        let request = requests[position]
        let id = request.id
        let collections = store.workspace.collections
        let parent = collections.first { $0.id == request.collectionID }
        let group = parent.map { RunConsole.label($0.name) } ?? "Unfiled"
        let title = "\(group) / \(request.name) · \(request.method.rawValue)"
        if call.tool == "openRequest" {
            guard call.value.isEmpty else { throw Failure.input }
            return Plan("Open request", title, button: "Open", receipt: "Opened the request.") {
                store in
                try store.editor.open(id)
                store.selection = id
                store.closeAgentChat()
            }
        }
        guard !store.editor.drafts.contains(where: { $0.id == id }) else {
            throw AgentMessageInput.Failure.changed
        }
        switch call.tool {
        case "setTimeout", "setExpectedStatus":
            guard call.valueIsGrounded, let number = Int(call.value) else { throw Failure.input }
            if call.tool == "setTimeout" {
                guard (1...300).contains(number) else { throw Failure.input }
                return change(
                    "Set request timeout", "\(title)\n\(number) seconds", "Updated the timeout."
                ) {
                    $0.workspace.requests[position].timeout = Double(number)
                }
            }
            guard (100...599).contains(number) else { throw Failure.input }
            return change(
                "Set expected response", "\(title)\nExpect HTTP \(number)",
                "Updated the status check."
            ) {
                $0.workspace.requests[position].expectedStatus = String(number)
            }
        case "renameRequest":
            let name = try label(call)
            guard request.name != name else { throw Failure.unchanged }
            guard
                !requests.contains(where: {
                    $0.collectionID == request.collectionID && $0.id != id
                        && $0.name.caseInsensitiveCompare(name) == .orderedSame
                })
            else { throw Failure.duplicate }
            return change("Rename request", "\(title) → \(name)", "Renamed the request.") {
                $0.workspace.requests[position].name = name
            }
        case "duplicateRequest":
            guard call.value.isEmpty else { throw Failure.input }
            guard request.credential.isEmpty else { throw Failure.transfer }
            let destination = request.collectionID
            return change(
                "Duplicate request",
                "\(title)\nCreate and open a copy with the same settings and profile references. Nothing will be sent.",
                "Created a copy of the request."
            ) {
                try $0.transferRequest(id, to: destination, copy: true)
            }
        case "moveRequest":
            let destination = collections[try index(label(call), in: collections, by: \.name)]
            guard destination.id != request.collectionID else { throw Failure.unchanged }
            guard !request.usesCollectionAuth || destination.authProfileID == request.authProfileID
            else { throw Failure.transfer }
            return change(
                "Move request",
                "\(title) → \(destination.name)\nThis changes which collection runs the request.",
                "Moved the request.", impact: .transfer([id], to: destination.id)
            ) {
                try $0.transferRequest(id, to: destination.id, copy: false)
            }
        case "setAuthProfile":
            let profiles = store.workspace.authProfiles ?? []
            let profile = profiles[try index(label(call), in: profiles, by: \.name)]
            let profileID = profile.id
            guard profile.kind != .none,
                profile.kind != .apiKey || profile.apiKeyLocation == .header,
                request.preHook == nil,
                !request.headers.contains(where: {
                    $0.enabled && $0.name.caseInsensitiveCompare("Host") == .orderedSame
                }),
                let origin = AgentMessageInput.currentOrigin(request, environment: nil),
                origin.lowercased().hasPrefix("https://"), origin.utf8.count <= 256,
                try TLSProfiles.selected(
                    request.tlsProfileID, from: store.workspace.tlsProfiles ?? [])?.mode
                    != .insecure
            else { throw Failure.profile }
            var candidate = request
            candidate.authProfileID = profileID
            candidate.inheritsCollectionAuth = false
            guard candidate != request else { throw Failure.unchanged }
            // Validate the profile configuration without resolving its secret or touching Keychain.
            _ = try AuthenticationProfiles.applying(to: candidate, profiles: profiles)
            let kind = profile.oauth == nil ? profile.kind.rawValue : "OAuth 2.0"
            return change(
                "Use saved authentication",
                """
                \(title)
                \(origin)
                Use \(profile.name) (\(kind)) instead of the current authentication. Future sends can include these credentials. This change sends nothing.
                """, "Updated the request’s authentication profile. Nothing was sent."
            ) { store in
                var edited = store.workspace.requests[position]
                edited.authProfileID = profileID
                edited.inheritsCollectionAuth = false
                store.workspace.requests[position] = edited
            }
        default: throw Failure.input
        }
    }
}
