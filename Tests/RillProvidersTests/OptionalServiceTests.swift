import Foundation
import XCTest

@testable import RillCore
@testable import RillIntelligence
@testable import RillProviders

final class OptionalServiceTests: XCTestCase, @unchecked Sendable {
    func testReleaseDiscoverySortsNumericTagsAndDerivesOnlyProjectLinks() throws {
        let data = Data(
            #"""
            [{"tag_name":"v1.2.10-dev.9","prerelease":true,"draft":false},
             {"tag_name":"v1.2.10-dev.10","prerelease":true,"draft":false,"html_url":"https://example.invalid"},
             {"tag_name":"v1.2.9","prerelease":false,"draft":false},
             {"tag_name":"v2.0.0","prerelease":false,"draft":true},
             {"tag_name":"v2.0.0/../../bad","prerelease":false,"draft":false},
             {"tag_name":"v3.0.0-dev.2","prerelease":false,"draft":false}]
            """#.utf8)
        let release = try XCTUnwrap(RillUpdates.parse(data, installed: "v1.2.10-dev.9"))
        XCTAssertEqual(release.tag, "v1.2.10-dev.10")
        XCTAssertEqual(
            release.url.absoluteString,
            "https://github.com/alby-raju/Rill/releases/tag/v1.2.10-dev.10")
        XCTAssertTrue(release.isNewer)
        XCTAssertTrue(release.isPreview)
        XCTAssertEqual(try RillUpdates.parse(data, installed: "v1.2.10")?.isNewer, false)
        let stable = Data(#"[{"tag_name":"v1.2.10","prerelease":false,"draft":false}]"#.utf8)
        XCTAssertEqual(try RillUpdates.parse(stable, installed: "v1.2.10-dev.10")?.isNewer, true)
        XCTAssertNil(try RillUpdates.parse(Data("[]".utf8)))
        XCTAssertThrowsError(try RillUpdates.parse(Data("{}".utf8)))
    }

    func testSuggestionTransportIsLoopbackOnlyAndSendsJustThePrompt() throws {
        for invalid in [
            "http://127.0.0.1/s", "http://127.0.0.1:0/s",
            "https://127.0.0.1:8181@host.test/", "https://127.0.0.1.example.test:8080/x",
            "http://localhost:8080/x", "https://127.0.0.1:8080/x?secret=1",
            "http://user@127.0.0.1:8888", "https://example.invalid:8000/x",
            "file:///tmp/model", "http://[::]:8080/", "http://[::1]:8031/a#test",
        ] {
            XCTAssertThrowsError(try RequestSuggestion.endpoint(invalid), invalid)
        }
        XCTAssertNoThrow(try RequestSuggestion.endpoint("http://[::1]:8080/generate"))
        let request = try RequestSuggestion.providerRequest(
            endpoint: "http://127.0.0.1:8123/query",
            prompt: "Create a sample request")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertEqual(
            try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody)),
            ["prompt": "Create a sample request"])
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertThrowsError(
            try RequestSuggestion.providerRequest(
                endpoint: "http://127.0.0.1:8123/query",
                prompt: String(repeating: "a", count: 16385)))
    }

    func testProviderResultsAreEditableButCannotAddCredentialsFilesTemplatesOrHooks() throws {
        let example =
            #"{"method":"POST","url":"https://example.invalid/items","headers":{"X-Example":"yes"},"body":"one"}"#
        let wrapped = try JSONEncoder().encode(["response": example])
        let text = try RequestSuggestion.editable(wrapped)
        let draft = try RequestSuggestion.draft(text.replacingOccurrences(of: "one", with: "two"))
        XCTAssertEqual(draft.body, "two")
        XCTAssertEqual(draft.headers.first?.value, "yes")
        XCTAssertNil(draft.authProfileID)
        XCTAssertEqual(draft.inheritsCollectionAuth, false)
        XCTAssertEqual(draft.auth, .none)
        XCTAssertNil(draft.preHook)
        XCTAssertNil(draft.binaryFile)
        for addition in [
            #""headers":{"Authorization":"Bearer bad"}"#,
            #""headers":{"X-Header":"{{secret:id}}"}"#,
            #""headers":{"Cookie":"id=private"}"#,
            #""preHook":{"enabled":true}"#, #""body":"{{variable}}""#,
            #""file":"/tmp/unsafe""#, #""authProfileID":"bad""#,
        ] {
            let input = #"{"method":"POST","url":"https://example.invalid/items","# + addition + "}"
            XCTAssertThrowsError(try RequestSuggestion.draft(input), input)
        }
        XCTAssertThrowsError(
            try RequestSuggestion.draft(#"{"method":"GET","url":"http://x:y@example.test"}"#))
    }

    func testCustomRequestRegenerationEditingAndIsolation() async throws {
        guard let base = ProcessInfo.processInfo.environment["RILL_TEST_LIVE_URL"] else {
            throw XCTSkip("Requires the loopback service from scripts/test.sh.")
        }
        let url = base + "/suggest-echo"
        XCTAssertThrowsError(
            try RequestSuggestion.providerRequest(endpoint: url, prompt: "items", provider: .device)
        )
        XCTAssertThrowsError(
            try RequestSuggestion.draft(
                #"{"method":"GET","url":"https://example.test?api_key=bad"}"#))
        for text in ["first", "second"] {
            let reply = try await RequestSuggestion.generate(
                endpoint: url, prompt: text, provider: .custom)
            XCTAssertEqual(try RequestSuggestion.draft(reply).body, text)
            let draft = try RequestSuggestion.draft(
                reply.replacingOccurrences(of: text, with: "edited"))
            var editor = EditorSessionState()
            let workspace = Workspace.starter
            try editor.update(draft, savedIn: workspace)
            XCTAssertEqual(editor.request(draft.id, in: workspace)?.body, "edited")
            XCTAssertNil(draft.collectionID)
            XCTAssertFalse(workspace.requests.contains(where: { $0.id == draft.id }))
        }
    }
    func testPromptOnlyLoopbackProviderDoesNotFollowRedirects() async throws {
        guard let base = ProcessInfo.processInfo.environment["RILL_TEST_LIVE_URL"] else {
            throw XCTSkip("Requires the loopback service from scripts/test.sh.")
        }
        let response = try await RequestSuggestion.generate(
            endpoint: base + "/suggest",
            prompt: "List the sample items.")
        XCTAssertEqual(try RequestSuggestion.draft(response).url, "https://example.invalid/items")
        do {
            _ = try await RequestSuggestion.generate(
                endpoint: base + "/suggest-redirect",
                prompt: "List the sample items.")
            XCTFail("Unexpected redirect")
        } catch is SuggestionError {}
    }
    func testAssistedCurrentTabKeepsIdentityAndDropsOriginState() throws {
        XCTAssertNil(RequestSuggestion.inlinePrompt("Create a request for items"))
        XCTAssertEqual(RequestSuggestion.inlinePrompt("? Search items"), "Search items")
        for input in [
            "https://example.invalid/a b", "{{base}}/a b", "curl -i x", "http GET x", ":8080/a",
        ] {
            XCTAssertNil(RequestSuggestion.inlinePrompt(input))
        }
        var prior = RequestDraft(collectionID: UUID())
        prior.url = "https://old.example.invalid"
        prior.auth = .bearer
        prior.credential = "SYNTHETIC"
        prior.headers = [Field(name: "X-Private", value: "secret")]
        prior.authProfileID = UUID()
        prior.tlsProfileID = UUID()
        prior.inheritsCollectionAuth = true
        let text = #"{"method":"POST","url":"https://new.example.invalid/items","body":"reviewed"}"#
        let proposed = try RequestSuggestion.replacement(text, original: prior, current: prior)
        XCTAssertEqual(proposed.id, prior.id)
        XCTAssertEqual(proposed.collectionID, prior.collectionID)
        XCTAssertEqual(proposed.name, "POST new.example.invalid")
        XCTAssertEqual(proposed.body, "reviewed")
        XCTAssertEqual(proposed.inheritsCollectionAuth, false)
        XCTAssertTrue(proposed.credential.isEmpty)
        XCTAssertTrue(proposed.headers.isEmpty)
        XCTAssertNil(proposed.authProfileID)
        XCTAssertNil(proposed.tlsProfileID)
        var stale = prior
        stale.name = "edited"
        XCTAssertThrowsError(
            try RequestSuggestion.replacement(text, original: prior, current: stale))
    }
}
