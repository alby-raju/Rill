import Foundation
import RillIntelligence
import Synchronization
import XCTest

@testable import RillCore
@testable import RillProviders

/// Intercept the session itself, without a listener, real API key, environment or server.
/// Each test receives a separate synthetic identifier and its own ordered script.
private final class ProviderFixture: URLProtocol, @unchecked Sendable {
    enum Reply: Sendable {
        case data(Data, status: Int = 200, mime: String = "application/json")
        case failure(URLError.Code)
        case stall
    }

    struct Trace: Sendable {
        var replies: [Reply]
        var requests: [URLRequest] = []
        var stopped = false
    }

    private static let scripts = Mutex<[String: Trace]>([:])
    static func prepare(_ replies: [Reply]) -> String {
        let id = UUID().uuidString
        scripts.withLock { $0[id] = Trace(replies: replies) }
        return id
    }

    static func trace(_ id: String) -> Trace { scripts.withLock { $0[id]! } }

    private var id: String {
        request.value(forHTTPHeaderField: "x-goog-api-key")
            ?? request.value(forHTTPHeaderField: "Authorization")?.components(separatedBy: " ").last
            ?? ""
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var captured = request
        if captured.httpBody == nil, let stream = captured.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 32768)
            let count = stream.read(&bytes, maxLength: bytes.count)
            captured.httpBody = Data(bytes.prefix(max(count, 0)))
        }
        let reply: Reply = Self.scripts.withLock {
            $0[id]?.requests.append(captured)
            guard $0[id]?.replies.isEmpty == false else { return .failure(.badServerResponse) }
            return $0[id]!.replies.removeFirst()
        }
        switch reply {
        case .stall: break
        case .failure(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .data(let data, let status, let mime):
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status,
                httpVersion: "HTTP/1.1", headerFields: ["Content-Type": mime])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() { Self.scripts.withLock { $0[id]?.stopped = true } }
}

final class HostedModelTests: XCTestCase, @unchecked Sendable {
    private let input = ModelInput(
        data: "question", catalog: "capabilities", details: "reference", schema: 1)
    private let transport = ProviderTransport(interceptor: ProviderFixture.self)
    private typealias API = HostedClient.API
    private typealias Reply = ProviderFixture.Reply

    private func model(_ api: API, key: String) -> any TaskProvider {
        switch api {
        case .openAI: OpenAIModel(key: key, transport: transport)
        case .gemini: GeminiModel(key: key, transport: transport)
        }
    }

    private func envelope(_ api: API, text: String, status: String = "completed") throws -> Data {
        let message: [String: Any]
        switch api {
        case .openAI:
            message = [
                "object": "response", "model": OpenAIModel.modelID + "-2026-03-17",
                "status": status, "error": NSNull(), "incomplete_details": NSNull(),
                "output": [
                    [
                        "type": "message", "role": "assistant", "status": "completed",
                        "content": [["type": "output_text", "text": text]],
                    ]
                ],
            ]
        case .gemini:
            message = [
                "object": "interaction", "model": GeminiModel.modelID, "status": status,
                "steps": [["type": "model_output", "content": [["type": "text", "text": text]]]],
            ]
        }
        return try JSONSerialization.data(withJSONObject: message)
    }

    private func payload(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(
            JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    // Compare JSON structurally because encoders may change the order of object fields.
    private func projection(_ text: String) throws -> (prefix: String, data: JSONValue) {
        let boundary = try XCTUnwrap(text.range(of: "Conversation data: "))
        return (
            String(text[..<boundary.lowerBound]),
            try JSONValueParser(Data(text[boundary.upperBound...].utf8)).parse()
        )
    }

    func testOfferFollowUpUsesOnlyToolIdentityAndRestoresGroundedArgumentsLocally() async throws {
        let create = AgentCapability("createMockProject", "Create a local mock.", arguments: .value)
        let open = AgentCapability("openLocalMocks", "Open Local Mocks.", effect: .navigate)
        let tools = [create, open]
        for api in [API.openAI, .gemini] {
            for (tool, value, followUp) in [
                (create, "Quiet Warehouse", "yes please"),
                (open, "", "can u open it then"),
            ] {
                let first = try AgentConversation(
                    message: "A local mock called Quiet Warehouse", capabilities: tools)
                let wire =
                    #"{"action":"offer","tool":"\#(tool.id)","target":"","value":"\#(value)"}"#
                let replies = [wire, #"{"action":"acceptOffer"}"#]
                let key = try ProviderFixture.prepare(
                    replies.map { .data(try envelope(api, text: $0)) })
                let provider = model(api, key: key)
                let selection = try ProviderSelection(
                    provider: provider, locale: "en", enabled: provider.profile.features)
                let agent = TaskAgent()
                let proposal = try await agent.respond(
                    to: first, using: selection,
                    grant: .init(turn: first.id, provider: provider.profile.id))
                guard case .offer(let offered) = proposal else { return XCTFail() }
                var history = AgentConversation.History()
                history.record(first, reply: proposal)
                let next = try AgentConversation(
                    message: followUp, history: history, capabilities: tools)
                let accepted = try await agent.respond(
                    to: next, using: selection,
                    grant: .init(turn: next.id, provider: provider.profile.id),
                    offer: offered)
                XCTAssertEqual(accepted, .application(offered))
                XCTAssertEqual(offered.value, value)
                let requests = ProviderFixture.trace(key).requests
                XCTAssertEqual(requests.count, 2)
                let body = try payload(XCTUnwrap(requests.last))
                let input = try XCTUnwrap(body["input"] as? String)
                let data = try projection(input).data
                XCTAssertEqual(data["offeredTool"]?.string, tool.id)
                XCTAssertEqual(data["user"]?.string, followUp)
                XCTAssertTrue(data["recent"]?.array?.isEmpty == true)
                XCTAssertFalse(input.contains("Quiet Warehouse"))
                XCTAssertFalse(input.contains(first.id.uuidString))
            }
        }
    }

    func testExternalAdaptersKeepTheGETDraftInReviewAfterYes() async throws {
        let tool = AgentCapability(
            "createRequest", "Create a draft.", arguments: .targetAndValue,
            referenceKind: .collection, draftSource: .blank)
        let enabled: Set<ModelProfile.Feature> = [.conversation, .edit, .evidence]
        let first = try AgentConversation(
            message: "Create a GET request called alby", current: RequestDraft(),
            capabilities: [tool])
        let wire =
            #"{"action":"application","tool":"createRequest","target":"","value":"Alby","method":"GET"}"#
        let proposal = try first.interpret(wire)
        guard case .application(let draft) = proposal else { return XCTFail() }
        XCTAssertEqual(draft.value, "alby")
        XCTAssertEqual(draft.draftMethod, .GET)
        let start = try await externalTurn(
            first, replies: [wire], expected: proposal, enabled: enabled)
        XCTAssertNil(start.first?.data["reviewPending"])

        var history = AgentConversation.History()
        history.record(first, reply: proposal)
        let yes = try AgentConversation(
            message: "yes", history: history, capabilities: [tool],
            task: .init(review: .application(tool, nil)))
        let next = try await externalTurn(
            yes, replies: [#"{"action":"reviewPending"}"#], expected: .reviewPending,
            enabled: enabled)
        let data = try XCTUnwrap(next.first).data
        XCTAssertEqual(data["reviewPending"], .bool(true))
        let context = try XCTUnwrap(data["context"]?.string)
        XCTAssertTrue(context.contains("Unapproved review: createRequest"))
        XCTAssertFalse(context.contains("alby"))
    }

    func testKeysAreExplicitAndCannotReplaceTheFixedHTTPSDestination() throws {
        for key in [
            "", "a\nb", "bad\rvalue", "two tokens", "é", String(repeating: "x", count: 4097),
        ] {
            XCTAssertFalse(OpenAIModel.accepts(key: key))
            XCTAssertFalse(GeminiModel.accepts(key: key))
        }
        for model in [
            "", "../other", "a\nb", "https://other.invalid", "a?q=1", "model#1",
            String(repeating: "x", count: 129),
        ] {
            XCTAssertFalse(HostedClient.accepts(model: model))
        }
        for api in [API.openAI, .gemini] {
            let key = UUID().uuidString
            let configured = model(api, key: key)
            XCTAssertFalse(String(reflecting: configured).contains(key))
            XCTAssertEqual(configured.profile.features, Set(ModelProfile.Feature.allCases))
            XCTAssertTrue(configured.profile.locality == .external)
            XCTAssertTrue(configured.profile.supportsCancellation)
            let client = HostedClient(api, key: key, model: "model-v2.1")
            let request = try client.request(input)
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(
                request.url?.absoluteString,
                api == .openAI
                    ? "https://api.openai.com/v1/responses"
                    : "https://generativelanguage.googleapis.com/v1beta/interactions")
            XCTAssertFalse(request.httpShouldHandleCookies)
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
            XCTAssertEqual(
                request.value(forHTTPHeaderField: "Authorization"),
                api == .openAI ? "Bearer " + key : nil)
            XCTAssertEqual(
                request.value(forHTTPHeaderField: "x-goog-api-key"), api == .gemini ? key : nil)
            let body = try payload(request)
            XCTAssertEqual(body["model"] as? String, "model-v2.1")
            XCTAssertEqual(body["input"] as? String, input.prompt)
            XCTAssertEqual(body["store"] as? Bool, false)
            XCTAssertEqual(
                body[api == .openAI ? "instructions" : "system_instruction"] as? String,
                AgentPlanner.instructions)
            XCTAssertFalse(
                String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self).contains(key))
            XCTAssertNil(body["tools"])
            XCTAssertThrowsError(
                try client.request(.init(data: "text", catalog: "", details: "", schema: 2)))
            XCTAssertThrowsError(
                try client.request(
                    .init(
                        data: String(repeating: "x", count: 16385), catalog: "", details: "",
                        schema: 1)))
            XCTAssertThrowsError(try HostedClient(api, key: "", model: "model").request(input))
            XCTAssertThrowsError(try HostedClient(api, key: key, model: "../other").request(input))
        }
    }

    func testBothAdaptersHandleDisclosureFollowUpContextAndScopedReads() async throws {
        for api in [API.openAI, .gemini] {
            let read = #"{"action":"details","section":"actions","page":0}"#
            let action = #"{"action":"application","tool":"showGuide","target":"","value":""}"#
            let answer = #"{"action":"answer","message":"Open Help."}"#
            let key = ProviderFixture.prepare([
                .data(try envelope(api, text: read)), .data(try envelope(api, text: action)),
                .data(try envelope(api, text: answer)),
            ])
            let adapter = model(api, key: key)
            let selected = try ProviderSelection(
                provider: adapter, locale: "en", enabled: [.conversation, .evidence, .navigation])
            let agent = TaskAgent()
            var draft = RequestDraft()
            draft.name = "PRIVATE_TITLE"
            draft.url = "https://private.invalid/PRIVATE_URL"
            draft.credential = "PRIVATE_VALUE"
            draft.body = "PRIVATE_BODY"
            var history = AgentConversation.History()
            history.record(
                try .init(message: "Earlier turn"), reply: .answer("Permissioned history"))
            let turn = try AgentConversation(
                message: "Show the guide", history: history, current: draft,
                capabilities: [
                    .init("showGuide", "Display Help", effect: .navigate),
                    .init("hiddenEdit", "PRIVATE_CHANGE", effect: .change),
                ])
            do {
                _ = try await agent.respond(to: turn, using: selected)
                XCTFail("Sent without consent")
            } catch { XCTAssertEqual(error as? ProposalFailure, .disclosure) }
            XCTAssertTrue(ProviderFixture.trace(key).requests.isEmpty)
            let grant = DisclosureGrant(turn: turn.id, provider: adapter.profile.id)
            let proposal = try await agent.respond(to: turn, using: selected, grant: grant)
            guard case .application(let call) = proposal else { return XCTFail("Missing proposal") }
            XCTAssertEqual(call.tool, "showGuide")
            do {
                _ = try await agent.respond(to: turn, using: selected, grant: grant)
                XCTFail("Reused consent")
            } catch { XCTAssertEqual(error as? ProposalFailure, .disclosure) }
            let next = try AgentConversation(
                message: "How does that work?", history: history, current: draft)
            let reply = try await agent.respond(
                to: next, using: selected,
                grant: DisclosureGrant(
                    turn: next.id, provider: adapter.profile.id, includeHistory: true))
            XCTAssertEqual(reply, .answer("Open Help."))
            let trace = ProviderFixture.trace(key)
            XCTAssertEqual(trace.requests.count, 3)
            let expected = api == .openAI ? OpenAIModel.modelID : GeminiModel.modelID
            for request in trace.requests {
                XCTAssertEqual(try payload(request)["model"] as? String, expected)
            }
            let prompts = try trace.requests.map { try XCTUnwrap(payload($0)["input"] as? String) }
            XCTAssertTrue(prompts[0].contains("showGuide [navigate none] Display Help"))
            XCTAssertTrue(prompts[1].contains("showGuide: Display Help"))
            XCTAssertFalse(prompts[1].contains("Permissioned history"))
            XCTAssertTrue(prompts[2].contains("Permissioned history"))
            for prompt in prompts {
                XCTAssertFalse(prompt.contains("PRIVATE"))
                XCTAssertFalse(prompt.contains("private.invalid"))
                XCTAssertFalse(prompt.contains(key))
            }
        }
    }

    func testExternalAdaptersReviseAndWithdrawRunAcrossTabSwitchWithoutHistory() async throws {
        let messages = [
            "Run this request six times, two at once.",
            "Actually make it eight total, same parallelism.",
            "Hold off and discard that run.",
            "Cancel it again.",
        ]
        let replies = [
            #"{"action":"workspace","operation":"load","source":"current","name":"","collection":"","count":6,"concurrency":2}"#,
            #"{"action":"workspace","operation":"load","source":"previous","name":"","collection":"","count":8,"concurrency":2}"#,
            #"{"action":"withdraw"}"#, #"{"action":"withdraw"}"#,
        ]
        let bob = try scriptedBob(replies)
        let hosted = try [API.openAI, .gemini].map { api in
            let script = try replies.map { Reply.data(try envelope(api, text: $0)) }
            return (api: api, key: ProviderFixture.prepare(script))
        }
        let providers: [any TaskProvider] = [bob.model] + hosted.map { model($0.api, key: $0.key) }
        var original = RequestDraft()
        original.name = "PRIVATE_NAME"
        original.url = "https://private.invalid/"
        original.credential = "PRIVATE_KEY"
        let other = RequestDraft()
        let subject = TaskContext.Subject.saved(.request(original.id))
        var history = AgentConversation.History()
        history.record(try .init(message: "PRIVATE_HISTORY"), reply: .answer("PRIVATE_REPLY"))
        let agent = TaskAgent()
        var pending: AgentIntent?
        for (index, message) in messages.enumerated() {
            let active = index == 0 ? original : other
            let context = TaskContext(
                focus: .request(active.id), discussed: index == 0 ? nil : subject,
                review: pending.map { .traffic(subject, $0) })
            let turn = try AgentConversation(
                message: message, history: history, current: active,
                previousRequest: index == 0 ? nil : original,
                previousTarget: index == 0 ? nil : .request, task: context)
            var responses = [AgentReply]()
            for provider in providers {
                let selection = try ProviderSelection(
                    provider: provider, locale: "en", enabled: [.conversation, .evidence, .traffic])
                let grant = DisclosureGrant(
                    turn: turn.id, provider: provider.profile.id, includeHistory: false)
                do {
                    let reply = try await agent.respond(to: turn, using: selection, grant: grant)
                    responses.append(reply)
                } catch ProposalFailure.response where index == 3 {
                    // A provider cannot withdraw an already withdrawn review.
                }
            }

            let stdin = try String(
                contentsOf: bob.home.appendingPathComponent("\(index).reply.stdin"), encoding: .utf8
            )
            let sent = try projection(stdin)
            XCTAssertTrue(sent.prefix.hasPrefix(AgentPlanner.instructions))
            XCTAssertEqual(sent.data["user"]?.string, message)
            XCTAssertEqual(sent.data["recent"]?.array, [])
            let facts = try XCTUnwrap(sent.data["context"]?.string)
            XCTAssertEqual(facts.contains("Unapproved review:"), pending != nil)
            if let pending {
                XCTAssertTrue(facts.contains("different from active tab"))
                XCTAssertTrue(facts.contains("request (discussed)"))
                XCTAssertTrue(facts.contains("\(pending.count) per request, concurrency 2"))
            }
            for secret in [
                "PRIVATE", "private.invalid", original.id.uuidString, other.id.uuidString,
            ] {
                XCTAssertFalse(stdin.contains(secret))
            }
            for (api, key) in hosted {
                let requests = ProviderFixture.trace(key).requests
                XCTAssertEqual(requests.count, index + 1)
                let body = try payload(XCTUnwrap(requests.last))
                let field = api == .openAI ? "instructions" : "system_instruction"
                let rules = try XCTUnwrap(body[field] as? String)
                let prompt = try XCTUnwrap(body["input"] as? String)
                let remote = try projection(rules + "\n" + prompt)
                XCTAssertEqual(remote.prefix, sent.prefix)
                XCTAssertEqual(remote.data, sent.data)
            }

            if index == 3 {
                XCTAssertTrue(responses.isEmpty)
                continue
            }
            let proposal = try XCTUnwrap(responses.first)
            XCTAssertEqual(responses, Array(repeating: proposal, count: providers.count))
            history.record(turn, reply: proposal)
            if index == 2 {
                XCTAssertEqual(proposal, .withdraw)
                pending = nil
            } else {
                guard case .workspace(let action) = proposal else { return XCTFail("Missing run") }
                XCTAssertEqual(action.source, index == 0 ? .current : .previous)
                pending = try XCTUnwrap(action.intent)
                XCTAssertEqual(
                    pending, AgentIntent(kind: .load, count: index == 0 ? 6 : 8, concurrency: 2))
            }
        }
    }

    // Compare each actual POST and Bob stdin, including any follow-up after a local read.
    // A nil expectation requires every adapter's proposal to fail response validation.
    private func externalTurn(
        _ turn: AgentConversation, replies: [String], expected: AgentReply?,
        enabled: Set<ModelProfile.Feature> = [.conversation, .evidence, .traffic],
        read: ToolReader? = nil
    ) async throws -> [(prefix: String, data: JSONValue)] {
        let bob = try scriptedBob(replies)
        let hosted = try [API.openAI, .gemini].map { api in
            let script = try replies.map { Reply.data(try envelope(api, text: $0)) }
            return (api: api, key: ProviderFixture.prepare(script))
        }
        let providers: [any TaskProvider] = [bob.model] + hosted.map { model($0.api, key: $0.key) }
        for provider in providers {
            let selection = try ProviderSelection(
                provider: provider, locale: "en", enabled: enabled)
            let grant = DisclosureGrant(
                turn: turn.id, provider: provider.profile.id, includeHistory: true)
            do {
                let reply = try await TaskAgent().respond(
                    to: turn, using: selection, grant: grant, read: read)
                XCTAssertEqual(reply, expected, provider.profile.id)
            } catch ProposalFailure.response where expected == nil {
                continue
            }
        }
        return try replies.indices.map { index in
            let stdin = try String(
                contentsOf: bob.home.appendingPathComponent("\(index).reply.stdin"), encoding: .utf8
            )
            let sent = try projection(stdin)
            XCTAssertEqual(sent.data["user"]?.string, turn.instruction)
            XCTAssertFalse(stdin.contains("PRIVATE"))
            XCTAssertFalse(stdin.contains("private.invalid"))
            for (api, key) in hosted {
                let requests = ProviderFixture.trace(key).requests
                XCTAssertEqual(requests.count, replies.count)
                let body = try payload(XCTUnwrap(requests.dropFirst(index).first))
                let field = api == .openAI ? "instructions" : "system_instruction"
                let rules = try XCTUnwrap(body[field] as? String)
                let prompt = try XCTUnwrap(body["input"] as? String)
                let remote = try projection(rules + "\n" + prompt)
                XCTAssertEqual(remote.prefix, sent.prefix)
                XCTAssertEqual(remote.data, sent.data)
            }
            return sent
        }
    }

    private let requestTools: [AgentCapability] = [
        .init(
            "setExpectedStatus", "Set the expected HTTP status.", arguments: .targetAndValue,
            referenceKind: .request, valueFormat: .integer),
        .init(
            "duplicateRequest", "Copy a saved request.", arguments: .target,
            referenceKind: .request, draftSource: .copy),
    ]

    func testExternalAdaptersRejectMismatchedRunVolumesAndStatusEditsAsSends() async throws {
        let active = RequestDraft()
        let volume = try AgentConversation(
            message: "Use four workers for 27 calls to this request in total.", current: active)
        let correct =
            #"{"action":"workspace","operation":"load","source":"current","name":"","collection":"","count":27,"concurrency":4}"#
        let wrong =
            #"{"action":"workspace","operation":"load","source":"current","name":"","collection":"","count":4,"concurrency":4}"#
        let proposal = try volume.interpret(correct)
        _ = try await externalTurn(volume, replies: [correct], expected: proposal)
        _ = try await externalTurn(volume, replies: [wrong], expected: nil)

        let edit = try AgentConversation(
            message: "This request should expect status 307.", current: active,
            capabilities: requestTools)
        let send =
            #"{"action":"workspace","operation":"run","source":"current","name":"","collection":""}"#
        let status =
            #"{"action":"application","tool":"setExpectedStatus","target":"$current","value":"307"}"#
        let enabled: Set<ModelProfile.Feature> = [.conversation, .evidence, .traffic, .edit]
        _ = try await externalTurn(edit, replies: [send], expected: nil, enabled: enabled)
        _ = try await externalTurn(
            edit, replies: [status], expected: edit.interpret(status), enabled: enabled)
    }

    func testExternalAdaptersCannotReplaceOneNamedMemberWithItsGroup() async throws {
        let group = RequestCollection(name: "Warehouse")
        var item = RequestDraft(collectionID: group.id)
        item.name = "Bin lookup"
        var workspace = Workspace()
        workspace.collections = [group]
        workspace.requests = [item, RequestDraft(collectionID: group.id)]
        let show = AgentCapability(
            "members", "Read the collection", arguments: .target, effect: .inspect,
            referenceKind: .collection)
        let read = try AgentConversation(
            message: "Describe the Bin lookup request in Warehouse.", workspace: workspace,
            capabilities: [show])
        let list =
            #"{"action":"application","tool":"members","target":"Warehouse","value":""}"#
        _ = try await externalTurn(read, replies: [list], expected: .clarifySubject) { _ in
            XCTFail("The wrong inspection could set the next turn's target")
            throw ProposalFailure.response
        }
        let send = try AgentConversation(
            message: "Send the Warehouse copy of Bin lookup.", workspace: workspace)
        let all =
            #"{"action":"workspace","operation":"run","source":"collection","name":"Warehouse","collection":""}"#
        let one =
            #"{"action":"workspace","operation":"run","source":"request","name":"Bin lookup","collection":"Warehouse"}"#
        _ = try await externalTurn(send, replies: [all], expected: .clarifySubject)
        _ = try await externalTurn(send, replies: [one], expected: send.interpret(one))
    }

    func testExternalAdaptersQualifyStatusChangesAndCopyUnfiledRequests() async throws {
        let group = RequestCollection(name: "Box office")
        var reserve = RequestDraft(collectionID: group.id)
        reserve.name = "Reserve seats"
        var active = RequestDraft()
        active.name = reserve.name
        active.url = "https://private.invalid/PRIVATE_TAB"
        var unfiled = RequestDraft()
        unfiled.name = "List matinees"
        var workspace = Workspace()
        workspace.collections = [group]
        workspace.requests = [active, reserve, unfiled]
        let status =
            #"{"action":"application","tool":"setExpectedStatus","target":"Reserve seats","collection":"Box office","value":"202"}"#
        let copy =
            #"{"action":"application","tool":"duplicateRequest","target":"List matinees","value":""}"#
        for (message, wire, target) in [
            ("In Box office, have Reserve seats expect HTTP 202.", status, reserve),
            ("Make a copy of List matinees.", copy, unfiled),
        ] {
            let turn = try AgentConversation(
                message: message, current: active, workspace: workspace, capabilities: requestTools,
                task: TaskContext(focus: .request(active.id)))
            let proposal = try turn.interpret(wire)
            guard case .application(let call) = proposal else { return XCTFail("Missing change") }
            XCTAssertEqual(call.target, target.name)
            XCTAssertNil(call.reference)
            XCTAssertEqual(call.collection, target.collectionID == nil ? "" : group.name)
            XCTAssertEqual(
                AgentWorkspaceContext.resolve(call, kind: .request, in: workspace),
                .unique(.request(target.id)))
            if wire == status {
                XCTAssertEqual(call.tool, "setExpectedStatus")
                XCTAssertEqual(call.value, "202")
                XCTAssertTrue(call.valueIsGrounded)
            } else {
                XCTAssertEqual(call.tool, "duplicateRequest")
                XCTAssertTrue(call.value.isEmpty)
            }
            let inputs = try await externalTurn(
                turn, replies: [wire], expected: proposal,
                enabled: [.conversation, .evidence, .edit])
            let input = try XCTUnwrap(inputs.first)
            for tool in requestTools { XCTAssertTrue(input.prefix.contains(tool.detail)) }
            let context = try XCTUnwrap(input.data["context"]?.string)
            for id in [active.id, reserve.id, group.id, unfiled.id] {
                XCTAssertFalse(context.contains(id.uuidString))
            }
        }
    }

    func testExternalAdaptersCorrectTheExplainedRequestAfterSwitchingTabs() async throws {
        var original = RequestDraft()
        original.name = "Schedule pickup"
        original.method = .POST
        original.url = "https://private.invalid/PRIVATE_PATH"
        original.body = "PRIVATE_BODY"
        var active = RequestDraft()
        active.name = "PRIVATE_TAB"
        active.method = .PUT
        var workspace = Workspace()
        workspace.requests = [original, active]
        let enabled: Set<ModelProfile.Feature> = [.conversation, .evidence, .edit]
        let explain = try AgentConversation(
            message: "Walk me through Schedule pickup.", current: original, workspace: workspace,
            capabilities: requestTools, task: TaskContext(focus: .request(original.id)))
        let read =
            #"{"action":"workspace","operation":"explain","source":"request","name":"Schedule pickup","collection":""}"#
        let answer = try explain.interpret(read)
        guard case .workspace(let action) = answer else { return XCTFail("Missing explanation") }
        XCTAssertEqual(action.operation, .explain)
        XCTAssertEqual(
            AgentWorkspaceContext.resolve(action, in: explain, workspace: workspace),
            .unique(.request(original.id)))
        _ = try await externalTurn(explain, replies: [read], expected: answer, enabled: enabled)
        var history = AgentConversation.History()
        history.record(explain, reply: answer)

        // PUT would be redundant on the newly active tab, but changes the discussed request.
        let discussed = TaskContext.Subject.saved(.request(original.id))
        let context = TaskContext(focus: .request(active.id), discussed: discussed)
        let correction = try AgentConversation(
            message: "Actually, switch that one to PUT.", history: history, current: active,
            workspace: workspace, previousRequest: original, previousTarget: .request,
            capabilities: requestTools, task: context)
        let edit =
            #"{"action":"workspace","operation":"edit","source":"previous","name":"","collection":"","edit":{"kind":"method","value":"PUT"}}"#
        let proposal = try correction.interpret(edit)
        guard case .workspace(let change) = proposal else { return XCTFail("Missing edit") }
        XCTAssertEqual(change.source, .previous)
        XCTAssertEqual(change.edit?.change, .method(.PUT))
        XCTAssertNil(change.intent)
        let inputs = try await externalTurn(
            correction, replies: [edit], expected: proposal, enabled: enabled)
        let data = try XCTUnwrap(inputs.first).data
        XCTAssertEqual(data["activeMethod"]?.string, active.method.rawValue)
        XCTAssertEqual(data["recent"]?.array?.last?["user"]?.string, explain.instruction)
        XCTAssertEqual(data["recent"]?.array?.last?["explainedConfiguration"], .bool(true))
        let facts = try XCTUnwrap(data["context"]?.string)
        XCTAssertTrue(facts.contains(original.method.rawValue))
        for role in [TaskContext.Reference.focus, .discussed] {
            let handle = try XCTUnwrap(context.references.first { $0.value == role }?.key)
            XCTAssertTrue(facts.contains(handle))
        }

        history.record(correction, reply: proposal)
        let status = try AgentConversation(
            message: "Sorry, I meant change its expected status to 204 instead.", history: history,
            current: active, workspace: workspace, previousRequest: original,
            previousTarget: .request,
            capabilities: requestTools,
            task: TaskContext(
                focus: .request(active.id), discussed: discussed,
                review: .edit(original.id, .method)))
        let previous =
            #"{"action":"application","tool":"setExpectedStatus","target":"$previous","value":"204"}"#
        let revised = try status.interpret(previous)
        guard case .application(let call) = revised else { return XCTFail("Missing status edit") }
        XCTAssertEqual(call.reference, .previous)
        XCTAssertEqual(call.collection, "")
        XCTAssertEqual(call.value, "204")
        XCTAssertTrue(call.valueIsGrounded)
        let accepted = try await externalTurn(
            status, replies: [previous], expected: revised, enabled: enabled)
        let recent = try XCTUnwrap(accepted.first?.data["recent"]?.array)
        XCTAssertEqual(
            recent.compactMap { $0["user"]?.string }, [explain.instruction, correction.instruction])

        // Prior messages provide context but cannot supply a literal title for a new action.
        let stale =
            #"{"action":"application","tool":"setExpectedStatus","target":"Schedule pickup","value":"204"}"#
        let rejected = try await externalTurn(
            status, replies: [stale], expected: nil, enabled: enabled)
        XCTAssertEqual(rejected.first?.data, accepted.first?.data)

        history.record(status, reply: revised)
        let test =
            #"{"action":"workspace","operation":"run","source":"previous","name":"","collection":""}"#
        let waiting = try AgentConversation(
            message: "Test that version", history: history, current: active,
            workspace: workspace, previousRequest: original, previousTarget: .request,
            capabilities: requestTools,
            task: .init(
                focus: .request(active.id), discussed: discussed,
                review: .application(requestTools[0], .request(original.id))))
        _ = try await externalTurn(
            waiting, replies: [test], expected: .reviewPending, enabled: enabled.union([.traffic]))
        history.recordAppliedTool(requestTools[0], for: status.id)
        original.expectedStatus = "204"
        workspace.requests[0] = original
        let ready = try AgentConversation(
            message: "Test that version", history: history, current: active,
            workspace: workspace, previousRequest: original, previousTarget: .request,
            capabilities: requestTools, task: context)
        let sent = try await externalTurn(
            ready, replies: [test], expected: ready.interpret(test),
            enabled: enabled.union([.traffic]))
        XCTAssertTrue(sent.first?.data["context"]?.string?.contains("Expected HTTP 204") == true)
    }

    func testExternalAdaptersSeparateTheCurrentMethodFromProposedChanges() async throws {
        var active = RequestDraft()
        active.name = "PRIVATE_TITLE"
        active.url = "https://private.invalid/PRIVATE_PATH"
        active.credential = "PRIVATE_KEY"
        let run =
            #"{"action":"workspace","operation":"run","source":"current","name":"","collection":""}"#
        let edit =
            #"{"action":"workspace","operation":"edit","source":"current","name":"","collection":"","edit":{"kind":"method","value":"PUT"}}"#
        for (method, message, wire) in [
            (HTTPMethod.GET, "Run this GET once.", run),
            (.PATCH, "Change the current request from PATCH to PUT.", edit),
        ] {
            active.method = method
            let turn = try AgentConversation(
                message: message, current: active, task: TaskContext(focus: .request(active.id)))
            let expected = try turn.interpret(wire)
            guard case .workspace(let action) = expected else { return XCTFail("Missing proposal") }
            XCTAssertEqual(action.source, .current)
            XCTAssertEqual(action.intent, wire == run ? AgentIntent(kind: .run) : nil)
            XCTAssertEqual(action.edit?.change, wire == edit ? .method(.PUT) : nil)
            let inputs = try await externalTurn(
                turn, replies: [wire], expected: expected,
                enabled: [.conversation, .evidence, .traffic, .edit])
            let data = try XCTUnwrap(inputs.first).data
            XCTAssertEqual(data["activeMethod"]?.string, method.rawValue)
            let changes = try XCTUnwrap(data["methodChanges"]?.array)
            XCTAssertEqual(
                try changes.map { try XCTUnwrap($0.string) }, wire == edit ? ["PUT"] : [])
        }

        let question = try AgentConversation(message: "What does PATCH mean?", current: active)
        let restricted = try await externalTurn(
            question, replies: [#"{"action":"answer","message":"Partial update."}"#],
            expected: .answer("Partial update."), enabled: [.conversation])
        let data = try XCTUnwrap(restricted.first).data
        XCTAssertNil(data["activeMethod"])
        XCTAssertNil(data["methodChanges"])
    }

    func testExternalAdaptersDistinguishLatestReviewFromMatchingActiveTabStatus() async throws {
        var active = RequestDraft()
        active.name = "PRIVATE_TITLE"
        active.url = "https://private.invalid/PRIVATE_PATH"
        active.credential = "PRIVATE_KEY"
        let exchange = Exchange(
            requestID: active.id, requestName: active.name, method: .GET, url: active.url,
            status: 200, duration: 0.1, headers: [], body: Data("PRIVATE_BODY".utf8), checks: [])
        let prior = try AgentConversation(message: "Run https://private.invalid/PRIVATE_OTHER")
        let run =
            #"{"action":"workspace","operation":"run","source":"address","name":"","collection":""}"#
        let receipt = AgentReceipt(
            passed: 1, failed: 0, cancelled: false, total: 1, duration: 0.1, p95: nil,
            statuses: [200: 1], issues: ["PRIVATE_DETAIL"], checkCount: 0, failedChecks: 0)
        var history = AgentConversation.History()
        history.record(prior, reply: try prior.interpret(run))
        history.record(receipt, for: prior.id)
        let revision = UUID()
        let latest = TaskReceipt(receipt, request: nil, revision: revision)
        let context = TaskContext(
            receipts: [TaskReceipt(exchange, revision: revision), latest],
            focus: .request(active.id), discussed: .address, revision: revision)
        let turn = try AgentConversation(
            message: "What was the last response? Don't send anything else.",
            history: history, current: active, response: exchange, followingURL: true, task: context
        )
        let handle = try XCTUnwrap(
            context.references.first { $0.value == .receipt(latest.id) }?.key)
        let proposal = #"{"action":"evidence","handles":["\#(handle)"]}"#
        let inputs = try await externalTurn(
            turn, replies: [proposal], expected: .evidence([latest.id]))
        let input = try XCTUnwrap(inputs.first)
        let recent = try XCTUnwrap(input.data["recent"]?.array)
        XCTAssertEqual(recent.count, 1)
        XCTAssertEqual(recent.first?["user"]?.string, "Run the selected server")
        let resolved = try XCTUnwrap(recent.first?["assistant"]?.string)
        XCTAssertTrue(resolved.contains("HTTP 200"))
        XCTAssertFalse(resolved.contains("Awaiting approval"))
        XCTAssertFalse(resolved.contains("Proposed"))
        let facts = try XCTUnwrap(input.data["context"]?.string)
        XCTAssertTrue(facts.contains("receipt 1 active workbench HTTP 200"))
        XCTAssertTrue(facts.contains("\(handle) receipt 2 latest review HTTP 200"))
        XCTAssertFalse(facts.contains("Unapproved review"))
        for id in [active.id, exchange.id, latest.id, revision] {
            XCTAssertFalse(facts.contains(id.uuidString))
        }
    }

    func testExternalInspectionChangesSubjectWithoutRevivingEarlierTraffic() async throws {
        let prior = try AgentConversation(message: "Send Port arrivals once")
        let run =
            #"{"action":"workspace","operation":"run","source":"request","name":"Port arrivals","collection":""}"#
        var history = AgentConversation.History()
        history.record(prior, reply: try prior.interpret(run))
        history.recordWithdrawal(for: prior.id)
        let turn = try AgentConversation(
            message: "Explain the Freight rates request.", history: history,
            capabilities: [
                .init(
                    "inspectRequest", "Target request, configuration summary.", arguments: .target,
                    effect: .inspect, referenceKind: .request)
            ])
        let inspect =
            #"{"action":"application","tool":"inspectRequest","target":"Freight rates","value":""}"#
        // The second provider reply attempts to replay the previous run after the lookup.
        let observation = ToolObservation(tool: "inspectRequest", subject: .request)
        let inputs = try await externalTurn(turn, replies: [inspect, run], expected: .observed) {
            call in
            XCTAssertEqual(call.tool, "inspectRequest")
            XCTAssertEqual(call.target, "Freight rates")
            return observation
        }
        let initial = try XCTUnwrap(inputs.first)
        let continued = try XCTUnwrap(inputs.last)
        XCTAssertEqual(initial.data["recent"]?.array?.first?["user"]?.string, prior.instruction)
        XCTAssertEqual(initial.data, continued.data)
        XCTAssertTrue(initial.prefix.contains("conversation,evidence,traffic"))
        XCTAssertFalse(continued.prefix.contains("conversation,evidence,traffic"))
        let boundary = try XCTUnwrap(continued.prefix.range(of: "Host tool result: "))
        let feedback = Data(continued.prefix[boundary.upperBound...].utf8)
        XCTAssertEqual(try JSONDecoder().decode(ToolObservation.self, from: feedback), observation)
    }

    func testNamedTLSChangeMustComeFromTheCurrentMessage() async throws {
        let proposal =
            #"{"action":"workspace","operation":"edit","source":"current","name":"","collection":"","edit":{"kind":"setTLSProfile","name":"Sandbox"}}"#
        for api in [API.openAI, .gemini] {
            let reply = try envelope(api, text: proposal)
            let key = ProviderFixture.prepare([.data(reply), .data(reply)])
            let adapter = model(api, key: key)
            let selected = try ProviderSelection(
                provider: adapter, locale: "en", enabled: [.conversation, .evidence, .edit])
            let agent = TaskAgent()
            var draft = RequestDraft()
            draft.url = "https://private.invalid/"
            let change = try AgentConversation(
                message: "Use the Sandbox TLS profile for this request", current: draft)
            let response = try await agent.respond(
                to: change, using: selected,
                grant: DisclosureGrant(turn: change.id, provider: adapter.profile.id))
            guard case .workspace(let action) = response else { return XCTFail("Missing edit") }
            XCTAssertEqual(action.edit?.change, .tlsProfile("Sandbox"))

            var history = AgentConversation.History()
            history.record(change, reply: response)
            let next = try AgentConversation(
                message: "Use the Testing TLS profile instead", history: history, current: draft)
            do {
                _ = try await agent.respond(
                    to: next, using: selected,
                    grant: DisclosureGrant(
                        turn: next.id, provider: adapter.profile.id, includeHistory: true))
                XCTFail("Accepted a profile from a previous turn")
            } catch { XCTAssertEqual(error as? ProposalFailure, .response) }
            let requests = ProviderFixture.trace(key).requests
            XCTAssertEqual(requests.count, 2)
            let input = try XCTUnwrap(payload(requests[1])["input"] as? String)
            XCTAssertTrue(input.contains("Sandbox"))
            XCTAssertFalse(input.contains("private.invalid"))
        }
    }

    func testGeminiUsesOneLongerBudgetAndLowerLatencyGeneration() throws {
        let client = HostedClient(.gemini, key: "fixture", model: GeminiModel.modelID)
        let request = try client.request(input)
        XCTAssertEqual(GeminiModel(key: "fixture").profile.turnTimeoutSeconds, 30)
        XCTAssertEqual(request.timeoutInterval, 30)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Api-Revision"), "2026-05-20")
        let body = try payload(request)
        let settings = try XCTUnwrap(body["generation_config"] as? [String: Any])
        XCTAssertEqual(settings["thinking_level"] as? String, "low")
        XCTAssertEqual(settings["max_output_tokens"] as? Int, 2048)
        XCTAssertEqual(body["store"] as? Bool, false)
        let openAI = HostedClient(.openAI, key: "fixture", model: OpenAIModel.modelID)
        XCTAssertEqual(openAI.profile.turnTimeoutSeconds, 8)
        XCTAssertEqual(try openAI.request(input).timeoutInterval, 8)
    }

    func testGeminiFailureGuidanceIsBoundedAndNeverEchoesTheResponseOrRetries() async throws {
        func failure(_ status: Int, _ code: String) -> Reply {
            let text = #"{"error":{"code":"\#(code)","message":"PRIVATE_PROMPT"}}"#
            return .data(Data(text.utf8), status: status)
        }
        let invalidKey =
            #"{"error":{"code":400,"message":"PRIVATE_PROMPT","details":[{"reason":"API_KEY_INVALID"}]}}"#
        let oversized = Data((String(repeating: " ", count: 8192) + invalidKey).utf8)
        let cases: [(Reply, ProposalFailure)] = [
            (failure(400, "authentication"), .authentication),
            (.data(Data(invalidKey.utf8), status: 400), .authentication),
            (.data(oversized, status: 400), .invalidRequest),
            (failure(400, "failed_precondition"), .projectSetup),
            (failure(400, "parameter_unknown"), .invalidRequest),
            (failure(401, "authentication"), .authentication),
            (failure(402, "payment_required"), .projectSetup),
            (failure(403, "permission_denied"), .permissionDenied),
            (failure(404, "model_not_found"), .modelUnavailable),
            (failure(429, "quota_exceeded"), .dailyQuota),
            (failure(429, "rate_limit_exceeded"), .rateLimited),
            (failure(429, "PRIVATE_PROMPT"), .rateLimited),
            (.data(Data(), status: 429), .rateLimited),
            (failure(500, "api_error"), .serverError),
            (failure(503, "service_unavailable"), .serviceUnavailable),
            (failure(504, "deadline_exceeded"), .timeout),
            (.failure(.timedOut), .timeout),
        ]
        for (fixture, expected) in cases {
            let key = ProviderFixture.prepare([fixture])
            do {
                _ = try await model(.gemini, key: key).infer(input)
                XCTFail("Accepted a provider error")
            } catch {
                XCTAssertEqual(error as? ProposalFailure, expected)
                XCTAssertFalse(error.localizedDescription.contains("PRIVATE_PROMPT"))
                XCTAssertFalse(error.localizedDescription.contains(key))
            }
            XCTAssertEqual(ProviderFixture.trace(key).requests.count, 1)
        }
    }

    func testTransportFailureMappingIsBoundedPrivateAndNeverRetries() async throws {
        let failure = Data("SYNTHETIC_PRIVATE_ERROR".utf8)
        let cases: [(Reply, ProposalFailure)] = [
            (.data(failure, status: 401), .authentication),
            (.data(failure, status: 403), .authentication),
            (.data(failure, status: 404), .modelUnavailable),
            (.data(failure, status: 408), .timeout),
            (.data(failure, status: 429), .rateLimited),
            (.data(failure, status: 503), .unavailable),
            (.data(failure, status: 302), .response), (.failure(.timedOut), .timeout),
            (.failure(.notConnectedToInternet), .transport),
            (.data(failure, mime: "text/html"), .response),
            (.data(Data(repeating: 65, count: ProviderTransport.maximumBytes + 1)), .response),
        ]
        for (fixture, expected) in cases {
            let key = ProviderFixture.prepare([fixture])
            do {
                _ = try await model(.openAI, key: key).infer(input)
                XCTFail("Accepted failure")
            } catch {
                XCTAssertEqual(error as? ProposalFailure, expected)
                XCTAssertFalse(error.localizedDescription.contains("SYNTHETIC_PRIVATE_ERROR"))
            }
            XCTAssertEqual(ProviderFixture.trace(key).requests.count, 1)
        }
    }

    func testCancellationAndDeadlineEndTheUnderlyingRequest() async throws {
        for cancel in [false, true] {
            let key = ProviderFixture.prepare([.stall])
            let adapter = model(.gemini, key: key)
            let target = try ProviderSelection(
                provider: adapter, locale: "en", enabled: [.conversation])
            let turn = try AgentConversation(message: "Show me a guide")
            let task = Task {
                try await TaskAgent().respond(
                    to: turn, using: target,
                    grant: DisclosureGrant(turn: turn.id, provider: adapter.profile.id),
                    deadline: cancel ? .seconds(4) : .milliseconds(350))
            }
            for _ in 0..<100 where ProviderFixture.trace(key).requests.isEmpty {
                try await Task.sleep(for: .milliseconds(5))
            }
            if cancel { task.cancel() }
            do {
                _ = try await task.value
                XCTFail("Accepted a late response")
            } catch {
                if cancel {
                    XCTAssertTrue(error is CancellationError)
                } else {
                    XCTAssertEqual(error as? ProposalFailure, .timeout)
                }
            }
            for _ in 0..<100 where !ProviderFixture.trace(key).stopped {
                try await Task.sleep(for: .milliseconds(5))
            }
            XCTAssertTrue(ProviderFixture.trace(key).stopped)
            XCTAssertEqual(ProviderFixture.trace(key).requests.count, 1)
        }
    }

    func testRejectsIncompleteDuplicateAmbiguousRefusedOrToolResponses() throws {
        for api in [API.openAI, .gemini] {
            let client = HostedClient(
                api, key: "fixture",
                model: api == .openAI ? OpenAIModel.modelID : GeminiModel.modelID)
            let valid = try envelope(api, text: #"{"action":"outside"}"#)
            guard
                case .incomplete = try client.decode(
                    envelope(api, text: "partial", status: "incomplete"))
            else { return XCTFail("Incomplete response accepted") }
            let source = try XCTUnwrap(JSONSerialization.jsonObject(with: valid) as? [String: Any])
            let field = api == .openAI ? "output" : "steps"
            let items = try XCTUnwrap(source[field] as? [[String: Any]])
            for patch in [
                ["status": "requires_action"], ["model": "unexpected"],
                ["error": ["message": "private"]], [field: items + items],
                [field: [["type": "function_call"]] + items],
            ] as [[String: Any]] {
                let data = try JSONSerialization.data(
                    withJSONObject: source.merging(patch) { _, new in new })
                XCTAssertThrowsError(try client.decode(data))
            }
            XCTAssertThrowsError(
                try client.decode(envelope(api, text: String(repeating: "x", count: 32769))))
            var duplicate = Data(#"{"status":"completed","#.utf8)
            duplicate.append(valid.dropFirst())
            XCTAssertThrowsError(try client.decode(duplicate))
        }
        let refused = Data(
            #"{"object":"response","status":"completed","model":"fixture","output":[{"type":"message","status":"completed","role":"assistant","content":[{"type":"refusal","refusal":"private"}]}]}"#
                .utf8)
        guard
            case .refused = try HostedClient(.openAI, key: "fixture", model: "fixture").decode(
                refused)
        else { return XCTFail("Refusal accepted") }
    }

    func testTransportUsesNoCookiesCacheStoredCredentialsOrRedirects() throws {
        let config = transport.configuration(for: .openAI)
        XCTAssertNil(config.urlCredentialStorage)
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertFalse(config.httpShouldSetCookies)
        XCTAssertNil(config.urlCache)
        XCTAssertEqual(config.timeoutIntervalForResource, 8)
        let gemini = transport.configuration(for: .gemini)
        XCTAssertEqual(gemini.timeoutIntervalForResource, 30)
        XCTAssertEqual(gemini.timeoutIntervalForRequest, 30)
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let url = API.openAI.endpoint
        let redirect = try XCTUnwrap(
            HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil, headerFields: nil))
        let called = Mutex(false)
        ProviderTransport.NoRedirect().urlSession(
            session, task: session.dataTask(with: url),
            willPerformHTTPRedirection: redirect, newRequest: URLRequest(url: API.gemini.endpoint)
        ) { next in
            XCTAssertNil(next)
            called.withLock { $0 = true }
        }
        XCTAssertTrue(called.withLock { $0 })
    }
}
