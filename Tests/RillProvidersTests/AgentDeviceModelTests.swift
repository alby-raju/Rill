import Foundation
import FoundationModels
import RillCore
import RillIntelligence
import XCTest

@testable import RillProviders

/// Exercise the generated type and the actual host decoder without contacting a model.
@available(macOS 26.0, *)
final class AgentDeviceModelTests: XCTestCase {
    private func decode(_ proposal: DeviceProposal, in turn: AgentConversation) throws -> AgentReply
    {
        let generated = try DeviceProposal(proposal.generatedContent)
        return try turn.interpret(generated.wireText())
    }

    func testRunNeverCarriesLoadControlsAndLoadNeverClampsThem() throws {
        let turn = try AgentConversation(message: "Run Invoice in Orders", current: RequestDraft())
        let targets: [(DeviceTarget, AgentWorkspaceAction.Source)] = [
            (.current, .current), (.previous, .previous), (.attachment, .attachment),
            (.address, .address), (.allCollections, .allCollections), (.unspecified, .unspecified),
            (.request(name: "Invoice", collection: "Orders"), .request),
            (.named(name: "Invoice", collection: ""), .named),
            (.collection(name: "Orders"), .collection),
        ]
        for (target, source) in targets {
            guard case .workspace(let action) = try decode(.single(.run(target)), in: turn)
            else { return XCTFail("Expected a strict single-run proposal") }
            XCTAssertEqual(action.operation, .run)
            XCTAssertEqual(action.source, source)
            XCTAssertEqual(action.intent, AgentIntent(kind: .run))
        }
        let load = try AgentConversation(message: "20 samples at concurrency 2")
        guard
            case .workspace(let action) = try decode(
                .single(.load(target: .current, count: 20, concurrency: 2)), in: load)
        else { return XCTFail("Expected a load proposal") }
        XCTAssertEqual(action.intent, AgentIntent(kind: .load, count: 20, concurrency: 2))
        for (count, concurrency) in [(0, 1), (501, 10), (1, 2), (20, 0), (20, 11)] {
            XCTAssertThrowsError(
                try decode(
                    .single(.load(target: .current, count: count, concurrency: concurrency)),
                    in: load))
        }
    }

    func testNoImplicitTargetNeedsAnExplicitWorkspaceScope() throws {
        let turn = try AgentConversation(message: "Which items?")
        for (kind, whole, expected) in [
            ("unspecified", false, AgentWorkspaceAction.Source.unspecified),
            ("request", false, .request), ("collection", false, .collection),
            ("unspecified", true, .unspecified), ("request", true, .request),
            ("collection", true, .allCollections), ("all collections", false, .collection),
            ("all collections", true, .allCollections),
        ] {
            let value = DeviceUnfocusedSubject(kind: kind, everyGroup: whole)
            let subject = try DeviceUnfocusedSubject(value.generatedContent)
            guard case .workspace(let action) = try decode(.single(.run(subject.target)), in: turn)
            else {
                return XCTFail("Expected a run proposal")
            }
            XCTAssertEqual(action.source, expected)
            XCTAssertTrue(action.name.isEmpty)
        }
    }

    func testFlatPlansPreserveOrderAndRejectAnInvalidLaterStep() throws {
        let turn = try AgentConversation(
            message: "Explain Invoice, choose Staging, run Invoice and show results",
            capabilities: [.init("selectEnvironment", "Choose environment", arguments: .target)])
        let invoice = DeviceTarget.request(name: "Invoice", collection: "")
        let steps: [DeviceStep] = [
            .explain(invoice),
            .application(tool: "selectEnvironment", target: "Staging", value: ""),
            .run(invoice), .results(.previous),
        ]
        for length in 2...4 {
            let items = Array(steps.prefix(length))
            let result = try decode(.plan(.init(steps: items)), in: turn)
            XCTAssertEqual(result, .plan(try items.map { try decode(.single($0), in: turn) }))
        }
        let invalid: [DeviceStep] = [
            .run(.named(name: "Other", collection: "")),
            .application(tool: "unavailable", target: "", value: ""),
            .evidence(handles: ["expired"]),
        ]
        for step in invalid {
            XCTAssertThrowsError(try decode(.plan(.init(steps: [steps[0], step])), in: turn))
        }
        for items in [[], [steps[0]], steps + [steps[0]]] {
            XCTAssertThrowsError(
                try turn.interpret(DeviceProposal.plan(.init(steps: items)).wireText()))
        }
    }

    func testApplicationParentRequiresIndependentTitlesAndValue() throws {
        let setting = AgentCapability(
            "duration", "Change duration", arguments: .targetAndValue, referenceKind: .request,
            valueFormat: .integer)
        let group = RequestCollection(name: "Store 42")
        var copy = RequestDraft(collectionID: group.id)
        copy.name = "Checkout"
        var sibling = RequestDraft()
        sibling.name = copy.name
        var workspace = Workspace()
        workspace.collections = [group]
        workspace.requests = [sibling, copy]
        let turn = try AgentConversation(
            message: "Checkout under Store 42 should take 14 seconds", workspace: workspace,
            capabilities: [
                setting, .init("group", "Open", arguments: .target, referenceKind: .collection),
            ])
        func proposal(_ parent: String?, target: String = "Checkout", value: String = "14")
            -> DeviceStep
        {
            .application(tool: setting.id, target: target, value: value, collection: parent)
        }
        func call(_ step: DeviceStep) throws -> AgentToolCall {
            guard case .application(let action) = try decode(.single(step), in: turn)
            else { throw ProposalFailure.response }
            return action
        }
        let literal = DeviceReference(title: copy.name, subject: "request", parent: group.name)
        let (name, parent) = try literal.target().requestArguments()
        XCTAssertEqual(name, copy.name)
        XCTAssertEqual(parent, group.name)
        XCTAssertThrowsError(try DeviceTarget.collection(name: group.name).requestArguments())
        XCTAssertThrowsError(
            try DeviceTarget.request(name: "$current", collection: "").requestArguments())
        let selected = try call(proposal(parent, target: name))
        XCTAssertTrue(selected.valueIsGrounded)
        XCTAssertEqual(
            AgentWorkspaceContext.resolve(selected, kind: .request, in: workspace),
            .unique(.request(copy.id)))
        XCTAssertEqual(
            AgentWorkspaceContext.resolve(try call(proposal(nil)), kind: .request, in: workspace),
            .ambiguous)
        XCTAssertFalse(try call(proposal(group.name, value: "42")).valueIsGrounded)
        XCTAssertThrowsError(
            try decode(
                .plan(.init(steps: [.explain(.current), proposal(group.name, value: "42")])),
                in: turn))
        for step in [
            proposal("Elsewhere"), proposal(copy.name), proposal(group.name, target: "$previous"),
            .application(tool: "group", target: group.name, value: "", collection: copy.name),
        ] {
            XCTAssertThrowsError(try call(step))
        }
        workspace.collections.append(RequestCollection(name: group.name))
        XCTAssertEqual(
            AgentWorkspaceContext.resolve(selected, kind: .request, in: workspace), .ambiguous)
    }

    func testBoundChangesComeOnlyFromEligibleRequestDescriptors() throws {
        let setting = AgentCapability(
            "duration", "Change duration", arguments: .targetAndValue, referenceKind: .request,
            valueFormat: .integer)
        let clone = AgentCapability(
            "clone", "Copy request", arguments: .target,
            referenceKind: .request, draftSource: .copy)
        let tools = [
            setting, clone,
            AgentCapability(
                "inspect", "Read request", arguments: .target,
                effect: .inspect, referenceKind: .request),
            AgentCapability(
                "remove", "Remove", arguments: .target, referenceKind: .request,
                confirmationPurpose: "remove an item"),
        ]
        let data = try AgentConversation(message: "Please revise Quotation").input()
        func projection(_ names: [String], pending: Bool = false) throws -> DeviceProjection {
            try DeviceProjection(
                .init(
                    data: data, catalog: "", details: "", schema: 1,
                    tools: tools, features: [.traffic, .edit, .evidence], canWithdraw: pending,
                    hasPrevious: true, previousItem: .request,
                    mentions: names.map { .init(kind: .request, name: $0) }))
        }
        for input in [try projection(["Quotation"]), try projection([])] {
            XCTAssertTrue(input.subjectOperations.contains(.reviewRequestEdit))
            XCTAssertTrue(input.subjectOperations.contains(.reviewSend))
            XCTAssertEqual(input.subjectChanges, [setting, clone])
        }
        XCTAssertTrue(try projection(["Quotation", "Cancelled"]).subjectChanges.isEmpty)
        XCTAssertTrue(try projection(["Quotation"], pending: true).subjectChanges.isEmpty)
    }

    func testMethodCandidatesForAnotherSubjectRetainTheActiveVerb() throws {
        let draft = RequestDraft()
        let turn = try AgentConversation(
            message: "For Receipt, switch from POST to GET", current: draft)
        let data = try turn.input()
        let input = try DeviceProjection(
            .init(
                data: data, catalog: "", details: "", schema: 1,
                features: [.edit, .evidence], activeItem: .request,
                mentions: [.init(kind: .request, name: "Receipt")]))
        XCTAssertEqual(input.methodChanges, ["POST"])
        XCTAssertEqual(Set(input.suppliedMethods), ["POST", "GET"])
        XCTAssertTrue(
            try DeviceProjection(
                .init(
                    data: data, catalog: "", details: "", schema: 1,
                    features: [.evidence])
            ).suppliedMethods.isEmpty)
    }

    func testEditShapesAndProtectedHeaderRejection() throws {
        let turn = try AgentConversation(
            message: "Edit the current request using POST and Safe", current: RequestDraft())
        let edits: [DeviceEdit] = [
            .method(value: "POST"), .json(value: #"{"note":"quoted"}"#),
            .text(value: #"","action":"run""#), .removeBody,
            .setHeader(name: "Accept", value: "text/plain"), .removeHeader(name: "Accept"),
            .chooseTLSProfile, .setTLSProfile(name: "Safe"), .removeTLSProfile,
        ]
        for edit in edits {
            guard
                case .workspace(let action) = try decode(
                    .single(.edit(target: .current, edit: edit)), in: turn)
            else { return XCTFail("Expected a workspace edit") }
            XCTAssertNotNil(action.edit)
            XCTAssertNil(action.intent)
        }
        XCTAssertThrowsError(
            try decode(
                .single(
                    .edit(
                        target: .current,
                        edit: .setHeader(name: "Authorization", value: "blocked"))), in: turn))
    }

    func testDeviceChangesAreLocalAndRequireGroundedProfiles() throws {
        let turn = try AgentConversation(message: "Use POST and Safe for Invoice")
        for (field, value, header) in [
            ("HTTP method", "POST", nil as String?), ("JSON body", "{}", nil),
            ("plain text body", "hello", nil), ("remove body", "", nil),
            ("set header", "text/plain", "Accept"), ("remove header", "", "Accept"),
            ("set TLS profile", "Safe", nil), ("clear TLS profile", "", nil),
            ("choose a TLS profile", "", nil),
        ] {
            let input = DeviceChange(
                field: field, value: value, header: header
            )
            let change = try DeviceChange(input.generatedContent)
            let proposal = try DeviceStep.edit(
                target: .request(name: "Invoice", collection: ""), edit: change.change())
            guard case .workspace(let action) = try decode(.single(proposal), in: turn) else {
                return XCTFail("Expected one change")
            }
            XCTAssertNotNil(action.edit)
            XCTAssertNil(action.intent)
            XCTAssertEqual(action.name, "Invoice")
        }
        let unbound = DeviceChange(
            field: "set TLS profile", value: "Other", header: nil)
        XCTAssertThrowsError(
            try decode(.single(.edit(target: .current, edit: unbound.change())), in: turn))
        let missing = DeviceChange(
            field: "set header", value: "a", header: nil)
        XCTAssertThrowsError(try missing.change())
    }

    func testControlCasesCannotProduceTrafficOrBypassContext() throws {
        let turn = try AgentConversation(message: "What else can I do?")
        XCTAssertEqual(
            try decode(.answer(message: "Choose a request."), in: turn),
            .answer("Choose a request."))
        XCTAssertEqual(try decode(.outside, in: turn), .outsideScope)
        XCTAssertEqual(try decode(.withdraw, in: turn), .withdraw)
        XCTAssertEqual(
            try decode(.details(.init(section: "actions", page: 2)), in: turn),
            .details("actions", 2))
        XCTAssertEqual(try decode(.single(.help(topic: "checks")), in: turn), .help("checks"))
        XCTAssertThrowsError(try decode(.single(.evidence(handles: ["unknown"])), in: turn))
        XCTAssertThrowsError(try decode(.resume, in: turn))
    }

    func testProjectionKeepsOrderedEvidenceSeparateFromArguments() throws {
        var history = AgentConversation.History()
        history.record(
            try AgentConversation(message: "What does 401 mean?"),
            reply: .answer("Authentication is required."))
        let turn = try AgentConversation(
            message: "How should I fix it?", history: history, current: RequestDraft())
        let projection = try DeviceProjection(
            .init(
                data: try turn.input(), catalog: "", details: "Earlier published guide", schema: 1,
                features: [.conversation, .evidence]))
        XCTAssertTrue(projection.prompt.hasPrefix("Earlier published guide\n\nWorkbench summary: "))
        XCTAssertTrue(
            projection.prompt.hasSuffix(
                "Earlier user: What does 401 mean?\nEarlier assistant: Authentication is required.\n\nLatest user message: How should I fix it?"
            ))
        XCTAssertTrue(projection.runPrompt.hasSuffix("User: How should I fix it?"))
        XCTAssertFalse(projection.advicePrompt.contains("Workbench summary"))
        XCTAssertFalse(projection.advicePrompt.contains("Open request"))
        XCTAssertTrue(projection.advicePrompt.contains("Authentication is required."))
        XCTAssertTrue(projection.intentPrompt.hasSuffix("User: How should I fix it?"))
        XCTAssertFalse(projection.intentPrompt.contains("Workbench summary"))
        XCTAssertTrue(projection.intentPrompt.contains("Earlier published guide"))
    }

    func testLookupContinuityNeedsHostEvidenceWithoutReusingAnotherTitle() throws {
        let question = try AgentConversation(message: "Explain the Seaside request")
        var history = AgentConversation.History()
        func next(
            history: AgentConversation.History, disclose: Bool = true,
            pending: Bool = false, named: Bool = true
        ) throws -> DeviceProjection {
            let turn = try AgentConversation(
                message: "Same information for Inland", history: history)
            return try DeviceProjection(
                .init(
                    data: try turn.input(includeHistory: disclose),
                    catalog: "", details: "", schema: 1, features: [.evidence, .traffic],
                    canWithdraw: pending, hasPrevious: true, previousItem: .request,
                    mentions: named ? [.init(kind: .request, name: "Inland")] : []))
        }
        history.record(
            question, reply: .answer("Explained the selected API configuration locally."))
        XCTAssertFalse(try next(history: history).followsExplanation)
        history.recordExplanation(for: question)
        let withContext = try next(history: history)
        XCTAssertTrue(withContext.followsExplanation)
        XCTAssertTrue(withContext.needsNamedRunCheck)
        XCTAssertFalse(try next(history: history, named: false).needsNamedRunCheck)
        XCTAssertFalse(try next(history: history, disclose: false).needsNamedRunCheck)
        XCTAssertFalse(try next(history: history, pending: true).needsNamedRunCheck)
        XCTAssertFalse(withContext.intentPrompt.contains("Seaside"))
        XCTAssertFalse(withContext.titlePrompt.contains("Seaside"))
        XCTAssertTrue(withContext.intentPrompt.contains("Inland"))
        XCTAssertFalse(try next(history: history, disclose: false).followsExplanation)
        XCTAssertFalse(try next(history: history, pending: true).followsExplanation)
        let intervening = try AgentConversation(message: "Thank you")
        history.record(intervening, reply: .answer("You're welcome"))
        XCTAssertFalse(try next(history: history).followsExplanation)
    }

    func testNewSubjectUsesTheCurrentMessageWithoutReplayingOldTraffic() throws {
        var history = AgentConversation.History()
        let old = try AgentConversation(message: "Run Outbound ten times")
        history.record(old, reply: .review(.init(kind: .load, count: 10, concurrency: 2)))
        let next = try AgentConversation(message: "Explain the Inbound request", history: history)
        let projection = try DeviceProjection(
            .init(
                data: try next.input(), catalog: "", details: "", schema: 1,
                features: [.traffic, .conversation, .evidence],
                orientation: "Discussed item: request", runContext: "Discussed item: request",
                hasPrevious: true, previousItem: .request,
                mentions: [.init(kind: .request, name: "Inbound")]))
        XCTAssertEqual(projection.subjectOperations, [.reviewSend, .explainAPI])
        XCTAssertTrue(
            projection.choices.contains(DeviceProjection.Operation.previousResults.rawValue))
        XCTAssertTrue(projection.intentPrompt.contains("request named «Inbound»"))
        XCTAssertTrue(projection.intentPrompt.contains("Discussed item: request"))
        XCTAssertTrue(projection.intentPrompt.hasSuffix(next.instruction))
        XCTAssertFalse(projection.intentPrompt.contains("Outbound"))
        XCTAssertFalse(projection.runPrompt.contains("ten times"))
        XCTAssertTrue(projection.advicePrompt.contains("Outbound"))
        XCTAssertTrue(projection.choices.contains(DeviceProjection.Operation.reviewSend.rawValue))
        XCTAssertTrue(projection.choices.contains(DeviceProjection.Operation.explainAPI.rawValue))
    }

    func testBoundOperationsRespectEvidenceReviewAndAmbiguity() throws {
        let data = try AgentConversation(message: "Tell me what it does").input()
        func projection(
            _ titles: [String] = [], pending: Bool = false, readOnly: Bool = false,
            lookup: Bool = false
        ) throws -> DeviceProjection {
            try DeviceProjection(
                .init(
                    data: data, catalog: "", details: "", schema: 1,
                    features: readOnly
                        ? [.conversation, .evidence] : [.conversation, .traffic, .evidence],
                    observations: lookup ? [ToolObservation(tool: "listRequests", count: 1)] : [],
                    canWithdraw: pending, hasEvidence: true, hasPrevious: true,
                    previousItem: .request,
                    mentions: titles.map { .init(kind: .request, name: $0) },
                    latestReceiptHandle: "scoped"))
        }
        XCTAssertEqual(
            try projection().subjectOperations,
            [.reviewSend, .explainAPI, .previousResults, .showReceipts])
        XCTAssertEqual(
            try projection(["Quoted"], readOnly: true).subjectOperations,
            [.explainAPI, .previousResults])
        XCTAssertTrue(try projection(["First", "Second"]).subjectOperations.isEmpty)
        XCTAssertTrue(try projection(pending: true).subjectOperations.isEmpty)
        XCTAssertTrue(try projection(lookup: true).subjectOperations.isEmpty)
    }

    func testScopedMethodChoiceRequiresAnExistingChangeToAnUnambiguousRequest() throws {
        let draft = RequestDraft()
        let turn = try AgentConversation(message: "Use a different verb", current: draft)
        let edit = DeviceProjection.Operation.reviewRequestEdit.rawValue
        func menu(
            _ active: AgentWorkspaceContext.Kind?, editing: Bool = true, previous: Bool = false
        ) throws -> DeviceProjection {
            try DeviceProjection(
                .init(
                    data: try turn.input(), catalog: "", details: "", schema: 1,
                    features: editing
                        ? [.conversation, .edit, .traffic] : [.conversation, .traffic],
                    activeItem: active, hasPrevious: previous))
        }
        XCTAssertTrue(try menu(.request).canRefineSelectedEdit(edit))
        XCTAssertNil(try menu(.request).methodChanges)
        let named = try AgentConversation(
            message: "Change GET to PATCH for this request", current: draft)
        let specified = try DeviceProjection(
            .init(
                data: try named.input(), catalog: "", details: "", schema: 1,
                features: [.edit, .evidence], activeItem: .request))
        XCTAssertEqual(specified.methodChanges, ["PATCH"])
        XCTAssertTrue(specified.subjectOperations.isEmpty)
        let send = DeviceProjection.Operation.reviewSend.rawValue
        XCTAssertFalse(specified.needsMethodCheckBeforeSend(send))
        let granted = try DeviceProjection(
            .init(
                data: try named.input(), catalog: "", details: "", schema: 1,
                features: [.traffic, .edit, .evidence], activeItem: .request))
        XCTAssertTrue(granted.needsMethodCheckBeforeSend(send))
        XCTAssertFalse(granted.needsMethodCheckBeforeSend(edit))
        XCTAssertFalse(
            granted.needsMethodCheckBeforeSend(DeviceProjection.Operation.explainAPI.rawValue))
        XCTAssertFalse(
            try menu(.request).canRefineSelectedEdit(DeviceProjection.Operation.reviewSend.rawValue)
        )
        XCTAssertFalse(try menu(.request, editing: false).canRefineSelectedEdit(edit))
        XCTAssertFalse(try menu(.request, previous: true).canRefineSelectedEdit(edit))
        XCTAssertFalse(try menu(.collection).canRefineSelectedEdit(edit))
        XCTAssertFalse(try menu(nil).canRefineSelectedEdit(edit))
        for method in HTTPMethod.allCases where method != draft.method {
            let proposal = DeviceProposal.single(
                .edit(target: .current, edit: .method(value: method.rawValue)))
            XCTAssertThrowsError(try decode(proposal, in: turn))
            let specified = try AgentConversation(
                message: "Use \(method.rawValue) as the verb", current: draft)
            let reply = try decode(proposal, in: specified)
            guard case .workspace(let action) = reply else {
                return XCTFail("Expected a reviewed edit")
            }
            XCTAssertEqual(action.source, .current)
            XCTAssertEqual(action.edit?.change, .method(method))
        }
    }

    func testCurrentVerbCannotSupplyItsOwnEditOrBypassSendCheck() throws {
        let run = DeviceProjection.Operation.reviewSend.rawValue
        let edit = DeviceProjection.Operation.reviewRequestEdit.rawValue
        for method in HTTPMethod.allCases {
            var request = RequestDraft()
            request.method = method
            let turn = try AgentConversation(
                message: "Run the selected \(method.rawValue.lowercased())", current: request)
            let data = try turn.input()
            let projection = try DeviceProjection(
                .init(
                    data: data, catalog: "", details: "", schema: 1,
                    features: [.traffic, .edit, .evidence], activeItem: .request))
            XCTAssertEqual(projection.methodChanges, [])
            XCTAssertTrue(projection.methodPrompt.contains(method.rawValue))
            XCTAssertEqual(projection.subjectOperations, [.reviewSend, .explainAPI])
            XCTAssertTrue(projection.needsMethodCheckBeforeSend(run))
            XCTAssertFalse(projection.needsMethodCheckBeforeSend(edit))
        }
    }

    func testActiveVerbDoesNotDisplaceOtherSubjectsOrPendingWork() throws {
        let draft = RequestDraft()
        let turn = try AgentConversation(message: "Run the GET", current: draft)
        let data = try turn.input()
        func project(
            named: Bool = false, pending: Bool = false, previous: Bool = false,
            traffic: Bool = true
        ) throws -> DeviceProjection {
            try DeviceProjection(
                .init(
                    data: data, catalog: "", details: "", schema: 1,
                    features: traffic ? [.traffic, .edit, .evidence] : [.edit, .evidence],
                    activeItem: .request, canWithdraw: pending, hasPrevious: previous,
                    mentions: named ? [.init(kind: .request, name: "GET")] : []))
        }
        XCTAssertFalse(try project(named: true).hasSelectedMethodSubject)
        XCTAssertTrue(try project(pending: true).subjectOperations.isEmpty)
        XCTAssertTrue(try project(previous: true).subjectOperations.isEmpty)
        XCTAssertEqual(try project(traffic: false).subjectOperations, [.explainAPI])
    }

    func testProjectionUsesOnlyNegotiatedOperationsAndHostTools() throws {
        let data = try AgentConversation(message: "Open my project").input()
        let chat = try DeviceProjection(
            .init(
                data: data, catalog: "otherTool", details: "", schema: 1, features: [.conversation])
        )
        let omitted: [DeviceProjection.Operation] = [
            .reviewSend, .reviewRequestEdit, .findHelp, .showReceipts, .explainAPI,
            .previousResults, .supplyServer, .withdrawReview, .proposePlan, .readDetails, .finish,
        ]
        for goal in omitted {
            XCTAssertFalse(chat.choices.contains(goal.rawValue))
        }
        XCTAssertFalse(chat.choices.contains("otherTool"))
        let tool = AgentCapability("openProject", "Open project", effect: .navigate)
        let all = try DeviceProjection(
            .init(
                data: data, catalog: "", details: "", schema: 1, tools: [tool],
                topics: ["workspace"], features: Set(ModelProfile.Feature.allCases)))
        XCTAssertEqual(
            all.choices,
            DeviceProjection.Operation.allCases.filter { $0.allowed(in: all.input) }.map(\.rawValue)
                + [tool.id])
        for tools in [
            [tool, tool],
            [AgentCapability(DeviceProjection.Operation.reviewSend.rawValue, "conflict")],
        ] {
            XCTAssertThrowsError(
                try DeviceProjection(
                    .init(
                        data: data, catalog: "", details: "", schema: 1, tools: tools,
                        features: [.conversation, .traffic])))
        }
        XCTAssertThrowsError(
            try DeviceProjection(
                .init(data: data, catalog: "", details: "", schema: 2, features: [.conversation])))
    }

    func testOnlyArgumentFreeNavigationIsGroupedAndPlanEffectsRemainExplicit() throws {
        let turn = try AgentConversation(message: "Show me the earlier one.")
        let open = AgentCapability(
            "openItem", "Open item", arguments: .target,
            effect: .navigate, referenceKind: .request)
        let settings = AgentCapability("preferences", "Open preferences", effect: .navigate)
        let reader = AgentCapability("summary", "Read settings", effect: .inspect)
        let remove = AgentCapability(
            "remove", "Review removal", arguments: .target,
            referenceKind: .collection, confirmationPurpose: "remove collection")
        let edit = AgentCapability(
            "requestOption", "Change a request option", arguments: .targetAndValue,
            referenceKind: .request)
        let menu = try DeviceProjection(
            .init(
                data: try turn.input(), catalog: "", details: "", schema: 1,
                tools: [open, settings, reader, remove, edit],
                features: Set(ModelProfile.Feature.allCases),
                activeItem: .collection))
        XCTAssertEqual(menu.panels, [settings])
        let visible = Set(menu.menu.map(\.id))
        XCTAssertFalse(visible.contains(settings.id))
        for id in [open.id, reader.id, remove.id, edit.id, "openPanel"] {
            XCTAssertTrue(visible.contains(id))
        }
        XCTAssertEqual(visible.count, menu.menu.count)
        let properties = menu.refinements(of: .reviewRequestEdit)
        XCTAssertTrue(properties.contains(edit.id))
        XCTAssertFalse(properties.contains(remove.id))
        for operation in [DeviceProjection.Operation.answer, .clarify] {
            let readers = menu.refinements(of: operation)
            XCTAssertTrue(readers.contains(reader.id))
            for denied in [
                open.id, settings.id, remove.id, edit.id,
                DeviceProjection.Operation.reviewSend.rawValue,
                DeviceProjection.Operation.proposePlan.rawValue,
            ] {
                XCTAssertFalse(readers.contains(denied))
            }
        }
        let steps: [DeviceStep] = [
            .explain(.previous), .run(.current),
            .load(target: .current, count: 3, concurrency: 1),
            .application(tool: remove.id, target: "$previous", value: ""),
        ]
        XCTAssertEqual(
            DevicePlan(steps: steps).confirmationPurposes(in: menu.tools),
            ["send an API request", "perform a load test", "remove collection"])
    }

    func testExplanationCanOnlyResolveToEvidenceWhenAvailableAndGranted() throws {
        let turn = try AgentConversation(message: "What went wrong?")
        for granted in [true, false] {
            for receipts in [true, false] {
                let input = ModelInput(
                    data: try turn.input(), catalog: "", details: "", schema: 1,
                    features: granted
                        ? [.conversation, .evidence, .traffic] : [.conversation, .traffic],
                    hasEvidence: receipts)
                let menu = try DeviceProjection(input)
                for choice in [DeviceProjection.Operation.explainAPI, .previousResults] {
                    XCTAssertEqual(
                        menu.refinements(of: choice),
                        granted && receipts
                            ? [choice.rawValue, DeviceProjection.Operation.showReceipts.rawValue]
                            : [])
                }
            }
        }
    }

    func testOutcomeFollowUpWithoutAReceiptCanOnlyCheckForResultsOrExplain() throws {
        let turn = try AgentConversation(message: "How did that go?")
        let menu = try DeviceProjection(
            .init(
                data: try turn.input(), catalog: "", details: "", schema: 1,
                features: [.conversation, .evidence, .traffic], hasPrevious: true,
                previousItem: .request))
        for operation in [DeviceProjection.Operation.explainAPI, .previousResults] {
            XCTAssertEqual(menu.refinements(of: operation), ["explainAPI", "previousResults"])
        }
    }

    func testObservationDisallowsMutationAndOnlyOffersDistinctReads() throws {
        let turn = try AgentConversation(message: "Which environments and request groups exist?")
        let environments = AgentCapability(
            "listEnvironments", "List environments.", effect: .inspect)
        let groups = AgentCapability("listCollections", "List groups.", effect: .inspect)
        let change = AgentCapability("createCollection", "Create a collection.", arguments: .value)
        func menu(_ results: [ToolObservation]) throws -> DeviceProjection {
            try DeviceProjection(
                .init(
                    data: try turn.input(), catalog: "",
                    details: results.map(\.summary).joined(separator: "\n"), schema: 1,
                    tools: [environments, groups, change],
                    features: Set(ModelProfile.Feature.allCases),
                    observations: results, canWithdraw: true, canResume: true, hasEvidence: true))
        }
        let start = try menu([])
        XCTAssertTrue(start.menu.map(\.title).contains(change.detail))
        XCTAssertFalse(start.menu.contains { $0.id == "unlisted" })
        XCTAssertTrue(start.choices.contains(DeviceProjection.Operation.withdrawReview.rawValue))
        XCTAssertTrue(start.choices.contains(DeviceProjection.Operation.supplyServer.rawValue))
        XCTAssertTrue(start.choices.contains(DeviceProjection.Operation.showReceipts.rawValue))
        let report = ToolObservation(tool: environments.id, count: 2)
        let after = try menu([report])
        XCTAssertEqual(after.choices, ["finish", groups.id])
        XCTAssertTrue(after.intentPrompt.contains(report.summary))
        XCTAssertEqual(after.menu.map(\.id), ["finish", groups.id])
        XCTAssertTrue(after.panels.isEmpty)
        XCTAssertFalse(after.menu.map(\.title).contains(change.detail))
        XCTAssertThrowsError(try after.application(change, target: "", value: "extra"))
        XCTAssertThrowsError(try after.application(environments, target: "", value: ""))
        XCTAssertEqual(try menu([report, .init(tool: groups.id, count: 1)]).choices, ["finish"])
        XCTAssertEqual(
            try menu([.init(tool: environments.id, needsClarification: true)]).choices, ["finish"])
        XCTAssertEqual(try decode(.finish, in: turn), .observed)
    }

    func testCollectionRemovalIsOnlyAHostProposalWithAnExplicitReference() throws {
        let review = AgentCapability(
            "reviewDeleteCollection", "Review impact.", arguments: .target,
            referenceKind: .collection, confirmationPurpose: "remove a collection")
        let turn = try AgentConversation(message: "Review removal of Ridge", capabilities: [review])
        func menu(_ active: AgentWorkspaceContext.Kind?, _ earlier: Bool = false) throws
            -> DeviceProjection
        {
            try DeviceProjection(
                .init(
                    data: try turn.input(), catalog: "", details: "", schema: 1, tools: [review],
                    features: [.conversation, .edit], activeItem: active, hasPrevious: earlier,
                    previousItem: earlier ? .collection : nil))
        }
        let none = try menu(nil)
        XCTAssertFalse(none.choices.contains(DeviceProjection.Operation.withdrawReview.rawValue))
        XCTAssertFalse(none.choices.contains(DeviceProjection.Operation.reviewSend.rawValue))
        XCTAssertTrue(none.menu.map(\.title).contains(review.detail))
        func roles(_ projection: DeviceProjection) -> [DeviceScope] {
            DeviceScope.options(for: projection.input, kind: review.referenceKind, workspace: false)
        }
        XCTAssertEqual(roles(none), [.named, .unspecified])
        XCTAssertEqual(try roles(menu(.request)), [.named, .unspecified])
        XCTAssertTrue(try roles(menu(.collection)).contains(.current))
        XCTAssertTrue(try roles(menu(nil, true)).contains(.previous))
        XCTAssertTrue(try menu(nil, true).intentPrompt.contains(review.id))
        XCTAssertFalse(none.intentPrompt.contains(review.id))
        let wrong = ModelInput(
            data: try turn.input(), catalog: "", details: "", schema: 1, tools: [review],
            hasPrevious: true, previousItem: .request)
        let mismatch = try DeviceProjection(wrong)
        XCTAssertFalse(roles(mismatch).contains(.previous))
        XCTAssertThrowsError(try mismatch.application(review, target: "$previous", value: ""))
        XCTAssertThrowsError(try none.application(review, target: "$current", value: ""))
        XCTAssertThrowsError(try none.application(review, target: "$previous", value: ""))
        XCTAssertThrowsError(
            try decode(none.application(review, target: "Invented", value: ""), in: turn))
        let named = DeviceTitle(name: "Ridge")
        let target = try DeviceTitle(named.generatedContent).name
        guard
            case .application(let call) = try decode(
                none.application(review, target: target, value: ""), in: turn)
        else { return XCTFail("Expected host review") }
        XCTAssertEqual(call.tool, review.id)
        XCTAssertEqual(call.target, "Ridge")
    }

    func testTypedSubjectsPreserveScopeWithoutInventingTitles() throws {
        let turn = try AgentConversation(message: "Run Invoice in Sales")
        let input = ModelInput(
            data: try turn.input(), catalog: "", details: "", schema: 1, activeItem: .collection,
            hasPrevious: true)
        let available = DeviceScope.options(for: input, kind: nil, workspace: true)
        XCTAssertTrue(available.contains(.current))
        XCTAssertTrue(available.contains(.previous))
        XCTAssertTrue(available.contains(.allCollections))
        XCTAssertFalse(available.contains(.attachment))
        XCTAssertFalse(available.contains(.address))
        let named = DeviceReference(title: "Invoice", subject: "request", parent: "Sales")
        let target = try DeviceReference(named.generatedContent).target()
        guard case .workspace(let action) = try decode(.single(.run(target)), in: turn) else {
            return XCTFail("Expected a run proposal")
        }
        XCTAssertEqual(action.name, "Invoice")
        XCTAssertEqual(action.collection, "Sales")
        XCTAssertEqual(action.source, .request)
        XCTAssertThrowsError(
            try DeviceReference(title: "Invoice", subject: "collection", parent: "Sales").target())
        XCTAssertThrowsError(
            try DeviceReference(title: "", subject: "request", parent: nil).target())
    }

    func testOnlyIncompleteToolChoicesCanDropTheRestatement() {
        for failure in [
            ProposalFailure.refused, .disabled, .disclosure, .timeout, .busy, .rateLimited,
            .response,
        ] {
            XCTAssertFalse(DeviceGeneration.incompleteChoice(failure))
        }
        XCTAssertFalse(DeviceGeneration.incompleteChoice(CancellationError()))
        #if compiler(>=6.4)
            if #available(macOS 27.0, *) {
                XCTAssertTrue(
                    DeviceGeneration.incompleteChoice(
                        GeneratedContent.ParsingError(
                            rawContent: "{", debugDescription: "truncated")))
            }
        #endif
    }

    func testDraftSourceRefinementRequiresTwoDistinctAdvertisedChangeTools() throws {
        let turn = try AgentConversation(message: "I need a draft")
        func options(_ tools: [AgentCapability], _ selected: String) throws -> [AgentCapability] {
            try DeviceProjection(
                .init(
                    data: try turn.input(), catalog: "", details: "", schema: 1, tools: tools,
                    features: [.conversation, .edit])
            ).draftChoices(for: selected)
        }
        let blank = AgentCapability("add", "New request", draftSource: .blank)
        let copy = AgentCapability("clone", "Reuse settings", draftSource: .copy)
        let look = AgentCapability("check", "Read", effect: .inspect, draftSource: .copy)
        let special = AgentCapability(
            "handoff", "Delegate", confirmationPurpose: "open a review", draftSource: .blank)
        let tools = [blank, copy, look, special]
        XCTAssertEqual(try options(tools, copy.id), [blank, copy])
        XCTAssertEqual(try options(tools, blank.id), [blank, copy])
        XCTAssertEqual(try options([blank], blank.id), [blank])
        XCTAssertTrue(try options([blank], copy.id).isEmpty)
        XCTAssertTrue(try options(tools, look.id).isEmpty)
        XCTAssertTrue(try options(tools, special.id).isEmpty)
        XCTAssertTrue(
            try options([blank, copy, AgentCapability("third", "", draftSource: .copy)], copy.id)
                .isEmpty)
    }

    func testRunRevisionRequiresTrafficAndTheReviewedSubject() throws {
        let turn = try AgentConversation(message: "Can we change that to a single pass?")
        for allowed in [true, false] {
            for discussed in [true, false] {
                for matched in [true, false] {
                    let input = ModelInput(
                        data: try turn.input(), catalog: "", details: "", schema: 1,
                        features: allowed ? [.conversation, .traffic] : [.conversation],
                        hasPrevious: discussed, canReviseRun: matched)
                    let choices = try DeviceProjection(input).choices
                    XCTAssertEqual(
                        choices.contains(DeviceProjection.Operation.reviseRun.rawValue),
                        allowed && discussed && matched)
                }
            }
        }
    }

    func testTypedSubjectsOfferMentionedTitlesWithoutInventingRelationships() throws {
        let item = ModelInput.Mention(kind: .request, name: "Monthly total")
        let group = ModelInput.Mention(kind: .collection, name: "North")
        let other = ModelInput.Mention(kind: .collection, name: "East")
        let input = ModelInput(
            data: "", catalog: "", details: "", schema: 1, activeItem: .request, hasPrevious: true,
            previousItem: .request, mentions: [group, item, other])
        let all = DeviceSubject.options(for: input, kind: nil, workspace: true)
        XCTAssertEqual(all.filter { $0.mention == item }.map(\.parent), ["North", "East", ""])
        XCTAssertTrue(all.contains { $0.mention == group })
        XCTAssertTrue(all.contains { $0.role == .current })
        XCTAssertTrue(all.contains { $0.role == .previous })
        XCTAssertTrue(all.contains { $0.role == .unspecified })
        XCTAssertEqual(Set(all.map(\.label)).count, all.count)
        for choice in all where !choice.parent.isEmpty {
            XCTAssertFalse(choice.label.hasPrefix(item.label()))
        }
        let scoped = DeviceSubject.options(for: input, kind: .request, workspace: false)
        XCTAssertEqual(scoped.filter { $0.mention == item }.map(\.parent), ["North", "East", ""])
        XCTAssertFalse(scoped.contains { $0.mention?.kind == .collection })
        let unrelated = DeviceSubject.options(for: input, kind: nil, workspace: false)
        XCTAssertTrue(unrelated.allSatisfy { $0.mention == nil })
    }

    func testEarlierAnswerOrMockDoesNotBindFollowUpToUnrelatedActiveRequest() throws {
        var history = AgentConversation.History()
        let prior = try AgentConversation(message: "Where can I change it?")
        let panel = AgentCapability("openLocalMocks", "Open Local Mocks.", effect: .navigate)
        history.record(prior, reply: .answer("I can open the Local Mocks panel."))
        for discussedMock in [false, true] {
            let context = TaskContext(discussedMock: discussedMock)
            let turn = try AgentConversation(
                message: "can u open it then", history: history, current: RequestDraft(),
                capabilities: [panel], task: context)
            let data = try turn.input(includeHistory: !discussedMock)
            let projection = try DeviceProjection(
                .init(
                    data: data, catalog: "", details: "", schema: 1, tools: [panel],
                    features: Set(ModelProfile.Feature.allCases), activeItem: .request))
            XCTAssertTrue(projection.subjectOperations.isEmpty)
            XCTAssertTrue(projection.menu.contains { $0.id == "openPanel" })
            XCTAssertEqual(projection.discussedMock, discussedMock)
            if !discussedMock {
                XCTAssertTrue(projection.intentPrompt.contains("Local Mocks panel"))
            }
            guard case .offer(let action) = try decode(.offerPanel(tool: panel.id), in: turn)
            else { return XCTFail() }
            XCTAssertEqual(action, AgentToolCall(panel: panel))
        }
    }

    func testActiveRequestMenuKeepsConfigurationAndHelpDistinct() throws {
        let data = try AgentConversation(message: "Tell me about this setup.").input()
        let setting = AgentCapability(
            "duration", "Change duration", arguments: .targetAndValue, referenceKind: .request,
            valueFormat: .integer)
        func menu(previous: Bool = false, evidence: Bool = false, help: Bool = true) throws
            -> DeviceProjection
        {
            try DeviceProjection(
                .init(
                    data: data, catalog: "", details: "", schema: 1, tools: [setting],
                    topics: help ? ["request"] : [], features: Set(ModelProfile.Feature.allCases),
                    activeItem: .request, hasEvidence: evidence, hasPrevious: previous,
                    previousItem: previous ? .collection : nil))
        }
        let active = try menu()
        XCTAssertTrue(active.hasOnlyActiveRequest)
        XCTAssertEqual(active.subjectChanges, [setting])
        XCTAssertTrue(active.subjectOperations.contains(.explainAPI))
        XCTAssertTrue(active.subjectOperations.contains(.findHelp))
        XCTAssertFalse(try menu(help: false).subjectOperations.contains(.findHelp))
        XCTAssertFalse(try menu(previous: true).hasOnlyActiveRequest)
        XCTAssertFalse(try menu(evidence: true).hasOnlyActiveRequest)
        for message in ["Change its duration to 42.", "Repeat this twelve times."] {
            let numeric = try DeviceProjection(
                .init(
                    data: try AgentConversation(message: message).input(), catalog: "", details: "",
                    schema: 1, tools: [setting], features: Set(ModelProfile.Feature.allCases),
                    activeItem: .request))
            XCTAssertFalse(numeric.hasOnlyActiveRequest)
            XCTAssertTrue(numeric.choices.contains(setting.id))
            XCTAssertTrue(numeric.choices.contains(DeviceProjection.Operation.reviewSend.rawValue))
        }
        XCTAssertFalse(
            active.choices.contains(DeviceProjection.Operation.pickCollectionToRun.rawValue))
    }

    func testVolumeMenuReservesTitlesAndLeavesRoleSelectionToTheModel() throws {
        let target = DeviceTarget.request(name: "Bay 99", collection: "Zone eight")
        for text in [
            "Sample Bay 99 in Zone eight 31 times with two simultaneous calls.",
            "At most 2 at once. Zone eight / Bay 99, thirty-one calls overall.",
        ] {
            let options = DeviceVolume.alternatives(in: text, target: target)
            XCTAssertEqual(Set(options.map(\.label)).count, 2)
            XCTAssertTrue(options.contains { $0.count == 31 && $0.concurrency == 2 })
            let reversed = try XCTUnwrap(options.first { $0.count == 2 })
            XCTAssertEqual(reversed.concurrency, 31)
            let turn = try AgentConversation(message: text)
            XCTAssertThrowsError(try decode(.single(reversed.step(target)), in: turn)) {
                XCTAssertEqual($0 as? ProposalFailure, .limit)
            }
        }
        XCTAssertTrue(
            DeviceVolume.alternatives(in: "Send Bay 99 in Zone eight", target: target).isEmpty)
        XCTAssertTrue(DeviceVolume.alternatives(in: "Use 6, 12 or 24", target: .current).isEmpty)
        XCTAssertEqual(try DeviceTarget.current.requestArguments().0, "$current")
    }

    func testPickerAndQualifiedRequestMenusRespectPermissionsAndContext() throws {
        let item = ModelInput.Mention(kind: .request, name: "Refund")
        let parent = ModelInput.Mention(kind: .collection, name: "Accounting")
        let setting = AgentCapability(
            "timeout", "Change timeout", arguments: .targetAndValue, referenceKind: .request,
            valueFormat: .integer)
        func menu(_ mentions: [ModelInput.Mention], traffic: Bool = true, pending: Bool = false)
            throws -> DeviceProjection
        {
            let turn = try AgentConversation(message: "Could I choose one to try?")
            return try DeviceProjection(
                .init(
                    data: turn.input(), catalog: "", details: "", schema: 1, tools: [setting],
                    features: traffic ? [.edit, .evidence, .traffic] : [.edit, .evidence],
                    canWithdraw: pending, mentions: mentions))
        }
        let pickers: [DeviceProjection.Operation] = [.pickRequestToRun, .pickCollectionToRun]
        for picker in pickers {
            XCTAssertTrue(try menu([]).choices.contains(picker.rawValue))
            XCTAssertFalse(try menu([], traffic: false).choices.contains(picker.rawValue))
            XCTAssertFalse(try menu([], pending: true).choices.contains(picker.rawValue))
            XCTAssertFalse(try menu([item, parent]).choices.contains(picker.rawValue))
            XCTAssertFalse(try menu([]).refinements(of: .answer).contains(picker.rawValue))
        }
        for mentions in [[item, parent], [parent, item]] {
            let projection = try menu(mentions)
            XCTAssertEqual(projection.subjectChanges, [setting])
            XCTAssertTrue(projection.subjectOperations.contains(.explainAPI))
            XCTAssertTrue(projection.subjectOperations.contains(.reviewSend))
            XCTAssertFalse(
                try menu(mentions, traffic: false).subjectOperations.contains(.reviewSend))
        }
    }

    func testCollectionScopeRequiresExplicitWorkspaceChoice() throws {
        let turn = try AgentConversation(message: "Run the whole group.")
        let input = ModelInput(
            data: try turn.input(), catalog: "", details: "", schema: 1, activeItem: .collection)
        let options = DeviceSubject.options(for: input, kind: nil, workspace: true)
        XCTAssertEqual(try DeviceGroupScope.current.confirmed(in: options).role, .current)
        XCTAssertEqual(try DeviceGroupScope.workspace.confirmed(in: options).role, .allCollections)
        XCTAssertThrowsError(try DeviceGroupScope.other.confirmed(in: options))
        XCTAssertThrowsError(try DeviceGroupScope.workspace.confirmed(in: [.init(.current)]))
        XCTAssertThrowsError(try DeviceGroupScope.current.confirmed(in: [.init(.allCollections)]))
    }

    func testExecutionVolumeRequiresIntentAndPreservesEveryControl() throws {
        let turn = try AgentConversation(message: "Repeat it")
        func proposed(
            _ count: Int, _ concurrency: Int, requested: Bool = true, loadTest: Bool = true
        ) throws
            -> AgentIntent?
        {
            let args = DeviceVolume(
                mode: requested ? (loadTest ? "stress test" : "run") : "decline", count: count,
                concurrency: concurrency)
            let step = try DeviceVolume(args.generatedContent).step(.previous)
            guard case .workspace(let action) = try decode(.single(step), in: turn) else {
                return nil
            }
            return action.intent
        }
        XCTAssertEqual(try proposed(1, 1, loadTest: false), .init(kind: .run))
        XCTAssertEqual(try proposed(1, 1), .init(kind: .load, count: 1, concurrency: 1))
        XCTAssertEqual(
            try proposed(3, 1, loadTest: false), .init(kind: .load, count: 3, concurrency: 1))
        XCTAssertEqual(try proposed(7, 1), .init(kind: .load, count: 7, concurrency: 1))
        XCTAssertEqual(try proposed(21, 4), .init(kind: .load, count: 21, concurrency: 4))
        XCTAssertThrowsError(try proposed(1, 1, requested: false))
        XCTAssertThrowsError(try proposed(0, 0))
        XCTAssertThrowsError(try proposed(1, 4))
    }
}
