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

    func testTLSAssignmentUsesOnlySavedProfileIDAndRemovalRestoresSystemDefaults() throws {
        var original = RequestDraft(collectionID: UUID())
        original.url = "{{service}}/orders?token={{secret:fixture}}"
        original.headers = [Field(name: "Authorization", value: "{{secret:fixture}}")]
        original.authProfileID = UUID()
        var environment = Environment(name: "Test")
        environment.variables = [Field(name: "service", value: "https://example.test")]
        var client = TLSProfile()
        client.name = "Test Client"
        client.requiresClientIdentity = true
        client.identityReference = Data("synthetic-reference".utf8)
        client.identityLabel = "private label"
        let set = try edit(#"{"kind":"setTLSProfile","name":"test client"}"#)
        let updated = try set.applying(
            to: original, tlsProfiles: [client], environment: environment)
        var expected = original
        expected.tlsProfileID = client.id
        XCTAssertEqual(updated, expected)
        XCTAssertThrowsError(
            try set.applying(to: updated, tlsProfiles: [client], environment: environment))
        let remove = try edit(#"{"kind":"removeTLSProfile"}"#)
        XCTAssertEqual(
            try remove.applying(to: updated, tlsProfiles: [client], environment: environment),
            original)
        XCTAssertThrowsError(try remove.applying(to: updated, environment: environment))
        XCTAssertThrowsError(try remove.applying(to: original, environment: environment))
        environment.variables[0].isMasked = true
        XCTAssertThrowsError(
            try set.applying(to: original, tlsProfiles: [client], environment: environment))
    }

    func testTLSPickerRequiresACompatibleLocalChoiceAndRejectsAmbiguousTitles() throws {
        var draft = RequestDraft()
        draft.url = "https://example.test"
        var secure = TLSProfile()
        secure.name = "Verified"
        var other = TLSProfile()
        other.name = "verified"
        var insecure = TLSProfile()
        insecure.name = "Development"
        insecure.mode = .insecure
        var missing = TLSProfile()
        missing.requiresClientIdentity = true
        var invalid = TLSProfile()
        invalid.mode = .custom
        let profiles = [secure, other, insecure, missing, invalid]
        let choose = try edit(#"{"kind":"chooseTLSProfile"}"#)
        XCTAssertEqual(try choose.tlsChoices(for: draft, profiles: profiles), [secure, other])
        XCTAssertThrowsError(try choose.applying(to: draft, tlsProfiles: profiles))
        let updated = try choose.applying(
            to: draft, tlsProfiles: profiles, selectedTLSProfileID: secure.id)
        XCTAssertEqual(updated.tlsProfileID, secure.id)
        XCTAssertEqual(try choose.tlsChoices(for: updated, profiles: profiles), [other])
        for id in [UUID(), insecure.id, missing.id, invalid.id] {
            XCTAssertThrowsError(
                try choose.applying(to: draft, tlsProfiles: profiles, selectedTLSProfileID: id))
        }
        let named = try edit(#"{"kind":"setTLSProfile","name":"Verified"}"#)
        XCTAssertThrowsError(try named.applying(to: draft, tlsProfiles: profiles))
        XCTAssertThrowsError(try named.applying(to: draft, tlsProfiles: [secure, secure]))
        XCTAssertThrowsError(try named.applying(to: draft, tlsProfiles: []))
        XCTAssertThrowsError(
            try edit(#"{"kind":"setTLSProfile","name":"Development"}"#)
                .applying(to: draft, tlsProfiles: profiles))
        for url in ["http://example.test", "{{unresolved}}/orders", "https://user:pw@example.test"]
        {
            draft.url = url
            XCTAssertThrowsError(try named.applying(to: draft, tlsProfiles: [secure]))
            XCTAssertThrowsError(try choose.tlsChoices(for: draft, profiles: [secure]))
        }
    }

    func testTLSCustomTrustCannotBeBroadenedThroughChat() throws {
        guard let directory = ProcessInfo.processInfo.environment["RILL_TEST_TLS_DIR"] else {
            throw XCTSkip("Run scripts/test.sh to generate the TLS fixture.")
        }
        let root = URL(fileURLWithPath: directory)
        var privateCA = TLSProfile()
        privateCA.name = "Internal"
        privateCA.mode = .custom
        privateCA.includeSystemRoots = false
        privateCA.anchors = [try Data(contentsOf: root.appendingPathComponent("ca.der"))]
        var draft = RequestDraft()
        draft.url = "https://example.test"
        let restricted = try edit(#"{"kind":"setTLSProfile","name":"Internal"}"#)
            .applying(to: draft, tlsProfiles: [privateCA])
        XCTAssertEqual(restricted.tlsProfileID, privateCA.id)
        var broader = privateCA
        broader.id = UUID()
        broader.name = "Broader"
        broader.includeSystemRoots = true
        var same = privateCA
        same.id = UUID()
        same.name = "Same trust"
        let profiles = [privateCA, broader, TLSProfile(), same]
        let choose = try edit(#"{"kind":"chooseTLSProfile"}"#)
        XCTAssertEqual(try choose.tlsChoices(for: restricted, profiles: profiles), [same])
        XCTAssertThrowsError(
            try edit(#"{"kind":"setTLSProfile","name":"Broader"}"#)
                .applying(to: restricted, tlsProfiles: profiles))
        XCTAssertThrowsError(
            try edit(#"{"kind":"removeTLSProfile"}"#)
                .applying(to: restricted, tlsProfiles: profiles))
    }

    func testMalformedAndUnsafeProposals() {
        for raw in [
            #"{"kind":"setTLSProfile","name":""}"#,
            #"{"kind":"setTLSProfile","name":"/tmp/client.p12"}"#,
            #"{"kind":"setTLSProfile","name":"{{secret:name}}"}"#,
            #"{"kind":"setTLSProfile","name":"demo\ntrusted"}"#,
            #"{"kind":"setTLSProfile","name":"demo","value":"private key"}"#,
            #"{"kind":"chooseTLSProfile","id":"arbitrary"}"#,
            #"{"kind":"removeTLSProfile","name":"demo"}"#,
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
