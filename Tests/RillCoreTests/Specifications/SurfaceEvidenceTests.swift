import Foundation
import XCTest

@testable import RillCore

final class SurfaceEvidenceTests: XCTestCase {
    func testX01NativeAndPostmanDispositionsStayWithTheirRequest() throws {
        var incoming = Workspace.starter
        incoming.requests[0].credential = "private-marker"
        incoming.requests[0].bodyMode = .binary
        incoming.requests[0].preHook = RequestHook()
        let current = Workspace.starter
        let native = try WorkspaceImportPlan(incoming: incoming, current: current)
        XCTAssertEqual(
            native.preview.requestFindings,
            [[.remapped, .missingUpload, .hooksDisabled, .credentialOmitted]])
        let data = Data(
            #"""
            {
              "info": {"name":"Test","schema":"https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},
              "item":[
                {"name":"Group","event":[{"listen":"test","script":{"exec":["private-marker"]}}],
                 "item":[{"name":"Example","request":{"method":"GET","url":"https://example.test","proxy":{}}}]},
                {"name":"Example","request":{"method":"GET","url":"https://example.test"}}
              ]
            }
            """#.utf8)
        let source = try PostmanImporter.parse(data)
        let foreign = try ForeignImportPlan(source, current: current)
        XCTAssertEqual(
            foreign.preview.requestFindings,
            [[.remapped, .scriptsOmitted, .transportOmitted], [.remapped]])
        XCTAssertEqual(foreign.preview.requestNames, ["Example", "Example"])
        XCTAssertFalse(String(describing: foreign.preview).contains("private-marker"))
        XCTAssertEqual(current.requests.count, 1)
        XCTAssertTrue(current.history.isEmpty)
    }

    func testX01BrunoInsomniaHTTPieAndCommandInputsRemainOffline() throws {
        let bru = """
            meta {
              name: Request
              type: http
              seq: 1
            }
            post {
              url: https://example.test
              body: multipart-form
              auth: none
            }
            body:multipart-form {
              file: @file(/never/read/private-marker)
            }
            script:pre-request {
              throw Error('private-marker')
            }
            """
        let bruno = try BrunoImporter.parse(
            [ImportFile(path: "request.bru", data: Data(bru.utf8))], standalone: true)
        let plan = try ForeignImportPlan(bruno, current: Workspace())
        XCTAssertEqual(
            plan.preview.requestFindings, [[.remapped, .missingUpload, .scriptsDisabled]])
        XCTAssertFalse(String(describing: plan.preview).contains("private-marker"))
        let yaml = """
            type: collection.insomnia.rest/5.0
            schema_version: "5.1"
            name: Test
            collection:
              - name: Read
                method: GET
                url: https://example.test
                scripts:
                  afterResponse: "throw Error('private-marker');"
            """
        let insomnia = try InsomniaImporter.parse(Data(yaml.utf8))
        XCTAssertEqual(
            try ForeignImportPlan(insomnia, current: Workspace()).preview.requestFindings,
            [[.remapped, .scriptsDisabled]])
        let desktop = try HTTPieDesktopImporter.parse(
            Data(
                #"""
                {"meta":{"format":"httpie","version":"1.0.0","contentType":"request"},
                 "entry":{"name":"Test","method":"GET","url":"https://example.test",
                          "headers":[],"queryParams":[],"pathParams":[],"auth":{"type":"none"},"body":{"type":"none"}}}
                """#.utf8))
        XCTAssertEqual(
            try ForeignImportPlan(desktop, current: Workspace()).preview.requestFindings,
            [[.remapped]])
        let command = try CommandImporter.parse(
            "curl https://example.test --data-binary @/never/read/private-marker")
        XCTAssertEqual(command.request.binaryFile?.fileID, 0)
        let har = try HARImporter.parse(
            Data(
                #"""
                {"log":{"version":"1.2","entries":[{"request":{"method":"GET","url":"https://example.test","headers":[]},
                  "response":{"content":{"text":"private-marker"}}}]}}
                """#.utf8))
        XCTAssertFalse(String(describing: har).contains("private-marker"))
    }

    func testX02RemovedOperationKeepsEditedRequestAndNeverRebindsSameNameMock() throws {
        func definition(_ path: String, required: Bool) throws -> APIDefinition {
            let requiredKeys = required ? #"["id"]"# : "[]"
            let source = """
                {"openapi":"3.0.0","info":{"title":"Orders"},"servers":[{"url":"https://example.test"}],
                "paths":{"\(path)":{"get":{"summary":"Read","responses":{"200":{"description":"OK",
                "content":{"application/json":{"schema":{"type":"object","properties":{"id":{"type":"integer"}},"required":\(requiredKeys)}}}}}}}}}
                """
            return try APIDefinitionLoader.parse(Data(source.utf8), location: "api.json")
        }
        let initial = try definition("/orders", required: true)
        var workspace = try APIImportPlan(initial, current: Workspace()).applying(to: Workspace())
        let route = try XCTUnwrap(DefinitionMocks.routes(initial, seed: 0).first)
        workspace.mockProjects = [MockProject(routes: [route])]
        workspace.requests[0].body = "private-marker"
        workspace.requests[0].assertions = [ResponseAssertion()]
        workspace.requests[0].extractions = [ResponseExtraction()]
        let prior = workspace.requests[0]
        let relaxed = try APIImportPlan(
            definition("/orders", required: false), current: workspace,
            refreshing: initial.source.id)
        XCTAssertEqual(relaxed.review.first?.definitionState, .changed)
        XCTAssertEqual(relaxed.review.first?.linkedRequestID, prior.id)
        let plan = try APIImportPlan(
            definition("/history", required: false), current: workspace,
            refreshing: initial.source.id)
        let removed = try XCTUnwrap(plan.review.first { $0.definitionState == .removed })
        XCTAssertEqual(removed.linkedRequestID, prior.id)
        XCTAssertTrue(removed.contractEnabled)
        XCTAssertEqual(removed.enabledChecks, 2)
        XCTAssertEqual(removed.captureIDs, prior.extractions?.map(\.id))
        XCTAssertEqual(removed.mocks.map(\.routeID), [route.id])
        let added = try XCTUnwrap(plan.review.first { $0.definitionState == .added })
        XCTAssertNil(added.linkedRequestID)
        XCTAssertTrue(added.mocks.isEmpty)
        let applied = try plan.applying(to: workspace)
        let preserved = try XCTUnwrap(applied.requests.first { $0.id == prior.id })
        XCTAssertNil(preserved.apiLink)
        XCTAssertEqual(preserved.body, prior.body)
        XCTAssertEqual(applied.mockProjects, workspace.mockProjects)
        XCTAssertTrue(applied.requests.filter { $0.id != prior.id }.allSatisfy { $0.body.isEmpty })
    }

    func testX03SyntheticNegativeFailsOnlyNamedAssertionWithoutReadingPayload() throws {
        var draft = RequestDraft()
        draft.url = "https://private-marker.example.test"
        draft.body = "private-marker"
        draft.method = .DELETE
        var check = ResponseAssertion()
        check.kind = .jsonEquals
        check.selector = "$.ok"
        check.expected = "true"
        var unknown = check
        unknown.id = UUID()
        unknown.selector = "$.private-marker"
        draft.assertions = [unknown, check]
        let examples = MockResponseFixture.negativeExamples(for: draft)
        XCTAssertEqual(examples.count, 1)
        let example = try XCTUnwrap(examples.first)
        XCTAssertEqual(example.id, check.id)
        XCTAssertEqual(example.ordinal, 2)
        XCTAssertEqual(example.route.method, .GET)
        XCTAssertEqual(example.route.body, #"{"ok":false}"#)
        XCTAssertFalse(String(describing: example).contains("private-marker"))
        let response = ResponseRuleSuggestions.example(
            for: draft, status: example.route.status, body: example.route.body)
        XCTAssertEqual(ResponseRules.evaluate([check], response: response).map(\.passed), [false])
    }
}
