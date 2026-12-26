import XCTest
import ZIPFoundation

@testable import RillCore

@MainActor final class ForeignImportParityTests: XCTestCase {
    private let address = "https://example.invalid/catalog/:item/:item?raw=%2B"
    private func collection(_ url: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "info": [
                "name": "Items",
                "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json",
            ],
            "item": [["name": "read", "request": ["method": "GET", "url": url]]],
        ])
    }

    private func fromArchive(_ data: Data, format: ForeignImportFormat) throws -> RequestDraft {
        let zip = try Archive(accessMode: .create)
        let extensionName = data.first == 123 ? "json" : "yaml"
        try zip.addEntry(
            with: "exports/group." + extensionName, type: .file,
            uncompressedSize: Int64(data.count), compressionMethod: .deflate
        ) { offset, size in
            data.subdata(in: Int(offset)..<min(data.count, Int(offset) + size))
        }
        let dump = try ForeignDump(XCTUnwrap(zip.data), format: format)
        let imported = try dump.imported(Set(dump.members.map(\.id)))
        return try XCTUnwrap(imported.workspace.requests.first)
    }

    private func assertPath(_ draft: RequestDraft) throws {
        XCTAssertEqual(draft.url, address)
        XCTAssertEqual(draft.pathParameters?.map(\.name), ["item", "off"])
        XCTAssertEqual(draft.pathParameters?.map(\.enabled), [true, false])
        var scope = Environment(name: "Local")
        scope.variables = [Field(name: "slug", value: "x /?#%")]
        let request = try RequestEngine.prepare(draft, environment: scope)
        let expected = "x%20%2F%3F%23%25"
        XCTAssertEqual(
            request.url?.absoluteString,
            "https://example.invalid/catalog/\(expected)/\(expected)?raw=%2B")
    }

    func testArchiveAndJSONRawAndSDKPathVariablesRoundTrip() throws {
        let values: [[String: Any]] = [
            ["key": "item", "value": "{{slug}}"],
            ["key": "off", "value": "disabled", "disabled": true],
        ]
        for url: [String: Any] in [
            ["raw": address, "variable": values],
            [
                "protocol": "https", "host": ["example", "invalid"],
                "path": ["catalog", ":item", ":item"], "variable": values,
                "query": [["key": "raw", "value": "%2B"]],
            ],
        ] {
            let data = try collection(url)
            let imported = try PostmanImporter.parse(data)
            try assertPath(XCTUnwrap(imported.workspace.requests.first))
            try assertPath(fromArchive(data, format: .postman))
            let exported = try PostmanExporter.collection(imported.workspace)
            let second = try PostmanImporter.parse(exported)
            try assertPath(XCTUnwrap(second.workspace.requests.first))
        }
    }

    func testInsomniaLegacyAndYAMLPathsSurviveArchiveAndReexport() throws {
        let data = Data(
            #"""
            {"__export_format":4,"resources":[{"_id":"wrk_1","_type":"workspace","name":"demo"},
            {"_id":"req_1","_type":"request","parentId":"wrk_1","name":"read","method":"GET",
            "url":"https://example.invalid/catalog/:item/:item?raw=%2B",
            "pathParameters":[{"name":"item","value":"{{ _.slug }}"},{"name":"off","disabled":true}]}]}
            """#.utf8)
        let yaml = Data(
            """
            type: collection.insomnia.rest/5.0
            schema_version: "5.1"
            name: demo
            collection:
              - name: read
                method: GET
                url: "https://example.invalid/catalog/{item}/{item}?raw=%2B"
                pathParameters:
                  - name: ":item"
                    value: "{{ _.slug }}"
                  - name: off
                    value: "dormant"
                    disabled: true
            """.utf8)
        for bytes in [data, yaml] {
            let source = try InsomniaImporter.parse(bytes)
            try assertPath(XCTUnwrap(source.workspace.requests.first))
            try assertPath(fromArchive(bytes, format: .insomnia))
            let exported = try InsomniaExporter.collection(source.workspace, environment: nil)
            let second = try InsomniaImporter.parse(exported)
            try assertPath(XCTUnwrap(second.workspace.requests.first))
        }
    }

    func testAmbiguousParametersRejectedAndSecretsStayOutOfExports() throws {
        for rows: [[String: Any]] in [
            [["key": "missing", "value": "1"]],
            [["key": "item", "value": "1"], ["key": "item", "value": "2"]],
            [["key": "item", "value": "1", "disabled": 1]],
            [["key": "item/day", "value": "1"]],
        ] {
            let data = try collection(["raw": address, "variable": rows])
            XCTAssertThrowsError(try PostmanImporter.parse(data))
            XCTAssertThrowsError(try fromArchive(data, format: .postman))
        }
        let data = try collection([
            "raw": address,
            "variable": [["key": "item", "type": "secret", "value": "PRIVATE_PATH"]],
        ])
        let result = try PostmanImporter.parse(data)
        XCTAssertEqual(Array(result.secretValues.values), ["PRIVATE_PATH"])
        let field = try XCTUnwrap(result.workspace.requests.first?.pathParameters?.first)
        XCTAssertEqual(field.isMasked, true)
        XCTAssertTrue(field.value.contains("{{secret:"))
        for data in try [
            WorkspaceFile.encode(result.workspace), PostmanExporter.collection(result.workspace),
            InsomniaExporter.collection(result.workspace, environment: nil),
        ] {
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("PRIVATE_PATH"))
        }
    }

    func testPathValidationKeepsQueryOutsideAndTemplatesIntact() throws {
        let data = try collection([
            "raw": "{{origin}}/items/:id?drop=1",
            "variable": [["key": "id", "value": "{{slot}}"]],
            "query": [["key": "drop", "value": "1", "disabled": true]],
        ])
        let draft = try XCTUnwrap(PostmanImporter.parse(data).workspace.requests.first)
        XCTAssertEqual(draft.url, "{{origin}}/items/:id")
        var scope = Environment(name: "test")
        scope.variables = [
            Field(name: "origin", value: "https://example.invalid"),
            Field(name: "slot", value: ".."),
        ]
        XCTAssertThrowsError(try RequestEngine.prepare(draft, environment: scope))
        scope.variables[1].value = "3/4"
        XCTAssertEqual(
            try RequestEngine.prepare(draft, environment: scope).url?.absoluteString,
            "https://example.invalid/items/3%2F4")
    }

    private func document() throws -> HTTPieDesktopDocument {
        try HTTPieDesktopDocument(
            data: Data(
                #"""
                {"meta":{"format":"httpie","version":"1.0.0","contentType":"workspace"},
                 "entry":{"name":"Source","icon":{"name":"globe","color":"green"},
                 "collections":[{"name":"API","auth":{"type":"none"},"requests":[]}],
                 "environments":[{"name":"Incoming", "isDefault":false, "isLocalOnly":true,
                 "variables":[{"name":"key","value":"PRIVATE_VARIABLE","isSecret":true}]}],
                 "drafts":[{"name":"Draft","url":"https://example.invalid/","method":"GET",
                 "auth":{"type":"bearer","credentials":{"username":"","password":"PRIVATE_DRAFT"}},
                 "pathParams":[],"queryParams":[],"headers":[],"body":{"type":"none"}}]}}
                """#.utf8))
    }

    func testEveryCombinationOfSpaceNameIconAndColorIsIndependent() throws {
        let input = try document()
        XCTAssertEqual(input.availableMetadata, .all)
        var local = Workspace.starter
        local.name = "Destination"
        local.icon = WorkspaceIcon(name: "rocket", color: "pink")
        let incoming = try input.imported([])
        XCTAssertTrue(incoming.workspace.collections.isEmpty)
        XCTAssertTrue(incoming.secretValues.isEmpty)
        XCTAssertTrue(incoming.drafts.isEmpty)
        for mask: UInt8 in 0...7 {
            let selection = WorkspaceMetadataSelection(rawValue: mask)
            let plan = try ForeignImportPlan(incoming, current: local, metadata: selection)
            let result = try plan.applying(to: local)
            XCTAssertEqual(result.name, selection.contains(.name) ? "Source" : "Destination")
            XCTAssertEqual(result.icon?.name, selection.contains(.icon) ? "globe" : "rocket")
            XCTAssertEqual(result.icon?.color, selection.contains(.color) ? "green" : "pink")
            XCTAssertEqual(result.requests, local.requests)
            XCTAssertEqual(result.collections, local.collections)
        }
        XCTAssertEqual(try ForeignImportPlan(incoming, current: local).applying(to: local), local)
    }

    func testWorkspaceShapeCanExportOnlySpaceMetadata() throws {
        var space = Workspace.starter
        space.name = "New"
        space.icon = WorkspaceIcon(name: "lock", color: "orange")
        let doc = HTTPieDesktopDocument(workspace: space)
        XCTAssertThrowsError(try doc.encoded([]))
        let bytes = try doc.encoded([], shape: .workspace)
        let result = try HTTPieDesktopDocument(data: bytes).imported([])
        XCTAssertEqual(result.workspace.name, space.name)
        XCTAssertEqual(result.workspace.icon, space.icon)
        XCTAssertTrue(result.workspace.requests.isEmpty)
        XCTAssertTrue(result.workspace.collections.isEmpty)
        XCTAssertTrue(result.workspace.environments.isEmpty)
        XCTAssertTrue(result.drafts.isEmpty)
    }

    func testSingleUnsavedRequestExportsAsDraftAndFiledEditingDataKeepsMembership() throws {
        var source = Workspace()
        let collection = RequestCollection(name: "Group")
        source.collections = [collection]
        var draft = RequestDraft(collectionID: collection.id)
        draft.url = address
        draft.pathParameters = [Field(name: "item", value: "42")]
        draft.auth = .bearer
        draft.credential = "PRIVATE_BEARER"
        let exporter = HTTPieDesktopDocument(workspace: source, drafts: [draft])
        for editable in [false, true] {
            let bytes = try exporter.encoded([draft.id.uuidString], includeEditingData: editable)
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("PRIVATE_BEARER"))
            let imported = try HTTPieDesktopImporter.parse(bytes, restoreEditingData: editable)
            XCTAssertTrue(imported.workspace.requests.isEmpty)
            XCTAssertEqual(imported.drafts.count, 1)
            let recovered = try XCTUnwrap(imported.drafts.first)
            XCTAssertEqual(recovered.pathParameters?.first?.value, "42")
            if editable {
                XCTAssertEqual(
                    recovered.collectionID, try XCTUnwrap(imported.workspace.collections.first).id)
            }
        }
    }

    func testImportKeepsDraftCredentialsAndTabsInSeparateRevisionedStore() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = LocalSpaceStorage(root: directory, id: UUID())
        try target.create(name: "Existing")
        let saved = TestCredentials()
        let named = TestCredentials()
        let unsaved = TestCredentials()
        let session = WorkspaceSession(
            url: target.workspace, credentials: saved, namedCredentials: named)
        let workspace = try await session.open()
        let checkpoint = EditorSessionPersistence(url: target.checkpoint, credentials: unsaved)
        var state = try await checkpoint.open(in: workspace)
        var current = RequestDraft()
        current.name = "Keep me"
        current.url = "https://example.invalid/other"
        try state.update(current, savedIn: workspace)
        try await checkpoint.checkpoint(state, workspace: workspace)
        let oldWorkspace = try Data(contentsOf: target.workspace)
        let oldCheckpoint = try Data(contentsOf: target.checkpoint)
        let input = try document()
        let incoming = try input.imported(Set(input.rows.map(\.id)))
        let plan = try ForeignImportPlan(incoming, current: workspace, metadata: [.icon])
        XCTAssertEqual(plan.preview.requests, 0)
        XCTAssertEqual(plan.drafts.count, 1)
        XCTAssertFalse(plan.preview.warnings.joined().contains("PRIVATE_"))
        let draft = try XCTUnwrap(plan.drafts.first)
        XCTAssertNotEqual(draft.id, incoming.drafts.first?.id)
        XCTAssertEqual(named.count, 0)
        unsaved.failures(write: true)
        do {
            _ = try await session.applyForeignImport(
                plan, current: workspace, editor: state, checkpoint: checkpoint)
            XCTFail("Ignored a denied draft credential write")
        } catch {}
        XCTAssertEqual(named.nonemptyCount, 0)
        XCTAssertEqual(try Data(contentsOf: target.workspace), oldWorkspace)
        XCTAssertEqual(try Data(contentsOf: target.checkpoint), oldCheckpoint)
        unsaved.failures()
        let result = try await session.applyForeignImport(
            plan, current: workspace, editor: state, checkpoint: checkpoint)
        XCTAssertEqual(result.workspace.name, "Existing")
        XCTAssertEqual(result.workspace.icon?.name, "globe")
        XCTAssertTrue(result.workspace.requests.isEmpty)
        XCTAssertEqual(result.editor.drafts.map(\.name), ["Keep me", "Draft"])
        XCTAssertEqual(result.editor.activeID, draft.id)
        XCTAssertEqual(try unsaved.read(draft.id), "PRIVATE_DRAFT")
        XCTAssertEqual(saved.nonemptyCount, 0)
        XCTAssertEqual(named.nonemptyCount, 1)
        let revision = await session.currentRevision()
        XCTAssertEqual(result.editor.baseRevision, revision)
        for url in [target.workspace, target.checkpoint] {
            XCTAssertFalse(try String(contentsOf: url, encoding: .utf8).contains("PRIVATE_"))
        }
        try await checkpoint.checkpoint(result.editor, workspace: result.workspace)
        let reopened = EditorSessionPersistence(url: target.checkpoint, credentials: unsaved)
        let recovered = try await reopened.open(in: result.workspace)
        XCTAssertEqual(recovered.drafts, result.editor.drafts)
        XCTAssertEqual(recovered.openTabs, result.editor.openTabs)
    }

    func testFailedWorkspaceReplacementRestoresAbsentOrExistingDraftCheckpoint() async throws {
        for existing in [false, true] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(
                UUID().uuidString)
            let target = LocalSpaceStorage(root: root, id: UUID())
            try target.create(name: "Read only")
            let directory = target.workspace.deletingLastPathComponent()
            let manager = FileManager.default
            defer {
                try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
                try? manager.removeItem(at: root)
            }
            let url = root.appendingPathComponent("editable-checkpoint.json")
            let named = TestCredentials()
            let drafts = TestCredentials()
            let session = WorkspaceSession(
                url: target.workspace, credentials: TestCredentials(), namedCredentials: named)
            let workspace = try await session.open()
            let checkpoint = EditorSessionPersistence(url: url, credentials: drafts)
            var editor = try await checkpoint.open(in: workspace)
            if existing {
                var retained = RequestDraft()
                retained.name = "Prior tab"
                try editor.update(retained, savedIn: workspace)
                try await checkpoint.checkpoint(editor, workspace: workspace)
            }
            let previous = try? Data(contentsOf: url)
            let oldWorkspace = try Data(contentsOf: target.workspace)
            let plan = try ForeignImportPlan(
                document().imported(["e/0", "d/0"]), current: workspace)
            let priorWrites = drafts.count
            try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
            do {
                _ = try await session.applyForeignImport(
                    plan, current: workspace, editor: editor, checkpoint: checkpoint)
                XCTFail("Wrote to read-only destination")
            } catch {}
            XCTAssertGreaterThan(drafts.count, priorWrites)
            XCTAssertGreaterThan(named.count, 0)
            XCTAssertEqual(drafts.nonemptyCount, 0)
            XCTAssertEqual(named.nonemptyCount, 0)
            XCTAssertEqual(try? Data(contentsOf: url), previous)
            XCTAssertEqual(try Data(contentsOf: target.workspace), oldWorkspace)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            let retry = try await session.applyForeignImport(
                plan, current: workspace, editor: editor, checkpoint: checkpoint)
            XCTAssertEqual(retry.editor.drafts.count, existing ? 2 : 1)
        }
    }

    func testStaleCheckpointAndFullTabBarPreventImport() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = LocalSpaceStorage(root: directory, id: UUID())
        try target.create(name: "Testing")
        let session = WorkspaceSession(url: target.workspace, credentials: TestCredentials())
        let current = try await session.open()
        let checkpoint = EditorSessionPersistence(
            url: target.checkpoint, credentials: TestCredentials())
        let previous = try await checkpoint.open(in: current)
        let plan = try ForeignImportPlan(document().imported(["d/0"]), current: current)
        var full = previous
        for _ in 1...100 { try full.open(UUID()) }
        XCTAssertThrowsError(try plan.stagingDrafts(in: full))
        let peer = EditorSessionPersistence(url: target.checkpoint, credentials: TestCredentials())
        let fresh = try await peer.open(in: current)
        try await peer.checkpoint(fresh, workspace: current)
        let bytes = try Data(contentsOf: target.checkpoint)
        let workspaceBytes = try Data(contentsOf: target.workspace)
        do {
            _ = try await session.applyForeignImport(
                plan, current: current, editor: previous, checkpoint: checkpoint)
            XCTFail("Stale draft checkpoint was overwritten")
        } catch { XCTAssertEqual(error as? WorkspaceError, .conflict) }
        XCTAssertEqual(try Data(contentsOf: target.checkpoint), bytes)
        XCTAssertEqual(try Data(contentsOf: target.workspace), workspaceBytes)
    }
}
