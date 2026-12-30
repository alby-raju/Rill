import XCTest

@testable import RillCore
@testable import RillIntelligence

final class AgentCatalogTests: XCTestCase {
    func testInspectionDescriptorsPreserveTheScopeOfReferences() throws {
        let tools = AgentCapability.workspaceInspections
        XCTAssertTrue(tools.allSatisfy { $0.effect == .inspect && !$0.supportsOffer })
        let turn = try AgentConversation(message: "Inspect Staging", capabilities: tools)
        func read(_ tool: String, target: String = "") throws -> AgentToolCall {
            let raw =
                #"{"action":"application","tool":"\#(tool)","target":"\#(target)","value":""}"#
            guard case .application(let call) = try turn.interpret(raw) else {
                throw ProposalFailure.response
            }
            return call
        }

        XCTAssertEqual(try read("listCollections").target, "")
        XCTAssertThrowsError(try read("listCollections", target: "Staging"))
        XCTAssertEqual(try read("listRequests", target: "$previous").reference, .previous)
        XCTAssertEqual(try read("inspectRequest", target: "$current").reference, .current)
        XCTAssertEqual(try read("inspectEnvironment", target: "Staging").target, "Staging")
        XCTAssertThrowsError(try read("inspectEnvironment", target: "$previous"))
        XCTAssertThrowsError(try read("inspectEnvironment", target: "Production"))
        XCTAssertThrowsError(try read("run-request"))
        XCTAssertEqual(tools.first { $0.id == "listRequests" }?.referenceKind, .collection)
        XCTAssertEqual(tools.first { $0.id == "inspectRequest" }?.referenceKind, .request)
    }

    func testWorkflowDescriptorsExposeTypedSelections() throws {
        let discovery = AgentCapabilityCatalog.discovery
        XCTAssertTrue(discovery.effects.isEmpty)
        XCTAssertEqual(discovery.inputs.map(\.name), ["file"])
        let workflows = AgentCapabilityCatalog.workflows
        XCTAssertEqual(Set(workflows.map(\.id)).count, workflows.count)
        for workflow in workflows {
            let names = workflow.inputs.map(\.name)
            XCTAssertEqual(Set(names).count, names.count, workflow.id)
            XCTAssertEqual(names.first, "file")
            XCTAssertEqual(names.last, "planID")
            XCTAssertEqual(names.contains("pointer"), workflow.format == "postman")
            XCTAssertEqual(names.contains("environmentID"), workflow.format == "native")
            XCTAssertEqual(names.contains("count"), workflow.operation == .load)
            XCTAssertTrue(workflow.effects.contains(.network), workflow.id)
            XCTAssertTrue(workflow.effects.contains(.credentials), workflow.id)
        }
    }

    func testReviewUsesTheAdvertisedOperationsAndLoadLimits() throws {
        let run = AgentIntent(kind: .run)
        let workflows = AgentCapabilityCatalog.workflows
        XCTAssertEqual(
            workflows.first { $0.id == "native-request" }?.operation,
            run.operation(isCollection: false))
        XCTAssertEqual(
            workflows.first { $0.id == "postman-folder" }?.operation,
            run.operation(isCollection: true))
        let load = try XCTUnwrap(workflows.first { $0.id == "native-load" })
        let count = try XCTUnwrap(load.inputs.first { $0.name == "count" }?.maximum)
        let concurrency = try XCTUnwrap(load.inputs.first { $0.name == "concurrency" }?.maximum)
        let maximum = AgentIntent(kind: .load, count: count, concurrency: concurrency)
        XCTAssertTrue(maximum.valid)
        XCTAssertEqual(maximum.operation(isCollection: false), load.operation)
        XCTAssertFalse(AgentIntent(kind: .load, count: count + 1).valid)
        XCTAssertFalse(AgentIntent(kind: .load, count: count, concurrency: concurrency + 1).valid)
        XCTAssertFalse(AgentIntent(kind: .load, count: 1, concurrency: 2).valid)
        XCTAssertFalse(AgentIntent(kind: .run, count: 2).valid)
    }
}
