import Foundation
import RillCore
import RillIntelligence
import RillProviders
import SwiftUI

/// The live conversation owns provider state. The library is a separate, local reader.
/// Only completed turns are committed, never a draft, an in-flight operation or its tools.
@MainActor
final class ChatLibrary: ObservableObject {
    private let archive: ChatHistoryArchive
    private let preferences: UserDefaults
    private let preference: String
    private var conversation = UUID()
    /// Serialize mutations across windows without sharing their pending questions or authority.
    @MainActor final class Group {
        var queue: Task<Void, Never>?
        let libraries = NSHashTable<ChatLibrary>.weakObjects()
    }
    private let group: Group
    private var reading = false
    /// Capture before consent or inference. Pausing, clearing and deleting rotate the
    /// conversation, so resuming recording can never make an older turn eligible.
    var recording: UUID? { saving ? conversation : nil }

    struct Submission {
        let turn: UUID
        fileprivate let recording: UUID?
        fileprivate let question: String
        fileprivate let provider: String?

        init(_ turn: AgentConversation, provider: AgentPlanner.Provider?, recording: UUID?) {
            self.turn = turn.id
            self.recording = recording
            question = turn.display
            self.provider = provider?.rawValue
        }
    }
    let temporary: Bool
    @Published private(set) var saving: Bool
    @Published private(set) var chats: [SavedChat] = []
    @Published private(set) var loading = false
    @Published private(set) var issue: String?

    init(directory: URL?, preferences: UserDefaults, group: Group) {
        self.group = group
        temporary = directory == nil
        self.preferences = preferences
        preference = "agent.saveChatHistory." + (directory?.lastPathComponent ?? "preview")
        saving = directory == nil || (preferences.object(forKey: preference) as? Bool ?? true)
        archive = ChatHistoryArchive(directory: directory)
        group.libraries.add(self)
    }

    func startChat() {
        conversation = UUID()
    }

    func setSaving(_ enabled: Bool) {
        guard saving != enabled else { return }
        if !temporary { preferences.set(enabled, forKey: preference) }
        for library in group.libraries.allObjects {
            library.startChat()
            library.saving = enabled
        }
    }

    func complete(_ answer: String, for submission: Submission) {
        guard saving, submission.recording == conversation else { return }
        let turn = SavedChat.Turn(
            displayQuestion: submission.question, answer: answer, provider: submission.provider)
        let id = conversation
        enqueue(failure: "Couldn’t save that reply. It’s still in the current chat.") {
            try await $0.append(turn, to: id)
        }
    }

    func open() {
        reading = true
        loading = true
        enqueue(failure: "Couldn’t open local history. Check Keychain access and try again.") { _ in
        }
    }

    func close() {
        reading = false
        chats = []
    }

    func delete(_ id: UUID) {
        for library in group.libraries.allObjects where library.conversation == id {
            library.startChat()
        }
        enqueue(failure: "Couldn’t delete this chat. Try again.") { try await $0.delete(id) }
    }

    func clear() {
        for library in group.libraries.allObjects { library.startChat() }
        enqueue(failure: "Couldn’t clear local history. Try again.") { try await $0.clear() }
    }

    // Keep writes, reads and deletions in user order, even during rapid New chat / Close.
    private func enqueue(
        failure: String, operation: @escaping @Sendable (ChatHistoryArchive) async throws -> Void
    ) {
        let previous = group.queue
        group.queue = Task { [archive] in
            await previous?.value
            do {
                try await operation(archive)
                let readers = group.libraries.allObjects.filter(\.reading)
                if !readers.isEmpty {
                    let result = try await archive.chats()
                    for reader in readers where reader.reading { reader.chats = result }
                }
                issue = nil
            } catch {
                issue = failure
            }
            loading = false
        }
    }

    func flush() async { await group.queue?.value }
}

#if DEBUG
    extension ChatLibrary {
        /// The caller runs this in the isolated history walkthrough. No preferences,
        /// archive files or credentials are read by these in-memory libraries.
        static func verifySubmissionPrivacy() async throws {
            let group = Group()
            let library = ChatLibrary(
                directory: nil, preferences: RillPreview.preferences, group: group)
            let peer = ChatLibrary(
                directory: nil, preferences: RillPreview.preferences, group: group)
            let question = try AgentConversation(message: "Run https://private.invalid/hidden")
            func submit() -> Submission {
                Submission(question, provider: .device, recording: library.recording)
            }
            let interrupted = submit()
            peer.setSaving(false)
            let paused = submit()
            peer.setSaving(true)
            library.complete("Interrupted", for: interrupted)
            library.complete("Paused", for: paused)
            let review = submit()
            let followUp = try AgentConversation(message: "What does it do?")
            library.complete(
                "Explanation", for: .init(followUp, provider: .device, recording: library.recording)
            )
            library.complete("Approved", for: review)
            await library.flush()
            let saved = try await library.archive.chats()
            guard saved.count == 1, let chat = saved.first,
                chat.turns.map(\.question) == ["What does it do?", "Run [server]"],
                chat.turns.map(\.answer) == ["Explanation", "Approved"]
            else { throw CocoaError(.coderInvalidValue) }

            let deleted = submit()
            library.delete(chat.id)
            library.complete("Late deleted reply", for: deleted)
            await library.flush()
            guard try await library.archive.chats().isEmpty else {
                throw CocoaError(.coderInvalidValue)
            }
            let cleared = submit()
            library.clear()
            library.complete("Late cleared reply", for: cleared)
            await library.flush()
            guard try await library.archive.chats().isEmpty else {
                throw CocoaError(.coderInvalidValue)
            }
        }
    }
#endif
