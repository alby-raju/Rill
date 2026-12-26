import XCTest

@testable import RillCore

final class HTTPieDesktopImportTests: XCTestCase {
    private func document(_ entry: [String: Any], kind: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "meta": ["format": "httpie", "version": "1.0.0", "contentType": kind], "entry": entry,
        ])
    }
    private func request(_ body: [String: Any] = ["type": "none"]) -> [String: Any] {
        [
            "name": "Example", "method": "POST", "url": "https://example.test/?raw=%2f",
            "headers": [],
            "queryParams": [
                ["name": "tag", "value": "a +", "enabled": true],
                ["name": "off", "value": "x", "enabled": false],
            ], "pathParams": [], "auth": ["type": "none"], "body": body,
        ]
    }
    func testWorkspaceGroupingInheritanceDraftsAndMarkedSecrets() throws {
        var inherited = request()
        inherited["auth"] = ["type": "inherited"]
        let entry: [String: Any] = [
            "name": "Space",
            "collections": [
                [
                    "name": "API",
                    "auth": [
                        "type": "basic",
                        "credentials": ["username": "user", "password": "PRIVATE_AUTH"],
                    ], "requests": [inherited],
                ]
            ], "drafts": [request()],
            "environments": [
                [
                    "name": "Dev", "isDefault": false, "isLocalOnly": true,
                    "variables": [["name": "token", "value": "PRIVATE_VAR", "isSecret": true]],
                ]
            ],
        ]
        let result = try HTTPieDesktopImporter.parse(document(entry, kind: "workspace"))
        XCTAssertEqual(result.workspace.requests.count, 1)
        XCTAssertEqual(result.drafts.count, 1)
        XCTAssertEqual(result.workspace.name, "Space")
        XCTAssertEqual(result.workspace.collections.map(\.name), ["API"])
        let profile = try XCTUnwrap(result.workspace.authProfiles?.first)
        XCTAssertEqual(result.workspace.collections[0].authProfileID, profile.id)
        XCTAssertEqual(result.workspace.requests[0].authProfileID, profile.id)
        XCTAssertEqual(profile.kind, .basic)
        XCTAssertEqual(result.workspace.requests[0].credential, "")
        XCTAssertNil(result.drafts.first?.collectionID)
        XCTAssertEqual(result.drafts.first?.auth, AuthKind.none)
        XCTAssertEqual(Set(result.secretValues.values), ["PRIVATE_AUTH", "PRIVATE_VAR"])
        XCTAssertTrue(result.workspace.environments[0].variables[0].value.hasPrefix("{{secret:"))
        XCTAssertFalse(result.warnings.joined().contains("PRIVATE_"))
        let credentials = TestCredentials()
        for (id, value) in result.secretValues { try credentials.write(value, id: id) }
        let secrets = NamedSecretResolver(
            catalog: result.workspace.namedSecrets ?? [], credentials: credentials,
            processEnvironment: [:])
        let prepared = try RequestEngine.prepare(
            result.workspace.requests[0], environment: nil, profiles: [profile], secrets: secrets)
        XCTAssertEqual(
            prepared.value(forHTTPHeaderField: "Authorization"),
            "Basic " + Data("user:PRIVATE_AUTH".utf8).base64EncodedString())
        XCTAssertEqual(prepared.url?.absoluteString, "https://example.test/?raw=%2f&tag=a%20%2B")
    }
    func testCollectionRequestAndStandaloneEnvironmentShapes() throws {
        let collection: [String: Any] = [
            "name": "Collection", "auth": ["type": "none"], "requests": [request()],
        ]
        XCTAssertEqual(
            try HTTPieDesktopImporter.parse(document(collection, kind: "collection")).workspace
                .requests.count, 1)
        let text = try HTTPieDesktopImporter.parse(
            document(
                request(["type": "text", "text": ["format": "text/yaml", "value": "a: 1"]]),
                kind: "request"))
        XCTAssertEqual(text.workspace.requests[0].body, "a: 1")
        XCTAssertEqual(text.workspace.requests[0].contentType, "text/yaml")
        let environment: [String: Any] = [
            "isDefault": true, "isLocalOnly": false,
            "variables": [["name": "base", "value": "https://example.test", "isSecret": false]],
        ]
        let restored = try HTTPieDesktopImporter.parse(document(environment, kind: "environment"))
        XCTAssertTrue(restored.workspace.collections.isEmpty)
        XCTAssertEqual(restored.workspace.environments[0].name, "Default")
    }
    func testFormFileMetadataAndBearerAPIKeyMapping() throws {
        let form = try HTTPieDesktopImporter.parse(
            document(
                request([
                    "type": "form",
                    "form": [
                        "isMultipart": true,
                        "fields": [
                            ["name": "x", "value": "v", "enabled": true, "type": "text"],
                            [
                                "name": "file", "file": ["name": "missing.bin"], "enabled": true,
                                "type": "file",
                            ],
                        ],
                    ],
                ]), kind: "request"))
        XCTAssertEqual(form.workspace.requests[0].multipartParts?.last?.file?.path, "missing.bin")
        var bearer = request()
        bearer["auth"] = ["type": "bearer", "credentials": ["username": "", "password": "TOKEN"]]
        XCTAssertEqual(
            try HTTPieDesktopImporter.parse(document(bearer, kind: "request")).workspace.requests[0]
                .credential, "TOKEN")
        var key = request(["type": "file", "file": ["name": "binary.dat"]])
        key["auth"] = [
            "type": "apiKey", "target": "params",
            "credentials": ["username": "key", "password": "VALUE"],
        ]
        let imported = try HTTPieDesktopImporter.parse(document(key, kind: "request")).workspace
            .requests[0]
        XCTAssertEqual(imported.apiKeyLocation, .query)
        XCTAssertEqual(imported.binaryFile?.path, "binary.dat")
    }
    func testVersionPathEscapingAndUnsupportedBodiesReject() throws {
        var path = request()
        path["pathParams"] = [["name": "id", "value": "1", "enabled": true]]
        XCTAssertThrowsError(try HTTPieDesktopImporter.parse(document(path, kind: "request")))
        var escaped = request()
        escaped["url"] = "https://example.test/\\{{literal}}"
        let literal = try HTTPieDesktopImporter.parse(document(escaped, kind: "request"))
        XCTAssertEqual(
            try VariableExpansion.resolve(literal.workspace.requests[0].url, values: [:]),
            "https://example.test/{{literal}}")
        XCTAssertThrowsError(
            try HTTPieDesktopImporter.parse(
                document(
                    request([
                        "type": "graphql", "graphql": ["query": "query { x }", "variables": 42],
                    ]), kind: "request")))
        var inherited = request()
        inherited["auth"] = ["type": "inherited"]
        XCTAssertThrowsError(try HTTPieDesktopImporter.parse(document(inherited, kind: "request")))
        let future = try JSONSerialization.data(withJSONObject: [
            "meta": ["format": "httpie", "version": "9", "contentType": "request"],
            "entry": request(),
        ])
        XCTAssertThrowsError(try HTTPieDesktopImporter.parse(future))
        XCTAssertThrowsError(
            try HTTPieDesktopImporter.parse(
                Data(repeating: 32, count: ResourceLimits.workspaceBytes + 1)))
    }
    func testImportedReadPayloadsPreserveExplicitEmptyText() throws {
        for method in ["GET", "HEAD"] {
            for value in ["", " ", "payload"] {
                var source = request([
                    "type": "text", "text": ["format": "application/json", "value": value],
                ])
                source["method"] = method
                let result = try HTTPieDesktopImporter.parse(document(source, kind: "request"))
                let imported = try XCTUnwrap(result.workspace.requests.first)
                XCTAssertEqual(imported.method.rawValue, method)
                XCTAssertEqual(imported.bodyMode, .text)
                XCTAssertEqual(
                    try RequestEngine.prepare(imported, environment: nil).httpBody, Data(value.utf8)
                )
            }
        }
    }

    func testRepeatedStandaloneCollectionRoundTripPreservesNameAndTextMultipart() throws {
        var field = MultipartPart()
        field.name = "tag"
        field.value = "one"
        var disabled = MultipartPart()
        disabled.name = "tag"
        disabled.value = "two"
        disabled.enabled = false
        var sensitive = MultipartPart()
        sensitive.name = "password"
        sensitive.value = "PRIVATE_PART"
        let group = RequestCollection(name: "Sample")
        var upload = RequestDraft(collectionID: group.id)
        upload.url = "https://example.test"
        upload.method = .POST
        upload.bodyMode = .multipart
        upload.multipartParts = [field, disabled, sensitive]
        var other = RequestDraft(collectionID: group.id)
        other.url = "https://example.test/other"
        other.auth = .apiKey
        other.apiKeyName = "X-Partner"
        other.apiKeyLocation = .header
        other.headers = [Field(name: "x-partner", value: "PRIVATE_HEADER")]
        other.credential = "PRIVATE_CREDENTIAL"
        var workspace = Workspace()
        workspace.collections = [group]
        workspace.requests = [upload, other]
        for _ in 1...2 {
            let exporter = HTTPieDesktopDocument(workspace: workspace)
            let data = try exporter.encoded(Set(exporter.rows.map(\.id)))
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("PRIVATE_"))
            XCTAssertEqual(try ProjectAudit.inspect(data).format, "httpie.collection")
            workspace = try HTTPieDesktopImporter.parse(data).workspace
            XCTAssertEqual(workspace.collections.map(\.name), ["Sample"])
            XCTAssertEqual(workspace.requests[0].bodyMode, .multipart)
            XCTAssertEqual(workspace.requests[0].multipartParts?.map(\.value), ["one", "two", ""])
            XCTAssertEqual(
                workspace.requests[0].multipartParts?.map(\.enabled), [true, false, false])
            XCTAssertEqual(workspace.requests[1].auth, .apiKey)
            XCTAssertEqual(workspace.requests[1].headers.first?.enabled, false)
        }
    }

    func testUnsupportedSelectionDoesNotReplaceExistingFileOrBlockPortableRows() throws {
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: target) }
        let prior = Data("prior contents".utf8)
        try prior.write(to: target)
        var portable = RequestDraft()
        portable.url = "https://example.test"
        portable.method = .POST
        var unsupported: [RequestDraft] = []
        func add(_ configure: (inout RequestDraft) -> Void) {
            var value = portable
            value.id = UUID()
            configure(&value)
            unsupported.append(value)
        }
        add { $0.authProfileID = UUID() }
        add { $0.tlsProfileID = UUID() }
        add { $0.bodyMode = .binary }
        add { $0.url = "https://user:PRIVATE_PASSWORD@example.test" }
        add { draft in
            draft.auth = .apiKey
            draft.apiKeyName = "partner"
            draft.apiKeyLocation = .query
            draft.url = "https://example.test/?partner=PRIVATE_KEY"
        }
        add { draft in
            draft.bodyMode = .multipart
            var part = MultipartPart()
            part.kind = .file
            draft.multipartParts = [part]
        }
        add { draft in
            draft.bodyMode = .text
            draft.contentType = "application/octet-stream"
            draft.body = "PRIVATE_BODY"
        }
        add { draft in
            var gql = GraphQLConfiguration()
            gql.operationName = "Named"
            draft.graphql = gql
        }
        var inherited = Environment(name: "Inherited")
        inherited.parentID = UUID()
        var disabled = Environment(name: "Disabled")
        var off = Field(name: "off", value: "PRIVATE_VALUE")
        off.enabled = false
        disabled.variables = [off]
        var workspace = Workspace()
        workspace.requests = [portable] + unsupported
        workspace.environments = [inherited, disabled]
        let exporter = HTTPieDesktopDocument(workspace: workspace)
        let first = exporter.rows[0].id
        for row in exporter.rows.dropFirst() {
            XCTAssertThrowsError(try exporter.export([first, row.id], to: target))
            XCTAssertEqual(try Data(contentsOf: target), prior)
        }
        try exporter.export([first], to: target)
        let imported = try HTTPieDesktopImporter.load(from: target)
        XCTAssertEqual(imported.workspace.requests.map(\.url), [portable.url])
    }

    func testRejectNumericFlagsAndUnsupportedGraphQLOperation() throws {
        var malformed = request()
        malformed["queryParams"] = [["name": "arg", "value": "v", "enabled": 1]]
        XCTAssertThrowsError(try HTTPieDesktopImporter.parse(document(malformed, kind: "request")))
        let environment: [String: Any] = [
            "variables": [["name": "key", "value": "v", "isSecret": 0]]
        ]
        XCTAssertThrowsError(
            try HTTPieDesktopImporter.parse(document(environment, kind: "environment")))
        let graphQL = request([
            "type": "graphql",
            "graphql": [
                "query": "query A { x } query B { y }", "variables": "{}", "operationName": "A",
            ],
        ])
        XCTAssertThrowsError(try HTTPieDesktopImporter.parse(document(graphQL, kind: "request")))
    }

    func testMixedWorkspaceDoesNotAccumulateSyntheticGroups() throws {
        let groups = [RequestCollection(name: "One"), RequestCollection(name: "One")]
        var workspace = Workspace()
        workspace.collections = groups
        workspace.requests = groups.map { RequestDraft(collectionID: $0.id) } + [RequestDraft()]
        for index in workspace.requests.indices {
            workspace.requests[index].url = "https://example.test/\(index)"
        }
        for _ in 1...2 {
            let writer = HTTPieDesktopDocument(workspace: workspace)
            let data = try writer.encoded(Set(writer.rows.map(\.id)), includeEditingData: true)
            let reader = try HTTPieDesktopDocument(data: data)
            let unfiled = try reader.imported(["d/0"])
            XCTAssertTrue(unfiled.workspace.requests.isEmpty)
            XCTAssertNil(try XCTUnwrap(unfiled.drafts.first).collectionID)
            XCTAssertTrue(unfiled.workspace.collections.isEmpty)
            workspace = try reader.imported(
                Set(reader.rows.map(\.id)), restoreEditingData: true
            ).workspace
            XCTAssertEqual(workspace.collections.map(\.name), ["One", "One"])
            XCTAssertEqual(workspace.requests[0].collectionID, workspace.collections[0].id)
            XCTAssertEqual(workspace.requests[1].collectionID, workspace.collections[1].id)
            XCTAssertNil(workspace.requests[2].collectionID)
        }
    }

}
