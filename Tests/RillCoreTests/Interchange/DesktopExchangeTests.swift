import XCTest
import ZIPFoundation

@testable import RillCore

final class DesktopExchangeTests: XCTestCase {
    private func zip(_ files: [(String, String)]) throws -> Data {
        let archive = try Archive(accessMode: .create)
        for (path, document) in files {
            let data = Data(document.utf8)
            try archive.addEntry(
                with: path, type: .file, uncompressedSize: Int64(data.count),
                compressionMethod: .deflate
            ) { offset, size in
                data.subdata(in: Int(offset)..<min(data.count, Int(offset) + size))
            }
        }
        return try XCTUnwrap(archive.data)
    }
    func testPathRenamePreservesIdentityAndEscapesOneSegment() throws {
        var item = RequestDraft()
        item.url = #"https://example.test:7443/a/:id/:id/\:literal?key=/:raw#/:fragment"#
        RequestPathParameters.synchronize(&item)
        XCTAssertEqual(item.pathParameters?.map(\.name), ["id"])
        let first = item.pathParameters?.first?.id
        item.pathParameters?[0].value = "{{slug}}"
        try RequestPathParameters.rename("id", to: "part", in: &item)
        XCTAssertEqual(
            item.url, #"https://example.test:7443/a/:part/:part/\:literal?key=/:raw#/:fragment"#)
        item.url = item.url.replacingOccurrences(of: ":part", with: ":newID")
        RequestPathParameters.synchronize(&item)
        XCTAssertEqual(item.pathParameters?.first?.id, first)
        var environment = Environment(name: "Fixture")
        environment.variables = [Field(name: "slug", value: "a /?#%")]
        let prepared = try RequestEngine.prepare(item, environment: environment)
        XCTAssertEqual(
            prepared.url?.absoluteString,
            "https://example.test:7443/a/a%20%2F%3F%23%25/a%20%2F%3F%23%25/:literal?key=/:raw")
        item.pathParameters?[0].value = ".."
        XCTAssertThrowsError(try RequestEngine.prepare(item, environment: nil))
        item.url = "https://example.test/fixed"
        XCTAssertThrowsError(try RequestEngine.prepare(item, environment: nil))
        RequestPathParameters.synchronize(&item)
        XCTAssertNil(item.pathParameters)
    }
    func testInactiveBodiesNamesAndPathMetadataRoundTripWithoutLocalAccess() throws {
        let input = Data(
            #"""
            {"meta":{"format":"httpie","version":"1.0.0","contentType":"request"},
             "entry":{"name":"Alternatives","url":"https://example.test/:id","method":"PROPFIND","headers":[],"queryParams":[],
             "pathParams":[{"name":"id","value":"café","enabled":true}],"auth":{"type":"none"},
             "body":{"type":"text","text":{"format":"text/yaml","value":"a: 1"},
              "graphql":{"query":"query { ok }","variables":"{}"},"file":{"name":"synthetic.bin"},
              "form":{"isMultipart":true,"fields":[{"enabled":true,"name":"file","type":"file","file":{"name":"synthetic.txt"}},
               {"enabled":true,"name":"text","type":"filetext","file":{"name":"field.txt"}}]}}}}
            """#.utf8)
        let native = try HTTPieDesktopImporter.parse(input).workspace
        let writer = HTTPieDesktopDocument(workspace: native)
        let clipboard = try writer.encoded(Set(writer.rows.map(\.id)))
        let draft = try XCTUnwrap(HTTPieDesktopImporter.parse(clipboard).workspace.requests.first)
        XCTAssertEqual(draft.method.rawValue, "PROPFIND")
        XCTAssertEqual(draft.inactiveGraphQL?.query, "query { ok }")
        XCTAssertEqual(draft.binaryFile?.path, "synthetic.bin")
        XCTAssertEqual(draft.multipartParts?.last?.fileTextName, "field.txt")
        XCTAssertEqual(draft.multipartParts?.first?.file?.path, "synthetic.txt")
        XCTAssertThrowsError(try draft.binaryFile?.validate())
        let request = try RequestEngine.prepare(draft, environment: nil)
        XCTAssertEqual(request.url?.absoluteString, "https://example.test/caf%C3%A9")
        XCTAssertEqual(request.httpBody, Data("a: 1".utf8))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "text/yaml")
        var switched = draft
        switched.bodyMode = .binary
        XCTAssertEqual(
            try UploadBody.illustrated(switched, environment: nil).1, "application/octet-stream")
        XCTAssertEqual(switched.contentType, "text/yaml")
    }
    func testImportRetainsLiveAuthProfilesAndExplicitOptOutAfterIdentityRemap() throws {
        let input = Data(
            #"""
            {"meta":{"format":"httpie","version":"1.0.0","contentType":"collection"},
            "entry":{"name":"One","icon":{"name":"globe","color":"aqua"},
             "auth":{"type":"bearer","credentials":{"username":"","password":"{{token}}"}},
             "requests":[
              {"url":"https://example.test","method":"GET","headers":[],"pathParams":[],"queryParams":[],"auth":{"type":"inherited"},"body":{"type":"none"}},
              {"url":"https://example.test/public","method":"GET","headers":[],"pathParams":[],"queryParams":[],"auth":{"type":"none"},"body":{"type":"none"}}]}}
            """#.utf8)
        let incoming = try HTTPieDesktopImporter.parse(input)
        let baseline = Workspace()
        var workspace = try ForeignImportPlan(incoming, current: baseline).applying(to: baseline)
        let group = workspace.collections[0]
        XCTAssertEqual(group.icon, WorkspaceIcon(name: "globe", color: "aqua"))
        XCTAssertNotEqual(incoming.workspace.collections[0].authProfileID, group.authProfileID)
        XCTAssertEqual(workspace.requests[0].authProfileID, group.authProfileID)
        XCTAssertNil(workspace.requests[1].authProfileID)
        var env = Environment(name: "Local")
        env.variables = [Field(name: "token", value: "synthetic")]
        let request = try RequestEngine.prepare(
            workspace.requests[0], environment: env, profiles: workspace.authProfiles ?? [])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer synthetic")
        let frozen = try RequestEngine.freeze(
            workspace.requests[0], environment: env, profiles: workspace.authProfiles ?? [])
        XCTAssertEqual(
            frozen.request.value(forHTTPHeaderField: "Authorization"), "Bearer synthetic")
        var second = AuthenticationProfile()
        second.kind = .basic
        second.username = "new"
        second.credentialVariable = "token"
        workspace.authProfiles?.append(second)
        try WorkspaceOperations.setCollectionProfile(
            second.id, collection: group.id, in: &workspace)
        XCTAssertEqual(workspace.requests[0].authProfileID, second.id)
        XCTAssertNil(workspace.requests[1].authProfileID)
        let copy = try WorkspaceOperations.duplicateCollection(group.id, in: &workspace)
        XCTAssertEqual(copy.authProfileID, second.id)
        XCTAssertEqual(Set(workspace.requests.map(\.id)).count, 4)
        try WorkspaceOperations.relocate(workspace.requests[0].id, to: nil, in: &workspace)
        XCTAssertNil(workspace.requests.last?.authProfileID)
        let writer = HTTPieDesktopDocument(workspace: workspace)
        let reopened = try HTTPieDesktopImporter.parse(writer.encoded(Set(writer.rows.map(\.id))))
        XCTAssertEqual(reopened.workspace.collections.count, 2)
        XCTAssertEqual(reopened.workspace.requests.count, 3)
        XCTAssertEqual(reopened.drafts.count, 1)
        XCTAssertNil(reopened.drafts.first?.collectionID)
    }
    func testWorkspaceFlagsAndEnvironmentInheritanceWithOverrides() throws {
        var workspace = Workspace()
        workspace.name = "Project"
        workspace.icon = WorkspaceIcon(name: "rocket", color: "pink")
        var defaults = Environment(name: "Base")
        defaults.color = "green"
        defaults.isLocalOnly = false
        defaults.variables = [Field(name: "base", value: "https://example.test")]
        var local = Environment(name: "Dev")
        local.variables = [Field(name: "version", value: "1")]
        local.isLocalOnly = true
        workspace.environments = [defaults, local]
        try WorkspaceOperations.setDefaultEnvironment(defaults.id, in: &workspace)
        let copied = try WorkspaceOperations.duplicateEnvironment(local.id, in: &workspace)
        XCTAssertNotEqual(copied.variables[0].id, local.variables[0].id)
        XCTAssertEqual(copied.parentID, defaults.id)
        let writer = HTTPieDesktopDocument(workspace: workspace)
        XCTAssertEqual(writer.rows.filter(\.isPrivate).count, 2)
        let imported = try HTTPieDesktopImporter.parse(
            writer.encoded(Set(writer.rows.map(\.id)), shape: .workspace)
        ).workspace
        XCTAssertEqual(imported.icon, workspace.icon)
        XCTAssertEqual(imported.name, workspace.name)
        XCTAssertEqual(imported.environments[0].color, "green")
        XCTAssertEqual(imported.environments[0].isLocalOnly, false)
        XCTAssertEqual(imported.environments[1].parentID, imported.environments[0].id)
        let resolved = try EnvironmentResolver.resolve(
            imported.environments[1].id, in: imported.environments)
        XCTAssertEqual(
            WorkflowEngine.variables(in: resolved),
            ["base": "https://example.test", "version": "1"])
    }
    func testNamedOperationProfilesAndEmbeddedValuesStayPortable() throws {
        var request = RequestDraft()
        request.method = .POST
        request.url = "{{base}}/query"
        var gql = GraphQLConfiguration()
        gql.query = "query A { first } query B { second }"
        gql.operationName = "B"
        request.graphql = gql
        var environment = Environment(name: "Dev")
        environment.variables = [Field(name: "base", value: "https://example.test")]
        var profile = AuthenticationProfile()
        profile.kind = .basic
        profile.username = "user"
        profile.secretName = "PRIVATE_AUTH"
        let transport = TLSProfile()
        request.tlsProfileID = transport.id
        request.authProfileID = profile.id
        var workspace = Workspace()
        workspace.authProfiles = [profile]
        workspace.tlsProfiles = [transport]
        workspace.requests = [request]
        let encoded = try HTTPieDesktopDocument(workspace: workspace).encoded(
            [request.id.uuidString], embedding: environment)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("PRIVATE_AUTH"))
        let imported = try HTTPieDesktopImporter.parse(encoded).workspace.requests[0]
        XCTAssertEqual(imported.url, "https://example.test/query")
        XCTAssertEqual(imported.auth, .basic)
        XCTAssertTrue(imported.graphql?.query.contains("second") == true)
        XCTAssertFalse(imported.graphql?.query.contains("first") == true)
    }
    func testMaskedValuesAndUnselectedParentsStayOutOfPortableExports() throws {
        var scope = Environment(name: "Example")
        var masked = Field(name: "color", value: "sensitive-content")
        masked.isMasked = true
        scope.variables = [masked, Field(name: "alias", value: "{{color}}")]
        var workspace = Workspace.starter
        workspace.requests[0].url = "https://example.test/{{alias}}"
        workspace.environments = [scope]
        let desktop = HTTPieDesktopDocument(workspace: workspace)
        let ids = Set(desktop.rows.map(\.id))
        let request = workspace.requests[0]
        let exports = try [
            desktop.encoded(ids), PostmanExporter.environment(scope),
            InsomniaExporter.collection(workspace, environment: scope),
            HARExporter.request(request, environment: scope),
        ]
        for data in exports {
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("sensitive-content"))
        }
        XCTAssertThrowsError(try desktop.encoded(ids, embedding: scope))
        let command = try CommandGenerator.generate(request, environment: scope, target: .curl)
        XCTAssertFalse(command.contains("sensitive-content"))
        XCTAssertTrue(command.contains("rill-redacted.invalid"))
        let client = try FrozenClientRequest.capture(request, environment: scope)
        XCTAssertFalse(client.url.contains("sensitive-content"))
        var child = Environment(name: "Child")
        child.parentID = scope.id
        workspace.environments.append(child)
        let childOnly = HTTPieDesktopDocument(workspace: workspace)
        XCTAssertThrowsError(try childOnly.encoded(["environment/" + child.id.uuidString]))
        WorkspaceOperations.excludeMaskedValues(from: &workspace)
        XCTAssertEqual(workspace.environments.first?.variables.first?.value, "")
        XCTAssertEqual(workspace.environments.first?.variables.first?.enabled, false)
    }
    func testANSICQuotingUsesUTF8WithoutRunningShellExpressions() throws {
        let command =
            #"curl 'https://example.test' --data-raw $'a\n\xE2\x98\x95 \u00e9 \047 literal $(whoami) \\'"#
        let result = try CommandImporter.parse(command)
        XCTAssertEqual(result.request.body, "a\n☕ é ' literal $(whoami) \\")
        for text in [#"$'\x00'"#, #"$'\xff'"#, #"$'\uDFFF'"#, #"$'\Uffffffffff'"#, #"$USER"#] {
            XCTAssertThrowsError(try CommandWords.parse(text))
        }
        XCTAssertEqual(
            try CommandImporter.parse("http example.org a=1").request.url, "http://example.org")
        XCTAssertEqual(
            try CommandImporter.parse("http PROPFIND example.org").request.method.rawValue,
            "PROPFIND")
    }
    func testDumpSelectionDisallowsTraversalAndStagesOnlySelectedDocuments() throws {
        let env =
            #"{"_postman_variable_scope":"environment","name":"E","values":[{"key":"secret","value":"PRIVATE","type":"secret"}]}"#
        let group =
            #"{"info":{"name":"A","schema":"https://schema.getpostman.com/json/collection/v2.1.0/collection.json"},"item":[{"name":"Read","request":{"url":"https://example.test","method":"GET"}}]}"#
        let dump = try ForeignDump(
            zip([
                ("archive.json", "{}"), ("environments/e.json", env), ("collections/c.json", group),
                ("unsupported.json", "{}"),
            ]), format: .postman)
        XCTAssertEqual(dump.skipped, 1)
        let selected = try dump.imported(["2"])
        XCTAssertTrue(selected.secretValues.isEmpty)
        XCTAssertEqual(selected.workspace.requests.count, 1)
        XCTAssertThrowsError(try dump.imported(["2", "3"]))
        let combined = try dump.imported(["1", "2"])
        XCTAssertEqual(combined.workspace.environments.count, 1)
        XCTAssertEqual(Array(combined.secretValues.values), ["PRIVATE"])
        XCTAssertThrowsError(try ForeignDump(zip([("../test.json", group)]), format: .postman))
        let insomnia =
            #"{"__export_format":4,"resources":[{"_id":"wrk","_type":"workspace","name":"A"},{"_id":"req","parentId":"wrk","_type":"request","method":"GET","url":"https://example.test","name":"Read"}]}"#
        let other = try ForeignDump(zip([("sample/requests.json", insomnia)]), format: .insomnia)
        XCTAssertEqual(try other.imported(["0"]).workspace.requests.count, 1)
    }
}
