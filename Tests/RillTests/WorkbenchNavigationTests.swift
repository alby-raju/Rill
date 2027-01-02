import RillCore
import XCTest

@testable import Rill

@MainActor final class WorkbenchNavigationTests: XCTestCase {
    private struct Credentials: CredentialStore {
        func read(_ id: UUID) -> String { "" }
        func write(_ value: String, id: UUID) throws { throw WorkspaceError.unavailable }
    }

    private func withStore(_ check: (WorkbenchStore) async throws -> Void) async throws {
        let name = "app.rill.store-tests." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: name))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            preferences.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: directory)
        }
        var workspace = Workspace()
        workspace.requests = (0..<3).map { index in
            var draft = RequestDraft()
            draft.name = "Same name"
            draft.url = "https://example.invalid/\(index)"
            return draft
        }
        try WorkspaceFile.encode(workspace).write(
            to: directory.appendingPathComponent("workspace.json"))
        let store = WorkbenchStore(
            storageDirectory: directory, preferences: preferences,
            credentials: Credentials())
        defer { store.leaveWorkspace() }
        for _ in 0..<300 where store.loading { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(store.error)
        guard store.canEdit, store.workspace.requests.count == 3 else {
            return XCTFail("Isolated workspace did not open")
        }
        try await check(store)
    }

    func testRapidSwitchRejectsLateFieldCommitAndInvalidatesSearch() async throws {
        try await withStore { store in
            let a = store.workspace.requests[0]
            let b = store.workspace.requests[1]
            store.selection = a.id
            let field = store.binding(for: a)
            store.selection = b.id
            field.wrappedValue.url += "/late"
            XCTAssertEqual(store.selected, b)
            XCTAssertEqual(store.request(a.id), a)
            store.search = "revised"
            XCTAssertNil(store.sidebar.request(a.id))
            store.selection = a.id
            field.wrappedValue.url += "/revised"
            XCTAssertEqual(store.sidebar.request(a.id)?.url, a.url + "/revised")
            store.selection = b.id
            store.selection = a.id
            XCTAssertEqual(store.selected?.url, a.url + "/revised")
            XCTAssertEqual(store.editor.openTabs.filter { $0 == a.id }.count, 1)
            let saved = await store.savePendingChanges()
            XCTAssertTrue(saved)
        }
    }

    func testMultiSelectionAndIndexAfterReplacement() async throws {
        try await withStore { store in
            let requests = store.workspace.requests
            let ids = Set(requests.prefix(2).map(\.id))
            store.selection = requests[0].id
            store.selectedRequestRows = ids
            store.selection = requests[1].id
            XCTAssertEqual(store.selectedRequestRows, ids)
            store.selection = requests[2].id
            XCTAssertEqual(store.selectedRequestRows, [requests[2].id])
            store.workspace.requests.removeFirst()
            XCTAssertNil(store.library.request(requests[0].id))
            XCTAssertEqual(store.library.index(of: requests[2].id), 1)
            store.workspace.requests = requests
            XCTAssertEqual(store.library.index(of: requests[2].id), 2)
            let saved = await store.savePendingChanges()
            XCTAssertTrue(saved)
        }
    }

    func testLegacyDuplicateIDsUseFirstLocationAndRejectStaleIndex() {
        let first = RequestDraft()
        var duplicate = first
        duplicate.name = "Duplicate"
        var library = RequestLibraryIndex([first, duplicate])
        XCTAssertEqual(library.request(first.id), first)
        XCTAssertFalse(library.replace(duplicate, at: 1))
        duplicate.collectionID = UUID()
        XCTAssertFalse(library.replace(duplicate, at: 0))
        XCTAssertEqual(library.request(first.id), first)
    }
}
