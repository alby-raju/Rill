import CryptoKit
import Foundation

/// A read-only transcript has no route back into AgentConversation.History or AgentRun.
public struct SavedChat: Codable, Identifiable, Sendable, Equatable {
    public struct Turn: Codable, Identifiable, Sendable, Equatable {
        public let id: UUID
        public let date: Date
        public let question: String
        public let answer: String
        public let provider: String

        /// Only the display version of the question is eligible for storage. Do not accept
        /// raw drafts, file names, provider inputs, edit payloads or receipt destinations.
        public init(
            question: AgentConversation, answer: String, provider: AgentPlanner.Provider?
        ) {
            id = UUID()
            date = Date()
            self.question = question.display
            self.answer = answer
            // Explicit collection reviews are prepared locally without a model call.
            self.provider = provider?.rawValue ?? "Rill on this Mac"
        }
    }

    public let id: UUID
    public fileprivate(set) var turns: [Turn]
    public var title: String { turns.first?.question ?? "" }

    public func matches(_ search: String) -> Bool {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty
            || turns.contains {
                $0.question.localizedStandardContains(term)
                    || $0.answer.localizedStandardContains(term)
            }
    }
}

/// A private archive per local space. Never included in Workspace, checkpoints or sync.
/// Re-read under the workspace file lock before each mutation so a second window cannot
/// restore an old copy of a deleted conversation. The in-memory variant is for previews.
public actor ChatHistoryArchive {
    public static let chatLimit = 50
    public static let turnLimit = 200
    private static let maximumBytes = 8 * 1024 * 1024
    private static let defaultSpace = UUID(uuidString: "724788BB-C3BE-4364-9C1D-39443D455052")!
    private let location: URL?
    private let credentials: any CredentialStore
    private let account: UUID
    private var temporary: [SavedChat] = []

    public init(
        directory: URL?,
        credentials: any CredentialStore = KeychainCredentialStore(service: "app.rill.chat-history")
    ) {
        location = directory?.appendingPathComponent("chat-history.rill")
        account = directory.flatMap { UUID(uuidString: $0.lastPathComponent) } ?? Self.defaultSpace
        self.credentials = credentials
    }

    public func chats() throws -> [SavedChat] {
        guard let location else { return temporary }
        return try read(location).chats
    }

    public func append(_ turn: SavedChat.Turn, to id: UUID) throws {
        guard turn.question.utf8.count <= 4096, turn.answer.utf8.count <= 8192 else {
            throw WorkspaceError.tooLarge
        }
        try update { chats in
            var chat = SavedChat(id: id, turns: [])
            if let index = chats.firstIndex(where: { $0.id == id }) {
                chat = chats.remove(at: index)
            }
            chat.turns.append(turn)
            chats.insert(chat, at: 0)
            chats = Array(chats.prefix(Self.chatLimit))
            // Keep the newest complete question/answer pairs, including long conversations.
            var remaining = Self.turnLimit
            for i in chats.indices {
                if chats[i].turns.count > remaining {
                    chats[i].turns = Array(chats[i].turns.suffix(remaining))
                }
                remaining -= chats[i].turns.count
            }
            chats.removeAll { $0.turns.isEmpty }
        }
    }

    public func delete(_ id: UUID) throws {
        try update { chats in chats.removeAll { $0.id == id } }
    }

    public func clear() throws {
        guard let location else {
            temporary.removeAll()
            return
        }
        // Explicit deletion also works if the original Keychain item was lost. Never
        // traverse a directory or follow a link substituted for the archive.
        try WorkspaceFileLock.withLock(at: location) {
            if unlink(location.path) != 0 && errno != ENOENT { throw WorkspaceError.unavailable }
        }
    }

    private var context: Data { Data("rill.chat.v1/\(account.uuidString)".utf8) }

    private func key(create: Bool) throws -> SymmetricKey {
        let stored = try credentials.read(account)
        if create && stored.isEmpty {
            let key = SymmetricKey(size: .bits256)
            try credentials.write(
                key.withUnsafeBytes { Data($0).base64EncodedString() }, id: account)
            return key
        }
        guard let bytes = Data(base64Encoded: stored), bytes.count == 32 else {
            throw WorkspaceError.unavailable
        }
        return SymmetricKey(data: bytes)
    }

    private func read(_ url: URL) throws -> (chats: [SavedChat], key: SymmetricKey?) {
        guard let bytes = try BoundedFileInput.readPrivate(url, limit: Self.maximumBytes) else {
            return ([], nil)
        }
        let key = try key(create: false)
        let data = try AES.GCM.open(
            AES.GCM.SealedBox(combined: bytes), using: key, authenticating: context)
        let chats = try JSONDecoder().decode([SavedChat].self, from: data)
        return (chats, key)
    }

    private func update(_ change: (inout [SavedChat]) -> Void) throws {
        guard let location else {
            change(&temporary)
            return
        }
        try WorkspaceFileLock.withLock(at: location) {
            var (chats, previous) = try read(location)
            change(&chats)
            if chats.isEmpty {
                if previous != nil && unlink(location.path) != 0 {
                    throw WorkspaceError.unavailable
                }
                return
            }
            let key = try previous ?? key(create: true)
            let data = try JSONEncoder().encode(chats)
            guard let sealed = try AES.GCM.seal(data, using: key, authenticating: context).combined,
                sealed.count <= Self.maximumBytes
            else { throw WorkspaceError.tooLarge }
            try WorkspaceFile.atomicWrite(sealed, to: location, replaceExisting: previous != nil)
        }
    }
}
