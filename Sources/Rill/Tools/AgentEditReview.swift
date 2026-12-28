import RillCore
import SwiftUI

/// Captured before the model call. Never send this snapshot to the provider.
@MainActor
struct AgentEditTarget {
    private let owner: ObjectIdentifier
    private let generation: UUID
    private let selection: UUID?
    let original: RequestDraft?

    init(_ store: WorkbenchStore, request: RequestDraft? = nil) {
        owner = ObjectIdentifier(store)
        generation = store.syncGeneration
        selection = store.selection
        original = request ?? store.selected
    }

    func checkUnchanged(in store: WorkbenchStore) throws {
        guard let original else { throw AgentMessageInput.Failure.current }
        guard owner == ObjectIdentifier(store), generation == store.syncGeneration,
            store.localSpaces == nil || store.localSpaces?.store === store,
            store.canEdit, store.selection == selection,
            store.editor.request(original.id, in: store.workspace) == original
        else { throw AgentMessageInput.Failure.changed }
    }

    func review(_ edit: AgentDraftEdit, in store: WorkbenchStore) throws -> AgentEditReview {
        try checkUnchanged(in: store)
        guard let original else { throw AgentMessageInput.Failure.current }
        // Only the open editor accepts changes. A named test never switches tabs.
        guard store.selected == original else { throw AgentMessageInput.Failure.current }
        let updated = try edit.applying(to: original, profiles: store.workspace.authProfiles ?? [])
        // The ordinary editor refreshes inherited auth when a field changes. Don't let
        // a stale collection binding introduce an extra, unreviewed change here.
        var normalized = updated
        normalized.updateInheritedProfile(
            store.workspace.collections.first { $0.id == updated.collectionID }?.authProfileID)
        guard normalized == updated else { throw AgentMessageInput.Failure.changed }
        return AgentEditReview(target: self, edit: edit, original: original, updated: updated)
    }
}

extension WorkbenchStore {
    func applyAgentEdit(_ review: AgentEditReview) throws {
        try review.target.checkUnchanged(in: self)
        update(review.updated)
        guard selected == review.updated else { throw AgentMessageInput.Failure.changed }
    }
}

struct AgentEditReview {
    fileprivate let target: AgentEditTarget
    fileprivate let updated: RequestDraft
    fileprivate let title: String
    fileprivate let detail: String
    fileprivate let preview: String?

    fileprivate init(
        target: AgentEditTarget, edit: AgentDraftEdit, original: RequestDraft, updated: RequestDraft
    ) {
        self.target = target
        self.updated = updated
        // Display proposed text verbatim. Keep prior values, URLs and credentials out of chat.
        switch edit.change {
        case .body(let value, let type):
            let replacing = original.bodyMode == .text || !original.body.isEmpty
            title = replacing ? "Replace entire body" : "Add request body"
            detail = "\(type)  ·  \(value.utf8.count) bytes"
            preview = value.isEmpty ? nil : value
        case .removeBody:
            title = "Remove entire body"
            detail = "Clear the current payload (\(original.body.utf8.count) bytes)."
            preview = nil
        case .header(let name, let value):
            let replacing = original.headers.contains { $0.name.lowercased() == name.lowercased() }
            title = value == nil ? "Remove header" : replacing ? "Replace header" : "Add header"
            detail = name
            preview = value
        case .method(let method):
            title = "Change HTTP method"
            detail = "\(original.method.rawValue)  →  \(method.rawValue)"
            preview = nil
        }
    }
}

struct AgentEditReviewView: View {
    let review: AgentEditReview
    let cancel: () -> Void
    let apply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(review.title, systemImage: "pencil.and.list.clipboard")
                .font(.headline).foregroundStyle(RillPalette.accent)
            Text(verbatim: review.updated.name.isEmpty ? "Untitled request" : review.updated.name)
                .lineLimit(1).truncationMode(.middle)
            Text(verbatim: review.detail)
                .font(.callout.monospaced()).textSelection(.enabled)
            if let value = review.preview {
                ScrollView {
                    Text(verbatim: value)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 144)
                .padding(10)
                .background(RillPalette.canvas, in: RoundedRectangle(cornerRadius: 10))
            }
            Text("Rill saves this change automatically. Nothing will be sent to the API.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(RillButtonStyle())
                Button("Apply change", action: apply)
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
            }
        }
        .padding(16)
        .background(RillPalette.accent.opacity(0.045), in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).stroke(RillPalette.accent.opacity(0.3)))
    }
}
