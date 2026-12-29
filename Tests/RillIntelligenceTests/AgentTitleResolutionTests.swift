import XCTest

@testable import RillCore
@testable import RillIntelligence

final class AgentTitleResolutionTests: XCTestCase {
    private func request(_ name: String, in group: RequestCollection? = nil) -> RequestDraft {
        var request = RequestDraft(collectionID: group?.id)
        request.name = name
        return request
    }

    private func resolve(
        _ text: String, name: String, source: String = "named", parent: String = "",
        in workspace: Workspace
    ) throws -> AgentWorkspaceContext.TitleMatch {
        let turn = try AgentConversation(message: text, workspace: workspace)
        let proposal =
            #"{"action":"workspace","operation":"run","source":"\#(source)","name":"\#(name)","collection":"\#(parent)"}"#
        guard case .workspace(let action) = try turn.interpret(proposal) else {
            throw ProposalFailure.response
        }
        return AgentWorkspaceContext.resolve(action, in: turn, workspace: workspace)
    }

    func testExactUserTitleResolvesAcrossKindsOnlyWhenUnique() throws {
        var workspace = Workspace()
        let group = RequestCollection(name: "Stocks")
        let unfiled = request("March figures")
        workspace.collections = [group]
        workspace.requests = [unfiled]
        XCTAssertEqual(
            try resolve("Try “March figures”", name: "MARCH FIGURES", in: workspace),
            .unique(.request(unfiled.id)))
        XCTAssertEqual(
            try resolve("Try Stocks", name: "stocks", in: workspace),
            .unique(.collection(group.id)))
        var same = request("Stocks")
        same.id = group.id
        workspace.requests.append(same)
        XCTAssertEqual(try resolve("Try Stocks", name: "Stocks", in: workspace), .ambiguous)
        XCTAssertEqual(
            try resolve("Try Stocks", name: "Stocks", source: "request", in: workspace),
            .unique(.request(same.id)))
        XCTAssertEqual(
            try resolve("Try Stocks", name: "Stocks", source: "collection", in: workspace),
            .unique(.collection(group.id)))
    }

    func testQualifiedRequestRequiresTwoGroundedTitlesAndAUniqueParent() throws {
        var workspace = Workspace()
        let group = RequestCollection(name: "Inventory archive")
        let other = RequestCollection(name: "Warehouse")
        let member = request("Inventory", in: group)
        workspace.collections = [group, other]
        workspace.requests = [member, request("inventory", in: other), request("Inventory")]
        let text = "Run Inventory in Inventory archive"
        func match() throws -> AgentWorkspaceContext.TitleMatch {
            try resolve(text, name: member.name, parent: group.name, in: workspace)
        }
        XCTAssertEqual(try resolve(text, name: member.name, in: workspace), .ambiguous)
        XCTAssertEqual(try match(), .unique(.request(member.id)))
        XCTAssertEqual(
            try resolve(
                "Try Inventory archive", name: member.name, parent: group.name, in: workspace),
            .invalid)
        XCTAssertEqual(
            try resolve("Try Inventory", name: member.name, parent: group.name, in: workspace),
            .invalid)
        workspace.requests.removeFirst()
        XCTAssertEqual(try match(), .missing)
        workspace.requests.append(member)
        workspace.collections.append(RequestCollection(name: "inventory ARCHIVE"))
        XCTAssertEqual(try match(), .ambiguous)
        workspace.collections.removeLast()
        workspace.requests.append(request("Inventory", in: group))
        XCTAssertEqual(try match(), .ambiguous)
    }

    func testUnresolvedTitleCannotUseSoleItemOrGeneratedPlaceholder() throws {
        var workspace = Workspace()
        workspace.requests = [request("Delta records")]
        XCTAssertEqual(try resolve("Try Delta", name: "Delta", in: workspace), .missing)
        XCTAssertEqual(try resolve("Try Delta", name: "Delta records", in: workspace), .invalid)
        XCTAssertEqual(try resolve("Try it", name: "", source: "request", in: workspace), .invalid)
        XCTAssertEqual(
            try resolve(
                "Try Delta records", name: "Delta records", source: "collection", in: workspace),
            .missing)
        workspace.requests = [request("the selected server"), request("file")]
        XCTAssertEqual(
            try resolve("Run https://example.test", name: "the selected server", in: workspace),
            .invalid)
        XCTAssertEqual(try resolve("Run archive.json", name: "file", in: workspace), .invalid)
    }

    func testTruncatedTitleCannotBindPrefixSuffixOrInteriorWords() throws {
        var workspace = Workspace()
        let short = request("Invoice")
        let long = request("Invoice archive")
        workspace.requests = [short, long, request("Latest invoice"), request("Old invoice list")]
        for text in ["Try Invoice archive", "Run Latest Invoice", "Inspect “Old invoice list”"] {
            XCTAssertEqual(try resolve(text, name: short.name, in: workspace), .ambiguous)
        }
        XCTAssertEqual(
            try resolve("Try Invoice archive", name: long.name, in: workspace),
            .unique(.request(long.id)))
        XCTAssertEqual(
            try resolve("Run “Invoice” archive", name: short.name, in: workspace),
            .unique(.request(short.id)))
        XCTAssertEqual(
            try resolve(
                "Run Invoice after reviewing Invoice archive", name: short.name, in: workspace),
            .unique(.request(short.id)))
    }

    func testLongerTitlesAreScopedByKindAndAnIndependentlyGroundedParent() throws {
        var workspace = Workspace()
        let team = RequestCollection(name: "Team")
        let archive = RequestCollection(name: "Team archive")
        let teamRequest = request("Team", in: team)
        let short = request("Invoice", in: team)
        workspace.collections = [team, archive]
        workspace.requests = [teamRequest, short]
        let text = "Run Team archive"
        XCTAssertEqual(
            try resolve(text, name: "Team", source: "collection", in: workspace), .ambiguous)
        XCTAssertEqual(
            try resolve(text, name: "Team", source: "request", in: workspace),
            .unique(.request(teamRequest.id)))
        workspace.requests.append(request("Invoice archive", in: archive))
        XCTAssertEqual(
            try resolve(
                "Run Invoice archive in Team", name: "Invoice", parent: "Team", in: workspace),
            .unique(.request(short.id)))
        XCTAssertEqual(
            try resolve(
                "In Team archive, run Invoice", name: "Invoice", parent: "Team", in: workspace),
            .ambiguous)
        workspace.requests.append(request("Invoice archive", in: team))
        XCTAssertEqual(
            try resolve(
                "Run Invoice archive in Team", name: "Invoice", parent: "Team", in: workspace),
            .ambiguous)
    }

    func testNamedApplicationSubjectChecksTheLiveInventoryForLongerTitles() throws {
        var workspace = Workspace()
        let short = request("Invoice")
        workspace.requests = [short]
        let tool = AgentCapability(
            "duplicateRequest", "Copy", arguments: .target, referenceKind: .request)
        func proposal(_ text: String) throws -> AgentToolCall {
            let turn = try AgentConversation(message: text, capabilities: [tool])
            guard
                case .application(let call) = try turn.interpret(
                    #"{"action":"application","tool":"duplicateRequest","target":"Invoice","value":""}"#
                )
            else { throw ProposalFailure.response }
            return call
        }
        let truncated = try proposal("Copy Invoice archive")
        XCTAssertEqual(
            AgentWorkspaceContext.resolve(truncated, kind: .request, in: workspace),
            .unique(.request(short.id)))
        workspace.requests.append(request("Invoice archive"))
        XCTAssertEqual(
            AgentWorkspaceContext.resolve(truncated, kind: .request, in: workspace), .ambiguous)
        XCTAssertEqual(
            try AgentWorkspaceContext.resolve(
                proposal("Copy 'Invoice'"), kind: .request, in: workspace),
            .unique(.request(short.id)))
    }

    func testApplicationTitleLookupRejectsUnsafeAndAmbiguousLabels() {
        var workspace = Workspace()
        let title = String(repeating: "A", count: 129)
        let draft = request("Café")
        workspace.requests = [draft, request(title), request("Bill\u{202E}ing")]
        func lookup(_ name: String) -> AgentWorkspaceContext.TitleMatch {
            AgentWorkspaceContext.resolve(
                named: name, kind: .request, in: workspace, literals: name)
        }
        XCTAssertEqual(lookup("CAFÉ"), .unique(.request(draft.id)))
        XCTAssertEqual(lookup("Cafe"), .missing)
        XCTAssertEqual(lookup(""), .invalid)
        XCTAssertEqual(lookup(title), .invalid)
        XCTAssertEqual(lookup("Bill\u{202E}ing"), .invalid)
        workspace.requests.append(request("Café"))
        XCTAssertEqual(lookup("Café"), .ambiguous)
    }
}
