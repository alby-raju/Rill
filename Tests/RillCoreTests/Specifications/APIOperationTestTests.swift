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
            ["Contract request schema", "Contract response schema"])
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
