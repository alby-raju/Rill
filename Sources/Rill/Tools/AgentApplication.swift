import Foundation
import RillCore

/// A local, single-use review. Only the static catalog and the allowlisted settings summary
/// can be sent to a provider. The detail belongs to the review UI, never the transcript.
@MainActor
struct AgentApplication {
    enum Creation: String {
        case workspace, collection
    }

    let title: String
    let detail: String
    let button: String
    let createsRequest: Bool
    var createsWorkspace: Bool {
        if case .workspace = plan.operation { return true }
        return false
    }
    private let snapshot: Snapshot
    private let plan: Plan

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
        }

        let title: String
        let detail: String
        let button: String
        let operation: Operation

        init(
            _ title: String, _ detail: String, button: String = "Apply change",
            receipt: String, perform: @escaping @MainActor (WorkbenchStore) throws -> Void
        ) {
            self.title = title
            self.detail = detail
            self.button = button
            operation = .apply(receipt, perform)
        }

        init(workspace name: String) {
            title = "Create local workspace"
            detail = """
                \(name)
                Save this workspace and switch to an empty one on this Mac. This chat will close and local mocks will stop. Requests, cookies and history stay here.
                """
            button = "Create and switch"
            operation = .workspace(name)
        }
    }

    private final class Approval { var consumed = false }
    private let approval = Approval()

    init(_ call: AgentToolCall, in store: WorkbenchStore, address: AgentTarget? = nil) throws {
        try Self.checkAvailability(store)
        guard address == nil || call.tool == "createRequest" else { throw Failure.input }
        let proposed = try Self.propose(call, in: store, address: address)
        self.init(proposed, in: store, createsRequest: call.tool == "createRequest")
    }

    /// The title comes directly from local user input, never an inferred provider response.
    init(creating kind: Creation, named name: String, in store: WorkbenchStore) throws {
        try Self.checkAvailability(store)
        try self.init(Self.creation(kind, named: name, in: store), in: store)
    }

    private init(_ proposed: Plan, in store: WorkbenchStore, createsRequest: Bool = false) {
        snapshot = Snapshot(store)
        self.createsRequest = createsRequest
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
        guard case .apply(let receipt, let perform) = plan.operation else { throw Failure.input }
        try consume(in: store)
        try perform(store)
        return receipt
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
            capability = AgentCapability(id, detail)
            self.title = title
            self.open = open
        }
    }

    private static let destinations: [Destination] = {
        var result = WorkspaceTool.groups.flatMap(\.tools).map { tool in
            let suffix = tool.title.split(separator: " ").map {
                $0.prefix(1).uppercased() + $0.dropFirst()
            }.joined()
            return Destination("open" + suffix, tool.title, tool.detail) { store in
                guard tool.isAvailable(in: store) else { throw Failure.request }
                if tool.title != "Ask Rill" { store.closeAgentChat() }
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

    static var capabilities: [AgentCapability] {
        destinations.map(\.capability) + [
            .init("listTLSProfiles", "List TLS profile titles."),
            .init("listAuthProfiles", "List authentication profile titles."),
            .init("listMockProjects", "List mock projects."),
            .init("listDefinitions", "List API definitions."),
            .init(
                "createMockProject", "Value new mock project name. No listener starts.",
                arguments: .value),
            .init(
                "createRequest",
                "Create a GET draft. Value new request name, target optional collection title. Rill supplies any pasted URL.",
                arguments: .targetAndValue),
            .init(
                "setTimeout", "Target request, value whole seconds from 1 to 300.",
                arguments: .targetAndValue),
            .init(
                "setExpectedStatus", "Target request, value expected HTTP status code.",
                arguments: .targetAndValue),
            .init("inspectWorkspace", "Workspace counts and active environment."),
            .init("inspectSettings", "Current app settings."),
            .init("listCollections", "List local collection names."),
            .init("listRequests", "List requests, optional target collection.", arguments: .target),
            .init("listEnvironments", "List local environment names."),
            .init("inspectEnvironment", "Target environment, counts only.", arguments: .target),
            .init(
                "inspectCollection", "Target collection, count and membership.", arguments: .target),
            .init("inspectRequest", "Target request, configuration summary.", arguments: .target),
            .init("setAppearance", "Value light, dark or system.", arguments: .value),
            .init(
                "setRequestLayout",
                "Value horizontal (side by side), vertical (stacked) or automatic.",
                arguments: .value),
            .init(
                "setFollowRedirects", "Same-origin redirects, value on or off.", arguments: .value),
            .init("setEditorWrap", "Line wrapping, value on or off.", arguments: .value),
            .init("setEditorFontSize", "Value 10 to 26 points.", arguments: .value),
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
            .init("createEnvironment", "Value new local environment name.", arguments: .value),
            .init(
                "renameCollection", "Target collection, value new name.", arguments: .targetAndValue
            ),
            .init(
                "renameEnvironment", "Target environment, value new name.",
                arguments: .targetAndValue),
            .init("renameRequest", "Target request, value new name.", arguments: .targetAndValue),
            .init("openCollection", "Target exact collection name.", arguments: .target),
            .init("openRequest", "Target exact request name.", arguments: .target),
            .init("duplicateRequest", "Target exact request name.", arguments: .target),
            .init(
                "moveRequest", "Target request, value destination collection.",
                arguments: .targetAndValue),
            .init(
                "setAuthProfile", "Target HTTPS request, value existing auth profile name.",
                arguments: .targetAndValue),
        ]
    }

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
    private static func index<T>(_ name: String, in items: [T], by title: KeyPath<T, String>) throws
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
        }
    }

    private static func inspect(_ title: String, _ detail: String) -> Plan {
        Plan(title, detail, button: "Done", receipt: "Reviewed the local summary.") { _ in }
    }

    private static func inventory(_ names: [String]) -> String {
        guard !names.isEmpty else { return "No items yet." }
        var rows = names.prefix(8).map { RunConsole.label($0, limit: 48) }
        if names.count > rows.count { rows.append("And \(names.count - rows.count) more.") }
        return rows.joined(separator: "\n")
    }

    private static func change(
        _ title: String, _ detail: String, _ receipt: String,
        perform: @escaping @MainActor (WorkbenchStore) throws -> Void
    ) -> Plan {
        Plan(title, detail, receipt: receipt) { store in
            guard store.persistenceAvailable, store.failedSave == nil else { throw Failure.saving }
            try perform(store)
        }
    }

    private static func propose(
        _ call: AgentToolCall, in store: WorkbenchStore, address: AgentTarget?
    ) throws -> Plan {
        let target = call.target
        let value = call.value
        let workspace = store.workspace
        let collections = workspace.collections
        let requests = workspace.requests
        let environments = workspace.environments

        if let destination = destinations.first(where: { $0.capability.id == call.tool }) {
            guard target.isEmpty, value.isEmpty else { throw Failure.input }
            return Plan(
                "Open " + destination.title,
                destination.capability.detail + "\nContinue in the app to make changes.",
                button: "Open", receipt: "Opened the requested controls.", perform: destination.open
            )
        }
        switch call.tool {
        case "listTLSProfiles":
            return inspect("TLS profiles", inventory((workspace.tlsProfiles ?? []).map(\.name)))
        case "listAuthProfiles":
            return inspect(
                "Authentication profiles", inventory((workspace.authProfiles ?? []).map(\.name)))
        case "listMockProjects":
            return inspect("Local mocks", inventory((workspace.mockProjects ?? []).map(\.name)))
        case "listDefinitions":
            return inspect(
                "API definitions", inventory((workspace.apiDefinitions ?? []).map(\.title)))
        case "createMockProject":
            let name = try label(call)
            var projects = workspace.mockProjects ?? []
            guard
                !projects.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })
            else {
                throw Failure.duplicate
            }
            projects.append(MockProject(name: name))
            try MockProject.validateStorage(projects)
            return change(
                "Create mock project", "\(name)\nNo server will start.",
                "Created a local mock project."
            ) {
                $0.workspace.mockProjects = projects
            }
        case "createRequest":
            let name = try label(call)
            let parent =
                try target.isEmpty ? nil : collections[index(target, in: collections, by: \.name)]
            guard
                !requests.contains(where: {
                    $0.collectionID == parent?.id
                        && $0.name.caseInsensitiveCompare(name) == .orderedSame
                })
            else { throw Failure.duplicate }
            var draft = RequestDraft(collectionID: parent?.id)
            draft.bodyMode = RequestBodyMode.none
            draft.name = name
            draft.url = address?.address ?? ""
            draft.updateInheritedProfile(parent?.authProfileID)
            let detail = [
                "\(parent?.name ?? "Unfiled") / \(name)",
                "GET · " + (address?.address ?? "No URL"),
                draft.authProfileID == nil
                    ? "Nothing will be sent."
                    : "Inherits collection authentication. Nothing will be sent.",
            ]
            return change(
                "Create request", detail.joined(separator: "\n"),
                "Created a GET request. Nothing was sent."
            ) {
                try $0.addRequest(draft)
            }
        case "inspectWorkspace" where target.isEmpty && value.isEmpty:
            let active =
                environments.first { $0.id == workspace.selectedEnvironmentID }
                .map { RunConsole.label($0.name) } ?? "None"
            return inspect(
                "Workspace",
                """
                \(collections.count) collections · \(requests.count) requests
                \(environments.count) environments · \(workspace.mockProjects?.count ?? 0) mock projects
                Active environment · \(active)
                """)
        case "inspectSettings" where target.isEmpty && value.isEmpty:
            return inspect("Settings", summary(in: store))
        case "listCollections" where target.isEmpty && value.isEmpty:
            return inspect("Collections (\(collections.count))", inventory(collections.map(\.name)))
        case "listEnvironments" where target.isEmpty && value.isEmpty:
            return inspect(
                "Environments (\(environments.count))", inventory(environments.map(\.name)))
        case "listRequests", "inspectCollection", "openCollection":
            guard value.isEmpty else { throw Failure.input }
            if call.tool == "listRequests", target.isEmpty {
                return inspect("Requests (\(requests.count))", inventory(requests.map(\.name)))
            }
            let group = collections[try index(target, in: collections, by: \.name)]
            if call.tool == "openCollection" {
                return Plan(
                    "Open collection", group.name, button: "Open", receipt: "Opened the collection."
                ) { store in
                    store.selection = try store.editor.openCollection(group.id, in: store.workspace)
                    store.focusedCollectionID = group.id
                    store.closeAgentChat()
                }
            }
            let members = requests.filter { $0.collectionID == group.id }
            return inspect("\(group.name) (\(members.count))", inventory(members.map(\.name)))
        case "setAppearance", "setRequestLayout", "setFollowRedirects", "setEditorWrap",
            "setEditorFontSize":
            guard target.isEmpty else { throw Failure.input }
            return try setting(call, in: store)
        case "createWorkspace", "createCollection":
            guard target.isEmpty, call.valueIsGrounded else { throw Failure.name }
            return try creation(
                call.tool == "createWorkspace" ? .workspace : .collection,
                named: value, in: store)
        case "createEnvironment":
            guard target.isEmpty else { throw Failure.input }
            let name = try label(call)
            guard
                !environments.contains(where: {
                    $0.name.caseInsensitiveCompare(name) == .orderedSame
                })
            else {
                throw Failure.duplicate
            }
            return change(
                "Create local environment",
                "\(name)\nInherits workspace defaults when available. The active environment stays the same.",
                "Created a local environment."
            ) {
                try SharedVariables.createEnvironment(named: name, in: &$0.workspace)
            }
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
                "Updated the active environment."
            ) {
                $0.workspace.selectedEnvironmentID = id
            }
        case "inspectEnvironment", "renameEnvironment":
            let position = try index(target, in: environments, by: \.name)
            let item = environments[position]
            if call.tool == "inspectEnvironment" {
                guard value.isEmpty else { throw Failure.input }
                let active = workspace.selectedEnvironmentID == item.id ? "Active" : "Inactive"
                return inspect(
                    "Environment",
                    "\(item.name) · \(active)\n\(item.variables.count) variables · \(item.variables.filter(\.enabled).count) enabled"
                )
            }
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
            var group = collections[try index(target, in: collections, by: \.name)]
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
        case "inspectRequest", "openRequest", "renameRequest", "duplicateRequest", "moveRequest",
            "setAuthProfile", "setTimeout", "setExpectedStatus":
            return try requestAction(call, in: store)
        default: throw Failure.input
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

    private static func requestAction(_ call: AgentToolCall, in store: WorkbenchStore) throws
        -> Plan
    {
        let requests = store.workspace.requests
        let position = try index(call.target, in: requests, by: \.name)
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
        case "inspectRequest":
            guard call.value.isEmpty else { throw Failure.input }
            let auth = request.authProfileID != nil ? "Saved profile" : request.auth.rawValue
            let body = request.bodyMode?.rawValue ?? (request.body.isEmpty ? "None" : "Raw text")
            return inspect(
                "Request configuration",
                """
                \(title)
                \(request.headers.filter(\.enabled).count) enabled headers · \(request.parameters.filter(\.enabled).count) enabled parameters
                Body · \(body)
                Authentication · \(auth)
                """)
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
                "Moved the request."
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
