import Foundation
import XCTest

@testable import RillCore
@testable import RillIntelligence

/// No executable, model framework, credentials or transport. Suspended output
/// deliberately ignores cancellation until the test releases the provider.
private actor RecordingAdapter: TaskProvider {
    nonisolated let profile: ModelProfile
    private(set) var inputs = [ModelInput]()
    private var replies: [ModelOutput]
    private var blocked: CheckedContinuation<Void, Never>?
    private var stall: Bool

    init(
        _ replies: [ModelOutput] = [], id: String = "test", external: Bool = false,
        schema: Int = 1, bytes: Int = 16384, cancellation: Bool = true,
        features: Set<ModelProfile.Feature> = Set(ModelProfile.Feature.allCases),
        stall: Bool = false
    ) {
        profile = ModelProfile(
            id: id, schema: schema, locales: ["en"], inputBytes: bytes,
            locality: external ? .external : .onDevice, supportsCancellation: cancellation,
            features: features)
        self.replies = replies
        self.stall = stall
    }

    func infer(_ input: ModelInput) async throws -> ModelOutput {
        inputs.append(input)
        if stall {
            stall = false
            await withCheckedContinuation { blocked = $0 }
        }
        guard !replies.isEmpty else { throw CocoaError(.fileReadUnknown) }
        return replies.removeFirst()
    }

    func release() {
        blocked?.resume()
        blocked = nil
    }
}

@MainActor final class TaskAgentTests: XCTestCase {
    private let answer = ModelOutput.complete(
        #"{"action":"answer","purpose":"advice","message":"Check settings."}"#)
    private let run = ModelOutput.complete(
        #"{"action":"workspace","operation":"run","source":"current","name":"","collection":""}"#)

    private func select(
        _ provider: RecordingAdapter, _ enabled: Set<ModelProfile.Feature> = [.conversation]
    ) throws -> ProviderSelection {
        try ProviderSelection(provider: provider, locale: "en", enabled: enabled)
    }

    private func rejected(
        _ failure: ProposalFailure, file: StaticString = #filePath, line: UInt = #line,
        _ operation: () async throws -> AgentReply
    ) async {
        do {
            _ = try await operation()
            XCTFail("Unexpectedly accepted an invalid turn", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? ProposalFailure, failure, file: file, line: line)
        }
    }

    private func exchange(_ status: Int, request: UUID = UUID()) -> Exchange {
        Exchange(
            requestID: request, requestName: "PRIVATE_NAME", method: .GET,
            url: "https://private.invalid/PRIVATE_PATH", status: status, duration: 0.3,
            headers: [.init(name: "PRIVATE_HEADER", value: "PRIVATE_VALUE")],
            body: Data("PRIVATE_PAYLOAD".utf8),
            checks: [.init(title: "PRIVATE_RULE", passed: status == 200)])
    }

    func testRedundantMethodProposalsCannotBecomeReviewsOrTraffic() async throws {
        let enabled: Set<ModelProfile.Feature> = [.conversation, .edit, .traffic, .evidence]
        var draft = RequestDraft()
        draft.method = .PATCH
        let turn = try AgentConversation(message: "Use PATCH on this request", current: draft)
        let method = #"{"kind":"method","value":"PATCH"}"#
        let direct = #"{"action":"edit","edit":\#(method)}"#
        let current =
            #"{"action":"workspace","operation":"edit","source":"current","name":"","collection":"","edit":\#(method)}"#
        let plan = #"{"action":"plan","steps":[\#(current),{"action":"help","topic":"checks"}]}"#
        for wire in [direct, current, plan] {
            let provider = RecordingAdapter([.complete(wire), run])
            let metrics = TurnDiagnostics()
            await rejected(.unchangedMethod) {
                try await TaskAgent().respond(
                    to: turn, using: self.select(provider, enabled.union([.help])),
                    topics: ["checks"], diagnostics: metrics)
            }
            XCTAssertEqual(metrics.snapshot().phase, .validation)
            XCTAssertNil(metrics.snapshot().decision)
            XCTAssertEqual(metrics.snapshot().calls, 1)
        }

        // The active method cannot rule out an edit on a different request
        // or a later step after changing the active request's method.
        let other = current.replacingOccurrences(of: "current", with: "previous")
        let first = current.replacingOccurrences(of: "PATCH", with: "POST")
        let restore = #"{"action":"plan","steps":[\#(first),\#(current)]}"#
        let revision = try AgentConversation(
            message: "Change this request to POST and then back to PATCH", current: draft)
        for wire in [other, restore] {
            let provider = RecordingAdapter([.complete(wire)])
            let reply = try await TaskAgent().respond(
                to: revision, using: select(provider, enabled))
            XCTAssertEqual(reply, try revision.interpret(wire))
        }
    }

    func testOfferCannotOverrideChangedArgumentsAReviewOrPermissions() async throws {
        let panel = AgentCapability("openLocalMocks", "Open local mocks", effect: .navigate)
        let offer = try XCTUnwrap(AgentToolCall(panel: panel))
        let features: Set<ModelProfile.Feature> = [.conversation, .evidence, .navigation]
        for (text, enabled, task) in [
            ("can we use port 4000?", features, TaskContext(discussedMock: true)),
            ("Create a GET request named Alby", features, TaskContext(discussedMock: true)),
            ("yes", features, TaskContext(missing: "collection name")),
            ("yes", features.subtracting([.navigation]), TaskContext()),
            ("yes", features.subtracting([.evidence]), TaskContext()),
            ("yes https://example.invalid", features, TaskContext()),
        ] {
            let provider = RecordingAdapter([.complete(#"{"action":"acceptOffer"}"#)])
            let turn = try AgentConversation(message: text, capabilities: [panel], task: task)
            await rejected(.response) {
                try await TaskAgent().respond(
                    to: turn, using: self.select(provider, enabled), offer: offer)
            }
            let inputs = await provider.inputs
            XCTAssertEqual(inputs.count, 1)
            XCTAssertFalse(try XCTUnwrap(inputs.first).data.contains("offeredTool"))
        }
    }

    func testPendingConfirmationHintRequiresTheOriginalToolAndEvidence() async throws {
        let tool = AgentCapability(
            "removeGroup", "Review removal", arguments: .target, referenceKind: .collection,
            confirmationPurpose: "remove a collection")
        let context = TaskContext(review: .application(tool, .collection(UUID())))
        for evidence in [false, true] {
            for edit in [false, true] {
                let turn = try AgentConversation(
                    message: "Repeat that request", capabilities: [tool], task: context)
                let adapter = RecordingAdapter([answer])
                var enabled: Set<ModelProfile.Feature> = [.conversation]
                if evidence { enabled.insert(.evidence) }
                if edit { enabled.insert(.edit) }
                _ = try await TaskAgent().respond(to: turn, using: select(adapter, enabled))
                let inputs = await adapter.inputs
                let input = try XCTUnwrap(inputs.first)
                XCTAssertEqual(input.pendingConfirmation, evidence && edit ? tool.id : nil)
                XCTAssertEqual(input.canWithdraw, evidence)
            }
        }
    }

    func testMentionsRequireDeviceAndEvidenceAndNeverEnterConversationData() async throws {
        var workspace = Workspace()
        let parent = RequestCollection(name: "PRIVATE_PARENT")
        workspace.collections = [parent, RequestCollection(name: "Vineyard")]
        for _ in 0..<2 {
            var request = RequestDraft(collectionID: parent.id)
            request.name = "Sales tax"
            request.url = "https://example.invalid/PRIVATE_PATH"
            workspace.requests.append(request)
        }
        let turn = try AgentConversation(
            message: "Compare “SALES Tax” with vineyard", workspace: workspace)
        let expected: [ModelInput.Mention] = [
            .init(kind: .request, name: "SALES Tax"),
            .init(kind: .collection, name: "vineyard"),
        ]
        for external in [false, true] {
            for evidence in [false, true] {
                let adapter = RecordingAdapter([answer], external: external)
                let selected = try select(
                    adapter, evidence ? [.conversation, .evidence] : [.conversation])
                let grant = DisclosureGrant(
                    turn: turn.id, provider: adapter.profile.id, includeHistory: true)
                _ = try await TaskAgent().respond(
                    to: turn, using: selected, grant: external ? grant : nil)
                let inputs = await adapter.inputs
                let input = try XCTUnwrap(inputs.first)
                XCTAssertEqual(input.mentions, evidence && !external ? expected : [])
                XCTAssertFalse(input.data.contains("mentions"))
                XCTAssertFalse(input.data.contains("PRIVATE"))
                XCTAssertFalse(input.data.contains(parent.id.uuidString))
            }
        }
    }

    func testMockMentionIsAnExactDeviceOnlyArgumentHint() async throws {
        let port = AgentCapability(
            "setMockPort", "Set port", arguments: .targetAndValue, valueFormat: .integer)
        var workspace = Workspace()
        workspace.mockProjects = [MockProject(name: "Sample Mock"), MockProject(name: "PRIVATE")]
        func makeTurn(_ text: String) throws -> AgentConversation {
            try AgentConversation(message: text, workspace: workspace, capabilities: [port])
        }
        XCTAssertNil(try makeTurn("Configure it on port 4000").mockMention)
        XCTAssertNil(try makeTurn("Configure Sample on port 4000").mockMention)
        XCTAssertNil(try makeTurn("Compare sample mock and PRIVATE").mockMention)
        let turn = try makeTurn("Configure sample mock project to use port 4000")
        XCTAssertTrue(turn.mentions.isEmpty)
        for external in [false, true] {
            for enabled: Set<ModelProfile.Feature> in [
                [.conversation, .edit], [.conversation, .evidence],
                [.conversation, .edit, .evidence],
            ] {
                let adapter = RecordingAdapter([answer], external: external)
                let grant = DisclosureGrant(turn: turn.id, provider: adapter.profile.id)
                _ = try await TaskAgent().respond(
                    to: turn, using: select(adapter, enabled), grant: external ? grant : nil)
                let inputs = await adapter.inputs
                let input = try XCTUnwrap(inputs.first)
                let visible = !external && enabled.contains(.edit) && enabled.contains(.evidence)
                XCTAssertEqual(input.mockMention, visible ? "sample mock" : nil)
                XCTAssertFalse(input.data.contains("mockMention"))
                XCTAssertFalse(input.data.contains("PRIVATE"))
                XCTAssertFalse(input.data.contains("Sample Mock"))
            }
        }
    }

    func testMentionsIgnoreHistoryAttachmentsAndRedactionPlaceholders() throws {
        var history = AgentConversation.History()
        history.record(try .init(message: "Read History"), reply: .answer("Previous"))
        var workspace = Workspace()
        workspace.collections = [
            "History", "Previous", "server", "file", "the selected server", "secretpath", "report",
        ].map { RequestCollection(name: $0) }
        let turn = try AgentConversation(
            message: "Try https://example.test/secretpath and report.json",
            history: history, workspace: workspace)
        XCTAssertTrue(turn.mentions.isEmpty)
        let attachment = try AgentConversation(
            message: "Read History", hasCollection: true, workspace: workspace)
        XCTAssertTrue(attachment.mentions.isEmpty)
    }

    func testMentionsOmitOverlapsAndOversizedSetsWithoutSelectingAWinner() throws {
        var workspace = Workspace()
        workspace.collections = ["Invoices", "Invoices archive", "B", "C", "D", "E"].map {
            RequestCollection(name: $0)
        }
        func hints(_ message: String) throws -> [ModelInput.Mention] {
            try AgentConversation(message: message, workspace: workspace).mentions
        }
        XCTAssertTrue(try hints("Run Invoices archive").isEmpty)
        XCTAssertTrue(try hints("Compare Invoices, B, C, D, E").isEmpty)
        XCTAssertEqual(try hints("Try Invoices"), [.init(kind: .collection, name: "Invoices")])
        workspace.requests = (0..<256).map { _ in RequestDraft() }
        XCTAssertTrue(try hints("Try Invoices").isEmpty)
    }

    func testRedactedReceiptCarriesObservedRuleAndLocalFollowUpOnly() {
        var failed = exchange(401)
        let attempt = UUID()
        failed.evidence = AttemptEvidence(
            id: attempt, runID: UUID(), requestID: failed.requestID, sequence: 1,
            iteration: 1, attempt: 1, state: .failed, prepared: true, dispatched: true,
            status: 401, rules: [.init(kind: .expectedStatus, passed: false, expectedStatus: 200)],
            checkCount: 1, failedChecks: 1,
            captures: [.init(id: UUID(), slot: 1, decision: .skippedAfterFailedCheck)],
            reads: [], usedSecretReference: true, usedDynamicInput: false, incomplete: false)
        let receipt = TaskReceipt(failed, revision: UUID())
        let context = TaskContext(receipts: [receipt])
        XCTAssertTrue(context.summary.contains("Expected HTTP 200"))
        XCTAssertTrue(context.summary.contains("HTTP 401"))
        XCTAssertTrue(context.summary.contains("prevented capture"))
        XCTAssertFalse(context.summary.contains("PRIVATE"))
        XCTAssertFalse(context.summary.contains(String(attempt.uuidString.prefix(8))))
        XCTAssertTrue(receipt.nextCheck?.contains("Checks") == true)
        XCTAssertFalse(context.summary.contains("before changing"))
    }

    func testConsentControlsHistoryAcrossProviderTurnsAndModelReadRounds() async throws {
        var history = AgentConversation.History()
        let earlier = try AgentConversation(
            message: "Explain orders.json at https://private.invalid")
        history.record(earlier, reply: .answer("The earlier operation paginates."))
        let ask = try AgentConversation(
            message: "How can I check that?", history: history,
            capabilities: [
                .init("settings", "Open settings", effect: .navigate),
                .init("timeout", "Set timeout", effect: .change),
            ],
            task: TaskContext(lastAppliedTool: "settings", choice: .workspace(2, nil, .run)))
        let read = ModelOutput.complete(#"{"action":"details","section":"actions","page":0}"#)
        let features: Set<ModelProfile.Feature> = [.conversation, .evidence, .navigation]
        for sharing in [false, true] {
            let provider = RecordingAdapter([read, answer], external: true)
            let selection = try select(provider, features)
            let trace = TurnDiagnostics()
            let grant = DisclosureGrant(
                turn: ask.id, provider: provider.profile.id, includeHistory: sharing)
            let response = try await TaskAgent().respond(
                to: ask, using: selection, grant: grant, topics: ["hiddenHelp"], diagnostics: trace)
            XCTAssertEqual(response, .answer("Check settings."))
            let calls = await provider.inputs
            XCTAssertEqual(calls.count, 2)
            for input in calls {
                XCTAssertEqual(input.features, features)
                XCTAssertEqual(input.tools.map(\.id), ["settings"])
                XCTAssertTrue(input.topics.isEmpty)
                XCTAssertEqual(input.data.contains("paginates"), sharing)
                XCTAssertFalse(input.data.contains("orders.json"))
                XCTAssertFalse(input.data.contains("private.invalid"))
                XCTAssertTrue(input.data.contains("Awaiting local choice of 2 items"))
                XCTAssertTrue(input.data.contains("Completed local action: settings"))
            }
            let diagnostic = trace.snapshot()
            XCTAssertEqual(diagnostic.calls, 2)
            XCTAssertEqual(diagnostic.decision, .conversation)
            XCTAssertEqual(diagnostic.phase, .validation)
            XCTAssertEqual(
                diagnostic.inputBytes,
                calls.reduce(0) {
                    $0 + $1.catalog.utf8.count + $1.data.utf8.count + $1.details.utf8.count
                })
            await rejected(.disclosure) {
                try await TaskAgent().respond(to: ask, using: selection, grant: grant)
            }
        }
    }

    func testDiagnosticsSeparateRefusedInferenceAndInvalidProposals() async throws {
        let turn = try AgentConversation(message: "Describe the selected request")
        for (reply, phase, expected) in [
            (ModelOutput.refused, TurnDiagnostics.Phase.model, ProposalFailure.refused),
            (.complete(#"{"action":"approve"}"#), .validation, .response),
        ] {
            let diagnostics = TurnDiagnostics()
            let provider = RecordingAdapter([reply])
            await rejected(expected) {
                try await TaskAgent().respond(
                    to: turn, using: select(provider), diagnostics: diagnostics)
            }
            let measurement = diagnostics.snapshot(failure: expected)
            XCTAssertEqual(measurement.phase, phase)
            XCTAssertEqual(measurement.calls, 1)
            XCTAssertEqual(measurement.failure, expected)
            XCTAssertFalse(String(describing: measurement).contains(turn.instruction))
        }
    }

    func testScopedTargetsAreTypedAndNeverStandInForUserValues() throws {
        let request = AgentCapability(
            "setTimeout", "Seconds", arguments: .targetAndValue, referenceKind: .request)
        let environment = AgentCapability("selectEnvironment", "Switch", arguments: .target)
        let turn = try AgentConversation(
            message: "Set its timeout to 12 seconds", capabilities: [request, environment])
        for target in ["$current", "$previous"] {
            let raw =
                #"{"action":"application","tool":"setTimeout","target":"\#(target)","value":"12"}"#
            guard case .application(let call) = try turn.interpret(raw) else {
                return XCTFail("Missing edit")
            }
            XCTAssertTrue(call.valueIsGrounded)
            XCTAssertEqual(call.reference?.rawValue, target)
            XCTAssertThrowsError(
                try turn.interpret(
                    #"{"action":"application","tool":"selectEnvironment","target":"\#(target)","value":""}"#
                ))
        }
        XCTAssertThrowsError(
            try turn.interpret(
                #"{"action":"application","tool":"setTimeout","target":"$unknown","value":"12"}"#))
    }

    func testConfigurationRequiresHostAndProviderAgreementBeforeInference() async throws {
        for invalid in [
            RecordingAdapter(id: ""), RecordingAdapter(schema: 2),
            RecordingAdapter(bytes: 1023), RecordingAdapter(cancellation: false),
            RecordingAdapter(features: [.help]),
        ] {
            XCTAssertThrowsError(try select(invalid)) { error in
                XCTAssertEqual(error as? ProposalFailure, .disabled)
            }
        }
        let adapter = RecordingAdapter(features: [.conversation])
        XCTAssertThrowsError(try select(adapter, []))
        XCTAssertThrowsError(try select(adapter, [.conversation, .traffic]))
        XCTAssertThrowsError(
            try ProviderSelection(provider: adapter, locale: "fr", enabled: [.conversation]))
        let inputs = await adapter.inputs
        XCTAssertTrue(inputs.isEmpty)
    }

    func testExternalDisclosureIsScopedSingleUseAndExcludesHistoryAndWorkspaceData() async throws {
        let adapter = RecordingAdapter([answer], external: true)
        let selected = try select(adapter, [.conversation, .evidence])
        var draft = RequestDraft()
        draft.name = "PRIVATE_TITLE"
        draft.credential = "PRIVATE_CREDENTIAL"
        draft.url = "https://private.invalid/PRIVATE_PATH"
        draft.body = "PRIVATE_BODY"
        var space = Workspace()
        space.name = "PRIVATE_SPACE"
        space.requests = [draft]
        let response = exchange(401, request: draft.id)
        let receipt = TaskReceipt(response, revision: UUID())
        var history = AgentConversation.History()
        history.record(try .init(message: "Previous example"), reply: .answer("PRIVATE_HISTORY"))
        let turn = try AgentConversation(
            message: "Explain orders.json at https://private.invalid/PRIVATE_URL",
            history: history, current: draft, response: response, workspace: space,
            task: TaskContext(receipts: [receipt], focus: .request(draft.id)))
        let agent = TaskAgent()
        for grant: DisclosureGrant? in [
            nil, DisclosureGrant(turn: UUID(), provider: adapter.profile.id),
            DisclosureGrant(turn: turn.id, provider: "other"),
        ] {
            await rejected(.disclosure) {
                try await agent.respond(to: turn, using: selected, grant: grant)
            }
        }
        let before = await adapter.inputs
        XCTAssertTrue(before.isEmpty)
        let consent = DisclosureGrant(turn: turn.id, provider: adapter.profile.id)
        let reply = try await agent.respond(to: turn, using: selected, grant: consent)
        XCTAssertEqual(reply, .answer("Check settings."))
        await rejected(.disclosure) {
            try await agent.respond(to: turn, using: selected, grant: consent)
        }
        let requests = await adapter.inputs
        XCTAssertEqual(requests.count, 1)
        let input = try XCTUnwrap(requests.first)
        let payload = input.data + input.catalog + input.details
        XCTAssertTrue(payload.contains("[file]"))
        XCTAssertTrue(payload.contains("401"))
        for marker in [
            "PRIVATE", "private.invalid", "orders.json", "Previous example",
            draft.id.uuidString, receipt.id.uuidString, receipt.revision.uuidString,
        ] {
            XCTAssertFalse(payload.contains(marker), marker)
        }
        XCTAssertEqual(try turn.destination(allowPath: true)?.origin, "https://private.invalid")
    }

    func testRefusalPartialOutputAndUnqualifiedFeaturesNeverProduceAnAction() async throws {
        let turn = try AgentConversation(
            message: "What should I do with this POST?", current: RequestDraft(),
            capabilities: [.init("openHelp", "Help", effect: .navigate)])
        for (proposal, failure): (ModelOutput, ProposalFailure) in [
            (.refused, .refused), (.incomplete, .response), (.complete("{"), .response),
            (.complete(#"{"action":"help","topic":"forged"}"#), .response),
            (.complete(#"{"action":"help","topic":"checks"}"#), .disabled),
            (.complete(#"{"action":"details","section":"receipts","page":0}"#), .disabled),
            (
                .complete(#"{"action":"application","tool":"openHelp","target":"","value":""}"#),
                .disabled
            ),
            (.complete(#"{"action":"edit","edit":{"kind":"method","value":"POST"}}"#), .disabled),
            (run, .disabled),
        ] {
            let adapter = RecordingAdapter([proposal, answer])
            await rejected(failure) {
                try await TaskAgent().respond(to: turn, using: select(adapter), topics: ["checks"])
            }
            let requests = await adapter.inputs
            XCTAssertEqual(requests.count, 1)
            XCTAssertFalse(try XCTUnwrap(requests.first).catalog.contains("openHelp"))
        }
        await rejected(.unavailable) {
            try await TaskAgent().respond(to: turn, using: select(RecordingAdapter()))
        }
    }

    func testFeatureGrantLimitsCatalogDetailsAndWorkspaceFacts() async throws {
        let receipt = TaskReceipt(exchange(403), revision: UUID())
        let task = TaskContext(
            receipts: [receipt], focus: .request(UUID()), discussed: .saved(.collection(UUID())),
            missing: "collection name", visibleCount: 3)
        XCTAssertEqual(
            task.orientation,
            """
            Active tab: request
            Discussed item: collection (different from active tab)
            awaiting collection name
            Visible requests: 3
            Recorded runs: 1
            """)
        XCTAssertTrue(task.references.keys.allSatisfy { !task.orientation.contains($0) })
        var history = AgentConversation.History()
        history.record(try .init(message: "What happened?"), reply: .answer("Observed HTTP 401."))
        let turn = try AgentConversation(
            message: "Show a guide", history: history,
            capabilities: [
                .init("showGuide", "Display Help", effect: .navigate),
                .init("inspectRequest", "Inspect request", effect: .inspect),
                .init("openAndEdit", "Mutate draft", effect: .change),
            ], task: task)
        let actions = ModelOutput.complete(#"{"action":"details","section":"actions","page":0}"#)
        let edit = ModelOutput.complete(
            #"{"action":"application","tool":"openAndEdit","target":"","value":""}"#)
        let adapter = RecordingAdapter([actions, edit])
        await rejected(.disabled) {
            try await TaskAgent().respond(
                to: turn, using: select(adapter, [.conversation, .navigation]))
        }
        let requests = await adapter.inputs
        XCTAssertEqual(requests.count, 2)
        for request in requests {
            XCTAssertTrue(request.orientation.isEmpty)
            XCTAssertNil(request.activeItem)
            XCTAssertTrue(request.catalog.contains("showGuide"))
            XCTAssertFalse(request.catalog.contains("openAndEdit"))
            XCTAssertFalse(request.catalog.contains("inspectRequest"))
            XCTAssertFalse(request.details.contains("Inspect request"))
            XCTAssertFalse(request.details.contains("Mutate draft"))
            XCTAssertFalse(request.data.contains("HTTP 401"))
            XCTAssertFalse(request.data.contains("HTTP 403"))
            XCTAssertFalse(request.data.contains("receipt"))
        }
        XCTAssertTrue(requests.last?.details.contains("Display Help") == true)
    }

    func testDirectGuideRequiresHelpWithoutGrantingEvidence() async throws {
        let topic = HelpSection(
            id: "checks", title: "Checks", category: "Request", icon: "book",
            keywords: "", aliases: nil, body: "Inspect the response.", steps: ["Read the trace."],
            note: nil, related: [], prompt: nil)
        let turn = try AgentConversation(question: "What does step one mean?", about: topic)
        let adapter = RecordingAdapter([answer])
        await rejected(.disabled) {
            try await TaskAgent().respond(
                to: turn, using: select(adapter, [.conversation, .evidence]))
        }
        let before = await adapter.inputs
        XCTAssertTrue(before.isEmpty)
        _ = try await TaskAgent().respond(to: turn, using: select(adapter, [.conversation, .help]))
        let after = await adapter.inputs
        XCTAssertEqual(after.count, 1)
        XCTAssertTrue(after.first?.data.contains("Read the trace.") == true)
        XCTAssertFalse(after.first?.catalog.contains("evidence") == true)
    }

    func testOversizeContextRejectedBeforeProvider() async throws {
        let adapter = RecordingAdapter([answer], bytes: 1024)
        let turn = try AgentConversation(message: String(repeating: "help ", count: 210))
        await rejected(.prompt) {
            try await TaskAgent().respond(to: turn, using: select(adapter))
        }
        let requests = await adapter.inputs
        XCTAssertTrue(requests.isEmpty)
    }

    func testTwoScopedReadsThenEvidenceAndNoThirdRead() async throws {
        let one = TaskReceipt(exchange(401), revision: UUID())
        let two = TaskReceipt(exchange(200), revision: UUID())
        let context = TaskContext(
            receipts: [one, two], focus: .request(try XCTUnwrap(two.request)),
            discussed: .saved(.request(try XCTUnwrap(one.request))))
        let turn = try AgentConversation(
            message: "Which was the one that failed?",
            capabilities: [.init("openHelp", "Show bundled guidance", effect: .navigate)],
            task: context)
        let handle = try XCTUnwrap(context.references.first { $0.value == .receipt(one.id) }?.key)
        let actions = ModelOutput.complete(#"{"action":"details","section":"actions","page":0}"#)
        let rows = ModelOutput.complete(#"{"action":"details","section":"receipts","page":0}"#)
        let result = ModelOutput.complete(#"{"action":"evidence","handles":["\#(handle)"]}"#)
        let adapter = RecordingAdapter([actions, rows, result])
        let enabled: Set<ModelProfile.Feature> = [.conversation, .evidence, .navigation]
        let reply = try await TaskAgent().respond(to: turn, using: select(adapter, enabled))
        XCTAssertEqual(reply, .evidence([one.id]))
        let requests = await adapter.inputs
        XCTAssertEqual(requests.count, 3)
        XCTAssertEqual(requests.first?.details, "")
        XCTAssertTrue(requests.dropFirst().first?.details.contains("Show bundled guidance") == true)
        let details = try XCTUnwrap(requests.last?.details)
        XCTAssertTrue(details.contains(handle))
        XCTAssertTrue(details.contains("HTTP 401"))
        XCTAssertTrue(details.contains("HTTP 200"))
        XCTAssertFalse(details.contains("PRIVATE"))
        let looping = RecordingAdapter([actions, rows, actions, result])
        await rejected(.limit) {
            try await TaskAgent().respond(to: turn, using: select(looping, enabled))
        }
        let calls = await looping.inputs
        XCTAssertEqual(calls.count, 3)
    }

    func testReceiptRolesRespectObjectKindAndWorkspaceRevision() throws {
        let request = UUID()
        let revision = UUID()
        let fresh = TaskReceipt(exchange(200, request: request), revision: revision)
        let old = TaskReceipt(exchange(401, request: request), revision: UUID())
        let collection = TaskContext(
            receipts: [fresh], discussed: .saved(.collection(request)), revision: revision)
        XCTAssertTrue(collection.hasPrevious)
        XCTAssertFalse(collection.summary.contains("receipt 1 discussed"))
        let context = TaskContext(
            receipts: [fresh, old], discussed: .saved(.request(request)), revision: revision)
        XCTAssertTrue(context.summary.contains("receipt 1 discussed"))
        XCTAssertTrue(try context.page(0).contains("receipt 2 earlier workspace revision"))
        XCTAssertFalse(context.summary.contains("receipt 2 discussed"))
        let current = TaskContext(
            receipts: [fresh, old], focus: .request(request), revision: revision)
        XCTAssertTrue(current.summary.contains("receipt 1 active"))
        XCTAssertFalse(current.summary.contains("receipt 2 active"))
        XCTAssertFalse(current.summary.contains(request.uuidString))
        XCTAssertFalse(current.summary.contains(revision.uuidString))
    }

    func testLatestResultUsesOneScopedHandleEvenWhenStatusesAndSubjectsRepeat() async throws {
        let revision = UUID()
        let request = UUID()
        let runs = (0..<21).map { _ in
            TaskReceipt(exchange(200, request: request), revision: revision)
        }
        let context = TaskContext(
            receipts: runs, discussed: .saved(.request(request)), revision: revision)
        let latest = try XCTUnwrap(context.latestReceiptHandle)
        let id = try XCTUnwrap(runs.last?.id)
        XCTAssertEqual(context.references[latest], .receipt(id))
        XCTAssertTrue(context.summary.contains("\(latest) receipt 21 discussed latest"))
        XCTAssertEqual(context.summary.components(separatedBy: " latest ").count, 2)
        XCTAssertFalse(context.summary.contains(request.uuidString))
        let turn = try AgentConversation(
            message: "What did the most recent call return?", task: context)
        let reply = ModelOutput.complete(#"{"action":"evidence","handles":["\#(latest)"]}"#)
        for external in [false, true] {
            for enabled in [false, true] {
                let adapter = RecordingAdapter([enabled ? reply : answer], external: external)
                let provider = try select(
                    adapter, enabled ? [.conversation, .evidence] : [.conversation])
                let grant = DisclosureGrant(
                    turn: turn.id, provider: adapter.profile.id, includeHistory: false)
                let result = try await TaskAgent().respond(
                    to: turn, using: provider, grant: external ? grant : nil)
                let inputs = await adapter.inputs
                let input = try XCTUnwrap(inputs.first)
                XCTAssertEqual(input.latestReceiptHandle, enabled ? latest : nil)
                XCTAssertEqual(input.data.contains(latest), enabled)
                XCTAssertFalse(input.data.contains("PRIVATE"))
                XCTAssertFalse(input.data.contains(id.uuidString))
                if enabled { XCTAssertEqual(result, .evidence([id])) }
            }
        }
        let next = TaskContext(receipts: runs)
        XCTAssertNotEqual(latest, next.latestReceiptHandle)
        XCTAssertNil(next.references[latest])
        XCTAssertNil(TaskContext().latestReceiptHandle)
    }

    func testInvalidExpiredDuplicateOrWrongKindReceiptHandles() async throws {
        let item = TaskReceipt(exchange(401), revision: UUID())
        let request = try XCTUnwrap(item.request)
        let first = TaskContext(receipts: [item], focus: .request(request))
        let current = TaskContext(receipts: [item], focus: .request(request))
        let old = try XCTUnwrap(first.references.first { $0.value == .receipt(item.id) }?.key)
        let live = try XCTUnwrap(current.references.first { $0.value == .receipt(item.id) }?.key)
        let focus = try XCTUnwrap(current.references.first { $0.value == .focus }?.key)
        let turn = try AgentConversation(message: "What happened?", task: current)
        for handles in [[old], [live, live], [item.id.uuidString], [focus], ["forged"], []] {
            let json = String(decoding: try JSONEncoder().encode(handles), as: UTF8.self)
            let adapter = RecordingAdapter([.complete(#"{"action":"evidence","handles":\#(json)}"#)]
            )
            await rejected(.response) {
                try await TaskAgent().respond(
                    to: turn, using: select(adapter, [.conversation, .evidence]))
            }
        }
    }

    func testUncooperativeAdapterCannotPublishAfterTimeoutOrCancellation() async throws {
        let turn = try AgentConversation(
            message: "Check the current request", current: RequestDraft())
        for cancel in [true, false] {
            let agent = TaskAgent()
            let provider = RecordingAdapter([run, answer], stall: true)
            let selected = try select(provider, [.conversation, .traffic])
            let task = Task {
                try await agent.respond(
                    to: turn, using: selected, deadline: cancel ? .seconds(2) : .milliseconds(150))
            }
            let end = ContinuousClock.now.advanced(by: .seconds(1))
            while await provider.inputs.isEmpty, ContinuousClock.now < end {
                try await Task.sleep(for: .milliseconds(1))
            }
            if cancel { task.cancel() }
            do {
                _ = try await task.value
                XCTFail("Accepted a stale proposal")
            } catch {
                if cancel {
                    XCTAssertTrue(error is CancellationError)
                } else {
                    XCTAssertEqual(error as? ProposalFailure, .timeout)
                }
            }
            await rejected(.busy) { try await agent.respond(to: turn, using: selected) }
            await provider.release()
            // A new task may run only after the original adapter exits.
            let retryBy = ContinuousClock.now.advanced(by: .seconds(1))
            while true {
                do {
                    let reply = try await agent.respond(to: turn, using: selected)
                    XCTAssertEqual(reply, .answer("Check settings."))
                    break
                } catch ProposalFailure.busy where ContinuousClock.now < retryBy {
                    try await Task.sleep(for: .milliseconds(1))
                }
            }
            let calls = await provider.inputs
            XCTAssertEqual(calls.count, 2)
        }
    }

    func testWorkspaceWindowAndThreadIsolationLatePublicationAndEviction() async throws {
        let workspace = UUID()
        let store = WorkspaceFacts(workspace: workspace)
        let a = TaskScope(workspace: workspace, window: UUID())
        let b = TaskScope(workspace: workspace, window: UUID())
        let foreign = TaskScope(workspace: UUID(), window: a.window)
        let invoice = TaskReceipt(exchange(401), revision: UUID())
        let health = TaskReceipt(exchange(200), revision: UUID())
        for scope in [a, b, foreign] { await store.begin(scope) }
        await store.record(invoice, in: a)
        await store.record(invoice, in: a)
        await store.record(health, in: b)
        await store.record(health, in: foreign)
        let earlier = await store.snapshot(in: a)
        let abroad = await store.snapshot(in: foreign)
        XCTAssertEqual(earlier, [invoice])
        XCTAssertTrue(abroad.isEmpty)
        let fresh = TaskScope(workspace: workspace, window: a.window)
        await store.begin(fresh)
        await store.record(invoice, in: a)
        await store.end(a)
        for scope in [fresh, a] {
            let rows = await store.snapshot(in: scope)
            XCTAssertTrue(rows.isEmpty)
        }
        let retained = await store.snapshot(in: b)
        XCTAssertEqual(retained, [health])
        for index in 1...33 {
            await store.record(TaskReceipt(exchange(200 + index), revision: UUID()), in: b)
            if [1, 5, 20].contains(index) {
                let rows = await store.snapshot(in: b)
                XCTAssertEqual(rows.first, health)
            }
        }
        let rows = await store.snapshot(in: b)
        XCTAssertEqual(rows.count, 32)
        XCTAssertEqual(rows.first?.codes, [202: 1])
        XCTAssertEqual(rows.last?.codes, [233: 1])
        let context = TaskContext(receipts: rows)
        XCTAssertTrue(context.summary.contains("More receipts available"))
        XCTAssertTrue(try context.page(3).contains("HTTP 233"))
        XCTAssertThrowsError(try context.page(4))
        await store.end(b)
        let discarded = await store.snapshot(in: b)
        XCTAssertTrue(discarded.isEmpty)
    }

    private func prompts() throws -> [(id: String, message: String)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try Data(
            contentsOf: root.appendingPathComponent("docs/CONVERSATION-CASES-1.2.0.csv"))
        let rows = try IterationData(data: source, format: .csv).rows
        XCTAssertEqual(rows.count, 179)
        return try rows.flatMap { row -> [(String, String)] in
            let id = try XCTUnwrap(row["Case"])
            return try XCTUnwrap(row["Scenario"]).components(separatedBy: " → ")
                .filter { !$0.hasPrefix("[") }.map { (id, $0) }
        }
    }

    /// Exercise the production privacy gate and provider boundary, not model quality.
    /// The fake sees no index, setup, case identifier, effect label or answer key.
    func testSyntheticFreeTextInputsReachTheSameAdapterWithFileNamesRemoved() async throws {
        let inputs = try prompts()
        XCTAssertEqual(inputs.count, 260)
        let adapter = RecordingAdapter(Array(repeating: answer, count: inputs.count))
        let selected = try select(adapter)
        let agent = TaskAgent()
        for (id, message) in inputs {
            do {
                let turn = try AgentConversation(message: message)
                let reply = try await agent.respond(to: turn, using: selected)
                XCTAssertEqual(reply, .answer("Check settings."), id)
            } catch {
                XCTFail("Input diverged at \(id): \(error)")
            }
        }
        let calls = await adapter.inputs
        XCTAssertEqual(calls.count, inputs.count)
        for ((id, message), call) in zip(inputs, calls) {
            let projected = try JSONDecoder().decode(
                AgentConversation.Input.self, from: Data(call.data.utf8))
            XCTAssertTrue(projected.recent.isEmpty, id)
            if message.contains(".json") {
                XCTAssertTrue(projected.user.contains("[file]"), id)
                XCTAssertFalse(projected.user.contains(".json"), id)
            } else {
                XCTAssertEqual(projected.user, message, id)
            }
        }
    }

    func testNavigationAndEditBoundaryAcceptsSyntheticApplicationProposalsWithoutTraffic()
        async throws
    {
        let catalog: [(String, String, AgentCapability.Arguments, String, String)] = [
            ("C3", "openTLSProfiles", .none, "", ""),
            ("C5", "openCookieManager", .none, "", ""),
            ("C8", "openCollectionRunner", .none, "", ""),
            ("C41", "setTimeout", .targetAndValue, "Get Invoice", "15"),
            ("C52", "setRequestLayout", .value, "", "horizontal"),
            ("C64", "openCollection", .target, "Billing", ""),
            ("C65", "openRequest", .target, "Get Invoice", ""),
            ("C66", "duplicateRequest", .target, "Get Invoice", ""),
        ]
        let descriptors = catalog.map {
            AgentCapability(
                $0.1, "Fixture", arguments: $0.2,
                effect: ["C3", "C5", "C8", "C64", "C65"].contains($0.0) ? .navigate : .change)
        }
        let inputs = try prompts()
        let agent = TaskAgent()
        for (id, tool, _, target, value) in catalog {
            let message = try XCTUnwrap(inputs.first { $0.id == id }?.message)
            let turn = try AgentConversation(message: message, capabilities: descriptors)
            let raw = try JSONEncoder().encode([
                "action": "application", "tool": tool, "target": target, "value": value,
            ])
            let adapter = RecordingAdapter([.complete(String(decoding: raw, as: UTF8.self))])
            let reply = try await agent.respond(
                to: turn, using: select(adapter, [.conversation, .navigation, .edit]))
            guard case .application(let call) = reply else { return XCTFail(id) }
            XCTAssertEqual(call.tool, tool)
            XCTAssertEqual(call.target, target)
            XCTAssertEqual(call.value, value)
            if id == "C41" { XCTAssertTrue(call.valueIsGrounded) }
        }
    }

    private func plan(_ steps: [String]) -> String {
        #"{"action":"plan","steps":[\#(steps.joined(separator: ","))]}"#
    }

    private let helpStep = #"{"action":"help","topic":"checks"}"#
    private let runStep =
        #"{"action":"workspace","operation":"run","source":"current","name":"","collection":""}"#
    private let editStep = #"{"action":"edit","edit":{"kind":"method","value":"POST"}}"#
    private let settingsStep =
        #"{"action":"application","tool":"openSettings","target":"","value":""}"#

    func testCompoundProposalIsOrderedAndStopsWithoutReleasingLaterSteps() async throws {
        let turn = try AgentConversation(
            message: "Explain checks, open Settings, change this to POST, then run it.",
            current: RequestDraft(),
            capabilities: [.init("openSettings", "Settings", effect: .navigate)])
        let wire = [helpStep, settingsStep, editStep, runStep]
        let read = ModelOutput.complete(#"{"action":"details","section":"help","page":0}"#)
        let adapter = RecordingAdapter([read, .complete(plan(wire))])
        let features: Set<ModelProfile.Feature> = [
            .conversation, .help, .navigation, .edit, .traffic,
        ]
        let proposal = try await TaskAgent().respond(
            to: turn, using: select(adapter, features), topics: ["checks"])
        guard case .plan(let steps) = proposal else { return XCTFail("Expected an ordered plan") }
        let expected = try wire.map(turn.interpret)
        XCTAssertEqual(steps, expected)
        var queue = try AgentPlanQueue(steps)
        XCTAssertEqual(queue.remaining, 4)
        for expectedStep in expected {
            XCTAssertEqual(queue.next(), expectedStep)
        }
        XCTAssertEqual(queue.remaining, 0)
        XCTAssertNil(queue.next())
        var stopped = try AgentPlanQueue(steps)
        XCTAssertEqual(stopped.next(), .help("checks"))
        XCTAssertEqual(stopped.next(), expected[1])
        XCTAssertEqual(stopped.next(), expected[2])
        XCTAssertEqual(stopped.remaining, 1)
        stopped.stop()
        XCTAssertNil(stopped.next())
        XCTAssertEqual(stopped.remaining, 0)
        let inputs = await adapter.inputs
        XCTAssertEqual(inputs.count, 2)
        // A plan is not a confirmed operation. Do not store the entire proposed sequence as history.
        var history = AgentConversation.History()
        history.record(turn, reply: proposal)
        let next = try AgentConversation(message: "What happened?", history: history)
        let input = try JSONDecoder().decode(
            AgentConversation.Input.self, from: Data(next.input().utf8))
        XCTAssertTrue(input.recent.isEmpty)
    }

    func testCompoundProposalRejectsAllStepsWhenAnyFeatureOrTopicIsUnavailable() async throws {
        let turn = try AgentConversation(
            message: "Help with checks, open Settings, change this to POST then run it.",
            current: RequestDraft(),
            capabilities: [.init("openSettings", "Settings", effect: .navigate)])
        let wire = plan([helpStep, settingsStep, editStep, runStep])
        let features: Set<ModelProfile.Feature> = [
            .conversation, .help, .navigation, .edit, .traffic,
        ]
        for missing in features.subtracting([.conversation]) {
            let adapter = RecordingAdapter([.complete(wire), answer])
            await rejected(.disabled) {
                try await TaskAgent().respond(
                    to: turn, using: select(adapter, features.subtracting([missing])),
                    topics: ["checks"])
            }
            let count = await adapter.inputs.count
            XCTAssertEqual(count, 1)
        }
        await rejected(.response) {
            try await TaskAgent().respond(
                to: turn, using: select(RecordingAdapter([.complete(wire)]), features),
                topics: ["import"])
        }
        let raw =
            #"{"action":"application","tool":"createCollection","target":"","value":"Orders"}"#
        let create = try AgentConversation(
            message: "Explain checks and make a collection called Orders",
            capabilities: [.init("createCollection", "Name", arguments: .value)])
        let provider = RecordingAdapter([.complete(plan([helpStep, raw]))])
        await rejected(.disabled) {
            try await TaskAgent().respond(
                to: create, using: select(provider, [.conversation, .navigation, .help]),
                topics: ["checks"])
        }
    }

    func testPlanRejectsDuplicateTrafficButAllowsDistinctTargetsAndRetestsAfterAnEdit() throws {
        let turn = try AgentConversation(
            message: "Run the selected request, change to POST, rerun, then run Billing.",
            current: RequestDraft())
        let repeatLast = runStep.replacingOccurrences(of: "current", with: "previous")
        let named =
            #"{"action":"workspace","operation":"run","source":"request","name":"Billing","collection":""}"#
        let load =
            #"{"action":"workspace","operation":"load","source":"current","name":"","collection":"","count":1,"concurrency":1}"#
        for steps in [
            [runStep, runStep], [runStep, repeatLast], [runStep, load],
            [named, named.replacingOccurrences(of: "Billing", with: "BILLING")],
        ] {
            XCTAssertThrowsError(try turn.interpret(plan(steps)))
            XCTAssertThrowsError(try AgentPlanQueue(try steps.map(turn.interpret)))
        }
        let valid = [runStep, editStep, repeatLast, named]
        XCTAssertEqual(
            try turn.interpret(plan(valid)), .plan(try valid.map(turn.interpret)))
    }

    func testNativeConfirmationCanOnlyEndAPlan() throws {
        let turn = try AgentConversation(
            message: "Explain checks and review removing Archive.",
            capabilities: [
                .init(
                    "remove", "Review removal", arguments: .target, referenceKind: .collection,
                    confirmationPurpose: "remove a collection")
            ])
        let remove =
            #"{"action":"application","tool":"remove","target":"Archive","value":""}"#
        let valid = [helpStep, remove]
        XCTAssertEqual(try turn.interpret(plan(valid)), .plan(try valid.map(turn.interpret)))
        XCTAssertThrowsError(try turn.interpret(plan([helpStep, remove, runStep])))
    }

    func testPlanDoesNotReuseOnePastedURLAcrossMultipleSteps() throws {
        let turn = try AgentConversation(
            message: "Review Orders and run https://api.invalid", current: RequestDraft(),
            capabilities: [
                .init("createRequest", "Draft", arguments: .targetAndValue),
                .init("openSettings", "Settings", effect: .navigate),
            ])
        let pasted = runStep.replacingOccurrences(of: "current", with: "address")
        let create =
            #"{"action":"application","tool":"createRequest","target":"","value":"Orders"}"#
        for steps in [
            [runStep, pasted], [pasted, runStep], [create, runStep], [create, create],
            [helpStep, settingsStep],
        ] {
            XCTAssertThrowsError(try turn.interpret(plan(steps)))
        }
        for steps in [[helpStep, pasted], [settingsStep, create]] {
            XCTAssertEqual(
                try turn.interpret(plan(steps)), .plan(try steps.map(turn.interpret)))
        }
    }

    func testPlanHasStrictShapeNoControlStepsAndNoInventedReferences() async throws {
        let turn = try AgentConversation(
            message: "Explain Billing and run it.", current: RequestDraft(),
            capabilities: [.init("createCollection", "Name", arguments: .value)])
        let named =
            #"{"action":"workspace","operation":"explain","source":"collection","name":"Billing","collection":""}"#
        let later =
            #"{"action":"workspace","operation":"run","source":"previous","name":"","collection":""}"#
        XCTAssertEqual(
            try turn.interpret(plan([named, later])), .plan(try [named, later].map(turn.interpret)))
        for raw in [
            plan([]), plan([helpStep]), plan(Array(repeating: helpStep, count: 5)),
            #"{"action":"plan","steps":"run"}"#,
            #"{"action":"plan","steps":[\#(helpStep),\#(runStep)],"approved":true}"#,
            #"{"action":"plan","steps":[\#(helpStep),\#(runStep)],"steps":[]}"#,
        ] {
            XCTAssertThrowsError(try turn.interpret(raw))
        }
        for unsupported in [
            "null", plan([helpStep, runStep]), #"{"action":"outside"}"#,
            #"{"action":"answer","purpose":"advice","message":"Already sent."}"#,
            #"{"action":"details","section":"actions","page":0}"#,
            #"{"action":"withdraw"}"#, #"{"action":"resume"}"#,
            #"{"action":"approve"}"#, #"{"action":"help","topic":"checks","write":true}"#,
            #"{"action":"edit","edit":{"kind":"setTLSProfile","name":"Foreign"}}"#,
            #"{"action":"application","tool":"createCollection","target":"","value":"Hidden"}"#,
            #"{"action":"application","tool":"createCollection","target":"","value":""}"#,
            #"{"action":"application","tool":"openSecrets","target":"","value":""}"#,
            named.replacingOccurrences(of: "Billing", with: "Secret"),
            runStep.replacingOccurrences(of: "current", with: "attachment"),
            runStep.replacingOccurrences(of: "current", with: "address"),
            runStep.replacingOccurrences(of: "current", with: "unspecified"),
            #"{"action":"workspace","operation":"load","source":"current","name":"","collection":"","count":501,"concurrency":1}"#,
        ] {
            XCTAssertThrowsError(try turn.interpret(plan([helpStep, unsupported])))
        }
        let file = try AgentConversation(message: "Check Billing", hasCollection: true)
        XCTAssertThrowsError(try file.interpret(plan([named, runStep])))
        let server = try AgentConversation(
            message: "https://example.test", task: TaskContext(missing: "server"))
        XCTAssertEqual(try server.interpret(#"{"action":"resume"}"#), .resume)
        XCTAssertThrowsError(try server.interpret(plan([helpStep, #"{"action":"resume"}"#])))
        XCTAssertThrowsError(try AgentPlanQueue([.help("checks")]))
        XCTAssertThrowsError(try AgentPlanQueue([.help("checks"), .withdraw]))
    }

    func testPlanEvidenceMustBeFromThisTurnAndEnabled() async throws {
        let receipt = TaskReceipt(exchange(401), revision: UUID())
        let context = TaskContext(receipts: [receipt])
        let handle = try XCTUnwrap(context.references.first?.key)
        let evidence = #"{"action":"evidence","handles":["\#(handle)"]}"#
        let wire = plan([evidence, helpStep])
        let turn = try AgentConversation(
            message: "Show the result and help with checks", task: context)
        let provider = RecordingAdapter([.complete(wire)])
        let features: Set<ModelProfile.Feature> = [.conversation, .help, .evidence]
        let result = try await TaskAgent().respond(
            to: turn, using: select(provider, features), topics: ["checks"])
        XCTAssertEqual(result, .plan([.evidence([receipt.id]), .help("checks")]))
        let disabled = RecordingAdapter([.complete(wire)])
        await rejected(.disabled) {
            try await TaskAgent().respond(
                to: turn, using: select(disabled, [.conversation, .help]), topics: ["checks"])
        }
        let next = try AgentConversation(
            message: "What happened?", task: TaskContext(receipts: [receipt]))
        XCTAssertThrowsError(try next.interpret(wire))
    }

    private var inquiry: ModelOutput {
        .complete(#"{"action":"application","tool":"catalog","target":"","value":""}"#)
    }

    private func lookup(_ task: TaskContext = TaskContext()) throws -> AgentConversation {
        try AgentConversation(
            message: "What's available and which calls are inside?",
            capabilities: [
                .init("catalog", "List groups", effect: .inspect),
                .init(
                    "members", "Read membership", arguments: .target, effect: .inspect,
                    referenceKind: .collection),
                .init("modify", "Change group", effect: .change),
            ], task: task)
    }

    func testReadResultsDriveAnotherScopedToolWithoutRevealingLocalValues() async throws {
        let followUp = ModelOutput.complete(
            #"{"action":"application","tool":"members","target":"$previous","value":""}"#)
        for external in [false, true] {
            let adapter = RecordingAdapter([inquiry, followUp, run], external: external)
            let selected = try select(adapter, Set(ModelProfile.Feature.allCases))
            let turn = try lookup()
            let grant =
                external ? DisclosureGrant(turn: turn.id, provider: adapter.profile.id) : nil
            let metrics = TurnDiagnostics()
            let result = try await TaskAgent().respond(
                to: turn, using: selected, grant: grant, diagnostics: metrics
            ) { call in
                switch call.tool {
                case "catalog":
                    return ToolObservation(tool: call.tool, count: 1, subject: .collection)
                case "members" where call.reference == .previous:
                    return ToolObservation(tool: call.tool, count: 3, subject: .collection)
                default: throw ProposalFailure.response
                }
            }
            XCTAssertEqual(result, .observed)
            let requests = await adapter.inputs
            guard requests.count == 2 else { return XCTFail("Unexpected feedback count") }
            XCTAssertTrue(requests[0].catalog.contains("Read membership"))
            XCTAssertTrue(requests[0].observations.isEmpty)
            XCTAssertEqual(
                requests[1].observations, [.init(tool: "catalog", count: 1, subject: .collection)])
            XCTAssertTrue(requests[1].details.contains("Host tool result"))
            XCTAssertFalse(requests[1].catalog.contains("Change group"))
            XCTAssertTrue(requests[1].hasPrevious)
            XCTAssertFalse(requests[1].canWithdraw)
            XCTAssertEqual(requests[1].features, [.conversation, .evidence])
            XCTAssertEqual(metrics.snapshot().reads, 2)
            XCTAssertEqual(metrics.snapshot().decision, .lookup)
        }
    }

    func testInspectionCannotEscalateIntoTrafficOrRepeatItself() async throws {
        for continuation in [run, inquiry, answer, .complete(#"{"action":"finish"}"#)] {
            let adapter = RecordingAdapter([inquiry, continuation, run])
            let selected = try select(adapter, [.conversation, .traffic, .evidence])
            let metrics = TurnDiagnostics()
            let result = try await TaskAgent().respond(
                to: lookup(), using: selected, diagnostics: metrics
            ) { call in
                ToolObservation(tool: call.tool, count: 0)
            }
            XCTAssertEqual(result, .observed)
            XCTAssertEqual(metrics.snapshot().reads, 1)
            XCTAssertEqual(metrics.snapshot().calls, 2)
        }
    }

    func testInspectionRequiresFeatureGrantAndMatchingObservation() async throws {
        let turn = try lookup()
        let metrics = TurnDiagnostics()
        let read: ToolReader = { _ in ToolObservation(tool: "wrong") }
        let adapter = RecordingAdapter([inquiry, inquiry])
        await rejected(.disabled) {
            try await TaskAgent().respond(
                to: turn, using: select(adapter), diagnostics: metrics, read: read)
        }
        let denied = RecordingAdapter([inquiry], external: true)
        await rejected(.disclosure) {
            try await TaskAgent().respond(
                to: turn, using: select(denied, [.conversation, .evidence]),
                diagnostics: metrics, read: read)
        }
        XCTAssertEqual(metrics.snapshot().reads, 0)
        await rejected(.response) {
            try await TaskAgent().respond(
                to: turn, using: select(adapter, [.conversation, .evidence]),
                diagnostics: metrics, read: read)
        }
        XCTAssertEqual(metrics.snapshot().reads, 1)
    }

    func testClarificationStopsReadsAndNoSpuriousWithdrawalOrInventedResult() async throws {
        let withdraw = ModelOutput.complete(#"{"action":"withdraw"}"#)
        let finish = ModelOutput.complete(#"{"action":"finish"}"#)
        let adapter = RecordingAdapter([inquiry, withdraw, finish, withdraw])
        let selected = try select(adapter, [.conversation, .evidence])
        let result = try await TaskAgent().respond(to: lookup(), using: selected) { call in
            ToolObservation(tool: call.tool, needsClarification: true)
        }
        XCTAssertEqual(result, .observed)
        for _ in 0..<2 {
            await rejected(.response) {
                try await TaskAgent().respond(to: lookup(), using: selected)
            }
        }
        let pending = try lookup(TaskContext(review: .edit(UUID(), .method)))
        let cancelled = try await TaskAgent().respond(to: pending, using: selected)
        XCTAssertEqual(cancelled, .withdraw)
        let inputs = await adapter.inputs
        XCTAssertEqual(inputs.map(\.canWithdraw), [false, false, false, true])
    }

    func testToolTitleCannotSubstituteAnotherAccentedOrFullWidthObject() throws {
        let tool = AgentCapability(
            "review", "Review a group", arguments: .target,
            referenceKind: .collection)
        let turn = try AgentConversation(message: "Review Café", capabilities: [tool])
        XCTAssertThrowsError(
            try turn.interpret(
                #"{"action":"application","tool":"review","target":"Cafe","value":""}"#))
        XCTAssertNoThrow(
            try turn.interpret(
                #"{"action":"application","tool":"review","target":"CAFÉ","value":""}"#))
        let other = try AgentConversation(message: "Review Ａ", capabilities: [tool])
        XCTAssertThrowsError(
            try other.interpret(
                #"{"action":"application","tool":"review","target":"A","value":""}"#))
    }
}
