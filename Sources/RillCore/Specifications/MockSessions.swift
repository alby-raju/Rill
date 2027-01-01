import Foundation

public struct MockSessionSnapshot: Sendable {
    public let project: MockProject
    public let baseURL: URL?
    public let starting: Bool
    public let records: [MockRequestRecord]
    public let requestCount: Int
}

/// Owns listeners independently of editors. Nothing starts from saved data automatically.
public actor MockSessions {
    private struct Entry {
        let token: UUID
        let server: MockServer
        let project: MockProject
        var baseURL: URL?
        var starting = true
    }
    private var entries: [UUID: Entry] = [:]
    public init() {}
    public func start(_ project: MockProject) async throws {
        _ = try await start(project, token: UUID())
    }

    /// A cancelled sample launch must not replace or stop a listener the user started.
    package func startIfNeeded(_ project: MockProject, token: UUID) async throws -> URL {
        if let entry = entries[project.id] {
            guard entry.project == project, let url = entry.baseURL
            else { throw WorkflowError.invalidConfiguration }
            return url
        }
        return try await start(project, token: token)
    }

    package func stop(_ id: UUID, ifStartedBy token: UUID) async {
        guard entries[id]?.token == token else { return }
        await stop(id)
    }

    private func start(_ project: MockProject, token: UUID) async throws -> URL {
        try Task.checkCancellation()
        try MockProject.validateStorage([project])
        try MockServer.validate(project.routes)
        guard
            entries.values.filter({ $0.starting || $0.baseURL != nil }).count < 4
                || entries[project.id].map({ $0.starting || $0.baseURL != nil }) == true
        else { throw WorkflowError.limit }
        let previous = entries[project.id]
        let id = project.id
        let server = MockServer { [weak self] in
            await self?.listenerStopped(id, token: token)
        }
        entries[project.id] = Entry(token: token, server: server, project: project)
        await previous?.server.stop()
        guard entries[project.id]?.token == token else { throw CancellationError() }
        do {
            let url = try await server.start(routes: project.routes, port: project.port)
            guard !Task.isCancelled, entries[project.id]?.token == token else {
                await server.stop()
                throw CancellationError()
            }
            entries[project.id]?.baseURL = url
            entries[project.id]?.starting = false
            return url
        } catch {
            if entries[project.id]?.token == token { entries.removeValue(forKey: project.id) }
            await server.stop()
            throw error
        }
    }
    // A late network callback must never remove a replacement listener.
    func listenerStopped(_ id: UUID, token: UUID) {
        if entries[id]?.token == token { entries.removeValue(forKey: id) }
    }
    public func stop(_ id: UUID) async {
        guard let entry = entries.removeValue(forKey: id) else { return }
        await entry.server.stop()
    }
    public func stopAll() async {
        let old = entries.values.map(\.server)
        entries.removeAll()
        for server in old { await server.stop() }
    }
    public func retain(_ ids: Set<UUID>) async {
        for id in Array(entries.keys) where !ids.contains(id) { await stop(id) }
    }
    public func runningIDs() -> Set<UUID> {
        Set(entries.filter { $0.value.starting || $0.value.baseURL != nil }.map(\.key))
    }
    func server(for id: UUID) -> MockServer? { entries[id]?.server }
    public func reset(_ id: UUID) async { await server(for: id)?.resetScenarios() }
    public func clearJournal(_ id: UUID) async { await server(for: id)?.clearJournal() }
    public func snapshot(_ id: UUID) async -> MockSessionSnapshot? {
        guard let entry = entries[id] else { return nil }
        let records = await entry.server.journal()
        let count = await entry.server.requestCount()
        guard entries[id]?.token == entry.token else { return nil }
        return MockSessionSnapshot(
            project: entry.project, baseURL: entry.baseURL,
            starting: entry.starting, records: records, requestCount: count)
    }
}
