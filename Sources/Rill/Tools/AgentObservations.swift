import Foundation
import RillCore
import RillIntelligence

extension AgentApplication {
    /// Only the typed result may travel back to the model. The live chat owns
    /// the display text and the identity of the item it actually inspected.
    struct Observation {
        let display: String
        let subject: Subject?
        let result: ToolObservation
        var needsClarification: Bool { result.needsClarification }
    }

    /// Reads are synchronous with the host's revision check. Nothing opens a tab,
    /// resolves credentials, prepares a request, or grants an approval here.
    static func observe(
        _ call: AgentToolCall, in store: WorkbenchStore, previous: Subject? = nil
    ) throws -> Observation? {
        guard let tool = capabilities.first(where: { $0.id == call.tool }) else {
            throw ProposalFailure.disabled
        }
        guard tool.effect == .inspect else { return nil }
        guard !store.loading, !store.importing, !store.peerBusy, !store.closing,
            store.localSpaces == nil || store.localSpaces?.store === store
        else { throw AgentMessageInput.Failure.changed }
        let workspace = store.workspace
        let groups = workspace.collections
        let environments = workspace.environments
        let requests = workspace.requests
        let rowLimit = 12

        func answer(_ display: String, count: Int? = nil, subject: Subject? = nil) -> Observation {
            Observation(
                display: display, subject: subject,
                result: ToolObservation(tool: tool.id, count: count, subject: subject?.kind))
        }
        func clarify(_ question: String) -> Observation {
            Observation(
                display: question, subject: nil,
                result: ToolObservation(tool: tool.id, needsClarification: true))
        }
        func list<Item>(
            _ title: String, _ items: [Item], total: Int? = nil, subject: Subject? = nil,
            row: (Item) -> String
        ) -> Observation {
            let count = total ?? items.count
            var lines = ["\(title) (\(count))"]
            if count == 0 { lines.append("No items yet.") }
            let preview = items.prefix(rowLimit)
            for (index, item) in preview.enumerated() {
                lines.append("\(index + 1). " + row(item))
            }
            if preview.count < count {
                lines.append("And \(count - preview.count) more in Workbench.")
            }
            return answer(lines.joined(separator: "\n"), count: count, subject: subject)
        }
        func requestRow(_ saved: RequestDraft) -> String {
            let draft = store.editor.drafts.first { $0.id == saved.id }
            let request = draft ?? saved
            let label = RunConsole.label(request.name)
            return "\(request.method.rawValue) · \(label)" + (draft == nil ? "" : " · draft")
        }
        func groupName(_ request: RequestDraft) -> String {
            guard let group = groups.first(where: { $0.id == request.collectionID }) else {
                return "Unfiled"
            }
            return RunConsole.label(group.name)
        }
        guard let inspection = AgentCapabilityCatalog.Inspection(rawValue: tool.id) else {
            throw ProposalFailure.disabled
        }
        switch inspection {
        case .inspectWorkspace:
            let active =
                environments.first { $0.id == workspace.selectedEnvironmentID }
                .map { RunConsole.label($0.name) } ?? "None"
            return answer(
                """
                Workspace
                \(groups.count) collections · \(requests.count) requests
                \(environments.count) environments · \(workspace.mockProjects?.count ?? 0) mock projects
                Active environment · \(active)
                """)
        case .inspectSettings:
            return answer("Settings\n" + summary(in: store))
        case .listTLSProfiles:
            return list("TLS profiles", workspace.tlsProfiles ?? []) { RunConsole.label($0.name) }
        case .listAuthProfiles:
            return list("Authentication profiles", workspace.authProfiles ?? []) {
                RunConsole.label($0.name)
            }
        case .listMockProjects:
            return list("Local mocks", workspace.mockProjects ?? []) { RunConsole.label($0.name) }
        case .listDefinitions:
            return list("API definitions", workspace.apiDefinitions ?? []) {
                RunConsole.label($0.title)
            }
        case .listEnvironments:
            return list("Environments", environments) {
                RunConsole.label($0.name)
                    + ($0.id == workspace.selectedEnvironmentID ? " · active" : "")
            }
        case .inspectEnvironment:
            guard let index = try? index(call.target, in: environments, by: \.name) else {
                return clarify("Which environment do you mean? Give its full, unique name.")
            }
            let item = environments[index]
            let active = workspace.selectedEnvironmentID == item.id ? "Active" : "Inactive"
            let enabled = item.variables.count { $0.enabled }
            let link: String
            switch item.inheritance(in: environments) {
            case .standalone:
                link = item.isDefault == true ? "Workspace default" : "Standalone"
            case .workspaceDefault: link = "Follows the workspace default"
            case .pinned(let id):
                let parent = environments.first { $0.id == id }
                link =
                    "Pinned to "
                    + (parent.map { RunConsole.label($0.name) } ?? "missing environment")
            }
            let inherited = EnvironmentRows(item, environments).inherited.count
            return answer(
                "\(RunConsole.label(item.name)) · \(active)\n\(link)\n\(item.variables.count) defined here · \(enabled) enabled · \(inherited) inherited",
                count: item.variables.count)
        case .listCollections:
            let subject: Subject? = groups.count == 1 ? .collection(groups[0].id) : nil
            var counts = [UUID: Int]()
            for group in groups.prefix(rowLimit) { counts[group.id] = 0 }
            for request in requests {
                if let id = request.collectionID { counts[id]? += 1 }
            }
            return list("Collections", groups, subject: subject) {
                let count = counts[$0.id, default: 0]
                return RunConsole.label($0.name)
                    + (count == 1 ? " · 1 request" : " · \(count) requests")
            }
        case .listRequests where call.target.isEmpty:
            let subject: Subject? = requests.count == 1 ? .request(requests[0].id) : nil
            return list("Requests", requests, subject: subject) {
                requestRow($0) + " · " + groupName($0)
            }
        case .listRequests, .inspectCollection:
            guard
                case .collection(let id) = try? resolveSubject(call, in: store, previous: previous),
                let group = groups.first(where: { $0.id == id })
            else { return clarify(collectionQuestion) }
            // Count the full saved collection without copying a workspace-sized
            // array of requests to render a handful of rows.
            var members = [RequestDraft]()
            var count = 0
            for request in requests where request.collectionID == id {
                count += 1
                if members.count < rowLimit { members.append(request) }
            }
            return list(
                "Requests in " + RunConsole.label(group.name), members, total: count,
                subject: .collection(id), row: requestRow)
        case .inspectRequest:
            guard case .request(let id) = try? resolveSubject(call, in: store, previous: previous),
                let request = store.editor.request(id, in: workspace)
            else {
                return clarify(
                    "Which request do you mean? Give its full, unique name or open its tab and refer to the current request."
                )
            }
            let auth: String
            if let id = request.authProfileID {
                if let profile = workspace.authProfiles?.first(where: { $0.id == id }) {
                    if profile.kind == .none {
                        auth = "Saved profile · no credentials required"
                    } else if profile.oauth != nil, let expiry = profile.tokenExpiresAt,
                        expiry <= Date()
                    {
                        auth = "Saved profile · token expired, review Authentication and Secrets"
                    } else if profile.oauth == nil, let name = profile.credentialVariable,
                        !name.isEmpty
                    {
                        let available =
                            store.environment?.variables.contains(where: {
                                $0.enabled && $0.name == name && !$0.value.isEmpty
                            }) == true
                        auth =
                            available
                            ? "Saved profile · variable configured"
                            : "Saved profile · check the credential variable in Environments"
                    } else {
                        let listed =
                            workspace.namedSecrets?.contains(where: {
                                $0.name == profile.secretName
                            }) == true
                        auth =
                            listed
                            ? "Saved profile · secret registered, value not checked"
                            : "Saved profile · check the secret in Authentication and Secrets"
                    }
                } else {
                    auth = "Missing profile · review Authentication and Secrets"
                }
            } else {
                auth = request.auth.rawValue
            }
            let tls: String
            if let id = request.tlsProfileID {
                if let profile = workspace.tlsProfiles?.first(where: { $0.id == id }) {
                    if profile.mode == .insecure {
                        tls = "Verification disabled for HTTPS · approval required"
                    } else if profile.mode == .custom && profile.anchors.isEmpty {
                        tls = "Missing trust certificate · review TLS Profiles"
                    } else if profile.requiresClientIdentity && profile.identityReference == nil {
                        tls = "Missing client identity · review TLS Profiles"
                    } else {
                        tls = profile.mode.rawValue + " · connection not tested"
                    }
                } else {
                    tls = "Missing profile · review TLS Profiles"
                }
            } else {
                tls = "System trust for HTTPS"
            }
            let body =
                request.graphql != nil
                ? "GraphQL"
                : request.bodyMode?.rawValue ?? (request.body.isEmpty ? "None" : "Raw text")
            let headers = request.headers.count { $0.enabled }
            let parameters = request.parameters.count { $0.enabled }
            let checks = AgentRequestSummary.timeoutAndChecks(request).joined(separator: " · ")
            return answer(
                """
                \(requestRow(request)) · \(groupName(request))
                \(headers) enabled headers · \(parameters) enabled parameters
                Body · \(body)
                Authentication · \(auth)
                TLS · \(tls)
                \(checks)
                """, subject: .request(id))
        }
    }
}
