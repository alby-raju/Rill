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
                    icon: "waveform.path")
                Spacer()
                RillToolStatus(title: status, active: running)
                Button("Done") {
                    stop()
                    dismiss()
                }.keyboardShortcut(.cancelAction)
            }
            Text(
                "Connections use the selected request's auth, headers, environment and TLS settings with the explicit endpoint below. Messages may contain secrets; this timeline is transient and never enters saved history/reports. No automatic reconnect or replay. Limits: 1 MiB/message, 1,000 records/8 MiB timeline, five-minute sessions."
            ).font(.caption).foregroundStyle(.secondary)
            RillSection(title: "Connection", subtitle: "", icon: "link") {
                HStack(spacing: RillSpacing.controls) {
                    RillSelect(
                        title: "Protocol",
                        value: protocols.first { $0.0 == mode }?.1 ?? mode, selection: $mode,
                        options: protocols
                    ).frame(width: 240).disabled(busy)
                    TextField("Explicit ws(s):// or http(s):// endpoint", text: $endpoint).font(
                        .system(.body, design: .monospaced)
                    ).disabled(running || busy)
                    Button("Connect") { connect() }
                        .buttonStyle(RillButtonStyle(emphasis: .primary))
                        .disabled(running || busy || endpoint.isEmpty || store.selected == nil)
                    Button("Disconnect") { stop() }.disabled(!running && !busy)
                }
                if mode == "Subscription" {
                    Text(
                        "Uses the selected request's GraphQL query/variables with graphql-transport-ws. connection_init JSON is optional and may contain credentials; use named-secret templates where practical. Its expanded payload is omitted from the timeline."
                    ).font(.caption).foregroundStyle(.secondary)
                    TextField("connection_init payload (JSON object)", text: $initPayload)
                        .font(.system(size: payloadSize, design: .monospaced))
                        .disabled(running || busy)
                }
            }
            if mode == "WebSocket" {
                RillSection(
                    title: "Message composer",
                    subtitle: "Send a text or binary frame, or check the connection with Ping.",
                    icon: "paperplane"
                ) {
                    HStack(spacing: RillSpacing.controls) {
                        RillSegments(
                            title: "Send as", selection: $encoding,
                            options: [("Text", "Text"), ("Binary", "Base64 binary")]
                        ).frame(width: 240)
                        TextField("Message", text: $outgoing)
                            .font(.system(size: payloadSize, design: .monospaced))
                        Button("Send") { send() }
                            .buttonStyle(RillButtonStyle(emphasis: .primary))
                            .disabled(!running || sending || busy)
                        Button("Ping") { ping() }.disabled(!running || sending || busy)
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack(spacing: RillSpacing.controls) {
                Label("Session timeline", systemImage: "clock").font(.headline)
                PayloadZoom()
                Spacer()
                Text("\(records.count) records · \(retainedBytes) retained bytes").font(.caption)
                    .foregroundStyle(.secondary)
                Button("Clear timeline", systemImage: "trash", role: .destructive) {
                    records = []
                    retainedBytes = 0
                }.disabled(running || busy || records.isEmpty)
            }.rillControls(size: .compact)
            if !running && !records.isEmpty {
                Text(StreamObservation.disconnected.summary).font(.caption).foregroundStyle(
                    .secondary)
            }
            RillScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if records.isEmpty {
                        RillToolEmpty(
                            title: "Waiting for events",
                            detail: "Connect to an endpoint to start the session timeline.",
                            icon: "waveform.path")
                    }
                    ForEach(records) { record in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(record.direction.rawValue + " · " + record.kind.rawValue).font(
                                .caption
                            ).foregroundStyle(record.kind == .error ? .red : .secondary)
                            if let fact = record.observation {
                                Text(fact.summary).font(.callout.weight(.medium)).textSelection(
                                    .enabled)
                            }
                            Text(preview(record))
                                .font(.system(size: payloadSize, design: .monospaced))
                                .textSelection(.enabled)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Divider()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }.defaultScrollAnchor(records.isEmpty ? .center : .topLeading, for: .alignment)
                .rillToolPanel()
        }.padding(RillSpacing.sheet).rillSheetFrame(width: 1050, height: 720).rillToolControls()
            .onChange(of: mode) { _, value in
                resetSession()
                if value != "SSE" {
                    endpoint = websocketURL(endpoint)
                } else {
                    endpoint = endpoint.replacingOccurrences(of: "wss://", with: "https://")
                        .replacingOccurrences(of: "ws://", with: "http://")
                }
            }
            .onChange(of: store.selection, initial: true) { previous, next in
                // Never combine a previous endpoint or connection_init with new request auth.
                let newMode = store.selected?.graphql == nil ? "WebSocket" : "Subscription"
                if previous != next && mode == newMode { resetSession() }
                mode = newMode
                let url = store.selected?.url ?? ""
                endpoint = newMode == "Subscription" ? websocketURL(url) : url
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
        value.replacingOccurrences(of: "https://", with: "wss://").replacingOccurrences(
            of: "http://", with: "ws://")
    }
    private func preview(_ record: StreamRecord) -> String {
        if record.kind == .binary {
            return record.data.prefix(8192).base64EncodedString()
                + (record.data.count > 8192 ? "\n(binary preview limited to 8 KiB)" : "")
        }
        let text = String(decoding: record.data.prefix(65536), as: UTF8.self)
        return text + (record.data.count > 65536 ? "\n(text preview limited to 64 KiB)" : "")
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
        guard var request = store.selected else { return }
        request.url = endpoint
        let tls = store.workspace.tlsProfiles ?? []
        guard confirmStreamTLS(request, profiles: tls) else { return }
        task?.cancel()
        generation = UUID()
        let id = generation
        let selectedMode = mode
        let environment = store.environment
        let profiles = store.workspace.authProfiles ?? []
        let secrets = NamedSecretResolver(catalog: store.workspace.namedSecrets ?? [])
        let initValue = initPayload
        let snapshot = request
        records = []
        retainedBytes = 0
        running = true
        busy = true
        terminal = false
        error = nil
        status = "Connecting…"
        task = Task {
            defer {
                if generation == id {
                    busy = false
                    task = nil
                }
            }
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
        sending = true
        Task {
            defer { if generation == id { sending = false } }
            do { try await socket.ping() } catch {
                if generation == id { self.error = error.localizedDescription }
            }
        }
    }
}
