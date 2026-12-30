import XCTest

@testable import RillCore

final class ProjectTargetTests: XCTestCase {
    func testNativeTargetsKeepMembershipAndEnvironmentWithoutValues() throws {
        var workspace = Workspace()
        let collection = RequestCollection(name: "Customers")
        var staging = Environment(name: "Staging")
        staging.variables = [Field(name: "PRIVATE_KEY", value: "PRIVATE_VALUE")]
        workspace.collections = [collection]
        workspace.environments = [staging]
        workspace.selectedEnvironmentID = staging.id
        var create = RequestDraft(collectionID: collection.id)
        create.name = "Customer"
        create.method = .POST
        create.url = "https://example.invalid/PRIVATE_PATH"
        create.headers = [Field(name: "Authorization", value: "PRIVATE_HEADER")]
        create.body = "PRIVATE_BODY"
        var other = RequestDraft()
        other.name = create.name
        other.method = try XCTUnwrap(HTTPMethod(rawValue: "PRIVATE"))
        workspace.requests = [create, other]

        let data = try WorkspaceFile.encode(workspace)
        let targets = try ProjectAudit.targets(data)
        XCTAssertEqual(targets.format, "native")
        XCTAssertEqual(targets.collections.first?.id, collection.id)
        XCTAssertEqual(targets.requests.map(\.id), [create.id, other.id])
        XCTAssertEqual(targets.requests.map(\.collectionID), [collection.id, nil])
        XCTAssertEqual(targets.requests.map(\.method), ["POST", nil])
        XCTAssertEqual(targets.environments.first?.name, "Staging")
        XCTAssertEqual(targets.selectedEnvironmentID, staging.id)
        let json = String(decoding: try JSONEncoder().encode(targets), as: UTF8.self)
        XCTAssertFalse(json.contains("PRIVATE"))
        XCTAssertFalse(json.contains("example.invalid"))
        let audit = try JSONEncoder().encode(ProjectAudit.inspect(data))
        XCTAssertFalse(String(decoding: audit, as: UTF8.self).contains("Staging"))
    }

    func testPostmanDuplicateNamesResolveByOriginalPointer() throws {
        let data = Data(
            """
            {"info":{"schema":"https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},
             "item":[{"request":"https://example.invalid/PRIVATE_PATH"},
                 {"name":"Users","item":[{"name":"Nested","item":[
                   {"name":"Same","request":{"method":"GET","url":"PRIVATE_URL"}},
                   {"name":"Same","request":{"method":"POST","body":"PRIVATE_BODY",
                     "auth":{"token":"PRIVATE_TOKEN"},"url":"PRIVATE_URL"}}]}]}]}
            """.utf8)
        let targets = try ProjectAudit.targets(data)
        XCTAssertEqual(targets.format, "postman")
        XCTAssertTrue(targets.environments.isEmpty)
        XCTAssertNil(targets.selectedEnvironmentID)
        XCTAssertEqual(targets.collections.map(\.pointer), ["/item/1", "/item/1/item/0"])
        XCTAssertEqual(targets.requests.map(\.name), ["", "Same", "Same"])
        XCTAssertEqual(targets.requests.map(\.method), ["GET", "GET", "POST"])
        XCTAssertNil(targets.requests.first?.folderPointer)
        let selected = try XCTUnwrap(targets.requests.last)
        XCTAssertNil(selected.id)
        XCTAssertEqual(selected.folderPointer, "/item/1/item/0")
        XCTAssertEqual(selected.pointer, "/item/1/item/0/item/1")
        let selection = try PostmanFolderSelection.prepare(
            data, folder: nil, requestPointer: selected.pointer)
        XCTAssertEqual(selection.originalIndices, [1, 0, 1])
        let json = String(decoding: try JSONEncoder().encode(targets), as: UTF8.self)
        XCTAssertFalse(json.contains("PRIVATE"))
    }

    func testRejectsAmbiguousUnsupportedAndDanglingTargets() throws {
        let uuid = UUID().uuidString
        let row = #"{"id":"\#(uuid)","name":"One"}"#
        let prefix = #"{"version":1,"requests":[],"collections":[],"environments":"#
        for text in [
            prefix + "[\(row),\(row)]}",
            prefix + #"[],"selectedEnvironmentID":"\#(uuid)"}"#,
            prefix + #"[],"item":[]}"#,
            prefix + #"[],"requests":[]}"#,
            #"{"_postman_variable_scope":"environment","values":[]}"#,
            #"{"log":{"version":"1.2","entries":[{"request":{"method":"GET","url":"x"}}]}}"#,
            """
            {"version":1,"requests":[{"name":"One","url":"x","id":"\(uuid)",
             "collectionID":"\(uuid)"}],"collections":[],"environments":[]}
            """,
        ] {
            XCTAssertThrowsError(try ProjectAudit.targets(Data(text.utf8)))
        }
    }
}
