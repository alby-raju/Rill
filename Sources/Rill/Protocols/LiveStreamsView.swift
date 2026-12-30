import RillCore
import SwiftUI

struct LiveStreamsView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @PayloadTextSize private var payloadSize
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState<String> private var mode = "WebSocket"
    @ViewState<String> private var endpoint = ""
    @ViewState<String> private var outgoing = ""
    @ViewState<String> private var encoding = "Text"
    @ViewState<String> private var initPayload = "{}"
    @ViewState<[StreamRecord]> private var records = []
    @ViewState<Int> private var retainedBytes = 0
    @ViewState<Bool> private var running = false
    @ViewState<Bool> private var busy = false
    @ViewState<Bool> private var sending = false
    @ViewState<Bool> private var terminal = false
    @ViewState<String> private var status = "Disconnected"
    @ViewState<String?> private var error: String?
    @ViewState<UUID> private var generation = UUID()
    @ViewState<Task<Void, Never>?> private var task: Task<Void, Never>?
    @ViewState<WebSocketClient> private var socket = WebSocketClient()
    @ViewState<GraphQLSubscriptionClient> private var subscription = GraphQLSubscriptionClient()
    private let protocols = [
        ("WebSocket", "WebSocket"), ("SSE", "Server-sent events"),
        ("Subscription", "GraphQL subscription"),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: RillSpacing.controls) {
                RillToolHeading(
                    title: "Live protocols",
                    subtitle: "Observe real-time messages and connection events.",
                    icon: "waveform.path", artwork: .live,
                    guide: mode == "SSE"
                        ? .sse : mode == "Subscription" ? .subscription : .websocket)
                Spacer()
                if sending || (busy && !running) {
                    ProgressView().controlSize(.small).accessibilityLabel("Waiting for endpoint")
                }
                RillToolStatus(title: status, active: running)
                RillDialogCloseButton {
                    stop()
                    dismiss()
                }.keyboardShortcut(.cancelAction)
            }
            RillSection(
                title: "Connection",
                subtitle:
                    "This endpoint receives the selected request’s authentication and headers. Rill uses that request’s environment and TLS settings.",
                icon: "link"
            ) {
                if store.selected == nil {
                    RillNotice(text: "Select a request in the workspace before connecting.")
                } else if mode == "Subscription" && store.selected?.graphql == nil {
                    RillNotice(text: "Select a GraphQL request to start a subscription.")
                }
                HStack(spacing: RillSpacing.controls) {
                    RillSelect(
                        title: "Protocol",
                        value: protocols.first { $0.0 == mode }?.1 ?? mode, selection: $mode,
                        options: protocols
                    ).frame(width: 210).disabled(busy || running)
                    TextField(
                        mode == "SSE" ? "http(s):// endpoint" : "ws(s):// endpoint", text: $endpoint
                    ).font(.system(.body, design: .monospaced))
                        .accessibilityLabel("Live endpoint")
                        .disabled(running || busy)
                    Button("Connect", systemImage: "link", action: connect)
                        .buttonStyle(RillButtonStyle(emphasis: .primary))
                        .disabled(
                            running || busy || endpoint.isEmpty || store.selected == nil
                                || (mode == "Subscription" && store.selected?.graphql == nil))
                    Button("Disconnect", systemImage: "stop.fill", action: stop)
                        .disabled(!running && !busy)
                }
                if mode == "Subscription" {
                    Text(
                        "Rill sends the request’s GraphQL query and variables over graphql-transport-ws. Use named secrets for credentials in the optional JSON payload. Rill omits the expanded payload from the timeline."
                    ).font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: RillSpacing.controls) {
                        Text("connection_init").font(.callout.monospaced())
                            .rillExplain("connection_init")
                        TextField("Optional JSON object", text: $initPayload)
                            .accessibilityLabel("connection_init payload (JSON object)")
                            .font(.system(size: payloadSize, design: .monospaced))
                            .disabled(running || busy)
                    }
                }
            }
            if mode == "WebSocket" {
                RillSection(
                    title: "Message composer",
                    subtitle: "",
                    icon: "paperplane"
                ) {
                    HStack(spacing: RillSpacing.controls) {
                        RillSegments(
                            title: "Send as", selection: $encoding,
                            options: [("Text", "Text"), ("Binary", "Base64 binary")]
                        ).frame(width: 210)
                        TextField(encoding == "Text" ? "Message" : "Base64 data", text: $outgoing)
                            .font(.system(size: payloadSize, design: .monospaced))
                            .accessibilityLabel("WebSocket message")
                        Button("Send", systemImage: "paperplane", action: send)
                            .buttonStyle(RillButtonStyle(emphasis: .primary))
                            .disabled(!running || sending || busy)
                        Button("Ping", systemImage: "waveform.path", action: ping)
                            .disabled(!running || sending || busy)
                            .rillExplain("Ping")
                    }
                }
            }
            if let error { ToolProblem(message: error) }
            ProtocolTimeline(
                records: records, retainedBytes: retainedBytes,
                emptyTitle: running ? "Waiting for events" : "No events yet",
                emptyDetail: running
                    ? "Messages and connection events will appear here."
                    : "Connect to an endpoint to start the session timeline.",
                clear: {
                    records = []
                    retainedBytes = 0
                }, canClear: !running && !busy)
            if !running && !records.isEmpty {
                Text(StreamObservation.disconnected.summary).font(.caption).foregroundStyle(
                    .secondary)
            }
            Label(
                "Messages can contain secrets. Rill excludes them from history and reports. No replay or reconnect. Limits apply at 5 minutes, 1 MiB per message and 1,000 records or 8 MiB.",
                systemImage: "lock"
            )
            .font(.caption).foregroundStyle(.secondary)
        }.padding(RillSpacing.sheet).rillSheetFrame(width: 1050, height: 720).rillToolControls()
            .onChange(of: mode) { _, value in
                resetSession()
                if value != "SSE" {
                    endpoint = websocketURL(endpoint)
                } else {
                    endpoint = changingScheme(
                        endpoint, replacements: ["wss": "https", "ws": "http"])
                }
            }
            .onChange(of: store.selection, initial: true) { previous, next in
                // Never combine a previous endpoint or connection_init with new request auth.
                let newMode = store.selected?.graphql == nil ? "WebSocket" : "Subscription"
                if previous != next && mode == newMode { resetSession() }
                mode = newMode
                let url = store.selected?.url ?? ""
                endpoint = websocketURL(url)
                initPayload = "{}"
                outgoing = ""
                encoding = "Text"
            }
            .onDisappear { stop() }
    }
    private func resetSession() {
        stop()
        records = []
        retainedBytes = 0
        error = nil
    }
    private func websocketURL(_ value: String) -> String {
        changingScheme(value, replacements: ["https": "wss", "http": "ws"])
    }
    // Leave nested URLs in paths, query values and templates intact.
    private func changingScheme(_ value: String, replacements: [String: String]) -> String {
        guard let separator = value.range(of: "://"),
            let scheme = replacements[value[..<separator.lowerBound].lowercased()]
        else { return value }
        return scheme + value[separator.lowerBound...]
    }
    private func add(_ record: StreamRecord, id: UUID) {
        guard generation == id else { return }
        guard records.count < 1000, retainedBytes <= 8 * 1024 * 1024 - record.data.count else {
            error = "Timeline limit reached. Connection stopped. " + StreamObservation.gap.summary
            stop()
            return
        }
        records.append(record)
        retainedBytes += record.data.count
        if record.kind == .open {
            status = mode == "Subscription" ? "Socket open; GraphQL handshake" : "Connected"
        }
        if record.kind == .close || record.kind == .error {
            terminal = true
            running = false
            status = "Closed"
        }
    }
    private func connect() {
        guard !running, !busy, let original = store.selected else { return }
        var request = original
        request.url = endpoint
        let tls = store.workspace.tlsProfiles ?? []
        let revision = store.syncGeneration
        let secretRevision = store.secretRevision
        let owner = NSApp.keyWindow
        task?.cancel()
        generation = UUID()
        let id = generation
        let selectedMode = mode
        let environment = store.environment
        let profiles = store.workspace.authProfiles ?? []
        let secrets = NamedSecretResolver(catalog: store.workspace.namedSecrets ?? [])
        let initValue = initPayload
        let snapshot = request
        busy = true
        task = Task {
            defer {
                if generation == id {
                    busy = false
                    task = nil
                }
            }
            guard !Task.isCancelled, generation == id,
                await confirmStreamTLS(snapshot, profiles: tls, in: owner),
                !Task.isCancelled, generation == id, revision == store.syncGeneration,
                secretRevision == store.secretRevision, store.selected == original,
                snapshot.url == endpoint, initPayload == initValue, mode == selectedMode
            else { return }
            records = []
            retainedBytes = 0
            running = true
            terminal = false
            error = nil
            status = "Connecting…"
            do {
                if selectedMode == "SSE" {
                    try await ServerSentEvents.run(
                        snapshot, environment: environment, profiles: profiles, secrets: secrets,
                        tlsProfiles: tls,
                        onEvent: { event in
                            let text =
                                "event: " + event.event + "\nid: " + event.identifier + "\ndata:\n"
                                + event.data
                            await MainActor.run {
                                add(
                                    StreamRecord(
                                        direction: .inbound, kind: .text, data: Data(text.utf8),
                                        observation: .serverEvent),
                                    id: id)
                            }
                        })
                    if generation == id {
                        running = false
                        status = "SSE ended (no reconnect)"
                    }
                } else if selectedMode == "Subscription" {
                    guard snapshot.graphql != nil else { throw GraphQLError.invalidInput }
                    try await subscription.start(
                        snapshot, environment: environment, initPayload: initValue,
                        profiles: profiles, secrets: secrets, tlsProfiles: tls,
                        onRecord: { record in await MainActor.run { add(record, id: id) } })
                    if generation == id && !terminal { status = "Subscribed" }
                } else {
                    try await socket.connect(
                        snapshot, environment: environment, profiles: profiles, secrets: secrets,
                        tlsProfiles: tls,
                        onRecord: { record in await MainActor.run { add(record, id: id) } })
                    if generation == id && !terminal { status = "Connected" }
                }
            } catch {
                if generation == id {
                    running = false
                    status = "Disconnected"
                    if !Task.isCancelled { self.error = error.localizedDescription }
                }
            }
        }
    }
    private func stop() {
        generation = UUID()
        let id = generation
        task?.cancel()
        task = nil
        running = false
        busy = true
        sending = false
        status = "Disconnecting…"
        Task {
            await subscription.stop()
            await socket.stop()
            if generation == id {
                busy = false
                status = "Disconnected"
            }
        }
    }
    private func send() {
        let text = outgoing
        let binary = encoding == "Binary"
        let id = generation
        guard text.utf8.count <= 1400000 else {
            error = "Message exceeds its embedding limit."
            return
        }
        error = nil
        sending = true
        Task {
            defer { if generation == id { sending = false } }
            do {
                if binary {
                    guard let data = Data(base64Encoded: text) else {
                        throw WorkflowError.invalidConfiguration
                    }
                    try await socket.send(data: data)
                } else {
                    try await socket.send(text: text)
                }
            } catch { if generation == id { self.error = error.localizedDescription } }
        }
    }
    private func ping() {
        let id = generation
        error = nil
        sending = true
        Task {
            defer { if generation == id { sending = false } }
            do { try await socket.ping() } catch {
                if generation == id { self.error = error.localizedDescription }
            }
        }
    }
}
