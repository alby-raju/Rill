import Foundation
import RillCore
import SwiftUI

/// The live conversation owns provider state. The library is a separate, local reader.
/// Only completed turns are committed, never a draft, an in-flight operation or its tools.
@MainActor
final class ChatLibrary: ObservableObject {
    private let archive: ChatHistoryArchive
    private let preferences: UserDefaults
    private let preference: String
    private var conversation = UUID()
    private var queue: Task<Void, Never>?
    private var reading = false
    private var pending: (question: AgentConversation, provider: AgentPlanner.Provider?)?
    let temporary: Bool
    @Published private(set) var saving: Bool
    @Published private(set) var chats: [SavedChat] = []
    @Published private(set) var loading = false
    @Published private(set) var issue: String?

    init(directory: URL?, preferences: UserDefaults) {
        temporary = directory == nil
        self.preferences = preferences
        preference = "agent.saveChatHistory." + (directory?.lastPathComponent ?? "preview")
        saving = directory == nil || (preferences.object(forKey: preference) as? Bool ?? true)
        archive = ChatHistoryArchive(directory: directory)
    }

    func startChat() {
        conversation = UUID()
        pending = nil
    }

    func setSaving(_ enabled: Bool) {
        guard saving != enabled else { return }
        startChat()
        saving = enabled
        if !temporary { preferences.set(enabled, forKey: preference) }
    }

    func begin(_ turn: AgentConversation, provider: AgentPlanner.Provider?) {
        pending = saving ? (turn, provider) : nil
    }

    func discardPending() {
        pending = nil
    }

    func complete(_ answer: String) {
        guard saving, let pending else { return }
        self.pending = nil
        let turn = SavedChat.Turn(
            question: pending.question, answer: answer, provider: pending.provider)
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
        if conversation == id { startChat() }
        enqueue(failure: "Couldn’t delete this chat. Try again.") { try await $0.delete(id) }
    }

    func clear() {
        startChat()
        enqueue(failure: "Couldn’t clear local history. Try again.") { try await $0.clear() }
    }

    // Keep writes, reads and deletions in user order, even during rapid New chat / Close.
    private func enqueue(
        failure: String, operation: @escaping @Sendable (ChatHistoryArchive) async throws -> Void
    ) {
        let previous = queue
        queue = Task { [archive] in
            await previous?.value
            do {
                try await operation(archive)
                if reading {
                    let result = try await archive.chats()
                    if reading { chats = result }
                }
                issue = nil
            } catch {
                issue = failure
            }
            loading = false
        }
    }

    func flush() async { await queue?.value }
}
