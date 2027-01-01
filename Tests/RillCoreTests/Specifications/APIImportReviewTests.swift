import XCTest

@testable import RillCore

final class APIImportReviewTests: XCTestCase {
    private func petstore() throws -> APIDefinition {
        let spec = """
            swagger: '2.0'
            info: {title: Petstore, version: '1'}
            host: pets.example.test
            schemes: [https]
            securityDefinitions:
              petAuth: {type: oauth2, flow: implicit, authorizationUrl: 'https://pets.example.test/auth', scopes: {write: Write}}
            paths:
              /pet/{id}:
                delete:
                  tags: [pet]
                  security: [{petAuth: [write]}]
                  parameters:
                    - {name: id, in: path, required: true, type: integer}
                    - {name: reason, in: query, required: true, type: string}
                  responses:
                    '404': {description: Missing}
              /pet:
                get: {tags: [pet], responses: {'200': {description: List}}}
              /store:
                get: {tags: [store], responses: {'200': {description: Inventory}}}
            """
        return try APIDefinitionLoader.parse(Data(spec.utf8), location: "pets.json")
    }

    func testOfflineFormChecksUseTextAndNeverOpenFiles() throws {
        let spec = """
            swagger: '2.0'
            info: {title: Upload, version: '1'}
            host: pets.example.test
            schemes: [https]
            paths:
              /pet:
                post:
                  consumes: [application/x-www-form-urlencoded]
                  parameters:
                    - {name: name, in: formData, type: string, required: true, default: Fido}
                  responses: {'200': {description: OK}}
              /photo:
                post:
                  consumes: [multipart/form-data]
                  parameters:
                    - {name: caption, in: formData, type: string, default: Fido}
                    - {name: image, in: formData, type: file, required: false}
                  responses: {'200': {description: OK}}
            """
        func load(_ source: String) throws -> APIDefinition {
            try APIDefinitionLoader.parse(Data(source.utf8), location: "pets.yaml")
        }
        let api = try load(spec)
        for operation in api.operations {
            XCTAssertTrue(try api.checkOperation(operation.key).passed)
        }
        let required = try load(
            spec.replacingOccurrences(of: "required: false", with: "required: true"))
        let plan = try APIImportPlan(required, current: Workspace(), checkExamples: true)
        XCTAssertEqual(plan.notes.entries[.example]?.map(\.key), ["POST /photo"])
        XCTAssertEqual(plan.notes.entries[.uploads]?.count, 1)
    }

    func testReviewCountsAffectedOperationsAndPreservesDetails() throws {
        let plan = try APIImportPlan(petstore(), current: Workspace(), checkExamples: true)
        XCTAssertEqual(plan.notes.checkedExamples, 3)
        XCTAssertNil(plan.notes.entries[.example])
        let notes = plan.notes
        XCTAssertTrue(notes.notices.isEmpty)
        XCTAssertEqual(notes.entries[.inputs]?.count, 1)
        XCTAssertEqual(notes.entries[.inputs]?.first?.details.count, 2)
        XCTAssertEqual(notes.entries[.authentication]?.count, 1)
        XCTAssertEqual(notes.entries[.authentication]?.first?.details.count, 2)
        XCTAssertEqual(notes.entries[.status]?.first?.key, "DELETE /pet/{id}")
        XCTAssertEqual(plan.warnings.count, 6)
        XCTAssertEqual(plan.changes.count, 3)
    }

    func testGroupedSetupCountsContinueBeyondDiagnosticLimit() throws {
        let paths = (1...120).map {
            "  /r\($0): {get: {responses: {'404': {description: Missing}}}}"
        }
        let spec = """
            openapi: 3.0.3
            info: {title: Catalog, version: '1'}
            servers: [{url: 'https://catalog.example.test'}]
            paths:
            """ + "\n" + paths.joined(separator: "\n")
        let api = try APIDefinitionLoader.parse(Data(spec.utf8), location: "catalog.yaml")
        let plan = try APIImportPlan(api, current: Workspace(), checkExamples: true)
        XCTAssertEqual(plan.notes.entries[.status]?.count, 120)
        XCTAssertEqual(plan.notes.checkedExamples, 120)
        XCTAssertEqual(plan.warnings.count, 100)
        XCTAssertEqual(plan.changes.count, 120)
    }

    func testGroupOnceThenDistinguishNewSourceAndRefreshByLink() throws {
        let api = try petstore()
        let empty = Workspace()
        let first = try APIImportPlan(api, current: empty).applying(to: empty)
        XCTAssertEqual(first.collections.count, 2)
        let folder = try XCTUnwrap(first.collections.first { $0.name == "Petstore / pet" })
        XCTAssertEqual(first.requests.filter { $0.collectionID == folder.id }.count, 2)
        var current = first
        current.requests.removeAll { $0.collectionID == folder.id }
        let next = try petstore()
        let plan = try APIImportPlan(next, current: current)
        XCTAssertTrue(plan.notes.renamedCollections)
        XCTAssertTrue(plan.notes.newCollections.contains("Petstore / pet (2)"))
        let second = try plan.applying(to: current)
        XCTAssertEqual(Set(second.collections.map(\.name)).count, 4)
        XCTAssertFalse(second.requests.contains { $0.collectionID == folder.id })
        let refresh = try APIImportPlan(next, current: second, refreshing: next.source.id)
        XCTAssertEqual(try refresh.applying(to: second).collections, second.collections)
        XCTAssertTrue(refresh.notes.newCollections.isEmpty)
    }

    func testBulkDeleteValidatesBeforeMutationAndKeepsUnselectedRequests() throws {
        let empty = Workspace()
        var document = try APIImportPlan(petstore(), current: empty).applying(to: empty)
        let extra = RequestCollection(name: "Empty")
        document.collections.append(extra)
        let unfiled = RequestDraft()
        document.requests.append(unfiled)
        let first = try XCTUnwrap(document.collections.first)
        let before = document
        XCTAssertThrowsError(
            try WorkspaceOperations.deleteCollections([first.id, UUID()], in: &document))
        XCTAssertEqual(before, document)
        let removed = try WorkspaceOperations.deleteCollections(
            [first.id, extra.id], in: &document)
        XCTAssertEqual(
            removed, Set(before.requests.filter { $0.collectionID == first.id }.map(\.id)))
        XCTAssertEqual(document.collections.count, 1)
        XCTAssertEqual(document.requests, before.requests.filter { $0.collectionID != first.id })
        try WorkspaceFile.validate(document)
    }
}
