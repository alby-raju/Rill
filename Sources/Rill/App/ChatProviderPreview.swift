#if DEBUG
    import AppKit
    import RillCore
    import RillIntelligence
    import RillProviders
    import Synchronization

    /// Only installed on the isolated preview's ephemeral sessions. Every request, including
    /// an unexpected destination, ends here. Nothing is forwarded to a network transport.
    final class ProviderPreviewProtocol: URLProtocol, @unchecked Sendable {
        private struct Fixture {
            let host: String
            let model: String
            let key: String
            var prompts: [String] = []
        }
        private static let fixture = Mutex<Fixture?>(nil)
        static func prepare(_ api: ChatAPI, key: String) {
            fixture.withLock { $0 = Fixture(host: api.service, model: api.defaultModel, key: key) }
        }
        static var prompts: [String] { fixture.withLock { $0?.prompts ?? [] } }
        static func clear() { fixture.withLock { $0 = nil } }
        static let first = "HTTP headers carry metadata."
        static let second = "The request body carries the payload."

        static let replies = [
            #"{"action":"answer","message":"\#(first)"}"#,
            #"{"action":"answer","message":"\#(second)"}"#,
            #"{"action":"application","tool":"listCollections","target":"","value":""}"#,
            #"{"action":"application","tool":"inspectCollection","target":"$previous","value":""}"#,
            #"{"action":"application","tool":"reviewDeleteCollection","target":"$previous","value":""}"#,
            #"{"action":"workspace","operation":"run","source":"current","name":"","collection":""}"#,
            #"{"action":"application","tool":"listCollections","target":"","value":""}"#,
            #"{"action":"finish"}"#,
            #"{"action":"application","tool":"inspectSettings","target":"","value":""}"#,
            #"{"action":"invalid"}"#,
            #"{"action":"workspace","operation":"results","source":"previous","name":"","collection":""}"#,
        ]

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        private func body() throws -> Data {
            if let body = request.httpBody { return body }
            guard let stream = request.httpBodyStream else { throw URLError(.badURL) }
            stream.open()
            defer { stream.close() }
            var data = Data()
            var bytes = [UInt8](repeating: 0, count: 4096)
            while data.count <= 64 * 1024 {
                let length = stream.read(&bytes, maxLength: bytes.count)
                if length == 0 { return data }
                guard length > 0 else { break }
                data.append(contentsOf: bytes.prefix(length))
            }
            throw URLError(.badServerResponse)
        }

        override func startLoading() {
            do {
                guard let url = request.url, url.scheme == "https", request.httpMethod == "POST",
                    let input = try JSONSerialization.jsonObject(with: body()) as? [String: Any],
                    let prompt = input["input"] as? String, input["store"] as? Bool == false,
                    let model = input["model"] as? String
                else { throw URLError(.badURL) }
                let openAI = url.host == "api.openai.com"
                let index = try Self.fixture.withLock { fixture in
                    guard let expected = fixture, expected.host == url.host,
                        expected.model == model,
                        url.path == (openAI ? "/v1/responses" : "/v1beta/interactions"),
                        request.value(
                            forHTTPHeaderField: openAI ? "Authorization" : "x-goog-api-key")
                            == (openAI ? "Bearer " : "") + expected.key,
                        !prompt.contains(expected.key), expected.prompts.count <= Self.replies.count
                    else { throw URLError(.badURL) }
                    fixture?.prompts.append(prompt)
                    return expected.prompts.count
                }
                // Leave the last request in flight until the host revokes the session.
                guard index < Self.replies.count else { return }
                let text = Self.replies[index]
                var response: [String: Any] = ["model": model, "status": "completed"]
                if openAI {
                    response["object"] = "response"
                    response["output"] = [
                        [
                            "type": "message", "status": "completed", "role": "assistant",
                            "content": [["type": "output_text", "text": text]],
                        ]
                    ]
                } else {
                    response["object"] = "interaction"
                    response["steps"] = [
                        ["type": "model_output", "content": [["type": "text", "text": text]]]
                    ]
                }
                let data = try JSONSerialization.data(withJSONObject: response)
                guard
                    let http = HTTPURLResponse(
                        url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                        headerFields: ["Content-Type": "application/json"])
                else { throw URLError(.badServerResponse) }
                client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            }
        }

        override func stopLoading() {}
    }

    extension RillPreview {
        static func verifyProviders(in window: NSWindow, store: WorkbenchStore) async throws {
            guard checkingProviderChat, !InstallationCheck.enabled, !store.allowsLocalSpaces,
                store.canEdit, preferences !== UserDefaults.standard
            else { throw fail("Provider preview requires an isolated store") }
            let settings = AgentSettings.shared
            let chat = store.agentChat
            let files = FileManager.default
            let root = files.temporaryDirectory.appendingPathComponent(
                UUID().uuidString, isDirectory: true)
            try files.createDirectory(
                at: root, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
            defer {
                settings.disableEvaluation()
                settings.program = nil
                settings.key = ""
                for api in ChatAPI.supported { settings.update(.init(), for: api) }
                ProviderPreviewProtocol.clear()
                try? files.removeItem(at: root)
            }

            chat.library.setSaving(false)
            let server = MockServer()
            defer { Task { await server.stop() } }
            var route = MockRoute()
            route.path = "/health"
            let origin = try await server.start(routes: [route]).absoluteString
            guard let selected = store.selected else { throw fail("Missing test request") }
            var sample = RequestDraft()
            sample.id = selected.id
            sample.name = "Synthetic fixture"
            sample.url = origin + "/health"
            store.update(sample)
            let group = RequestCollection(name: "PRIVATE_COLLECTION")
            store.workspace.collections = [group]
            var member = RequestDraft(collectionID: group.id)
            member.name = "PRIVATE_MEMBER"
            store.workspace.requests.append(member)
            let original = store.workspace
            func activate(_ identity: AgentPlanner.Provider, tab: String) async throws {
                chat.reset()
                store.closeAgentChat()
                store.settingsSection = .agents
                try await Task.sleep(for: .milliseconds(300))
                try await click(tab, in: window)
                try await click("agent.enable", in: window)
                guard settings.provider == identity, settings.evaluationEnabled,
                    settings.isConfigured
                else { throw fail("Could not activate " + identity.id) }
                settings.includeExternalHistory = true
                store.closeSettings()
                store.openAgentChat()
                store.agentChatExpanded = true
                window.makeKeyAndOrderFront(nil)
                try await Task.sleep(for: .milliseconds(550))
            }

            func exercise(_ identity: AgentPlanner.Provider, prompts: () throws -> [String])
                async throws
            {
                chat.prompt = "Explain the headers in https://private.invalid/PRIVATE_PATH"
                try await Task.sleep(for: .milliseconds(180))
                try await click("chat.send", in: window)
                guard let cancelled = chat.disclosure, !chat.busy else {
                    throw fail(
                        "Missing consent \(identity.id) configured=\(chat.canInterpret) busy=\(chat.busy) empty=\(chat.empty) messages=\(chat.messages.count)"
                    )
                }
                try await click("chat.keepLocal", in: window)
                chat.confirmDisclosure(cancelled, in: store)
                guard chat.disclosure == nil, !chat.prompt.isEmpty, !chat.busy,
                    try prompts().isEmpty
                else { throw fail("Cancelled sharing sent a turn") }
                for (index, answer) in [
                    ProviderPreviewProtocol.first, ProviderPreviewProtocol.second,
                ].enumerated() {
                    if index == 1 { chat.prompt = "What about its body?" }
                    try await Task.sleep(for: .milliseconds(180))
                    try await click("chat.send", in: window)
                    guard let approval = chat.disclosure, !chat.busy, try prompts().count == index
                    else { throw fail("A new turn needs fresh consent") }
                    try await click("chat.shareOnce", in: window)
                    chat.confirmDisclosure(approval, in: store)
                    try await settleChat(chat)
                    guard let metric = chat.diagnostic, metric.phase == .completed,
                        metric.calls == 1,
                        metric.inputBytes > 0, metric.failure == nil, !metric.cancelled,
                        chat.messages.last?.text.contains(answer) == true,
                        chat.disclosure == nil, chat.plan == nil, !store.running,
                        store.workspace == original
                    else { throw fail("Reply or diagnostic for " + identity.id) }
                    let sent = try prompts()
                    guard sent.count == index + 1, let input = sent.last,
                        input.contains(ProviderPreviewProtocol.first) == (index == 1),
                        !input.contains("private.invalid"), !input.contains("PRIVATE_PATH")
                    else { throw fail("Unexpected disclosure for " + identity.id) }
                }
                let previousCount = await server.requestCount()
                func share(_ text: String) async throws {
                    chat.prompt = text
                    chat.submit(store)
                    guard let consent = chat.disclosure, !chat.busy else {
                        throw fail("Missing run consent")
                    }
                    chat.confirmDisclosure(consent, in: store)
                    try await settleChat(chat)
                }
                try await share("What groups are here and what is inside?")
                guard chat.observations.map(\.tool) == ["listCollections", "inspectCollection"],
                    chat.diagnostic?.reads == 2, chat.diagnostic?.calls == 2,
                    chat.messages.last?.text.contains(member.name) == true, !chat.locked,
                    let input = try prompts().last, input.contains("Host tool result:"),
                    input.contains("listCollections"), !input.contains(group.name),
                    !input.contains(member.name)
                else { throw fail("Read feedback or privacy") }
                try await share("Can I remove that group?")
                guard chat.application?.requiresNativeConfirmation == true,
                    chat.application?.subject == .collection(group.id), chat.choice == nil,
                    store.deletion == nil, store.workspace == original,
                    chat.messages.contains(where: { $0.text.contains(member.name) }),
                    try !prompts().contains(where: {
                        $0.contains(group.name) || $0.contains(member.name)
                    }),
                    await server.requestCount() == previousCount
                else { throw fail("Lost subject or sent an unapproved change") }
                chat.withdraw()
                try await share("Run the current request")
                guard chat.plan?.origin == origin, chat.plan?.total == 1,
                    await server.requestCount() == previousCount
                else { throw fail("Run review") }
                try await share("Which groups are saved here?")
                guard chat.focusedTarget(in: store)?.item == .collection(group.id),
                    chat.plan?.total == 1, chat.plan?.origin == origin,
                    await server.requestCount() == previousCount
                else { throw fail("A follow-up lost the pending review") }
                guard let reference = chat.focusedTarget(in: store),
                    reference.requests.isEmpty,
                    try reference.includingMembers(in: store).requests.contains(where: {
                        $0.id == member.id
                    })
                else { throw fail("Inspection should defer collection membership") }
                try await share("What are my settings?")
                guard chat.diagnostic?.failure == .response,
                    chat.messages.dropLast().last?.text.hasPrefix("Settings") == true,
                    chat.messages.last?.error == true, chat.prompt.isEmpty,
                    chat.focusedTarget(in: store) == nil, chat.plan?.origin == origin,
                    await server.requestCount() == previousCount
                else { throw fail("Failed continuation lost facts or restored an old subject") }
                try await Task.sleep(for: .milliseconds(550))
                guard let mark = find("chat.approve", in: window.contentView) else {
                    throw fail("Missing Approve & Run")
                }
                mark.scrollToVisible(mark.bounds)
                try await Task.sleep(for: .milliseconds(300))
                try await click("chat.approve", in: window)
                try await settleChat(chat)
                guard chat.plan == nil, chat.messages.last?.receipt?.passed == 1,
                    chat.focusedTarget(in: store)?.item == .request(sample.id),
                    await server.requestCount() == previousCount + 1
                else {
                    throw fail(
                        "Approval: pending=\(chat.plan != nil) count=\(await server.requestCount()) result=\(chat.messages.last?.text ?? "-") status=\(chat.messages.last?.receipt?.statuses ?? [:])"
                    )
                }
                try await share("Did it pass?")
                let transmitted = try prompts()
                guard chat.messages.last?.receipt?.statuses == [200: 1], chat.plan == nil,
                    await server.requestCount() == previousCount + 1,
                    transmitted.count == ProviderPreviewProtocol.replies.count,
                    !transmitted.contains(where: { $0.contains(origin) || $0.contains("127.0.0.1") }
                    )
                else { throw fail("Provider receipt or destination disclosure") }
                print(
                    "RILL_PROVIDER_OK " + identity.id
                        + " activate cancel consent tool-feedback subject deletion-review diagnostics approve receipt"
                )
            }

            for api in ChatAPI.supported {
                let key = UUID().uuidString
                ProviderPreviewProtocol.prepare(api, key: key)
                settings.update(.init(key: key, model: api.defaultModel), for: api)
                try await activate(api.identity, tab: api.identity.id + ".tab")
                try await exercise(api.identity) { ProviderPreviewProtocol.prompts }

                let draft = "  Explain the same request again  "
                chat.prompt = draft
                chat.submit(store)
                guard let consent = chat.disclosure else { throw fail("Interrupted consent") }
                chat.confirmDisclosure(consent, in: store)
                for _ in 0..<100
                where ProviderPreviewProtocol.prompts.count < ProviderPreviewProtocol.replies.count
                    + 1
                {
                    try await Task.sleep(for: .milliseconds(20))
                }
                guard chat.busy, chat.prompt.isEmpty,
                    ProviderPreviewProtocol.prompts.count == ProviderPreviewProtocol.replies.count
                        + 1
                else { throw fail("Delayed provider call") }
                settings.disableEvaluation()
                try await Task.sleep(for: .milliseconds(100))
                guard !chat.busy, chat.prompt == draft, chat.disclosure == nil,
                    !settings.isConfigured, chat.plan == nil, !store.running
                else { throw fail("Interrupted draft or grant survived incorrectly") }
                print("RILL_PROVIDER_INTERRUPTION_OK " + api.identity.id)
            }
            ProviderPreviewProtocol.clear()

            // Capture stdin only inside the disposable Bob home. No user installation,
            // user hooks, provider credentials or network access are needed.
            let program = root.appendingPathComponent("bob")
            var script = """
                #!/bin/sh
                set -eu
                umask 077
                folder=${0%/*}
                test "$HOME" = "$folder"

                """
            for (index, reply) in ProviderPreviewProtocol.replies.enumerated() {
                let data = try JSONSerialization.data(
                    withJSONObject: [
                        "type": "result", "status": "success", "stats": ["tool_calls": 0],
                        "last_message": reply,
                    ] as [String: Any])
                let encoded = String(decoding: data, as: UTF8.self)
                guard !encoded.contains("'") else { throw fail("Unsafe fixture") }
                script += """
                    if test ! -e "$folder/\(index)"; then
                        /bin/cat > "$folder/\(index)"
                        printf '%s\\n' '\(encoded)'
                        exit 0
                    fi

                    """
            }
            script += "exit 1\\n"
            try Data(script.utf8).write(to: program, options: .withoutOverwriting)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
            settings.program = program
            settings.key = UUID().uuidString
            try await activate(.bob, tab: "bob.tab")
            try await exercise(.bob) {
                try ProviderPreviewProtocol.replies.indices.compactMap {
                    let file = root.appendingPathComponent(String($0))
                    guard files.fileExists(atPath: file.path) else { return nil }
                    return try String(contentsOf: file, encoding: .utf8)
                }
            }
            print("RILL_PROVIDERS_OK")
        }
    }
#endif
