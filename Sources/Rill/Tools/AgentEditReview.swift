import RillCore
import RillIntelligence
import SwiftUI

/// Local, revision-bound request snapshot. Never send this snapshot to the provider.
@MainActor
struct AgentEditTarget {
    private let owner: ObjectIdentifier
    private let generation: UUID
    private let secrets: UUID
    private let selection: UUID?
    let original: RequestDraft?

    init(_ store: WorkbenchStore, request: RequestDraft? = nil) {
        owner = ObjectIdentifier(store)
        generation = store.syncGeneration
        secrets = store.secretRevision
        selection = store.selection
        original = request ?? store.selected
    }

    func checkUnchanged(in store: WorkbenchStore) throws {
        guard let original else { throw AgentMessageInput.Failure.current }
        guard owner == ObjectIdentifier(store), generation == store.syncGeneration,
            secrets == store.secretRevision,
            store.localSpaces == nil || store.localSpaces?.store === store,
            store.canEdit, store.selection == selection,
            !store.editor.drafts.contains(where: { $0.id == original.id }),
            store.workspace.requests.first(where: { $0.id == original.id }) == original
        else { throw AgentMessageInput.Failure.changed }
    }

    func review(_ edit: AgentDraftEdit, in store: WorkbenchStore) throws -> AgentEditReview {
        try checkUnchanged(in: store)
        guard let original else { throw AgentMessageInput.Failure.current }
        let tls = store.workspace.tlsProfiles ?? []
        let updated: RequestDraft
        let choices: [TLSProfile]?
        if case .chooseTLSProfile = edit.change {
            choices = try edit.tlsChoices(
                for: original, profiles: tls, environment: store.environment)
            updated = original
        } else {
            choices = nil
            updated = try edit.applying(
                to: original, profiles: store.workspace.authProfiles ?? [], tlsProfiles: tls,
                environment: store.environment)
        }
        // The ordinary editor refreshes inherited auth when a field changes. Don't let
        // a stale collection binding introduce an extra, unreviewed change here.
        var normalized = updated
        let group = store.workspace.collections.first { $0.id == updated.collectionID }
        normalized.updateInheritedProfile(group?.authProfileID)
        guard normalized == updated else { throw AgentMessageInput.Failure.changed }
        return AgentEditReview(
            target: self, edit: edit, original: original, updated: updated, collection: group?.name,
            profiles: tls, choices: choices)
    }
}

extension WorkbenchStore {
    func applyAgentEdit(_ review: AgentEditReview) throws {
        try review.target.checkUnchanged(in: self)
        let updated = review.updated
        guard review.canApply, let original = review.target.original,
            let index = workspace.requests.firstIndex(where: { $0.id == original.id }),
            updated.id == original.id
        else { throw AgentMessageInput.Failure.changed }
        if review.changesTLS {
            guard (workspace.tlsProfiles ?? []) == review.profiles,
                try review.edit.applying(
                    to: original, tlsProfiles: review.profiles, environment: environment,
                    selectedTLSProfileID: review.selection) == updated
            else { throw AgentMessageInput.Failure.changed }
        }
        // The same autosave path serves open and closed requests. Keep the active tab intact.
        workspace.requests[index] = updated
    }
}

@MainActor final class AgentEditReview: ObservableObject {
    fileprivate let target: AgentEditTarget
    fileprivate let edit: AgentDraftEdit
    var field: TaskContext.EditField { TaskContext.EditField(edit) }
    fileprivate let profiles: [TLSProfile]
    fileprivate let choices: [TLSProfile]?
    private let duplicateTitles: Set<String>
    @Published var selection: UUID?
    private let proposed: RequestDraft
    fileprivate let requestTitle: String
    fileprivate let title: String
    fileprivate let detail: String
    fileprivate let preview: String?

    var updated: RequestDraft {
        var draft = proposed
        if let choice = choices?.first(where: { $0.id == selection }) {
            draft.tlsProfileID = choice.id
        }
        return draft
    }

    var canApply: Bool { choices == nil || updated.tlsProfileID != proposed.tlsProfileID }
    fileprivate var changesTLS: Bool {
        choices != nil || proposed.tlsProfileID != target.original?.tlsProfileID
    }
    fileprivate var profile: TLSProfile? {
        let id = updated.tlsProfileID
        return profiles.first { $0.id == id }
    }
    var requiresWorkbenchSend: Bool { profile?.identityReference != nil }

    fileprivate func profileTitle(_ profile: TLSProfile) -> String {
        let label = RunConsole.label(profile.name)
        guard duplicateTitles.contains(label.lowercased()) else { return label }
        return "\(label) · \(profile.id.uuidString.prefix(8))"
    }

    fileprivate static func policy(_ profile: TLSProfile?) -> String {
        let trust: String
        switch profile?.mode ?? .system {
        case .system: trust = "System trust"
        case .custom:
            trust =
                profile?.includeSystemRoots == true
                ? "System and custom certificates" : "Only custom certificates"
        case .insecure: trust = "Server verification off"
        }
        return profile?.identityReference != nil || profile?.requiresClientIdentity == true
            ? trust + " with a client certificate" : trust + " without a client certificate"
    }

    fileprivate init(
        target: AgentEditTarget, edit: AgentDraftEdit, original: RequestDraft,
        updated: RequestDraft,
        collection: String?, profiles: [TLSProfile], choices: [TLSProfile]?
    ) {
        self.target = target
        self.edit = edit
        self.proposed = updated
        self.profiles = profiles
        self.choices = choices
        let titles = Dictionary(grouping: profiles) { RunConsole.label($0.name).lowercased() }
        duplicateTitles = Set(titles.filter { $0.value.count > 1 }.keys)
        let name = original.name.isEmpty ? "Untitled request" : RunConsole.label(original.name)
        requestTitle = collection.map { RunConsole.label($0) + " › " + name } ?? name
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
        case .tlsProfile, .chooseTLSProfile:
            title =
                choices != nil
                ? "Choose a TLS profile"
                : updated.tlsProfileID == nil ? "Remove TLS profile" : "Set TLS profile"
            let current = profiles.first { $0.id == original.tlsProfileID }
            let name = current.map { RunConsole.label($0.name) } ?? "No profile"
            detail = "Now · \(name)\n\(Self.policy(current))"
            preview = nil
        }
    }
}

struct AgentEditReviewView: View {
    @PayloadTextSize private var payloadSize
    @EnvironmentObject private var store: WorkbenchStore
    @ObservedObject var review: AgentEditReview
    let cancel: () -> Void
    let apply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(review.title, systemImage: "pencil.and.list.clipboard")
                    .font(.headline).foregroundStyle(RillPalette.accent)
                if review.preview != nil {
                    Spacer()
                    PayloadZoom()
                }
            }
            Text(verbatim: review.requestTitle).fixedSize(horizontal: false, vertical: true)
            if review.changesTLS {
                tlsReview
            } else {
                Text(verbatim: review.detail)
                    .font(.callout.monospaced()).textSelection(.enabled)
            }
            if let value = review.preview {
                ScrollView {
                    Text(verbatim: value)
                        .font(.system(size: payloadSize, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 144)
                .padding(10)
                .background(RillPalette.canvas, in: RoundedRectangle(cornerRadius: 10))
            }
            if review.canApply {
                Text("Rill saves this change automatically. Nothing will be sent to the API.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Apply change", action: apply)
                    .buttonStyle(RillButtonStyle(emphasis: .primary))
                    .disabled(!review.canApply)
                    .rillControlProbe("chat.applyEdit")
                Button("Cancel", action: cancel).buttonStyle(RillButtonStyle())
            }
        }
        .padding(16)
        .background(RillPalette.accent.opacity(0.045), in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).stroke(RillPalette.accent.opacity(0.3)))
    }

    @ViewBuilder private var tlsReview: some View {
        Text(verbatim: review.detail).font(.callout).foregroundStyle(.secondary)
        if let choices = review.choices {
            if choices.isEmpty {
                Text("No other compatible TLS profiles. Add a verified profile, then ask again.")
                    .font(.callout)
            } else {
                RillSelect(
                    title: "Saved TLS profile",
                    value: review.canApply
                        ? review.profile.map(review.profileTitle) ?? "" : "Select a profile",
                    selection: $review.selection,
                    options: choices.map { (Optional($0.id), review.profileTitle($0)) })
            }
            Button("Manage TLS profiles…") {
                cancel()
                store.showTLS = true
            }.buttonStyle(.link)
        }
        if review.canApply {
            let name = review.profile.map(review.profileTitle) ?? "No profile"
            Text(verbatim: "After · \(name)\n\(AgentEditReview.policy(review.profile))")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            if review.requiresWorkbenchSend {
                Text("Send this request from Workbench to use its client certificate.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
