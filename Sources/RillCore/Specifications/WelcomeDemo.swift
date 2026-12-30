import Foundation

/// Only generated IDs and the last loopback port go into local preferences. Rebuild
/// both templates here so no imported URL, hook or mock route is ever auto-run.
package struct WelcomeDemo: Codable, Sendable {
    private var projectID = UUID()
    private var routeID = UUID()
    private var headerID = UUID()
    private var requestID = UUID()
    private var port: UInt16 = 0

    // A customized request can outlive the sample that supplied its URL. Remember
    // only IDs and ports, never user edits, while those addresses are still saved.
    private struct Listener: Codable, Sendable {
        let projectID: UUID
        let port: UInt16
    }
    private var earlier: [UUID: Listener] = [:]

    package init() {}

    private func listener(for draft: RequestDraft) -> Listener? {
        let source =
            draft.id == requestID ? Listener(projectID: projectID, port: port) : earlier[draft.id]
        guard let source, source.port != 0, let url = URL(string: draft.url),
            url.host == "127.0.0.1", let target = url.port.flatMap(UInt16.init(exactly:)),
            target != 0
        else { return nil }
        if target == source.port { return source }
        // A rebind updates preferences before autosave commits the new request. After
        // interruption the saved sample can still hold the previous /health address.
        // Verify the port actually in the draft, without changing or running the draft.
        guard draft.url == "http://127.0.0.1:\(target)/health" else { return nil }
        return Listener(projectID: source.projectID, port: target)
    }

    /// A rename or body check must not turn a stopped sample into a normal
    /// request to whatever happens to be listening on its former port.
    package func checkEditedDestination(_ draft: RequestDraft, using sessions: MockSessions)
        async throws
    {
        guard let source = listener(for: draft) else { return }
        guard let live = await sessions.snapshot(source.projectID),
            live.baseURL?.port == Int(source.port)
        else { throw Failure.editedSampleStopped }
    }

    package var project: MockProject {
        var header = Field(name: "Content-Type", value: "application/json")
        header.id = headerID
        var route = MockRoute()
        route.id = routeID
        route.headers = [header]
        route.path = "/health"
        route.body = #"{"status":"ok","message":"Hello from Rill!"}"#
        var project = MockProject(name: "Rill sample API", routes: [route])
        project.id = projectID
        return project
    }

    private func request(expectedStatus: String) -> RequestDraft {
        var request = RequestDraft()
        request.id = requestID
        request.name = "Local health check"
        request.url = "http://127.0.0.1:\(port)/health"
        request.bodyMode = RequestBodyMode.none
        request.expectedStatus = expectedStatus
        return request
    }

    package func matches(_ draft: RequestDraft) -> Bool {
        port != 0 && requestID == draft.id && request(expectedStatus: draft.expectedStatus) == draft
    }

    /// Reuse a previous sample only if the user hasn't repurposed it. The status
    /// field is their experiment, and remains intact across restarts.
    package static func prepare(
        previous: WelcomeDemo?, in workspace: Workspace, editor: EditorSessionState
    ) throws -> (demo: WelcomeDemo, expectedStatus: String, projects: [MockProject]) {
        var projects = workspace.mockProjects ?? []
        var demo = WelcomeDemo()
        if let previous, projects.contains(previous.project) {
            demo = previous
        } else {
            projects.append(demo.project)
            try MockProject.validateStorage(projects)
        }
        if let previous {
            demo.earlier = [:]
            for draft in workspace.requests {
                if let source = previous.listener(for: draft) {
                    demo.earlier[draft.id] = source
                }
            }
        }
        if let previous,
            let draft = workspace.requests.first(where: { $0.id == previous.requestID }),
            previous.matches(draft), !editor.drafts.contains(where: { $0.id == draft.id })
        {
            demo.requestID = previous.requestID
            demo.earlier.removeValue(forKey: demo.requestID)
            return (demo, draft.expectedStatus, projects)
        }
        demo.requestID = UUID()
        return (demo, "200", projects)
    }

    package mutating func bind(to url: URL, expectedStatus: String) throws -> RequestDraft {
        guard url.scheme == "http", url.host == "127.0.0.1",
            let port = url.port.flatMap(UInt16.init(exactly:)), port != 0
        else { throw RillError.invalidURL }
        self.port = port
        return request(expectedStatus: expectedStatus)
    }

    package enum Failure: LocalizedError {
        case stopped, editedSampleStopped
        package var errorDescription: String? {
            switch self {
            case .stopped:
                "The sample API stopped or changed. Run the sample again from Home."
            case .editedSampleStopped:
                "This sample address is no longer active. Start the API in Local Mocks and update the URL, or send a new sample from Home."
            }
        }
    }

    /// Recheck the live listener for every Send. A persisted ephemeral port can
    /// belong to a different process after the app quits or a mock is stopped.
    package func execute(
        _ draft: RequestDraft, using sessions: MockSessions, budget: ResponseBudget
    ) async throws -> Exchange {
        guard RunServer.current == nil, OAuthAuthorization.current == nil
        else { throw WorkflowError.invalidConfiguration }
        guard matches(draft), let live = await sessions.snapshot(projectID),
            live.project == project,
            live.baseURL?.port == Int(port)
        else { throw Failure.stopped }
        var transport = AdHocHTTPTransport()
        transport.directLoopback = true
        let trace = AttemptTrace()
        var exchange = try await AttemptTrace.$current.withValue(trace) {
            try await RequestEngine.execute(
                draft, environment: nil, budget: budget, followRedirects: false,
                transport: transport)
        }
        exchange.evidence = trace.standalone(exchange, request: draft)
        return exchange
    }
}
