import XCTest

@testable import RillCore

@MainActor final class ChatHistoryArchiveTests: XCTestCase {
    private func space() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func turn(_ answer: String) throws -> SavedChat.Turn {
        SavedChat.Turn(
            displayQuestion: AgentMessageInput.displayText(
                "Try https://hidden.example/private-route"),
            answer: answer, provider: "Apple Intelligence")
    }

    func testPrivateArchiveReopensWithOnlyDisplayQuestionsAndSearchableReplies() async throws {
        let directory = try space()
        let credentials = TestCredentials()
        let archive = ChatHistoryArchive(directory: directory, credentials: credentials)
        let id = UUID()
        let first = try turn("Check the HTTP status.")
        let next = SavedChat.Turn(
            displayQuestion: AgentMessageInput.displayText("What about retries?"),
            answer: "Consider exponential backoff.", provider: "IBM Bob")
        try await archive.append(first, to: id)
        try await archive.append(next, to: id)

        let file = directory.appendingPathComponent("chat-history.rill")
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
        let bytes = try Data(contentsOf: file)
        for text in [first.question, next.answer, "hidden.example", "private-route"] {
            XCTAssertNil(bytes.range(of: Data(text.utf8)))
        }
        let reopened = ChatHistoryArchive(directory: directory, credentials: credentials)
        let saved = try await reopened.chats()
        XCTAssertEqual(saved.map(\.id), [id])
        let chat = try XCTUnwrap(saved.first)
        XCTAssertEqual(chat.turns, [first, next])
        XCTAssertEqual(chat.title, "Try [server]")
        XCTAssertTrue(chat.matches("  RETRIES\n"))
        XCTAssertTrue(chat.matches("backoff"))
        XCTAssertFalse(chat.matches("hidden.example"))
        XCTAssertFalse(chat.matches("private-route"))
        XCTAssertEqual(credentials.count, 1)
    }

    func testInterleavedWindowsReadLatestTurnsAndRespectDeletionAcrossSpaces() async throws {
        let directory = try space()
        let credentials = TestCredentials()
        let first = ChatHistoryArchive(directory: directory, credentials: credentials)
        let second = ChatHistoryArchive(directory: directory, credentials: credentials)
        let other = ChatHistoryArchive(directory: try space(), credentials: credentials)
        let a = UUID()
        let b = UUID()
        try await first.append(turn("First"), to: a)
        try await second.append(turn("Second"), to: b)
        try await other.append(turn("Other space"), to: a)
        try await first.append(turn("Follow-up"), to: a)
        let merged = try await second.chats()
        XCTAssertEqual(merged.map(\.id), [a, b])
        XCTAssertEqual(merged.first?.turns.map(\.answer), ["First", "Follow-up"])
        XCTAssertEqual(credentials.nonemptyCount, 2)

        try await second.delete(a)
        try await first.append(turn("Still here"), to: b)
        let remaining = try await second.chats()
        XCTAssertEqual(remaining.map(\.id), [b])
        try await second.clear()
        let cleared = try await first.chats()
        XCTAssertTrue(cleared.isEmpty)
        let separate = try await other.chats()
        XCTAssertEqual(separate.first?.turns.map(\.answer), ["Other space"])
    }

    func testMemoryOnlyHistoryBoundsChatsAndKeepsNewestCompleteTurnsWithoutKeychain() async throws {
        let credentials = TestCredentials()
        credentials.failures(read: true, write: true)
        let archive = ChatHistoryArchive(directory: nil, credentials: credentials)
        let ids = (0...ChatHistoryArchive.chatLimit).map { _ in UUID() }
        let sample = try turn("Sample")
        for id in ids { try await archive.append(sample, to: id) }
        let saved = try await archive.chats()
        XCTAssertEqual(saved.map(\.id), Array(ids.dropFirst().reversed()))
        try await archive.clear()

        let id = UUID()
        for index in 0...ChatHistoryArchive.turnLimit {
            try await archive.append(turn("Answer \(index)"), to: id)
        }
        let recent = try await archive.chats()
        XCTAssertEqual(recent.map(\.id), [id])
        XCTAssertEqual(recent.first?.turns.count, ChatHistoryArchive.turnLimit)
        XCTAssertEqual(recent.first?.turns.first?.answer, "Answer 1")
        XCTAssertEqual(recent.first?.turns.last?.answer, "Answer \(ChatHistoryArchive.turnLimit)")
        XCTAssertEqual(credentials.count, 0)
    }

    func testUnavailableKeyOrUnreadableFileCannotSilentlyReplaceHistory() async throws {
        let directory = try space()
        let file = directory.appendingPathComponent("chat-history.rill")
        let credentials = TestCredentials()
        let archive = ChatHistoryArchive(directory: directory, credentials: credentials)
        let id = UUID()
        let sample = try turn("Original")
        try await archive.append(sample, to: id)
        func verifyRefusal() async throws {
            let before = try Data(contentsOf: file)
            do {
                _ = try await archive.chats()
                XCTFail("An unreadable archive appeared usable")
            } catch {}
            do {
                try await archive.append(sample, to: id)
                XCTFail("The writer replaced unreadable history")
            } catch {}
            XCTAssertEqual(try Data(contentsOf: file), before)
            XCTAssertEqual(credentials.count, 1)
        }

        credentials.failures(read: true)
        try await verifyRefusal()
        credentials.failures()
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try await verifyRefusal()
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let restored = try await archive.chats()
        XCTAssertEqual(restored.first?.turns, [sample])
        try Data("broken".utf8).write(to: file)
        try await verifyRefusal()
        credentials.failures(read: true)
        try await archive.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testFailedKeyCreationDoesNotWritePlaintextOrBlockRetry() async throws {
        let directory = try space()
        let credentials = TestCredentials()
        let archive = ChatHistoryArchive(directory: directory, credentials: credentials)
        let id = UUID()
        let sample = try turn("Private answer")
        credentials.failures(write: true)
        do {
            try await archive.append(sample, to: id)
            XCTFail("Saving succeeded without a key")
        } catch {}
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: directory.appendingPathComponent("chat-history.rill").path))
        credentials.failures()
        try await archive.append(sample, to: id)
        let saved = try await archive.chats()
        XCTAssertEqual(saved.first?.turns, [sample])
    }
}
