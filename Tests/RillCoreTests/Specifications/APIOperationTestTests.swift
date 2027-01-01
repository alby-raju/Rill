import XCTest

@testable import RillCore

final class APIOperationTestTests: XCTestCase {
    private func fixture() throws -> APIDefinition {
        let input = """
            openapi: 3.0.3
            info: {title: Inventory}
            components:
              schemas:
                Stock:
                  type: object
                  required: [count]
                  properties:
                    count: {type: integer, minimum: 1}
              securitySchemes:
                token: {type: http, scheme: bearer}
            paths:
              /stock:
                get:
                  operationId: listStock
                  summary: Show inventory
                  responses:
                    '200':
                      description: OK
                      content:
                        application/json:
                          schema: {$ref: '#/components/schemas/Stock'}
                post:
                  requestBody:
                    required: true
                    content:
                      application/json:
                        schema: {$ref: '#/components/schemas/Stock'}
                        example: {count: -1}
                  responses:
                    '201':
                      description: Created
                      content:
                        application/json:
                          schema: {$ref: '#/components/schemas/Stock'}
                          example: {count: PRIVATE}
              /secure:
                get:
                  security: [{token: []}]
                  responses:
                    '204': {description: None}
              /unlisted:
                get:
                  responses:
                    default: {description: Other}
            """
        return try APIDefinitionLoader.parse(Data(input.utf8), location: "inventory.yaml")
    }

    func testBodySourceAndAuthenticationSurviveSingleOperationImport() throws {
        let input = """
            openapi: 3.1.0
            components:
              examples:
                saved: {value: {count: 7}}
              securitySchemes:
                key: {type: apiKey, in: header, name: X-API-Key}
            security: [{key: []}]
            paths:
              /stock:
                post:
                  requestBody:
                    content:
                      application/json:
                        examples:
                          a: {externalValue: 'https://example.invalid/example'}
                          b: {$ref: '#/components/examples/saved'}
                        schema: {type: object}
                  responses: {'201': {description: Created}}
              /generated:
                post:
                  security: []
                  requestBody:
                    content:
                      application/json:
                        schema: {type: integer}
                  responses: {'200': {description: OK}}
            """
        let api = try APIDefinitionLoader.parse(Data(input.utf8), location: "example.yaml")
        let saved = try XCTUnwrap(api.exampleImport(for: "POST /stock").operations.first)
        XCTAssertEqual(saved.bodySource, .example)
        XCTAssertTrue(saved.needsAuthentication)
        XCTAssertEqual(saved.request.apiKeyName, "X-API-Key")
        XCTAssertTrue(saved.request.credential.isEmpty)
        XCTAssertEqual(
            try JSONDecoder().decode([String: Int].self, from: Data(saved.request.body.utf8)),
            ["count": 7])
        let generated = try XCTUnwrap(api.operations.first { $0.key == "POST /generated" })
        XCTAssertEqual(generated.bodySource, .generated)
        XCTAssertFalse(generated.needsAuthentication)
        XCTAssertEqual(generated.request.body, "0")
    }

    func testSwaggerUsesOperationMediaAndBodyExample() throws {
        let input = """
            swagger: '2.0'
            consumes: [text/plain]
            paths:
              /tools/{id}:
                post:
                  consumes: [application/json]
                  parameters:
                    - {name: id, in: path, required: true, type: integer, default: 3}
                    - name: payload
                      in: body
                      schema: {type: object, example: {count: 4}}
                  responses: {'200': {description: OK}}
            """
        let api = try APIDefinitionLoader.parse(Data(input.utf8), location: "swagger.yaml")
        let op = try XCTUnwrap(api.operations.first)
        XCTAssertEqual(op.bodySource, .example)
        XCTAssertEqual(op.request.contentType, "application/json")
        let empty = Workspace()
        let workspace = try APIImportPlan(api, current: empty).applying(to: empty)
        XCTAssertEqual(
            WorkspaceSearch.results("POST /tools/{id}", in: workspace).first?.targetID,
            op.request.id)
    }

    func testOfflineChecksUseOnlyTheSelectedOperationAndLocalReferences() throws {
        let api = try fixture()
        let read = try api.checkOperation("GET /stock")
        XCTAssertTrue(read.passed)
        XCTAssertEqual(read.status, 200)
        XCTAssertNil(read.responseID)
        XCTAssertTrue(read.checks.contains { $0.title == "Contract response schema" })
        let write = try api.checkOperation("POST /stock")
        XCTAssertEqual(write.status, 201)
        XCTAssertFalse(write.passed)
        XCTAssertEqual(
            write.checks.filter { !$0.passed }.map(\.title),
            ["Contract request schema", "Contract response schema · count expected integer"])
        XCTAssertFalse(write.checks.contains { $0.title.contains("PRIVATE") })
        XCTAssertFalse(try api.checkOperation("GET /secure").passed)
        XCTAssertFalse(try api.checkOperation("GET /unlisted").passed)
        XCTAssertThrowsError(try api.checkOperation("GET /missing"))
    }

    func testCapturedResponseUsesActualStatusHeadersAndCompleteBody() throws {
        let api = try fixture()
        var captured = Exchange(
            requestID: UUID(), requestName: "PRIVATE", method: .GET, url: "https://example.test",
            status: 200, duration: 0,
            headers: [Field(name: "Content-Type", value: "application/json")],
            body: Data(#"{"count":5}"#.utf8), checks: [CheckResult(title: "PRIVATE", passed: false)]
        )
        let check = try api.checkOperation("GET /stock", response: captured)
        XCTAssertTrue(check.passed)
        XCTAssertEqual(check.responseID, captured.id)
        XCTAssertEqual(
            check.checks.map(\.title),
            [
                "Contract documented response status", "Contract response schema",
            ])
        captured.body = Data(#"{"count":0}"#.utf8)
        XCTAssertFalse(try api.checkOperation("GET /stock", response: captured).passed)
        captured.status = 404
        XCTAssertFalse(try api.checkOperation("GET /stock", response: captured).passed)
        captured.status = 200
        captured.headers = []
        XCTAssertFalse(try api.checkOperation("GET /stock", response: captured).passed)
        captured.bodyWasTruncated = true
        XCTAssertThrowsError(try api.checkOperation("GET /stock", response: captured))
    }

    func testImportOneWithExistingSourceKeepsTheOtherRequestsAndLinks() throws {
        let api = try fixture()
        let existing = try APIImportPlan(api, current: Workspace()).applying(to: Workspace())
        let single = try api.exampleImport(for: "GET /stock")
        XCTAssertEqual(single.operations.first?.operationID, "listStock")
        XCTAssertEqual(single.operations.first?.request.name, "Show inventory")
        XCTAssertNotEqual(single.source.id, api.source.id)
        let plan = try APIImportPlan(single, current: existing)
        let updated = try plan.applying(to: existing)
        XCTAssertEqual(updated.requests.count, existing.requests.count + 1)
        XCTAssertEqual(Array(updated.requests.dropLast()), existing.requests)
        let sample = try XCTUnwrap(updated.requests.last)
        XCTAssertEqual(sample.apiLink?.sourceID, single.source.id)
        XCTAssertEqual(sample.apiLink?.operationKey, "GET /stock")
        XCTAssertEqual(sample.apiLink?.checkContract, true)
        XCTAssertEqual(updated.apiDefinitions?.last?.snapshot, api.source.snapshot)
        XCTAssertThrowsError(try api.exampleImport(for: "GET /missing"))
    }
}
