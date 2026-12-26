import RillCore
import SwiftUI

extension InstallationCheck {
    /// Exercise the installed workbench's real tool registry, sheet and session owner.
    /// Only the synthetic project is passed to the independent CLI replay check.
    static func checkMocks(in window: NSWindow, store: WorkbenchStore) async throws {
        let failure = CocoaError(.coderInvalidValue)
        guard enabled, store === self.store,
            let tool = WorkspaceTool.groups.flatMap(\.tools).first(where: {
                $0.title == "Local Mocks"
            }),
            tool.isAvailable(in: store)
        else { throw failure }
        var first = MockRoute()
        first.path = "/order"
        first.body = #"{"step":1}"#
        first.status = 201
        first.scenario = MockScenario(name: "checkout", nextState: "paid")
        var second = MockRoute()
        second.path = first.path
        second.body = #"{"step":2}"#
        second.scenario = MockScenario(name: "checkout", requiredState: "paid")
        let project = MockProject(name: "Installed replay", routes: [first, second])
        store.workspace.mockProjects = [project]
        tool.open(store)
        for _ in 0..<60 where window.attachedSheet?.isVisible != true {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard store.showMocks, window.attachedSheet?.isVisible == true else { throw failure }
        let sessions = store.mockSessions
        try await sessions.start(project)
        guard let base = await sessions.snapshot(project.id)?.baseURL,
            let port = base.port.flatMap(UInt16.init(exactly:)), base.host == "127.0.0.1"
        else { throw failure }
        store.showMocks = false
        for _ in 0..<60 where window.attachedSheet != nil {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard window.attachedSheet == nil else { throw failure }
        var conflict = project
        conflict.id = UUID()
        conflict.port = port
        do {
            try await sessions.start(conflict)
            throw failure
        } catch {
            guard await sessions.runningIDs() == [project.id] else { throw failure }
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 3
        let client = URLSession(configuration: configuration)
        defer { client.invalidateAndCancel() }
        for (index, route) in [first, second, first].enumerated() {
            if index == 2 {
                await sessions.reset(project.id)
                guard await sessions.snapshot(project.id)?.requestCount == 0 else { throw failure }
            }
            let (body, response) = try await client.data(from: base.appendingPathComponent("order"))
            guard (response as? HTTPURLResponse)?.statusCode == route.status,
                body == Data(route.body.utf8)
            else { throw failure }
        }
        guard await sessions.snapshot(project.id)?.requestCount == 1,
            let saved = store.workspace.mockProjects?.first, saved == project,
            await store.flushPendingChanges(), await sessions.runningIDs().isEmpty
        else { throw failure }
        let bytes = try MockProjectFile.encode(saved)
        print("RILL_INSTALLATION_MOCK " + bytes.base64EncodedString())
    }
}
