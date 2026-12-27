import Foundation
import XCTest

@testable import RillCore

final class AgentDraftEditTests: XCTestCase {
    private func edit(_ text: String) throws -> AgentDraftEdit {
        try AgentDraftEdit(JSONValueParser(Data(text.utf8)).parse())
    }

    func testJSONReplacementPreservesRequestAndInactiveAlternatives() throws {
        var original = RequestDraft(collectionID: UUID())
        original.method = .POST
        original.url = "https://example.test/items"
        original.headers = [Field(name: "Authorization", value: "{{secret:sample}}")]
        original.authProfileID = UUID()
        original.tlsProfileID = UUID()
        original.bodyMode = .text
        original.body = "old"
        original.contentType = "text/plain"
        original.formFields = [Field(name: "k", value: "v")]
        original.multipartParts = [MultipartPart()]
        original.binaryFile = UploadFileReference(
            path: "/missing", byteCount: 30, modificationDate: .distantPast, fileID: 1)
        original.inactiveGraphQL = GraphQLConfiguration()
        original.postHook = RequestHook()
        var expected = original
        expected.body = #"{"id":9007199254740993}"#
        expected.contentType = "application/json"
        let proposed = try edit(#"{"kind":"json","value":"{\"id\":9007199254740993}"}"#)
        let updated = try proposed.applying(to: original)
        XCTAssertEqual(updated, expected)
        XCTAssertEqual(original.body, "old")
        XCTAssertThrowsError(try proposed.applying(to: updated))
    }

    func testEmptyTextAndRemovalHaveDifferentWireBodies() throws {
        var draft = RequestDraft()
        draft.url = "https://example.test/items"
        draft.method = .POST
        let empty = try edit(#"{"kind":"text","value":""}"#).applying(to: draft)
        XCTAssertEqual(try RequestEngine.prepare(empty, environment: nil).httpBody, Data())
        XCTAssertEqual(empty.contentType, "text/plain")
        let remove = try edit(#"{"kind":"removeBody"}"#)
        let cleared = try remove.applying(to: empty)
        XCTAssertEqual(cleared.bodyMode, RequestBodyMode.none)
        XCTAssertNil(try RequestEngine.prepare(cleared, environment: nil).httpBody)
        XCTAssertThrowsError(try remove.applying(to: cleared))
        draft.body = "legacy body"
        XCTAssertEqual(try remove.applying(to: draft).body, "")
    }

    func testMethodAndHeaderChangesStayLocalUntilAppliedToDraft() throws {
        let original = RequestDraft()
        let method = try edit(#"{"kind":"method","value":"PATCH"}"#)
        let patch = try method.applying(to: original)
        XCTAssertEqual(patch.method, .PATCH)
        let add = try edit(#"{"kind":"setHeader","name":"Accept","value":"text/plain"}"#)
        let added = try add.applying(to: patch)
        let change = try edit(#"{"kind":"setHeader","name":"ACCEPT","value":"application/json"}"#)
        let updated = try change.applying(to: added)
        XCTAssertEqual(updated.headers.count, 1)
        XCTAssertEqual(updated.headers.first?.id, added.headers.first?.id)
        XCTAssertEqual(updated.headers.first?.value, "application/json")
        let remove = try edit(#"{"kind":"removeHeader","name":"accept"}"#)
        XCTAssertEqual(try remove.applying(to: updated), patch)
        var workspace = Workspace()
        workspace.requests = [original]
        var editor = EditorSessionState()
        try editor.update(updated, savedIn: workspace)
        XCTAssertTrue(editor.isDirty(original.id, in: workspace))
        XCTAssertEqual(workspace.requests, [original])
    }

    func testMalformedAndUnsafeProposals() {
        for raw in [
            #"{"kind":"method","value":"CONNECT"}"#,
            #"{"kind":"method","value":"POST","url":"https://example.test"}"#,
            #"{"kind":"removeBody","value":null}"#,
            #"{"kind":"removeBody","kind":"method","value":"DELETE"}"#,
            #"{"kind":"removeHeader","name":"Accept","value":""}"#,
            #"{"kind":"setHeader","name":"User-Agent","value":"abc\r\nHost: override"}"#,
            #"{"kind":"setHeader","name":"Accept","value":"{{secret:key}}"}"#,
            #"{"kind":"text","value":"{{variable}}"}"#,
            #"{"kind":"text","value":"\u007b\u007bsecret:key}}"}"#,
            #"{"kind":"text","value":"\u0000"}"#,
            #"{"kind":"text","value":"hello\u202e"}"#,
            #"{"kind":"json","value":{"id":1}}"#,
            #"{"kind":"json","value":"{\"id\":1,\"id\":2}"}"#,
            #"{"kind":"json","value":"{"}"#,
            #"{"kind":"deleteRequest"}"#,
            #"{"kind":"file","value":"/missing"}"#,
        ] {
            XCTAssertThrowsError(try edit(raw), raw)
        }
        for name in [
            "Authorization", "Proxy-Authorization", "Cookie", "Set-Cookie", "Host", "X-API-Key",
            "X-HTTP-Method-Override", "Content-Length", "Transfer-Encoding", "X-Custom-Secret",
        ] {
            XCTAssertThrowsError(try edit(#"{"kind":"removeHeader","name":"\#(name)"}"#))
        }
    }

    func testByteLimitsAndInvalidOverwriteTargets() throws {
        let maximum = String(repeating: "ß", count: 8 * 1024)
        let body = try edit(#"{"kind":"text","value":"\#(maximum)"}"#)
        XCTAssertThrowsError(try edit(#"{"kind":"text","value":"\#(maximum)x"}"#))
        let oversized = String(repeating: "a", count: 1025)
        XCTAssertThrowsError(
            try edit(#"{"kind":"setHeader","name":"Accept","value":"\#(oversized)"}"#))
        var draft = RequestDraft()
        for mode in [RequestBodyMode.form, .multipart, .binary] {
            draft.bodyMode = mode
            XCTAssertThrowsError(try body.applying(to: draft))
        }
        draft.bodyMode = RequestBodyMode.none
        draft.body = "hidden alternative"
        XCTAssertThrowsError(try body.applying(to: draft))
        draft.bodyMode = .text
        draft.body = "{{secret:sample}}"
        XCTAssertThrowsError(try body.applying(to: draft))
        draft.body = ""
        draft.headers = [Field(name: "content-type", value: "application/json")]
        XCTAssertThrowsError(try body.applying(to: draft))
        draft.headers = []
        draft.graphql = GraphQLConfiguration()
        XCTAssertThrowsError(try body.applying(to: draft))
        XCTAssertThrowsError(try edit(#"{"kind":"method","value":"HEAD"}"#).applying(to: draft))
    }

    func testHeaderProtectionAccountsForAliasesAndAuthentication() throws {
        let set = try edit(#"{"kind":"setHeader","name":"Accept","value":"text/plain"}"#)
        var draft = RequestDraft()
        let header = Field(name: "accept", value: "application/json")
        draft.headers = [header, header]
        XCTAssertThrowsError(try set.applying(to: draft))
        draft.headers = [header]
        draft.headers[0].isMasked = true
        XCTAssertThrowsError(try set.applying(to: draft))
        draft.headers[0].isMasked = false
        draft.headers[0].enabled = false
        XCTAssertThrowsError(try set.applying(to: draft))
        draft.headers = [Field(name: "Accept", value: "{{secret:name}}")]
        XCTAssertThrowsError(try set.applying(to: draft))
        draft.headers = [Field(name: "{{customName}}", value: "sample")]
        XCTAssertThrowsError(try set.applying(to: draft))
        draft.headers = []
        draft.apiKeyName = " ACCEPT "
        XCTAssertThrowsError(try set.applying(to: draft))
        draft.apiKeyName = nil
        var profile = AuthenticationProfile()
        profile.kind = .apiKey
        draft.authProfileID = profile.id
        XCTAssertThrowsError(try set.applying(to: draft))
        profile.apiKeyName = "{{keyName}}"
        XCTAssertThrowsError(try set.applying(to: draft, profiles: [profile]))
        profile.apiKeyName = "accept"
        XCTAssertThrowsError(try set.applying(to: draft, profiles: [profile]))
    }
}
