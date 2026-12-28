import XCTest

@testable import RillCore

final class AgentWorkspaceContextTests: XCTestCase {
    private typealias Target = AgentWorkspaceContext.Target

    private func request(_ name: String, in collection: RequestCollection? = nil) -> RequestDraft {
        var draft = RequestDraft(collectionID: collection?.id)
        draft.name = name
        return draft
    }

    func testTypedIDsAndOrderIncludeEmptyGroupsAndUnfiledRequests() {
        var work = Workspace()
        let empty = RequestCollection(name: "Empty")
        let group = RequestCollection(name: "Boobo")
        let unfiled = request("Aha copy")
        var draft = request("Ahaa", in: group)
        draft.id = group.id
        work.collections = [empty, group]
        work.requests = [unfiled, draft]
        let index = AgentWorkspaceContext(workspace: work)
        XCTAssertEqual(
            index.targets,
            [
                .collection(empty.id), .collection(group.id), .request(draft.id),
                .request(unfiled.id),
            ])
        XCTAssertEqual(index.name(of: .request(group.id)), draft.name)
        XCTAssertEqual(index.name(of: .collection(group.id)), group.name)
        XCTAssertEqual(index.collection(of: .request(draft.id)), .collection(group.id))
        XCTAssertNil(index.collection(of: .request(unfiled.id)))
        XCTAssertTrue(index.contains(.request(unfiled.id)))
        XCTAssertFalse(index.contains(.collection(unfiled.id)))
        XCTAssertEqual(index.matches(name: "Boobo"), [.collection(group.id)])
        XCTAssertEqual(index.matches(name: "Ahaa"), [.request(draft.id)])
    }

    func testSameTitlesRemainAmbiguousUntilScopedByKindOrCollection() {
        var work = Workspace()
        let north = RequestCollection(name: "North")
        let south = RequestCollection(name: "South")
        let sameName = RequestCollection(name: "Lógin")
        let first = request("Login", in: north)
        let second = request("LOGIN", in: south)
        let longer = request("Login history")
        work.collections = [north, south, sameName]
        work.requests = [second, longer, first]
        let index = AgentWorkspaceContext(workspace: work)
        let requests: [Target] = [.request(first.id), .request(second.id)]
        XCTAssertEqual(index.matches(name: "login"), requests + [.collection(sameName.id)])
        XCTAssertEqual(index.matches(name: "login", kind: .request), requests)
        XCTAssertEqual(index.matches(name: "login", kind: .collection), [.collection(sameName.id)])
        XCTAssertEqual(index.matches(name: "login", collection: "  SOUTH "), [.request(second.id)])
        XCTAssertEqual(index.matches(name: "login", collection: "unknown"), [])
        XCTAssertEqual(index.matches(name: "login", collection: " "), [])
        XCTAssertEqual(index.matches(name: "login", kind: .collection, collection: "North"), [])
        XCTAssertTrue(index.isExact(.collection(sameName.id), name: "LOGIN"))
    }

    func testPartialAndSimilarTitlesAreSuggestionsOnly() {
        var work = Workspace()
        let group = RequestCollection(name: "Boobo")
        let first = request("Account - Login API", in: group)
        let second = request("Login API South", in: group)
        work.collections = [group]
        work.requests = [first, second]
        let index = AgentWorkspaceContext(workspace: work)
        XCTAssertEqual(index.matches(name: "login"), [.request(first.id), .request(second.id)])
        XCTAssertFalse(index.isExact(.request(first.id), name: "login"))
        XCTAssertEqual(index.matches(name: "login account"), [.request(first.id)])
        XCTAssertTrue(index.isExact(.request(second.id), name: " Login    API South "))
        for suggestion in ["BooboX", "Bobo", "Booob", "Booba"] {
            XCTAssertEqual(index.matches(name: suggestion), [.collection(group.id)], suggestion)
            XCTAssertFalse(index.isExact(.collection(group.id), name: suggestion))
        }
        XCTAssertEqual(index.matches(name: "Bobo", kind: .request), [])
        XCTAssertEqual(index.matches(name: "Other"), [])
    }

    func testOnlyNamesAreIndexedAndOversizedTitlesCannotMatchByTruncation() {
        var work = Workspace()
        let prefix = String(repeating: "x", count: 1024)
        var long = request(prefix + "more")
        long.url = "https://private.example.test/hidden"
        long.body = "payload"
        work.requests = [long, request(" ")]
        let index = AgentWorkspaceContext(workspace: work)
        for query in ["", "  ", "hidden", "private", "payload", prefix, long.name] {
            XCTAssertEqual(index.matches(name: query), [])
            XCTAssertFalse(index.isExact(.request(long.id), name: query))
        }
        XCTAssertTrue(index.contains(.request(long.id)))
    }
}
