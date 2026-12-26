import Foundation
import XCTest

@testable import RillCore

final class VariableRefactoringTests: XCTestCase {
    func testMaskedValuesStayHiddenAcrossNestedInlineAttemptsAndRevealedPreviews() throws {
        var environment = Environment(name: "Masked")
        var token = Field(name: "private", value: "never-visible")
        token.isMasked = true
        environment.variables = [token, Field(name: "nested", value: "{{private}}")]
        var draft = RequestDraft()
        draft.method = .POST
        draft.url = "https://example.test/{{nested}}"
        draft.body = "{{nested}}"
        XCTAssertThrowsError(
            try VariableRefactoring.replace(
                "nested", occurrence: 0, in: draft,
                environment: environment, escape: false))
        let result = try LiveRequestRepresentation(
            draft, environment: environment,
            representation: .http, revealValues: true)
        XCTAssertFalse(result.text.contains("never-visible"))
        XCTAssertTrue(result.text.contains("rill-redacted.invalid"))
        XCTAssertEqual(
            try RequestEngine.prepare(draft, environment: environment).httpBody,
            Data("never-visible".utf8))
    }
    func testInliningNeverActivatesAnEscapedOrAdjacentSecretToken() throws {
        var request = RequestDraft()
        request.body = #"\\{{name}}"#
        let environment = WorkflowEngine.environment(["name": #"\{{secret:token}}"#])
        let updated = try VariableRefactoring.replace(
            "name", occurrence: 0, in: request,
            environment: environment, escape: false)
        XCTAssertEqual(
            try VariableExpansion.resolve(updated.body, values: [:]), #"\{{secret:token}}"#)
        request.body = "{{name}}secret:token}}"
        XCTAssertThrowsError(
            try VariableRefactoring.replace(
                "name", occurrence: 0, in: request,
                environment: WorkflowEngine.environment(["name": "{{"]), escape: false))
    }

    func testBackslashParityNestedExpansionAndLiteralSecrets() throws {
        let values = ["key": "value", "nested": #"\{{key}}/\\{{key}}"#]
        let output = try VariableExpansion.resolve(
            #"{{key}} \{{key}} \\{{key}} \\\{{key}} {{nested}} \{{secret:test}} \{{$unknown}}"#,
            values: values,
            secretLookup: { _ in
                XCTFail("Escaped secret was read")
                return "leak"
            })
        XCTAssertEqual(
            output, #"value {{key}} \value \{{key}} {{key}}/\value {{secret:test}} {{$unknown}}"#)
        XCTAssertEqual(
            try VariableExpansion.resolve(#"{"a":"\{{key}}"}"#, values: values), #"{"a":"{{key}}"}"#
        )
    }
    func testRenameUpdatesOverridesHooksExtractionAndDirtyDraftWithoutPersistingEdits() throws {
        var parent = Environment(name: "Parent")
        parent.variables = [
            Field(name: "old", value: "original"),
            Field(name: "nested", value: #"{{old}} \{{old}}"#),
        ]
        var child = Environment(name: "Child")
        child.parentID = parent.id
        child.variables = [Field(name: "old", value: "override")]
        var workspace = Workspace()
        workspace.environments = [parent, child]
        var request = RequestDraft()
        request.url = "https://example.test/{{ old }}"
        request.headers = [Field(name: "X-{{old}}", value: "{{old}}")]
        request.parameters = [Field(name: "q", value: #"\\{{old}}"#)]
        request.pathParameters = [Field(name: "id", value: "{{old}}")]
        request.body = #"{{old}} / \{{old}} / {{secret:old}} / {{other}}"#
        var part = MultipartPart()
        part.value = "{{old}}"
        request.multipartParts = [part]
        var config = GraphQLConfiguration()
        config.variables = #"{"test":"{{old}}"}"#
        request.inactiveGraphQL = config
        var extraction = ResponseExtraction()
        extraction.variable = "old"
        request.extractions = [extraction]
        var hook = RequestHook()
        hook.enabled = true
        hook.source =
            #"[{"op":"set","name":"old","value":"{{old}}"},{"op":"header","name":"old","value":"\\{{old}}"}]"#
        request.preHook = hook
        workspace.requests = [request]
        var editor = EditorSessionState()
        request.body = "unsaved {{old}}"
        try editor.update(request, savedIn: workspace)
        let result = try VariableRefactoring.rename("old", to: "new", in: workspace, editor: editor)
        XCTAssertEqual(result.workspace.environments.map { $0.variables[0].name }, ["new", "new"])
        XCTAssertEqual(result.workspace.environments[0].variables[1].value, #"{{new}} \{{old}}"#)
        let saved = result.workspace.requests[0]
        XCTAssertEqual(saved.url, "https://example.test/{{new}}")
        XCTAssertEqual(saved.body, #"{{new}} / \{{old}} / {{secret:old}} / {{other}}"#)
        XCTAssertEqual(saved.headers[0].name, "X-{{new}}")
        XCTAssertEqual(saved.parameters[0].value, #"\\{{new}}"#)
        XCTAssertEqual(saved.pathParameters?[0].value, "{{new}}")
        XCTAssertEqual(saved.multipartParts?[0].value, "{{new}}")
        XCTAssertEqual(saved.inactiveGraphQL?.variables, #"{"test":"{{new}}"}"#)
        XCTAssertEqual(saved.extractions?[0].variable, "new")
        XCTAssertEqual(result.editor.drafts[0].body, "unsaved {{new}}")
        XCTAssertTrue(result.editor.isDirty(saved.id, in: result.workspace))
        let output = try HookRuntime.execute(saved.preHook, request: saved, variables: ["new": "v"])
        XCTAssertEqual(output.variables["new"], "v")
        XCTAssertEqual(output.request.headers.last?.name, "old")
        XCTAssertEqual(output.request.headers.last?.value, "{{old}}")
        XCTAssertThrowsError(
            try VariableRefactoring.rename("old", to: "nested", in: workspace, editor: editor))
        XCTAssertThrowsError(
            try VariableRefactoring.rename("old", to: "other", in: workspace, editor: editor))
        XCTAssertEqual(workspace.environments[0].variables[0].name, "old")
    }

    func testInlineAndEscapeApplyOnlyToChosenOccurrenceAndRefuseNamedSecrets() throws {
        let environment = WorkflowEngine.environment([
            "name": #"a\{{literal}}"#, "s": "{{secret:token}}",
        ])
        var request = RequestDraft()
        request.url = "https://example.test/{{name}}"
        request.body = #"A {{name}} B {{name}} C \{{name}} {{s}}"#
        XCTAssertEqual(
            try VariableRefactoring.locations("name", in: request),
            ["URL", "Text body", "Text body"])
        let inline = try VariableRefactoring.replace(
            "name", occurrence: 2, in: request,
            environment: environment, escape: false)
        XCTAssertEqual(inline.body, #"A {{name}} B a\{{literal}} C \{{name}} {{s}}"#)
        let escaped = try VariableRefactoring.replace(
            "name", occurrence: 1, in: request,
            environment: environment, escape: true)
        XCTAssertEqual(escaped.body, #"A \{{name}} B {{name}} C \{{name}} {{s}}"#)
        XCTAssertThrowsError(
            try VariableRefactoring.replace(
                "s", occurrence: 0, in: request,
                environment: environment, escape: false))
    }
}
