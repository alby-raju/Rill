import XCTest

@testable import RillCore

final class PortableExtrasTests: XCTestCase {
    private func example() throws -> Workspace {
        var workspace = Workspace.starter
        var request = workspace.requests[0]
        request.method = .POST
        request.url = "https://example.test/:item"
        request.pathParameters = [Field(name: "item", value: "tea")]
        request.timeout = 14.5
        request.auth = .bearer
        request.credential = "PRIVATE_AUTH"
        request.formFields = [
            Field(name: "q", value: "lime"), Field(name: "password", value: "PRIVATE_FIELD"),
        ]
        request.bodyMode = .form
        var part = MultipartPart()
        part.name = "upload"
        part.kind = .file
        part.file = try CommandImporter.reference("/PRIVATE_DIRECTORY/image.png")
        part.filename = "image.png"
        part.contentType = "image/png"
        request.multipartParts = [part]
        var gql = GraphQLConfiguration()
        gql.query = "query A { first } query B { second }"
        gql.operationName = "B"
        request.graphql = gql
        workspace.requests[0] = request
        var base = Environment(name: "Base")
        base.isDefault = true
        base.variables = [Field(name: "name", value: "Ada")]
        var middle = Environment(name: "Stage")
        middle.parentID = base.id
        middle.variables = [Field(name: "region", value: "east")]
        var child = Environment(name: "Dev")
        child.parentID = middle.id
        child.variables = [Field(name: "trace", value: "true")]
        workspace.environments = [base, middle, child]
        return workspace
    }
    func testAnnotationsAreOptionalSelectiveAndCannotReattachFiles() throws {
        let workspace = try example()
        let document = HTTPieDesktopDocument(workspace: workspace)
        let ids = Set(document.rows.map(\.id))
        XCTAssertFalse(try HTTPieDesktopDocument(data: document.encoded(ids)).hasEditingData)
        let data = try document.encoded(ids, includeEditingData: true)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("PRIVATE_"))
        let portable = try HTTPieDesktopImporter.parse(data).workspace
        XCTAssertNil(portable.requests.first?.multipartParts)
        XCTAssertFalse(portable.requests[0].graphql!.query.contains("first"))
        let reader = try HTTPieDesktopDocument(data: data)
        XCTAssertTrue(reader.hasEditingData)
        let full = try reader.imported(Set(reader.rows.map(\.id)), restoreEditingData: true)
            .workspace
        let draft = try XCTUnwrap(full.requests.first)
        XCTAssertEqual(draft.timeout, 14.5)
        XCTAssertEqual(draft.formFields?.first?.value, "lime")
        XCTAssertEqual(draft.formFields?.last?.value, "")
        XCTAssertEqual(draft.multipartParts?.first?.file?.path, "image.png")
        XCTAssertEqual(draft.multipartParts?.first?.contentType, "image/png")
        XCTAssertThrowsError(try draft.multipartParts?.first?.file?.validate())
        XCTAssertEqual(draft.graphql?.query, workspace.requests[0].graphql?.query)
        XCTAssertEqual(draft.graphql?.operationName, "B")
        XCTAssertEqual(draft.bodyMode, .form)
        XCTAssertEqual(full.environments[2].parentID, full.environments[1].id)
        XCTAssertEqual(full.environments[2].variables.map(\.name), ["trace"])
        let onlyChild = try reader.imported(["e/2"], restoreEditingData: true).workspace
        XCTAssertTrue(onlyChild.requests.isEmpty)
        XCTAssertEqual(
            onlyChild.environments[0].variables.map(\.name), ["name", "region", "trace"])
        XCTAssertNil(onlyChild.environments[0].parentID)
    }

    func testDisabledVariablesNeedOptInAndNeverCarryMaskedValues() throws {
        var workspace = Workspace()
        var scope = Environment(name: "QA")
        var hidden = Field(name: "a", value: "PRIVATE_HIDDEN")
        hidden.isMasked = true
        hidden.enabled = false
        var dormant = Field(name: "b", value: "inactive")
        dormant.enabled = false
        scope.variables = [hidden, dormant, Field(name: "c", value: "visible")]
        workspace.environments = [scope]
        let document = HTTPieDesktopDocument(workspace: workspace)
        let ids = Set(document.rows.map(\.id))
        XCTAssertThrowsError(try document.encoded(ids))
        let exported = try document.encoded(ids, includeEditingData: true)
        XCTAssertFalse(String(decoding: exported, as: UTF8.self).contains("PRIVATE_"))
        XCTAssertEqual(
            try HTTPieDesktopImporter.parse(exported).workspace.environments[0].variables.map(
                \.name), ["c"])
        let restored = try HTTPieDesktopImporter.parse(exported, restoreEditingData: true).workspace
            .environments[0]
        XCTAssertEqual(restored.variables.map(\.enabled), [false, false, true])
        XCTAssertEqual(restored.variables.map(\.value), ["", "inactive", "visible"])
        XCTAssertEqual(restored.variables.first?.isMasked, true)
    }
    func testEditingProjectedDataInvalidatesOnlyThatAnnotation() throws {
        let workspace = try example()
        let document = HTTPieDesktopDocument(workspace: workspace)
        let data = try document.encoded(
            [workspace.requests[0].id.uuidString], includeEditingData: true)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entry = try XCTUnwrap(object["entry"] as? [String: Any])
        entry["url"] = "https://new.example.test/:item"
        object["entry"] = entry
        let changed = try JSONSerialization.data(withJSONObject: object)
        let imported = try HTTPieDesktopImporter.parse(changed, restoreEditingData: true)
        XCTAssertEqual(imported.workspace.requests.first?.timeout, 30)
        XCTAssertNil(imported.workspace.requests.first?.multipartParts)
        XCTAssertTrue(imported.warnings.contains { $0.contains("Changed or missing") })
    }
}
