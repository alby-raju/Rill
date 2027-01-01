import RillCore
import SwiftUI

struct BrokerRequirement: View {
    let value: String
    let instruction: String
    var body: some View {
        if value.isEmpty {
            Label(instruction, systemImage: "exclamationmark.circle")
                .font(.callout).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
        }
    }
}

struct BrokerWorkbenchView: View {
    @ViewState private var selection = "MQTT / AMQP"

    var body: some View {
        // Retain unsent messages and form edits when switching workbenches.
        // Each pane disconnects on deselection and can only interact while visible.
        ZStack {
            MQTTAMQPWorkbenchView(selection: $selection)
                .brokerPane(visible: selection == "MQTT / AMQP")
            KafkaWorkbenchView(selection: $selection)
                .brokerPane(visible: selection == "Kafka")
        }.rillSheetFrame(width: 1100, height: 810)
    }
}

private extension View {
    func brokerPane(visible: Bool) -> some View {
        opacity(visible ? 1 : 0).allowsHitTesting(visible).disabled(!visible)
            .accessibilityHidden(!visible)
    }
}

struct BrokerHeading: View {
    @SwiftUI.Environment(\.dismiss) private var dismiss
    @Binding var selection: String
    let status: String
    let running: Bool
    let working: Bool
    let stop: () -> Void
    var guide: RillGuide = .kafka

    var body: some View {
        HStack(spacing: RillSpacing.controls) {
            RillToolHeading(
                title: "Broker workbench",
                subtitle: selection == "Kafka"
                    ? "Inspect topic partitions and publish messages."
                    : "Subscribe and publish on MQTT or AMQP.",
                icon: "antenna.radiowaves.left.and.right", artwork: .broker, guide: guide)
            Spacer(minLength: 4)
            if working {
                ProgressView().controlSize(.small).accessibilityLabel("Waiting for broker")
            }
            RillToolStatus(title: status, active: running)
            RillTabs(titles: ["MQTT / AMQP", "Kafka"], selection: $selection)
                .fixedSize(horizontal: true, vertical: false)
                .help("Switching disconnects the current session and keeps your message draft.")
            RillDialogCloseButton {
                stop()
                dismiss()
            }.keyboardShortcut(.cancelAction)
        }
    }
}

/// Keep actions in reach even when authentication settings or a long payload need scrolling.
struct BrokerEditor<Fields: View, Action: View>: View {
    @Binding var section: String
    let sections: [String]
    let running: Bool
    let busy: Bool
    let stop: () -> Void
    @ViewBuilder var fields: () -> Fields
    @ViewBuilder var action: () -> Action

    var body: some View {
        VStack(alignment: .leading, spacing: RillSpacing.controls) {
            RillSegments(
                title: "Broker controls", selection: $section,
                options: sections.map { ($0, $0) },
                icons: [
                    "Connection": "link", "Subscribe": "tray.and.arrow.down",
                    "Publish": "paperplane",
                ])
            VStack(spacing: 12) {
                RillScrollView {
                    VStack(alignment: .leading, spacing: 12, content: fields)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, 4)
                }.id(section)
                RillToolFooter {
                    action().buttonStyle(RillButtonStyle(emphasis: .primary))
                    Spacer(minLength: 4)
                    if !running && !busy && section != "Connection" {
                        Button("Set up connection") { section = "Connection" }
                    } else {
                        Button("Disconnect", systemImage: "stop.fill", action: stop)
                            .disabled(!running && !busy)
                    }
                }
            }.padding(RillSpacing.section).rillToolPanel()
        }.padding(.trailing, 12)
    }
}

@MainActor func brokerField<Content: View>(
    _ title: String, term: String? = nil, @ViewBuilder content: () -> Content
) -> some View {
    VStack(alignment: .leading, spacing: 6) {
        Text(title).font(.callout.weight(.medium)).rillExplain(term ?? title)
        content()
    }.frame(maxWidth: .infinity, alignment: .leading)
}

struct BrokerMessageMetadata: View {
    @Binding var cloudEvent: Bool
    @Binding var eventSource: String
    @Binding var eventType: String
    @Binding var contentType: String

    var body: some View {
        Toggle("Structured CloudEvent 1.0", isOn: $cloudEvent)
            .rillExplain("Structured CloudEvent 1.0")
        if cloudEvent {
            brokerField("CloudEvent source", term: "Structured CloudEvent 1.0") {
                TextField("Source URI-reference", text: $eventSource)
            }
            brokerField("CloudEvent type", term: "Structured CloudEvent 1.0") {
                TextField("Event type", text: $eventType)
            }
        } else {
            brokerField("Content type") {
                TextField("Content type", text: $contentType)
            }
        }
    }
}

struct MQTTAMQPWorkbenchView: View {
    @Binding var selection: String
    @EnvironmentObject private var store: WorkbenchStore
    @ViewState<MQTTConfiguration> private var configuration = MQTTConfiguration()
    @ViewState<MQTTClient> private var mqtt = MQTTClient()
    @ViewState<AMQPClient> private var amqp = AMQPClient()
    @ViewState<String> private var protocolName = "MQTT"
    @ViewState private var section = "Connection"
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
            if selection == "MQTT / AMQP" {
                BrokerHeading(
                    selection: $selection, status: status, running: running,
                    working: busy || sending,
                    stop: { stop() }, guide: protocolName == "MQTT" ? .mqtt : .amqp)
            }
            HSplitView {
                BrokerEditor(
                    section: $section, sections: ["Connection", "Subscribe", "Publish"],
                    running: running, busy: busy, stop: stop
                ) {
                    switch section {
                    case "Subscribe": subscriptionSettings
                    case "Publish": publishSettings
                    default: connectionSettings.disabled(running || busy)
                    }
                } action: {
                    switch section {
                    case "Subscribe":
                        Button(protocolName == "AMQP" ? "Consume and acknowledge" : "Subscribe") {
                            subscribe()
                        }.disabled(!running || busy || sending || filter.isEmpty)
                    case "Publish":
                        Button("Publish", systemImage: "paperplane", action: publish)
                            .disabled(!running || busy || sending || topic.isEmpty)
                    default:
                        Button("Connect", systemImage: "link", action: connect)
                            .disabled(running || busy || configuration.endpoint.isEmpty)
                    }
                }.frame(minWidth: 390, idealWidth: 440, maxWidth: 500)
                VStack(alignment: .leading) {
                    if let error { ToolProblem(message: error) }
                    ProtocolTimeline(
                        records: timeline, retainedBytes: retainedBytes,
                        emptyTitle: "No broker activity",
                        emptyDetail: "Connect and subscribe to see broker messages here.")
                }.padding(.leading, 12).frame(minWidth: 400)
            }
            Label(
                "Messages stay in this session. Sessions last up to five minutes. Each message can use 1 MiB. The timeline holds up to 1,000 events or 8 MiB.",
                systemImage: "lock"
            ).font(.caption).foregroundStyle(.secondary)
        }.padding(RillSpacing.sheet).frame(
            maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading
        ).rillToolControls()
            .onDisappear { stop() }
            .onChange(of: selection) { if selection != "MQTT / AMQP" { stop() } }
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
    private var supportsMetadata: Bool {
        protocolName == "AMQP" || configuration.version == .v5
    }
    private var connectionSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom, spacing: 12) {
                brokerField("Protocol", term: protocolName == "MQTT" ? "MQTT" : "AMQP 0-9-1") {
                    RillSelect(
                        title: "Protocol", value: protocolName == "MQTT" ? "MQTT" : "AMQP 0-9-1",
                        selection: $protocolName,
                        options: [("MQTT", "MQTT"), ("AMQP", "AMQP 0-9-1")])
                }
                if protocolName == "MQTT" {
                    brokerField("MQTT version", term: "MQTT") {
                        RillSelect(
                            title: "MQTT version", value: configuration.version.rawValue,
                            selection: $configuration.version,
                            options: MQTTVersion.allCases.map { ($0, $0.rawValue) })
                    }
                } else {
                    brokerField("Virtual host") {
                        TextField("Virtual host", text: $virtualHost)
                    }
                }
            }
            brokerField("Broker endpoint") {
                TextField("Broker endpoint", text: $configuration.endpoint)
                    .font(.system(.body, design: .monospaced))
            }
            BrokerRequirement(
                value: configuration.endpoint, instruction: "Enter a broker endpoint to connect.")
            Text(
                protocolName == "MQTT"
                    ? "mqtt, tcp and ws use plaintext. mqtts, ssl and wss verify system trust and the hostname. Rill does not redirect or reconnect."
                    : "amqp uses plaintext. Use amqps for TLS. Rill publishes to existing queues through the default exchange and waits for confirmation."
            ).font(.caption).foregroundStyle(.secondary)
            if protocolName == "MQTT" {
                brokerField("Client ID") {
                    TextField("Client identifier", text: $configuration.clientID)
                }
            }
            Divider()
            brokerField("Username") {
                TextField("Username", text: $configuration.username)
            }
            brokerField("Password") {
                SecureField("Password or {{secret:name}}", text: $configuration.password)
            }
            HStack {
                Text("Operation timeout (seconds)").font(.callout.weight(.medium))
                Spacer()
                TextField("Timeout", value: $configuration.timeout, format: .number)
                    .frame(width: RillControlWidth.number)
                    .accessibilityLabel("Operation timeout in seconds")
            }
        }
    }

    private var qualityOfService: some View {
        HStack {
            Text("Quality of service").font(.callout.weight(.medium))
                .rillExplain("Quality of service")
            Spacer()
            RillSegments(
                title: "QoS", selection: $qos,
                options: MQTTQoS.allCases.map { ($0, String($0.rawValue)) }
            ).frame(width: RillControlWidth.selector)
        }.help("The chosen QoS applies to both subscriptions and published messages.")
    }

    @ViewBuilder private var subscriptionSettings: some View {
        brokerField(protocolName == "MQTT" ? "Subscription filter" : "Existing queue") {
            TextField(
                protocolName == "MQTT" ? "Topic filter" : "Existing queue to consume",
                text: $filter
            ).font(.system(.body, design: .monospaced))
        }
        BrokerRequirement(
            value: filter,
            instruction: protocolName == "MQTT"
                ? "Enter a topic filter to subscribe." : "Enter the queue to consume.")
        if protocolName == "AMQP" {
            RillNotice(
                text:
                    "Consuming acknowledges received messages and can remove them from the queue.",
                icon: "tray.and.arrow.down")
        } else {
            Text("Use + for one topic level or # for all remaining levels.")
                .font(.caption).foregroundStyle(.secondary)
            qualityOfService
            Text("The same QoS applies when you publish.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var publishSettings: some View {
        brokerField(
            protocolName == "MQTT" ? "Publish topic" : "Destination queue",
            term: protocolName == "MQTT" ? "MQTT" : "AMQP 0-9-1"
        ) {
            TextField(
                protocolName == "MQTT" ? "Topic without wildcards" : "Existing destination queue",
                text: $topic
            ).font(.system(.body, design: .monospaced))
        }
        BrokerRequirement(
            value: topic,
            instruction: protocolName == "MQTT"
                ? "Enter a topic to publish." : "Enter the destination queue to publish.")
        if protocolName == "MQTT" {
            qualityOfService
            Text(
                "QoS 0 confirms a local write. QoS 1 and 2 wait for the broker. The same QoS applies when you subscribe."
            )
            .font(.caption).foregroundStyle(.secondary)
            Toggle("Retain published message", isOn: $retain)
                .rillExplain("Retain published message")
        }
        if supportsMetadata {
            BrokerMessageMetadata(
                cloudEvent: $cloudEvent, eventSource: $eventSource, eventType: $eventType,
                contentType: $contentType)
        } else {
            Text("MQTT 3.1.1 sends a plain payload. Use MQTT 5 for message metadata.")
                .font(.caption).foregroundStyle(.secondary)
        }
        CodeEditor(
            text: $payload, contentType: "application/json", completions: [],
            label: "Broker publish payload",
            requestHeader: .init(
                title: cloudEvent && supportsMetadata ? "Payload · JSON" : "Payload · UTF-8",
                icon: "curlybraces")
        ).frame(minHeight: 180)
        if let lastPublish {
            Text(lastPublish.summary).font(.caption.weight(.medium))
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
        error = nil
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
        error = nil
        let topic = topic
        let qos = qos
        let retain = retain
        let id = generation
        let isAMQP = protocolName == "AMQP"
        let data: Data
        let type: String?
        do {
            data =
                supportsMetadata && cloudEvent
                ? try CloudEvents.structured(source: eventSource, type: eventType, data: payload)
                : Data(payload.utf8)
            type =
                supportsMetadata
                ? (cloudEvent ? CloudEvents.contentType : (contentType.isEmpty ? nil : contentType))
                : nil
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
