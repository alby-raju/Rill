import RillCore
import SwiftUI

private extension KafkaSecurity {
    var title: String {
        switch self {
        case .plaintext: "Plaintext"
        case .tls: "TLS"
        case .saslPlaintext: "SASL over plaintext"
        case .saslTLS: "SASL over TLS"
        }
    }
}

struct KafkaWorkbenchView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @Binding var selection: String

    init(selection: Binding<String> = .constant("Kafka")) {
        _selection = selection
    }
    @ViewState private var section = "Connection"
    @ViewState<KafkaConfiguration> private var configuration = KafkaConfiguration()
    @ViewState<KafkaSession> private var session = KafkaSession()
    @ViewState<String> private var partition = ""
    @ViewState<String> private var payload = "{\"hello\":\"Rill\"}"
    @ViewState<String> private var key = ""
    @ViewState<String> private var contentType = "application/json"
    @ViewState<Bool> private var cloudEvent = false
    @ViewState<String> private var eventSource = "/rill"
    @ViewState<String> private var eventType = "app.rill.message"
    @ViewState<Bool> private var busy = false
    @ViewState<Bool> private var running = false
    @ViewState<Bool> private var sending = false
    @ViewState<[StreamRecord]> private var records = []
    @ViewState<Int> private var bytes = 0
    @ViewState<String> private var status = "Disconnected"
    @ViewState<String?> private var error: String?
    @ViewState<UUID> private var generation = UUID()
    @ViewState<Task<Void, Never>?> private var connectionTask: Task<Void, Never>?
    @ViewState<Task<Void, Never>?> private var sendTask: Task<Void, Never>?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if selection == "Kafka" {
                BrokerHeading(
                    selection: $selection, status: status, running: running,
                    working: busy || sending, stop: { stop() })
            }
            HSplitView {
                BrokerEditor(
                    section: $section, sections: ["Connection", "Publish"],
                    running: running, busy: busy, stop: stop
                ) {
                    if section == "Publish" {
                        publishSettings
                    } else {
                        settings.disabled(running || busy)
                    }
                } action: {
                    if section == "Publish" {
                        Button(sending ? "Waiting for broker…" : "Publish message", action: publish)
                            .disabled(!running || busy || sending)
                    } else {
                        Button("Connect and inspect", systemImage: "link", action: connect)
                            .disabled(
                                running || busy || configuration.bootstrapServers.isEmpty
                                    || configuration.topic.isEmpty)
                    }
                }.frame(minWidth: 400, idealWidth: 460, maxWidth: 500)
                VStack(alignment: .leading) {
                    if let error { ToolProblem(message: error) }
                    ProtocolTimeline(
                        records: records, retainedBytes: bytes, emptyTitle: "No Kafka activity",
                        emptyDetail:
                            "Connect to inspect existing partitions from their current end.")
                }.padding(.leading, 12).frame(minWidth: 420)
            }
            Label(
                "Messages stay in this session. Connections may retry for five minutes. Each message can use 1 MiB. The timeline holds up to 1,000 records or 8 MiB.",
                systemImage: "lock"
            ).font(.caption).foregroundStyle(.secondary)
        }.padding(RillSpacing.sheet).frame(
            maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading
        ).rillToolControls()
            .onDisappear { stop() }
            .onChange(of: selection) { if selection != "Kafka" { stop() } }
    }
    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            brokerField("Bootstrap servers") {
                TextField(
                    "Comma-separated host:port pairs", text: $configuration.bootstrapServers
                )
                .font(.system(.body, design: .monospaced))
                .help("Enter a comma-separated list of host:port pairs.")
            }
            BrokerRequirement(
                value: configuration.bootstrapServers,
                instruction: "Enter a bootstrap server to connect.")
            HStack(alignment: .bottom, spacing: 12) {
                brokerField("Topic") {
                    TextField("Existing topic", text: $configuration.topic)
                }
                brokerField("Partition") {
                    TextField("All (up to 16)", text: $partition)
                        .accessibilityLabel("Partition, blank for all up to 16")
                }
            }
            BrokerRequirement(
                value: configuration.topic, instruction: "Enter an existing topic to inspect.")
            brokerField("Group ID") {
                TextField("Group ID", text: $configuration.groupID)
            }
            Text(
                "Rill discovers advertised brokers and reads from the end of each partition separately. It never commits offsets or balances a consumer group."
            ).font(.caption).foregroundStyle(.secondary)
            Divider()
            HStack(alignment: .bottom, spacing: 12) {
                brokerField("Security") {
                    RillSelect(
                        title: "Security", value: configuration.security.title,
                        selection: $configuration.security,
                        options: KafkaSecurity.allCases.map { ($0, $0.title) })
                }
                brokerField("Timeout (s)") {
                    TextField("Timeout", value: $configuration.timeout, format: .number)
                        .accessibilityLabel("Operation timeout in seconds")
                }.frame(width: RillControlWidth.number)
            }
            if configuration.security == .saslPlaintext || configuration.security == .saslTLS {
                if configuration.security == .saslPlaintext {
                    RillNotice(
                        text: "SASL over plaintext sends your credentials without TLS.",
                        icon: "lock.open")
                }
                brokerField("SASL/PLAIN username", term: configuration.security.title) {
                    TextField("Username", text: $configuration.username)
                }
                brokerField("Password") {
                    SecureField("Password or {{secret:name}}", text: $configuration.password)
                }
            }
        }
    }

    @ViewBuilder private var publishSettings: some View {
        LabeledContent("Topic") {
            Text(verbatim: configuration.topic).lineLimit(1).truncationMode(.middle)
                .font(.system(.body, design: .monospaced))
                .help(configuration.topic)
        }
        brokerField("Message key") {
            TextField("Optional UTF-8 message key", text: $key)
        }
        BrokerMessageMetadata(
            cloudEvent: $cloudEvent, eventSource: $eventSource, eventType: $eventType,
            contentType: $contentType)
        CodeEditor(
            text: $payload, contentType: "application/json", completions: [],
            label: "Kafka publish payload",
            requestHeader: .init(
                title: cloudEvent ? "Payload · JSON" : "Payload · UTF-8", icon: "curlybraces")
        ).frame(minHeight: 190)
        Text("Publishing waits for broker acknowledgement without retrying.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func connect() {
        var snapshot = configuration
        if !partition.isEmpty {
            guard let value = Int(partition), value >= 0, value <= Int(Int32.max) else {
                error = "Choose a nonnegative partition number or leave it blank."
                return
            }
            snapshot.partition = value
        } else {
            snapshot.partition = nil
        }
        let settings = snapshot
        let variables = WorkflowEngine.variables(in: store.environment)
        let secrets = NamedSecretResolver(catalog: store.workspace.namedSecrets ?? [])
        generation = UUID()
        let id = generation
        busy = true
        error = nil
        records = []
        bytes = 0
        status = "Connecting…"
        connectionTask = Task {
            defer {
                if generation == id {
                    busy = false
                    connectionTask = nil
                }
            }
            let worker = Task.detached {
                var resolved = settings
                func resolve(_ text: String) throws -> String {
                    try VariableExpansion.resolve(
                        text, values: variables, secretLookup: { try secrets.resolve($0) })
                }
                resolved.bootstrapServers = try resolve(resolved.bootstrapServers)
                resolved.topic = try resolve(resolved.topic)
                resolved.groupID = try resolve(resolved.groupID)
                resolved.username = try resolve(resolved.username)
                resolved.password = try resolve(resolved.password)
                return resolved
            }
            do {
                let resolved = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                guard generation == id else { return }
                try await session.start(
                    resolved, onRecord: { record in await MainActor.run { add(record, id: id) } })
            } catch {
                if generation == id {
                    running = false
                    status = "Disconnected"
                    self.error =
                        "Kafka connection did not complete. Check endpoint, topic, authentication and TLS settings."
                }
            }
        }
    }
    private func add(_ record: StreamRecord, id: UUID) {
        guard generation == id else { return }
        guard records.count < 1000, bytes <= 8 * 1024 * 1024 - record.data.count else {
            error = "Timeline limit reached. Disconnected. " + StreamObservation.gap.summary
            stop()
            return
        }
        records.append(record)
        bytes += record.data.count
        if record.kind == .open {
            running = true
            status = "Inspecting latest"
        }
        if record.kind == .error || record.kind == .close {
            running = false
            status = "Session ended"
        }
    }
    private func publish() {
        let data: Data
        let type: String?
        let messageKey = key.isEmpty ? nil : Data(key.utf8)
        let id = generation
        do {
            data =
                cloudEvent
                ? try CloudEvents.structured(source: eventSource, type: eventType, data: payload)
                : Data(payload.utf8)
            type = cloudEvent ? CloudEvents.contentType : (contentType.isEmpty ? nil : contentType)
        } catch {
            self.error = error.localizedDescription
            return
        }
        sending = true
        error = nil
        sendTask = Task {
            defer {
                if generation == id {
                    sending = false
                    sendTask = nil
                }
            }
            do { try await session.publish(data, key: messageKey, contentType: type) } catch {
                if generation == id {
                    self.error =
                        StreamObservation.unconfirmed.summary
                }
            }
        }
    }
    private func stop() {
        generation = UUID()
        let id = generation
        connectionTask?.cancel()
        connectionTask = nil
        sendTask?.cancel()
        sendTask = nil
        running = false
        busy = true
        sending = false
        status = "Disconnecting…"
        Task {
            await session.stop()
            if generation == id {
                busy = false
                status = "Disconnected"
            }
        }
    }
}
