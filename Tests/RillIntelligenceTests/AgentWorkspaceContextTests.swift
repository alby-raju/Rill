import XCTest

@testable import RillCore
@testable import RillIntelligence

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
    }
}
