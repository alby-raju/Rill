import Foundation
import XCTest

@testable import RillCore

final class WorkbenchParityTests: XCTestCase {
    func testFormEncodingSwitchMirrorsEditsAndKeepsFileOrder() throws {
        var draft = RequestDraft()
        draft.url = "https://example.invalid"
        draft.method = .POST
        draft.bodyMode = .form
        var disabled = Field(name: "q", value: "disabled")
        disabled.enabled = false
        var fileText = Field(name: "q", value: "from text file")
        fileText.fileTextName = "local.txt"
        draft.editForm([Field(name: "q", value: "example"), disabled, fileText])
        draft.selectBody(.multipart)
        var parts = try XCTUnwrap(draft.multipartParts)
        XCTAssertEqual(parts.map(\.name), ["q", "q", "q"])
        XCTAssertEqual(parts.last?.fileTextName, "local.txt")
        XCTAssertFalse(parts[1].enabled)
        XCTAssertThrowsError(try UploadBody.illustrated(draft, environment: nil))
        // Selecting the source imports the text and clears the placeholder.
        parts[2].fileTextName = nil
        draft.editMultipart(parts)
        let wire = String(
            decoding: try UploadBody.illustrated(draft, environment: nil).0, as: UTF8.self)
        XCTAssertTrue(wire.contains("example"))
        XCTAssertFalse(wire.contains("disabled"))
        parts[0].contentType = "text/markdown"
        parts[0].value = "updated"
        var file = MultipartPart()
        file.name = "binary"
        file.kind = .file
        file.filename = "payload.bin"
        file.enabled = false
        parts.insert(file, at: 1)
        draft.editMultipart(parts)
        draft.selectBody(.form)
        let encoded = try RequestEngine.prepare(draft, environment: nil)
        XCTAssertEqual(
            String(decoding: try XCTUnwrap(encoded.httpBody), as: UTF8.self),
            "q=updated&q=from+text+file")
        var rows = try XCTUnwrap(draft.formFields)
        XCTAssertEqual(rows.count, 3)
        rows[0].value = "latest"
        rows.remove(at: 1)
        draft.editForm(rows)
        draft.selectBody(.text)
        draft.selectBody(.multipart)
        let result = try XCTUnwrap(draft.multipartParts)
        XCTAssertEqual(result[0].value, "latest")
        XCTAssertEqual(result[0].contentType, "text/markdown")
        XCTAssertEqual(result[1], file)
        XCTAssertEqual(result.count, 3)
        draft.selectBody(.form)
        draft.editForm([])
        draft.selectBody(.multipart)
        XCTAssertEqual(draft.multipartParts, [file])
    }

    func testIndependentImportedFormsRequireExplicitReplacement() throws {
        var draft = RequestDraft()
        draft.bodyMode = .form
        draft.formFields = [Field(name: "first", value: "one")]
        var part = MultipartPart()
        part.name = "other"
        part.value = "two"
        draft.multipartParts = [part]
        XCTAssertTrue(draft.hasIndependentForm(for: .multipart))
        draft.selectBody(.multipart)
        XCTAssertEqual(draft.multipartParts, [part])
        draft.selectBody(.text)
        draft.selectBody(.form)
        XCTAssertEqual(draft.formFields?.first?.value, "one")
        draft.selectBody(.multipart, replaceAlternative: true)
        XCTAssertEqual(draft.multipartParts?.first?.value, "one")
    }

    func testIntrospectionScopeIncludesResolvedInputsAndIgnoresQueryEdits() throws {
        var draft = RequestDraft()
        draft.url = "{{base}}/graphql"
        draft.graphql = GraphQLConfiguration()
        var env = Environment(name: "A")
        env.variables = [Field(name: "base", value: "https://api.example.invalid")]
        let original = GraphQLSchemaContext(draft, environment: env)
        let originalTag = try original.tag()
        draft.graphql?.query = "{ health }"
        draft.graphql?.schemaEndpoint = originalTag
        XCTAssertEqual(try GraphQLSchemaContext(draft, environment: env).tag(), originalTag)
        env.variables[0].value = "https://staging.example.invalid"
        let changed = GraphQLSchemaContext(draft, environment: env)
        XCTAssertNotEqual(changed, original)
        XCTAssertNotEqual(try changed.tag(), originalTag)
        draft.headers.append(Field(name: "X-Region", value: "west"))
        XCTAssertNotEqual(
            try GraphQLSchemaContext(draft, environment: env).tag(), try changed.tag())
        draft.auth = .bearer
        draft.credential = "SYNTHETIC_SECRET"
        let first = try GraphQLSchemaContext(draft, environment: env, secretRevision: UUID()).tag()
        XCTAssertFalse(first.contains(draft.credential))
        XCTAssertFalse(first.contains("example.invalid"))
        XCTAssertNotEqual(
            first, try GraphQLSchemaContext(draft, environment: env, secretRevision: UUID()).tag())
        let prior = try GraphQLSchemaContext(draft, environment: env).tag()
        draft.credential = "OTHER_SECRET"
        XCTAssertNotEqual(prior, try GraphQLSchemaContext(draft, environment: env).tag())
        var profile = AuthenticationProfile()
        draft.authProfileID = profile.id
        let base = try GraphQLSchemaContext(draft, environment: env, profiles: [profile]).tag()
        profile.secretName = "rotated"
        XCTAssertNotEqual(
            base, try GraphQLSchemaContext(draft, environment: env, profiles: [profile]).tag())
    }

    func testRelativeLinksUseSafeExpandedBase() throws {
        var draft = RequestDraft()
        draft.url = "{{base}}/v1"
        var env = Environment(name: "A")
        env.variables = [
            Field(name: "base", value: "https://{{host}}"),
            Field(name: "host", value: "api.example.invalid"),
        ]
        let base = MessageLink.editorBase(for: draft, environment: env)
        let link = try XCTUnwrap(
            MessageLink.find(in: #"{"next":"/api/users"}"#, baseURL: base).first)
        XCTAssertEqual(link.url.absoluteString, "https://api.example.invalid/api/users")
        draft.url = "{{base}}/items/:id/details?token={{secret:private}}#fragment"
        draft.pathParameters = [Field(name: "id", value: "a/b")]
        XCTAssertEqual(
            MessageLink.editorBase(for: draft, environment: env),
            "https://api.example.invalid/items/a%2Fb/details")
        env.variables[1].isMasked = true
        XCTAssertNil(MessageLink.editorBase(for: draft, environment: env))
        env.variables[1].isMasked = nil
        env.variables[1].value = "{{secret:private}}"
        XCTAssertNil(MessageLink.editorBase(for: draft, environment: env))
        draft.pathParameters = nil
        draft.url = "https://a:b@example.invalid/"
        XCTAssertNil(MessageLink.editorBase(for: draft, environment: nil))
        draft.url = ":8080/api/"
        XCTAssertEqual(
            MessageLink.editorBase(for: draft, environment: nil, defaultScheme: "http"),
            "http://localhost:8080/api/")
    }

    func testInteractiveSessionUsesNewGETAndSeparatesNavigationFromStaticRendering() throws {
        let page = try XCTUnwrap(
            InteractivePage("https://api.example.invalid/items?private=value#fragment"))
        XCTAssertTrue(page.hasQuery)
        XCTAssertEqual(page.url.absoluteString, "https://api.example.invalid/items")
        XCTAssertEqual(page.request.httpMethod, "GET")
        XCTAssertNil(page.request.httpBody)
        XCTAssertNil(page.request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(page.request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(
            InteractivePage("https://api.example.invalid/items?a=1#frag", includeQuery: true)?.url
                .query, "a=1")
        XCTAssertTrue(
            page.allows(URL(string: "https://api.example.invalid:443/form"), mainFrame: true))
        XCTAssertFalse(
            page.allows(URL(string: "https://api.example.invalid:8443/form"), mainFrame: true))
        XCTAssertFalse(
            page.allows(URL(string: "https://api.example.invalid.other.test/"), mainFrame: true))
        XCTAssertTrue(
            page.allows(URL(string: "https://captcha.example.invalid/"), mainFrame: false))
        XCTAssertFalse(page.allows(URL(string: "http://127.0.0.1/"), mainFrame: false))
        for bad in [
            "http://api.example.invalid/", "file:///tmp/user", "javascript:alert(1)",
            "https://user:secret@example.invalid/", "https://rill-redacted.invalid/",
            "https://host/{{secret:x}}",
        ] {
            XCTAssertNil(InteractivePage(bad), bad)
            XCTAssertFalse(page.allows(URL(string: bad), mainFrame: true))
        }
        XCTAssertNotNil(InteractivePage("http://127.0.0.1:3000/form"))
        let offline = try IsolatedHTML(
            "<p>safe</p><script>unsafe()</script><input>", baseURL: page.url.absoluteString)
        XCTAssertFalse(offline.document.contains("unsafe()"))
        XCTAssertFalse(offline.document.contains("<input"))
    }

    func testNewEnvironmentsStayIndependentUntilSharingIsRequested() throws {
        var workspace = Workspace()
        let first = try SharedVariables.createEnvironment(named: "Development", in: &workspace)
        XCTAssertEqual(workspace.environments.map(\.id), [first])
        XCTAssertNil(workspace.selectedEnvironmentID)
        try SharedVariables.set("host", value: "dev.test", environment: first, in: &workspace)
        workspace.selectedEnvironmentID = first
        let second = try SharedVariables.createEnvironment(named: "Staging", in: &workspace)
        XCTAssertEqual(workspace.selectedEnvironmentID, first)
        XCTAssertEqual(workspace.environments.map(\.id), [first, second])
        for set in workspace.environments {
            XCTAssertEqual(set.isLocalOnly, true)
            XCTAssertNotEqual(set.isDefault, true)
            XCTAssertNil(set.parentID)
        }
        XCTAssertTrue(
            try EnvironmentResolver.resolve(second, in: workspace.environments).variables.isEmpty)

        try SharedVariables.add("region", masked: false, in: &workspace)
        try SharedVariables.add("version", masked: false, in: &workspace)
        let root = try XCTUnwrap(workspace.environments.first { $0.isDefault == true })
        XCTAssertEqual(workspace.environments.count, 3)
        XCTAssertEqual(root.variables.map(\.name), ["region", "version"])
        XCTAssertEqual(
            workspace.environments.filter { $0.parentID == root.id }.map(\.id), [first, second])
        XCTAssertEqual(workspace.selectedEnvironmentID, first)
        let staging = try EnvironmentResolver.resolve(second, in: workspace.environments)
        XCTAssertEqual(staging.variables.map(\.name), ["region", "version"])
    }

    func testNewEnvironmentUsesAnExplicitDefaultWithoutCreatingAnotherSet() throws {
        var workspace = Workspace()
        let first = try SharedVariables.createEnvironment(named: "Base", in: &workspace)
        try SharedVariables.set("region", value: "west", environment: first, in: &workspace)
        try WorkspaceOperations.setDefaultEnvironment(first, in: &workspace)
        let second = try SharedVariables.createEnvironment(named: "Test", in: &workspace)
        XCTAssertEqual(workspace.environments.map(\.id), [first, second])
        XCTAssertEqual(workspace.environments.last?.parentID, first)
        let resolved = try EnvironmentResolver.resolve(second, in: workspace.environments)
        XCTAssertEqual(resolved.variables.first?.value, "west")
        XCTAssertNil(workspace.selectedEnvironmentID)
    }

    func testDefaultsAndMasksReachFutureEnvironmentsWithoutPromotingExistingValues() throws {
        var workspace = Workspace()
        var a = Environment(name: "A")
        a.variables = [Field(name: "onlyA", value: "keep local")]
        workspace.environments = [a]
        try SharedVariables.add("shared", masked: true, in: &workspace)
        let root = try XCTUnwrap(workspace.environments.first { $0.isDefault == true })
        XCTAssertTrue(root.isLocalOnly == true)
        XCTAssertEqual(workspace.environments.first { $0.id == a.id }?.parentID, root.id)
        try SharedVariables.set("shared", value: "base", environment: root.id, in: &workspace)
        try SharedVariables.set("shared", value: "a", environment: a.id, in: &workspace)
        let b = try SharedVariables.createEnvironment(named: "B", in: &workspace)
        let inherited = try EnvironmentResolver.resolve(b, in: workspace.environments)
        XCTAssertNil(inherited.variables.first { $0.name == "onlyA" })
        XCTAssertEqual(inherited.variables.first?.value, "base")
        XCTAssertEqual(inherited.variables.first?.isMasked, true)
        try SharedVariables.set("shared", value: "b", environment: b, in: &workspace)
        let local = try EnvironmentResolver.resolve(b, in: workspace.environments)
        XCTAssertEqual(local.variables.first?.isMasked, true)
        XCTAssertEqual(VariableExpansion.previewValues(local)["shared"], "rill-redacted.invalid")
        var unrelated = Environment(name: "Manual root")
        unrelated.variables = [Field(name: "shared", value: "manual")]
        workspace.environments.append(unrelated)
        XCTAssertEqual(
            try EnvironmentResolver.resolve(unrelated.id, in: workspace.environments).variables
                .first?.isMasked, true)
        var exported = workspace
        WorkspaceOperations.excludeMaskedValues(from: &exported)
        let row = try XCTUnwrap(exported.environments.last?.variables.first)
        XCTAssertEqual(row.isMasked, true)
        XCTAssertFalse(row.enabled)
        XCTAssertTrue(row.value.isEmpty)
        SharedVariables.mask("shared", enabled: false, in: &workspace)
        XCTAssertTrue(SharedVariables.maskedNames(in: workspace.environments).isEmpty)
    }

    func testSpaceAndCollectionTabsRestoreAlongsideRequestsAndDrafts() throws {
        var workspace = Workspace.starter
        let request = workspace.requests[0]
        let collection = workspace.collections[0].id
        var state = EditorSessionState()
        let space = try state.openSpace()
        try state.open(request.id)
        XCTAssertEqual(try state.openCollection(collection, in: workspace), collection)
        state.pinnedTabs = [space, collection]
        var restored = try JSONDecoder().decode(
            EditorSessionState.self, from: JSONEncoder().encode(state))
        try restored.reconcile(with: workspace)
        XCTAssertEqual(restored.openTabs, [space, request.id, collection])
        XCTAssertEqual(restored.activeID, collection)
        XCTAssertEqual(restored.collectionTab(collection, in: workspace)?.id, collection)
        XCTAssertEqual(restored.pinnedTabs, state.pinnedTabs)
        try restored.close(collection, in: workspace, force: true)
        try restored.reopen(in: workspace)
        XCTAssertEqual(restored.activeID, collection)
        try restored.close(space, in: workspace, force: true)
        try restored.reopen(in: workspace)
        XCTAssertEqual(restored.activeID, space)
        _ = try WorkspaceOperations.deleteCollection(collection, in: &workspace)
        try restored.reconcile(with: workspace)
        XCTAssertEqual(restored.openTabs, [space])
    }

    func testCollectionTabWithLegacyIDCollisionAndAtomicDraftDuplication() throws {
        var workspace = Workspace.starter
        let group = workspace.collections[0].id
        workspace.requests[0].id = group
        var state = EditorSessionState()
        try state.open(group)
        let alias = try state.openCollection(group, in: workspace)
        XCTAssertNotEqual(alias, group)
        try state.reconcile(with: workspace)
        XCTAssertEqual(state.collectionTab(alias, in: workspace)?.id, group)
        XCTAssertEqual(state.request(group, in: workspace)?.id, group)
        let before = workspace
        var request = workspace.requests[0]
        request.body = "current edit"
        try state.update(request, savedIn: workspace)
        let copy = try XCTUnwrap(
            state.applyRequestBatch([request.id], action: .duplicateDraft, in: &workspace).first)
        XCTAssertEqual(before, workspace)
        XCTAssertNil(state.request(copy, in: workspace)?.collectionID)
        XCTAssertEqual(state.request(copy, in: workspace)?.body, "current edit")
        XCTAssertTrue(state.isDirty(copy, in: workspace))
        while state.openTabs.count < 100 { try state.open(UUID()) }
        let saved = state
        XCTAssertThrowsError(
            try state.applyRequestBatch([request.id], action: .duplicateDraft, in: &workspace))
        XCTAssertEqual(saved, state)
        XCTAssertEqual(before, workspace)
    }

    func testReopenAfterFullTabStripAndAliasAfterRequestDeletion() throws {
        var workspace = Workspace.starter
        let group = workspace.collections[0].id
        workspace.requests[0].id = group
        var state = EditorSessionState()
        try state.open(group)
        let alias = try state.openCollection(group, in: workspace)
        _ = try state.applyRequestBatch([group], action: .delete, in: &workspace)
        XCTAssertEqual(try state.openCollection(group, in: workspace), alias)
        XCTAssertEqual(state.openTabs, [alias])
        try state.close(alias, in: workspace)
        while state.openTabs.count < 100 { try state.open(UUID()) }
        let before = state
        XCTAssertThrowsError(try state.reopen(in: workspace))
        XCTAssertEqual(before, state)
        state.remove([state.openTabs[0]])
        try state.reopen(in: workspace)
        XCTAssertEqual(state.activeID, alias)
    }

    func testRemovingInheritedProfileDoesNotReviveDormantDraftSecrets() {
        var draft = RequestDraft(collectionID: UUID())
        draft.inheritsCollectionAuth = true
        draft.auth = .basic
        draft.username = "someone"
        draft.credential = "SYNTHETIC_SECRET"
        draft.detachAsDraft()
        XCTAssertNil(draft.collectionID)
        XCTAssertEqual(draft.inheritsCollectionAuth, false)
        XCTAssertTrue(draft.username.isEmpty)
        XCTAssertTrue(draft.credential.isEmpty)
        XCTAssertEqual(draft.auth, .none)
    }

    func testAssistedCurrentTabKeepsIdentityAndDropsOriginState() throws {
        XCTAssertEqual(
            RequestSuggestion.inlinePrompt("Create a request for items"),
            "Create a request for items")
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
