import Foundation
import XCTest

@testable import RillCore

final class APIParameterRecoveryTests: XCTestCase {
    private func load(_ parameter: String, inherited: Bool = false, override: String = "") throws
        -> APIDefinition
    {
        let spec = """
            openapi: 3.0.3
            info: {title: Library, version: '1'}
            servers: [{url: https://catalog.example.test}]
            paths:
              /health:
                get: {responses: {'200': {description: OK}}}
              /items:
                parameters: [\(inherited ? parameter : "")]
                get:
                  parameters: [\(inherited ? override : parameter)]
                  responses: {'200': {description: OK}}
            """
        return try APIDefinitionLoader.parse(Data(spec.utf8), location: "catalog.yaml")
    }
    private let style =
        "{name: tags, in: query, style: pipeDelimited, schema: {type: array, items: {type: string}}}"
    private let fixed = "{name: tags, in: query, example: all, schema: {type: string}}"

    func testOptionalStyleKeepsBothRequestsAndContract() throws {
        let api = try load(style)
        XCTAssertEqual(api.operations.map(\.key), ["GET /health", "GET /items"])
        let op = try XCTUnwrap(api.operations.last)
        XCTAssertEqual(op.parameterIssues.first?.reason, .representation)
        XCTAssertTrue(op.requiredSetup(signedIn: false).isEmpty)
        XCTAssertEqual(op.request.parameters.first?.enabled, false)
        XCTAssertTrue(try api.checkOperation(op.key).passed)
        var setup = APIRequestSetup(op)
        setup.parameters[0].enabled = true
        setup.parameters[0].value = "one|two"
        let enabled = try api.preparedExample(setup)
        XCTAssertFalse(try enabled.checkOperation(op.key).passed)
        let one = try api.exampleImport(for: op.key)
        XCTAssertEqual(one.operations.first?.parameterIssues.count, 1)
        let empty = Workspace()
        let plan = try APIImportPlan(api, current: empty, checkExamples: true)
        XCTAssertEqual(plan.summary.warnings, 1)
        XCTAssertEqual(plan.summary.ready, 1)
        XCTAssertEqual(plan.notes.entries[.parameter]?.first?.key, op.key)
        let saved = try plan.applying(to: empty)
        XCTAssertEqual(saved.requests.count, 2)
        XCTAssertTrue(saved.requests.allSatisfy { $0.apiLink?.checkContract == true })
        XCTAssertTrue(
            String(decoding: api.source.snapshot, as: UTF8.self).contains("pipeDelimited"))
        XCTAssertEqual(
            try WorkspaceFile.decode(WorkspaceFile.encode(saved)).requests, saved.requests)
    }

    func testOverrideRequiredBadExampleAndLimits() throws {
        let overridden = try load(style, inherited: true, override: fixed)
        XCTAssertTrue(overridden.operations.last!.parameterIssues.isEmpty)
        let api = try load(
            style.replacingOccurrences(of: "in: query", with: "in: query, required: true"),
            inherited: true)
        XCTAssertEqual(api.summary.needsSetup, 1)
        XCTAssertFalse(try XCTUnwrap(api.operations.last).requiredSetup(signedIn: false).isEmpty)
        XCTAssertFalse(try api.checkOperation("GET /items").passed)
        let bad = try load(
            "{name: limit, in: query, schema: {type: integer}, example: PRIVATE_VALUE}")
        let op = try XCTUnwrap(bad.operations.last)
        XCTAssertEqual(op.request.parameters.first?.enabled, false)
        XCTAssertFalse(op.gaps.joined().contains("PRIVATE_VALUE"))
        XCTAssertThrowsError(
            try load("{name: n, in: query, schema: {$ref: 'https://example.invalid/file'}}"))
        XCTAssertThrowsError(
            try load(
                (0...1000).map { "{name: p\($0), in: query, style: bogus}" }.joined(separator: ","))
        )
    }

    func testSwaggerJSONUnsupportedQueryAndNoUsableRequests() throws {
        func parse(_ parameter: String) throws -> APIDefinition {
            let json = """
                {"swagger":"2.0","host":"example.test","schemes":["https"],
                 "paths":{"/pets":{"get":{"parameters":[\(parameter)],"responses":{"200":{"description":"OK"}}}}}}
                """
            return try APIDefinitionLoader.parse(Data(json.utf8), location: "pets.json")
        }
        let warning = try parse(
            #"{"name":"tag","in":"query","type":"array","collectionFormat":"invalid"}"#)
        let plan = try APIImportPlan(warning, current: Workspace())
        XCTAssertEqual(plan.summary.warnings, 1)
        XCTAssertEqual(warning.operations.first?.request.parameters.first?.enabled, false)
        let broken = try parse(#"{"in":"path","required":true}"#)
        XCTAssertEqual(broken.summary.skipped, 1)
        XCTAssertThrowsError(try APIImportPlan(broken, current: Workspace())) {
            XCTAssertTrue($0 is APIImportProblem)
        }
    }

    func testLargeImportCountsSkippedOperationsAgainstLimit() throws {
        func parse(_ count: Int) throws -> APIDefinition {
            let paths = (0..<count).map { index in
                let parameter =
                    index < 120
                    ? #"{"in":"query"}"#
                    : #"{"name":"tag","in":"query","style":"unknown"}"#
                return
                    #""/p\#(index)":{"get":{"parameters":[\#(parameter)],"responses":{"200":{"description":"OK"}}}}"#
            }.joined(separator: ",")
            let json = """
                {"openapi":"3.0.3","servers":[{"url":"https://example.test"}],"paths":{\(paths)}}
                """
            return try APIDefinitionLoader.parse(Data(json.utf8), location: "large.json")
        }
        let api = try parse(2000)
        let current = Workspace()
        let plan = try APIImportPlan(api, current: current)
        XCTAssertEqual(plan.summary.skipped, 120)
        XCTAssertEqual(plan.summary.warnings, 1880)
        XCTAssertLessThanOrEqual(api.warnings.count, 100)
        XCTAssertEqual(try plan.applying(to: current).requests.count, 1880)
        XCTAssertThrowsError(try parse(2001)) { error in
            guard case SchemaError.limit = error else { return XCTFail("Expected limit") }
        }
    }

    func testSkippedRefreshPreservesLinkThroughReopenAndRepair() throws {
        let api = try load(fixed)
        let empty = Workspace()
        let before = try APIImportPlan(api, current: empty).applying(to: empty)
        let broken = try load("{in: query, required: true}")
        let refresh = try APIImportPlan(broken, current: before, refreshing: api.source.id)
        XCTAssertEqual(refresh.summary.skipped, 1)
        XCTAssertEqual(refresh.review.last?.definitionState, .skipped)
        var changed = before
        changed.requests[1].name = "Mine"
        XCTAssertThrowsError(try refresh.applying(to: changed))
        let saved = try refresh.applying(to: before)
        let reopened = try WorkspaceFile.decode(WorkspaceFile.encode(saved))
        XCTAssertEqual(reopened.requests.last, before.requests.last)
        let repaired = try APIImportPlan(api, current: reopened, refreshing: api.source.id)
        let after = try repaired.applying(to: reopened)
        XCTAssertEqual(after.requests.map(\.id), before.requests.map(\.id))
        let local = try APIImportPlan(broken, current: changed, refreshing: api.source.id).applying(
            to: changed)
        XCTAssertEqual(local.requests.last, changed.requests.last)
    }
}
