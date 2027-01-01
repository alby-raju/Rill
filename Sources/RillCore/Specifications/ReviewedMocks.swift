import Foundation

/// A host session owns all of its listeners and temporary projects. A saved
/// project supplies configuration only. It never confers ownership of another
/// session's listeners or permission to start a new one.
package actor ReviewedMocks {
    package enum Scope: String, Sendable, Encodable { case temporary, saved }

    package enum Operation: Sendable, Equatable {
        case list, inspect(path: String?), calls
        case create(MockProject, Scope), update(name: String?, port: UInt16?)
        case setRoute(UUID?, MockRoute), moveRoute(UUID, Int), deleteRoute(UUID), delete
        case batch([Operation])
        case start, restart, reset, stop
    }

    package enum Failure: Error {
        case input, missing, running, stopped, unavailablePort, denied, persist
    }

    package struct Result: Sendable {
        package let receipt: Receipt
        package let updated: Data?
    }

    /// A new listener invalidates earlier plans, even when it reuses the same port.
    package struct Destination: Sendable, Equatable {
        package let mockID: UUID
        package let baseURL: URL
        fileprivate let lease: UUID
    }

    private let sessions = MockSessions()
    private var leases: [UUID: UUID] = [:]
    private var temporary: [MockProject] = []
    private var busy = false
    private var closed = false

    package init() {}

    package func shutdown() async {
        closed = true
        temporary.removeAll()
        leases.removeAll()
        await sessions.stopAll()
    }

    package func destination(_ mockID: UUID) async throws -> Destination {
        try Task.checkCancellation()
        guard !closed, !busy, let lease = leases[mockID],
            let live = await sessions.snapshot(mockID), let url = live.baseURL,
            url.scheme == "http", url.host == "127.0.0.1", url.port != nil,
            leases[mockID] == lease, !busy, !closed
        else { throw WorkspaceError.conflict }
        return Destination(mockID: mockID, baseURL: url, lease: lease)
    }

    package func perform(
        _ action: Operation, mockID: UUID?, file: URL, snapshot: Data,
        confirm: @Sendable (String) async throws -> Bool
    ) async throws -> Result {
        try Task.checkCancellation()
        guard !closed, !busy else { throw Failure.input }
        busy = true
        defer { busy = false }
        // Stop must remain available for an owned listener if someone edits the file.
        if action != .stop { try check(file, snapshot) }
        let workspace = try WorkspaceFile.decode(snapshot)
        let saved = workspace.mockProjects ?? []
        if case .list = action {
            var rows: [Summary] = []
            for project in saved + temporary {
                let scope: Scope =
                    saved.contains(where: { $0.id == project.id }) ? .saved : .temporary
                rows.append(Summary(project, scope, await sessions.snapshot(project.id)))
            }
            return Result(receipt: Receipt(mocks: rows), updated: nil)
        }

        let selected: MockProject
        let scope: Scope
        if case .create(let project, let location) = action {
            guard !(saved + temporary).contains(where: { $0.id == project.id }) else {
                throw Failure.input
            }
            selected = project
            scope = location
        } else if let project = temporary.first(where: { $0.id == mockID }) {
            selected = project
            scope = .temporary
        } else if let project = saved.first(where: { $0.id == mockID }) {
            selected = project
            scope = .saved
        } else {
            throw Failure.missing
        }

        let live = await sessions.snapshot(selected.id)
        let target = Target(project: selected, scope: scope, live: live)
        switch action {
        case .list: throw Failure.input
        case .inspect(let path):
            let routes = selected.routes.enumerated().compactMap { index, route in
                path == nil || route.path == path ? Route(index, route) : nil
            }
            return Result(
                receipt: Receipt(
                    mock: Summary(selected, scope, live), routes: routes,
                    activeRoutes: live.map { listener in
                        listener.project.routes.enumerated().compactMap { index, route in
                            path == nil || route.path == path ? Route(index, route) : nil
                        }
                    }), updated: nil
            )
        case .calls:
            guard let live else { throw Failure.stopped }
            let rows = live.records.suffix(100).map { Call($0, live.project) }
            return Result(
                receipt: Receipt(mock: Summary(selected, scope, live), calls: rows), updated: nil)
        case .start, .restart, .reset, .stop:
            return try await control(
                action, target, file: file, snapshot: snapshot, confirm: confirm)
        case .batch, .create, .update, .setRoute, .moveRoute, .deleteRoute, .delete:
            return try await edit(
                action, target, workspace: workspace, file: file, snapshot: snapshot,
                confirm: confirm)
        }
    }

    private struct Target {
        let project: MockProject
        let scope: Scope
        let live: MockSessionSnapshot?

        var title: String {
            "\(scope.rawValue) mock “\(label(project.name))” \(project.id)"
        }
    }

    private func control(
        _ action: Operation, _ target: Target, file: URL, snapshot: Data,
        confirm: @Sendable (String) async throws -> Bool
    ) async throws -> Result {
        let selected = target.project
        let live = target.live
        let id = selected.id
        switch action {
        case .start, .restart:
            let restarting = action == .restart
            if restarting && live == nil { throw Failure.stopped }
            if !restarting && live != nil { throw Failure.running }
            try MockServer.validate(selected.routes)
            let start = restarting ? "Restart" : "Start"
            let warning = restarting ? " Stops the old listener even if startup fails." : ""
            try await review(
                "\(start) \(target.title)?\n\(Self.configuration(selected))\nLocal programs can read fixture responses. The listener closes on disconnect.\(warning)",
                file: file, snapshot: snapshot, confirm: confirm)
            do {
                try await sessions.start(selected)
                leases[id] = UUID()
            } catch is CancellationError { throw CancellationError() } catch {
                throw Failure.unavailablePort
            }
            do {
                try check(file, snapshot)
            } catch {
                leases.removeValue(forKey: id)
                await sessions.stop(id)
                throw error
            }
        case .stop, .reset:
            guard let live, let url = live.baseURL else { throw Failure.stopped }
            let stopping = action == .stop
            let change = stopping ? "Stop listening for" : "Reset scenarios for"
            try await review(
                "\(change) \(target.title) at \(url.absoluteString)?\nClears this session’s call log. The project stays intact.",
                file: file, snapshot: stopping ? nil : snapshot, confirm: confirm)
            if stopping {
                leases.removeValue(forKey: id)
                await sessions.stop(id)
            } else {
                if leases[id] != nil { leases[id] = UUID() }
                await sessions.reset(id)
            }
        default: throw Failure.input
        }
        let current = Summary(selected, target.scope, await sessions.snapshot(id))
        return Result(receipt: Receipt(mock: current), updated: nil)
    }

    private static func configurationChange(_ action: Operation, target: Target) throws -> (
        MockProject, String
    ) {
        let selected = target.project
        let projectLabel = target.title
        var project = selected
        let effect: String
        switch action {
        case .batch(let edits):
            guard (1...8).contains(edits.count) else { throw Failure.input }
            var lines = ["Apply \(edits.count) ordered edits to \(projectLabel)?"]
            for (index, edit) in edits.enumerated() {
                switch edit {
                case .update, .setRoute, .moveRoute, .deleteRoute: break
                default: throw Failure.input
                }
                let next = Target(project: project, scope: target.scope, live: target.live)
                let (updated, summary) = try configurationChange(edit, target: next)
                guard project != updated else { throw Failure.input }
                project = updated
                lines.append("\(index+1). \(summary)")
            }
            guard selected != project else { throw Failure.input }
            try MockServer.validate(project.routes)
            effect = lines.joined(separator: "\n")
            guard effect.utf8.count <= 3200 else { throw Failure.input }
        case .create:
            try Self.validateName(selected.name)
            effect = "Create \(projectLabel)?"
        case .update(let name, let port):
            if let name {
                try Self.validateName(name)
                project.name = name
            }
            if let port { project.port = port }
            guard project != selected else { throw Failure.input }
            effect = "Update \(projectLabel)?\nNew name “\(Self.label(project.name))”."
        case .setRoute(let routeID, var route):
            if let routeID {
                guard let index = project.routes.firstIndex(where: { $0.id == routeID }) else {
                    throw Failure.missing
                }
                route.id = routeID
                project.routes[index] = route
                effect = "Replace all rules and response for route \(routeID) in \(projectLabel)?"
            } else {
                project.routes.append(route)
                effect = "Append route \(route.id) to \(projectLabel)?"
            }
        case .moveRoute(let routeID, let position):
            guard let index = project.routes.firstIndex(where: { $0.id == routeID }) else {
                throw Failure.missing
            }
            guard position > 0, position <= project.routes.count, position != index + 1 else {
                throw Failure.input
            }
            let route = project.routes.remove(at: index)
            project.routes.insert(route, at: position - 1)
            effect =
                "Move route \(routeID) from position \(index + 1) to \(position) in \(projectLabel)? The first matching route wins."
        case .deleteRoute(let routeID):
            guard let index = project.routes.firstIndex(where: { $0.id == routeID }) else {
                throw Failure.missing
            }
            project.routes.remove(at: index)
            effect = "Delete route \(routeID) and its fixture response from \(projectLabel)?"
        case .delete:
            guard target.live == nil else { throw Failure.running }
            effect =
                "Delete \(projectLabel), all \(selected.routes.count) routes and any unapplied draft? This cannot be undone."
        default: throw Failure.input
        }
        return (project, effect)
    }

    private func edit(
        _ action: Operation, _ target: Target, workspace: Workspace, file: URL, snapshot: Data,
        confirm: @Sendable (String) async throws -> Bool
    ) async throws -> Result {
        let (project, effect) = try Self.configurationChange(action, target: target)
        let id = project.id
        let live = target.live
        let scope = target.scope
        var projects = scope == .saved ? workspace.mockProjects ?? [] : temporary
        let deleting = action == .delete
        if deleting {
            projects.removeAll { $0.id == id }
        } else {
            if case .create = action { try MockServer.validate(project.routes) }
            if case .setRoute = action { try MockServer.validate(project.routes) }
            if let index = projects.firstIndex(where: { $0.id == id }) {
                projects[index] = project
            } else {
                projects.append(project)
            }
        }
        try MockProject.validateStorage(projects)
        let edit: ReviewedWorkspaceEdit?
        if scope == .saved {
            var workspace = workspace
            workspace.mockProjects = projects
            do {
                edit = try ReviewedWorkspaceEdit(snapshot: snapshot, workspace: workspace)
            } catch is CancellationError { throw CancellationError() } catch {
                throw Failure.persist
            }
        } else {
            edit = nil
        }
        let storage =
            edit == nil
            ? "In memory for this session only." : "Writes the connected workspace file."
        let restart =
            live == nil
            ? "No listener starts."
            : "The running listener keeps its current settings until restart."
        let details = deleting ? "" : "\n\(Self.configuration(project))\n\(restart)"
        try await review(
            "\(effect)\n\(storage)\(details)", file: file, snapshot: snapshot, confirm: confirm)
        var updated: Data?
        if let edit {
            updated = try edit.commit(to: file)
        } else {
            temporary = projects
        }
        if let live {
            let matches = live.project.routes == project.routes && live.project.port == project.port
            leases[id] = matches ? UUID() : nil
        }
        let receipt =
            deleting ? Receipt(deletedMockID: id) : Receipt(mock: Summary(project, scope, live))
        return Result(receipt: receipt, updated: updated)
    }

    private func check(_ file: URL, _ snapshot: Data) throws {
        try Task.checkCancellation()
        guard !closed else { throw CancellationError() }
        guard let bytes = try? BoundedFileInput.read(file, limit: ProjectAudit.maximumBytes),
            bytes == snapshot
        else { throw WorkspaceError.conflict }
    }

    private func review(
        _ message: String, file: URL, snapshot: Data?,
        confirm: @Sendable (String) async throws -> Bool
    ) async throws {
        try Task.checkCancellation()
        guard !closed else { throw CancellationError() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(300))
        guard try await confirm(message), ContinuousClock.now < deadline else {
            throw Failure.denied
        }
        try Task.checkCancellation()
        guard !closed else { throw CancellationError() }
        if let snapshot { try check(file, snapshot) }
    }

    private static func validateName(_ name: String) throws {
        guard name != "[name omitted]", label(name) == name,
            !name.trimmingCharacters(in: .whitespaces).isEmpty
        else {
            throw Failure.input
        }
    }

    private static func label(_ name: String) -> String {
        guard (1...64).contains(name.utf8.count),
            name.unicodeScalars.allSatisfy({
                CharacterSet.alphanumerics.contains($0) || " ._-".unicodeScalars.contains($0)
            })
        else { return "[name omitted]" }
        return name
    }

    private static func configuration(_ project: MockProject) -> String {
        let port = project.port == 0 ? "automatic" : String(project.port)
        let previews = project.routes.prefix(8).map { "\(method($0.method)) \($0.status)" }
        let suffix = project.routes.count > previews.count ? ", …" : ""
        return "127.0.0.1, port \(port), \(project.routes.count) route(s). "
            + previews.joined(separator: ", ") + suffix
    }

    private static func method(_ value: HTTPMethod) -> String {
        HTTPMethod.allCases.contains(value) ? value.rawValue : "custom"
    }
}

extension ReviewedMocks {
    /// Payloads, header values, request paths and saved route patterns stay local.
    /// A supplied pattern can be used as an exact filter when selecting a route.
    package struct Receipt: Encodable, Sendable {
        let kind = "rill.mock-result"
        let schemaVersion = 1
        var mocks: [Summary]?
        var mock: Summary?
        var routes: [Route]?
        var activeRoutes: [Route]?
        var calls: [Call]?
        var deletedMockID: UUID?
    }

    struct Summary: Encodable, Sendable {
        let mockID: UUID
        let name: String
        let scope: Scope
        let port: UInt16
        let routeCount: Int
        let hasUnappliedDraft: Bool
        let state: String
        let baseURL: URL?
        let requestCount: Int
        let historyScope: String
        let restartRequired: Bool

        init(_ project: MockProject, _ scope: Scope, _ live: MockSessionSnapshot?) {
            mockID = project.id
            name = label(project.name)
            self.scope = scope
            port = project.port
            routeCount = project.routes.count
            hasUnappliedDraft = project.jsonDraft != nil
            state = live == nil ? "stopped" : live?.starting == true ? "starting" : "listening"
            baseURL = live?.baseURL
            requestCount = live?.requestCount ?? 0
            historyScope = live == nil ? "unavailable" : "currentListenerOnly"
            restartRequired =
                live.map { $0.project.routes != project.routes || $0.project.port != project.port }
                ?? false
        }
    }

    struct Route: Encodable, Sendable {
        let routeID: UUID
        let position: Int
        let method: String
        let status: Int
        let bodyBytes: Int
        let hasConditions: Bool
        let hasScenario: Bool
        let delayMilliseconds: Int
        let fault: MockFault?

        init(_ index: Int, _ route: MockRoute) {
            routeID = route.id
            position = index + 1
            method = ReviewedMocks.method(route.method)
            status = route.status
            bodyBytes = route.body.utf8.count
            hasConditions =
                route.expectedBody != nil || route.query?.isEmpty == false
                || route.requestHeaders?.isEmpty == false
            hasScenario = route.scenario != nil
            delayMilliseconds = route.delayMilliseconds ?? 0
            fault = route.fault
        }
    }

    struct Call: Encodable, Sendable {
        let routeID: UUID?
        let method: String
        let status: Int?
        let requestBytes: Int

        init(_ record: MockRequestRecord, _ project: MockProject) {
            routeID = record.routeIndex.flatMap {
                project.routes.indices.contains($0) ? project.routes[$0].id : nil
            }
            method = ReviewedMocks.method(record.method)
            status = record.responseStatus
            requestBytes = record.requestBytes
        }
    }
}

extension MockRouteFile {
    /// Reuse the portable route validator, retaining the original numeric precision.
    /// Origin links belong to imported fixtures and cannot be manufactured by agents.
    package static func reviewedRoutes(_ rows: [JSONValue]) throws -> [MockRoute] {
        guard rows.count <= 1000, rows.allSatisfy({ $0["origin"] == nil }) else {
            throw WorkflowError.invalidConfiguration
        }
        return try decode(Data(ResponseJSON.encoded(.array(rows)).utf8))
    }
}
