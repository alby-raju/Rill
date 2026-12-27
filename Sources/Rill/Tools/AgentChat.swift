import Foundation
import RillCore
import SwiftUI

/// All provider credentials, messages and snapshots live only as long as this sheet.
@MainActor
final class AgentChat: ObservableObject {
    enum Source: String, CaseIterable {
        case address = "GET from a URL"
        case current = "Current request"
        case file = "Collection JSON"

        var icon: String {
            switch self {
            case .address: "link"
            case .current: "paperplane"
            case .file: "doc.text"
            }
        }
    }

    struct Message: Identifiable {
        let id = UUID()
        let text: String
        var fromUser = false
        var error = false
        var receipt: AgentReceipt?
    }

    @Published var source = Source.address
    @Published var address = ""
    @Published var collection: URL?
    @Published var environment: URL?
    @Published var prompt = ""
    @Published var provider: AgentPlanner.Provider = .local
    @Published var program: URL? = AgentPlanner.detectedBob
    @Published var key = ""
    @Published var team = ""
    @Published var model = ""
    @Published private(set) var messages: [Message] = []
    @Published private(set) var plan: AgentRun?
    @Published private(set) var status = ""
    @Published private(set) var completed = 0
    @Published private(set) var total = 0
    @Published private(set) var scrollID = UUID()

    private var previous = ""
    private var generation = UUID()
    private var task: Task<Void, Never>?
    var busy: Bool { !status.isEmpty }
    var locked: Bool { busy || plan != nil }
    var empty: Bool { prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func append(_ message: Message) {
        messages = Array(messages.suffix(19)) + [message]
        scrollID = UUID()
    }

    func reset() {
        generation = UUID()
        task?.cancel()
        task = nil
        messages = []
        plan = nil
        status = ""
        total = 0
        completed = 0
        previous = ""
        prompt = ""
    }

    func edit() {
        guard !busy else { return }
        plan = nil
        prompt = previous
        scrollID = UUID()
    }

    func stop() {
        guard busy else { return }
        status = "Stopping…"
        task?.cancel()
    }

    private func finish() {
        task = nil
        status = ""
        total = 0
        completed = 0
    }

    func submit(_ store: WorkbenchStore) {
        guard !locked, !empty else { return }
        let target: AgentTarget
        let sourceSnapshot: AgentSource?
        let file = collection
        let variables = environment
        do {
            target = try AgentTarget(
                message: prompt.trimmingCharacters(in: .whitespacesAndNewlines),
                address: address, allowPath: source == .address)
            switch source {
            case .current:
                guard let draft = store.selected else {
                    append(.init(text: "Open a request or select another source.", error: true))
                    return
                }
                let context = store.environment
                guard store.workspace.selectedEnvironmentID == nil || context != nil else {
                    append(
                        .init(
                            text: "Resolve the selected environment in Workbench first.",
                            error: true))
                    return
                }
                sourceSnapshot = .request(
                    draft, environment: context,
                    profiles: store.workspace.authProfiles ?? [],
                    tlsProfiles: store.workspace.tlsProfiles ?? [],
                    definitions: store.workspace.apiDefinitions ?? [])
            case .address:
                var request = RequestDraft()
                request.name = "URL"
                request.url = target.address
                sourceSnapshot = .request(request, environment: nil)
            case .file:
                guard file != nil else {
                    append(.init(text: "Choose a collection JSON file in Test setup.", error: true))
                    return
                }
                sourceSnapshot = nil
            }
        } catch {
            append(.init(text: error.localizedDescription, error: true))
            return
        }
        address = target.address
        previous = target.instruction
        prompt = ""
        append(.init(text: target.instruction, fromUser: true))
        status = "Planning with \(provider.rawValue)…"
        let id = generation
        task = Task { [provider, program, model, key, team] in
            defer { if id == generation { finish() } }
            do {
                let input: AgentSource
                if let sourceSnapshot {
                    input = sourceSnapshot
                } else if let file {
                    input = try await Self.load(file, variables: variables)
                } else {
                    return
                }
                try Task.checkCancellation()
                let intent = try await AgentPlanner.plan(
                    target.instruction, provider: provider, executable: program, model: model,
                    bobKey: key, teamID: team)
                try Task.checkCancellation()
                guard id == generation else { return }
                status = "Checking requests locally…"
                let prepared = try await AgentRun.prepare(
                    source: input, origin: target.origin, intent: intent)
                try Task.checkCancellation()
                guard id == generation else { return }
                plan = prepared
                scrollID = UUID()
            } catch {
                guard id == generation else { return }
                append(
                    .init(
                        text: Task.isCancelled ? "Planning stopped." : error.localizedDescription,
                        error: !Task.isCancelled))
                if !Task.isCancelled { prompt = previous }
            }
        }
    }

    nonisolated private static func load(_ file: URL, variables: URL?) async throws -> AgentSource {
        let data = try BoundedFileInput.read(file, limit: 8 * 1024 * 1024)
        let environment = try variables.map {
            try BoundedFileInput.read($0, limit: 4 * 1024 * 1024)
        }
        return .json(data, environment: environment)
    }

    func approve() {
        guard let run = plan, !busy else { return }
        plan = nil
        let id = generation
        total = run.total
        status = "Running on \(run.origin)"
        let scope = run.steps.count == 1 ? run.steps[0] : "\(run.steps.count) steps"
        let summary =
            "\(run.origin) · \(scope) × \(run.intent.count) · concurrency \(run.intent.concurrency)"
        scrollID = UUID()
        task = Task {
            defer { if id == generation { finish() } }
            do {
                let result = try await run.execute { [self] done, _ in
                    await self.update(done, id: id)
                }
                guard id == generation else { return }
                append(.init(text: summary, receipt: result))
            } catch {
                guard id == generation else { return }
                append(
                    .init(
                        text: Task.isCancelled
                            ? "Stopped after \(completed) of \(total) requests."
                            : "Run interrupted after \(completed) of \(total) requests. Review the source and try again.",
                        error: !Task.isCancelled))
            }
        }
    }

    private func update(_ done: Int, id: UUID) {
        if id == generation { completed = done }
    }
}
