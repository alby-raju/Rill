import RillCore
import SwiftUI

struct BrokerWorkbenchView: View {
    var body: some View {
        TabView {
            MQTTAMQPWorkbenchView().tabItem {
                Label("MQTT / AMQP", systemImage: "antenna.radiowaves.left.and.right")
            }
            KafkaWorkbenchView().tabItem { Label("Kafka", systemImage: "arrow.triangle.branch") }
        }.rillSheetFrame(width: 1100, height: 810).tint(RillPalette.accent)
    }
}
struct MQTTAMQPWorkbenchView: View {
    @EnvironmentObject private var store: WorkbenchStore
    @PayloadTextSize private var payloadSize
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @ViewState<MQTTConfiguration> private var configuration = MQTTConfiguration()
    @ViewState<MQTTClient> private var mqtt = MQTTClient()
    @ViewState<AMQPClient> private var amqp = AMQPClient()
    @ViewState<String> private var protocolName = "MQTT"
    @ViewState<String> private var virtualHost = "/"
    @ViewState<String> private var filter = "events/#"
    @ViewState<String> private var topic = "events/example"
    @ViewState<MQTTQoS> private var qos = .atMostOnce
    @ViewState<Bool> private var retain = false
    @ViewState<String> private var payload = "{\"hello\":\"Rill\"}"
    @ViewState<String> private var contentType = "application/json"
    @ViewState<Bool> private var cloudEvent = false
    @ViewState<String> private var eventSource = "/rill"
    @ViewState<String> private var eventType = "app.rill.message"
    @ViewState<[StreamRecord]> private var timeline = []
    @ViewState<Int> private var retainedBytes = 0
    @ViewState<Bool> private var running = false
    @ViewState<Bool> private var busy = false
    @ViewState<Bool> private var sending = false
    @ViewState<StreamObservation?> private var lastPublish: StreamObservation?
    @ViewState<String> private var status = "Disconnected"
    @ViewState<String?> private var error: String?
    @ViewState<UUID> private var generation = UUID()
    @ViewState<Task<Void, Never>?> private var connectionTask: Task<Void, Never>?
    @ViewState<Task<Void, Never>?> private var sendTask: Task<Void, Never>?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: RillSpacing.controls) {
                RillToolHeading(
                    title: "Broker workbench", subtitle: "Subscribe and publish on MQTT or AMQP.",
                    icon: "antenna.radiowaves.left.and.right")
                Spacer()
                RillToolStatus(title: status, active: running)
                Button("Done") {
                    stop()
                    dismiss()
                }.keyboardShortcut(.cancelAction)
            }
            Text(
                "Explicit broker connections. mqtt/tcp use plaintext; mqtts/ssl and wss verify system TLS trust and hostname. ws/wss negotiate mqtt and preserve path/query. No automatic reconnect or redirects. AMQP uses existing queues only: consumption acknowledges received messages and can remove them from the queue. Default-exchange publishing requires broker confirms. Settings and message timelines are transient; passwords can use selected-environment or named-secret templates."
            ).font(.caption).foregroundStyle(.secondary)
            HSplitView {
                RillScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Connection", systemImage: "link").font(.headline)
                        RillSegments(
                            title: "Protocol", selection: $protocolName,
                            options: [("MQTT", "MQTT"), ("AMQP", "AMQP 0-9-1")]
                        ).disabled(running || busy)
                        connectionSettings.disabled(running || busy)
                        HStack(spacing: RillSpacing.controls) {
                            Button("Connect") { connect() }
                                .buttonStyle(RillButtonStyle(emphasis: .primary))
                                .disabled(running || busy)
                            Button("Disconnect") { stop() }.disabled(!running && !busy)
                        }
                        Divider()
                        Label("Subscribe", systemImage: "tray.and.arrow.down").font(.headline)
                        TextField(
                            protocolName == "MQTT"
                                ? "Subscription filter (wildcards allowed)"
                                : "Existing queue to consume", text: $filter)
                        Button("Subscribe and wait for broker acknowledgement") { subscribe() }
                            .disabled(!running || busy || sending)
                        Divider()
                        Label("Publish message", systemImage: "paperplane").font(.headline)
                        TextField(
                            protocolName == "MQTT"
                                ? "Concrete publish topic" : "Existing destination queue",
                            text: $topic)
                        if protocolName == "MQTT" {
                            HStack {
                                Text("Quality of service").foregroundStyle(.secondary)
                                Spacer()
                                RillSegments(
                                    title: "QoS", selection: $qos,
                                    options: MQTTQoS.allCases.map { ($0, String($0.rawValue)) }
                                ).frame(width: RillControlWidth.selector)
                            }
                            Toggle("Retain published message", isOn: $retain)
                        }
                        Toggle("Structured CloudEvent 1.0", isOn: $cloudEvent)
                        if cloudEvent {
                            TextField("CloudEvent source URI-reference", text: $eventSource)
                            TextField("CloudEvent type", text: $eventType)
                        } else {
                            TextField("Content type (MQTT 5 / AMQP)", text: $contentType)
                        }
                        Text("Payload (UTF-8; parsed JSON when CloudEvents is enabled)").font(
                            .caption)
                        CodeEditor(
                            text: $payload, contentType: "application/json", completions: [],
                            label: "Broker publish payload"
                        ).frame(minHeight: 180)
                        Button("Publish") { publish() }.disabled(!running || busy || sending)
                        if let lastPublish {
                            Text(lastPublish.summary).font(.caption.weight(.medium))
                        }
                        Text(
                            "QoS 0 confirms a local write; QoS 1/2 wait for broker acknowledgements. Separate subscription/publish destinations prevent accidentally publishing to a wildcard. Payloads cap at 1 MiB; sessions at five minutes, 1,000 events and 8 MiB retained data. MQTT 5 metadata is unavailable in 3.1.1."
                        ).font(.caption).foregroundStyle(.secondary)
                    }.padding(.trailing, 12)
                }.frame(minWidth: 390, idealWidth: 440, maxWidth: 500)
                VStack(alignment: .leading) {
                    if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                    Label("Session timeline", systemImage: "clock").font(.headline)
                    RillScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if timeline.isEmpty {
                                RillToolEmpty(
                                    title: "No broker activity",
                                    detail: "Connect and subscribe to see broker messages here.",
                                    icon: "waveform.path")
                            }
                            ForEach(timeline) { record in
                                if let fact = record.observation {
                                    Text(fact.summary).font(.callout.weight(.medium)).textSelection(
                                        .enabled)
                                }
                                Text(record.direction.rawValue + " · " + record.kind.rawValue).font(
                                    .caption
                                ).foregroundStyle(.secondary)
                                Text(
                                    String(decoding: record.data.prefix(65536), as: UTF8.self)
                                        + (record.data.count > 65536
                                            ? "\n(preview limited to 64 KiB)" : "")
                                ).font(.system(size: payloadSize, design: .monospaced))
                                    .textSelection(.enabled)
                                Divider()
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    }.defaultScrollAnchor(timeline.isEmpty ? .center : .topLeading, for: .alignment)
                        .rillToolPanel()
                    Text("\(timeline.count) events · \(retainedBytes) bytes retained").font(
                        .caption
                    ).foregroundStyle(.secondary)
                }.padding(.leading, 12).frame(minWidth: 400)
            }
        }.padding(RillSpacing.sheet).frame(
            maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading
        ).rillToolControls()
            .onDisappear { stop() }
            .onChange(of: protocolName) { _, value in
                stop()
                timeline = []
                lastPublish = nil
                retainedBytes = 0
                error = nil
                // The protocol switch also changes the destination.
                configuration.username = ""
                configuration.password = ""
                configuration.endpoint =
                    value == "AMQP" ? "amqp://localhost:5672" : "mqtt://localhost:1883"
                filter = value == "AMQP" ? "existing" : "events/#"
                topic = value == "AMQP" ? "existing" : "events/example"
            }
    }
    private var connectionSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Broker endpoint", text: $configuration.endpoint)
                .font(.system(.body, design: .monospaced))
            if protocolName == "MQTT" {
                HStack {
                    Text("MQTT version").foregroundStyle(.secondary)
                    Spacer()
                    RillSelect(
                        title: "MQTT version", value: configuration.version.rawValue,
                        selection: $configuration.version,
                        options: MQTTVersion.allCases.map { ($0, $0.rawValue) }
                    ).frame(width: RillControlWidth.selector)
                }
                TextField("Client identifier", text: $configuration.clientID)
            } else {
                TextField("Virtual host", text: $virtualHost)
            }
            TextField("Username", text: $configuration.username)
            SecureField("Password or {{secret:name}}", text: $configuration.password)
            HStack {
                Text("Operation timeout (seconds)").foregroundStyle(.secondary)
                Spacer()
                TextField("Timeout", value: $configuration.timeout, format: .number).frame(
                    width: RillControlWidth.number)
            }
        }
    }
    private func connect() {
        let resolver = NamedSecretResolver(catalog: store.workspace.namedSecrets ?? [])
        let values = WorkflowEngine.variables(in: store.environment)
        let snapshot = configuration
        let selectedProtocol = protocolName
        let vhost = virtualHost
        generation = UUID()
        let id = generation
        timeline = []
        lastPublish = nil
        retainedBytes = 0
        error = nil
        busy = true
        status = "Connecting…"
        connectionTask = Task {
            defer {
                if generation == id {
                    busy = false
                    connectionTask = nil
                }
            }
            let worker = Task.detached {
                var settings = snapshot
                func resolve(_ text: String) throws -> String {
                    try VariableExpansion.resolve(
                        text, values: values, secretLookup: { try resolver.resolve($0) })
                }
                settings.endpoint = try resolve(settings.endpoint)
                settings.username = try resolve(settings.username)
                settings.password = try resolve(settings.password)
                settings.clientID = try resolve(settings.clientID)
                return settings
            }
            do {
                let settings = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                try Task.checkCancellation()
                guard generation == id else { return }
                if selectedProtocol == "AMQP" {
                    var config = AMQPConfiguration()
                    config.endpoint = settings.endpoint
                    config.username = settings.username
                    config.password = settings.password
                    config.virtualHost = vhost
                    config.timeout = settings.timeout
                    try await amqp.connect(
                        config,
                        onEvent: { event in await MainActor.run { receiveAMQP(event, id: id) } })
                } else {
                    try await mqtt.connect(
                        settings,
                        onEvent: { event in await MainActor.run { receive(event, id: id) } })
                }
            } catch {
                if generation == id {
                    status = "Disconnected"
                    running = false
                    self.error = "Broker connection did not complete. " + error.localizedDescription
                }
            }
        }
    }
    private func receiveAMQP(_ event: AMQPEvent, id: UUID) {
        guard generation == id else { return }
        switch event {
        case .connected:
            running = true
            status = "Connected"
            add(.system, .open, Data("AMQP connected".utf8))
        case .delivery(let message):
            let metadata =
                "Routing key: \(message.routingKey) · redelivered \(message.redelivered)\nContent-Type: \(message.contentType ?? "(absent)")\n"
            add(.inbound, .text, Data(metadata.utf8) + message.payload, event.observation)
        case .acknowledged: add(.system, .text, Data("Publish confirmed by broker".utf8))
        case .error(let message):
            error = message
            add(.system, .error, Data(message.utf8))
        case .closed:
            running = false
            status = "Disconnected"
            add(.system, .close, Data("AMQP closed".utf8), event.observation)
        }
    }

    private func receive(_ event: BrokerSessionEvent, id: UUID) {
        guard generation == id else { return }
        switch event {
        case .connected:
            running = true
            status = "Connected"
            add(.system, .open, Data("MQTT connected".utf8))
        case .message(let message):
            let metadata =
                "Topic: \(message.destination) · QoS \(message.qos.rawValue) · retained \(message.retained)\nContent-Type: \(message.contentType ?? "(absent)")\n"
            add(.inbound, .text, Data(metadata.utf8) + message.payload, event.observation)
        case .acknowledged(let message): add(.system, .text, Data(message.utf8))
        case .error(let message):
            error = message
            add(.system, .error, Data(message.utf8))
        case .closed:
            running = false
            status = "Disconnected"
            add(.system, .close, Data("MQTT closed".utf8), event.observation)
        }
    }
    private func add(
        _ direction: StreamDirection, _ kind: StreamKind, _ data: Data,
        _ observation: StreamObservation? = nil
    ) {
        guard timeline.count < 1000, retainedBytes <= 8 * 1024 * 1024 - data.count else {
            error = "Timeline limit reached. Disconnected. " + StreamObservation.gap.summary
            stop()
            return
        }
        timeline.append(
            StreamRecord(direction: direction, kind: kind, data: data, observation: observation))
        retainedBytes += data.count
    }
    private func subscribe() {
        let filter = filter
        let qos = qos
        let id = generation
        let isAMQP = protocolName == "AMQP"
        sending = true
        sendTask = Task {
            defer {
                if generation == id {
                    sending = false
                    sendTask = nil
                }
            }
            do {
                if isAMQP {
                    try await amqp.consume(queue: filter)
                } else {
                    try await mqtt.subscribe(filter, qos: qos)
                }
            } catch { if generation == id { self.error = error.localizedDescription } }
        }
    }
    private func publish() {
        let topic = topic
        let qos = qos
        let retain = retain
        let id = generation
        let isAMQP = protocolName == "AMQP"
        let data: Data
        let type: String?
        do {
            data =
                cloudEvent
                ? try CloudEvents.structured(source: eventSource, type: eventType, data: payload)
                : Data(payload.utf8)
            type = cloudEvent ? CloudEvents.contentType : (contentType.isEmpty ? nil : contentType)
            guard isAMQP || configuration.version == .v5 || type == nil else {
                throw BrokerError.configuration
            }
        } catch {
            self.error = error.localizedDescription
            return
        }
        lastPublish = .unconfirmed
        sending = true
        sendTask = Task {
            defer {
                if generation == id {
                    sending = false
                    sendTask = nil
                }
            }
            do {
                if isAMQP {
                    try await amqp.publish(queue: topic, payload: data, contentType: type)
                } else {
                    try await mqtt.publish(
                        topic: topic, payload: data, qos: qos, retain: retain, contentType: type,
                        payloadIsUTF8: true)
                }
                if generation == id {
                    lastPublish = isAMQP ? .brokerConfirmed : .mqttPublishCompleted(qos: qos)
                }
            } catch {
                if generation == id {
                    lastPublish = .unconfirmed
                    self.error = error.localizedDescription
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
        busy = true
        running = false
        sending = false
        status = "Disconnecting…"
        Task {
            await mqtt.stop()
            await amqp.stop()
            if generation == id {
                busy = false
                status = "Disconnected"
            }
        }
    }
}
