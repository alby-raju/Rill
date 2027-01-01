import RillCore
import SwiftUI

/// Revocation includes unpublished draft edits and secret changes, even when the active
/// request ID and storage revision remain unchanged. Keep all labels on this device.
enum ImpactChange: Equatable, Sendable {
    case environment(UUID?)
    case transfer([UUID], to: UUID?, creating: Bool = false)
    case draft(UUID)

    func summary(
        workspace: Workspace, editor: EditorSessionState, historical: AttemptEvidence?
    ) async throws -> String {
        var current = workspace
        current.history = []
        var index = Dictionary(
            uniqueKeysWithValues: current.requests.enumerated().map { ($1.id, $0) })
        for draft in editor.drafts {
            if let position = index[draft.id] {
                current.requests[position] = draft
            } else {
                index[draft.id] = current.requests.count
                current.requests.append(draft)
            }
        }
        var next = current
        var ids: Set<UUID>?
        switch self {
        case .environment(let id):
            next.selectedEnvironmentID = id
        case .transfer(let selection, let destination, let creating):
            let collection =
                creating
                ? RequestCollection(name: "") : current.collections.first { $0.id == destination }
            guard destination == nil || collection != nil else { throw EditingError.missingItem }
            ids = Set(selection)
            for id in selection {
                guard let position = index[id] else { throw EditingError.missingItem }
                next.requests[position].collectionID = collection?.id
                next.requests[position].updateInheritedProfile(collection?.authProfileID)
            }
        case .draft(let id):
            current.requests = workspace.requests
            ids = [id]
        }
        let result = try await WorkspaceImpact.compare(
            from: current, to: next, scope: ids, showOrigins: true, historical: historical)
        let profiles = current.authProfiles ?? []
        func profile(_ request: RequestDraft) -> String {
            guard let id = request.authProfileID else {
                return request.usesCollectionAuth ? "no profile" : request.auth.rawValue
            }
            guard let name = profiles.first(where: { $0.id == id })?.name else {
                return "missing profile"
            }
            return RunConsole.label(name, limit: 40)
        }
        var lines: [String] = []
        for row in result.rows.prefix(4) {
            guard let position = index[row.id] else { continue }
            let request = next.requests[position]
            var changes = row.findings.map { finding -> String in
                switch finding {
                case .added: return "no saved version to compare"
                case .removed: return "request removed"
                case .originChanged: return row.localOriginChange ?? "origin changes"
                case .authChanged, .inheritedAuthChanged:
                    let source = finding == .authChanged ? "auth" : "inherited auth"
                    return "\(source) \(profile(current.requests[position])) → \(profile(request))"
                case .authOverrideRetained: return "keeps request auth"
                case .tlsChanged: return "TLS settings change"
                case .bindingChanged: return "uses a changed variable"
                case .overrideRetained: return "child override retained"
                case .originUnknown: return "origin unresolved"
                case .unresolved: return "missing or protected input"
                case .runtime: return "run-time inputs unknown"
                case .limit: return "inspection limit reached"
                }
            }
            if row.findings.contains(.originChanged),
                request.authProfileID != nil || request.auth != .none
            {
                changes.append("check credentials before sending")
            }
            if !row.historicalReads.isEmpty {
                let sources = Set(row.historicalReads.map(\.rawValue)).sorted().joined(
                    separator: ", ")
                changes.append("previous run read from " + sources)
            }
            lines.append(
                RunConsole.label(request.name, limit: 40) + " · " + changes.joined(separator: " · ")
            )
        }
        if result.rows.count > lines.count {
            lines.append("\(result.rows.count - lines.count) more findings")
        }
        if lines.isEmpty { lines.append("No static origin, profile or variable changes found.") }
        if result.partial {
            lines.append("Partial coverage. Review unresolved inputs before sending.")
        }
        if result.omitted > 0 {
            lines.append("\(result.omitted) requests beyond the inspection limit.")
        }
        return lines.joined(separator: "\n")
    }
}

enum ImpactStatus {
    case pending, unavailable, ready(String)

    var reviewed: Bool {
        if case .ready = self { return true }
        return false
    }

    var message: String {
        switch self {
        case .pending: "Comparing local settings…"
        case .unavailable: "Impact unavailable. Check your selection and try again."
        case .ready(let summary): summary
        }
    }
}

/// A change is approvable only while its comparison still matches all current inputs.
struct ImpactReview<Content: View>: View {
    @EnvironmentObject private var store: WorkbenchStore
    let change: ImpactChange
    @ViewBuilder var content: (ImpactStatus) -> Content
    @ViewState private var revision = 0
    @ViewState private var result: (Input, String)?
    @ViewState private var failed: Input?

    private struct Input: Equatable {
        let change: ImpactChange
        let revision: Int
        let generation: UUID
        let credentials: UUID
    }

    var body: some View {
        let input = Input(
            change: change, revision: revision, generation: store.syncGeneration,
            credentials: store.secretRevision)
        let status: ImpactStatus =
            if let result, result.0 == input {
                .ready(result.1)
            } else if failed == input {
                .unavailable
            } else {
                .pending
            }
        content(status)
            .onReceive(store.$editor.dropFirst()) { _ in revision &+= 1 }
            .onReceive(store.$workspace.dropFirst()) { _ in revision &+= 1 }
            .task(id: input) {
                do {
                    try await Task.sleep(for: .milliseconds(100))
                    let snapshot = store.workspace
                    let editor = store.editor
                    let historical = store.response?.evidence
                    let task = Task.detached(priority: .userInitiated) { [change] in
                        try await change.summary(
                            workspace: snapshot, editor: editor, historical: historical)
                    }
                    let text = try await withTaskCancellationHandler {
                        try await task.value
                    } onCancel: {
                        task.cancel()
                    }
                    try Task.checkCancellation()
                    result = (input, text)
                } catch {
                    if !Task.isCancelled { failed = input }
                }
            }
    }
}

struct ImpactPreview<Controls: View>: View {
    let change: ImpactChange?
    var summaryHeight: CGFloat? = nil
    @ViewBuilder var controls: (Bool) -> Controls

    var body: some View {
        if let change {
            ImpactReview(change: change) { status in
                VStack(alignment: .leading, spacing: 8) {
                    if case .ready(let text) = status {
                        Label("Local impact", systemImage: "arrow.triangle.branch")
                            .font(.caption.weight(.semibold)).foregroundStyle(RillPalette.info)
                        let summary = Text(verbatim: text).font(.caption)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        if let summaryHeight {
                            RillScrollView {
                                summary.frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                            }
                            .frame(height: summaryHeight).rillToolPanel()
                        } else {
                            summary
                        }
                    } else if case .unavailable = status {
                        Text(status.message).font(.caption).foregroundStyle(RillPalette.destructive)
                    } else {
                        Text(status.message).font(.caption).foregroundStyle(.secondary)
                    }
                    controls(status.reviewed)
                }
            }
        } else {
            controls(true)
        }
    }
}

struct DraftImpact: View {
    @EnvironmentObject private var store: WorkbenchStore
    @ViewState private var expanded = false

    var body: some View {
        if let id = store.selection, store.editor.isDirty(id, in: store.workspace) {
            DisclosureGroup("Compare with saved settings", isExpanded: $expanded) {
                if expanded {
                    ImpactPreview(change: .draft(id)) { _ in EmptyView() }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                }
            }
        }
    }
}
