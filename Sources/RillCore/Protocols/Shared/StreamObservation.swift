import Foundation

/// Orthogonal to timeline data. Generated only at the corresponding protocol decision,
/// never reconstructed from an arbitrary payload, metadata field or displayed status.
public enum StreamObservation: Equatable, Sendable {
    case webSocketFrame(inbound: Bool)
    case serverEvent
    case subscriptionResult(data: Bool, errors: Bool)
    case subscriptionError
    case grpcStatus(code: Int?, trailers: Bool)
    case mqttMessage(qos: MQTTQoS, retained: Bool)
    case amqpDelivery(redelivered: Bool)
    case kafkaMessage(partition: Int, offset: Int, acknowledged: Bool)
    case localWrite, brokerConfirmed, unconfirmed, disconnected, gap

    public static func mqttPublishCompleted(qos: MQTTQoS) -> Self {
        qos == .atMostOnce ? .localWrite : .brokerConfirmed
    }

    public var summary: String {
        switch self {
        case .webSocketFrame(true): "Frame received. Application outcome is unknown."
        case .webSocketFrame(false): "Local send completed. Remote processing is unknown."
        case .serverEvent: "Event received. Earlier or missing events cannot be inferred."
        case .subscriptionResult(let data, let errors):
            if errors {
                data ? "GraphQL returned data and errors." : "GraphQL returned errors."
            } else {
                "GraphQL result received. No errors reported in this event."
            }
        case .subscriptionError: "GraphQL reported an operation error."
        case .grpcStatus(let code, let trailers):
            if let code {
                "gRPC status \(code)" + (code == 0 ? " (OK)." : ".")
                    + (trailers ? " Trailers observed." : " Trailers unavailable.")
            } else {
                "No final gRPC status recorded. Call outcome is unknown."
            }
        case .mqttMessage(let qos, let retained):
            "Received MQTT QoS \(qos.rawValue)" + (retained ? " retained message." : " message.")
                + " Downstream processing is unknown."
        case .amqpDelivery(let redelivered):
            (redelivered ? "AMQP redelivery." : "AMQP delivery.")
                + " Downstream processing is unknown."
        case .kafkaMessage(let partition, let offset, let acknowledged):
            (acknowledged ? "Broker confirmed publication." : "Record received.")
                + " Partition \(partition) · offset \(offset). Downstream processing is unknown."
        case .localWrite: "Local write only. No broker confirmation at QoS 0."
        case .brokerConfirmed: "Broker confirmed publication. Downstream processing is unknown."
        case .unconfirmed: "No confirmation recorded. Check broker state before publishing again."
        case .disconnected: "Connection ended. Further delivery is unknown."
        case .gap: "Partial timeline. Unobserved events are unknown."
        }
    }
}

extension AMQPEvent {
    public var observation: StreamObservation? {
        switch self {
        case .delivery(let message): .amqpDelivery(redelivered: message.redelivered)
        case .acknowledged: .brokerConfirmed
        case .closed, .error: .disconnected
        case .connected: nil
        }
    }
}

extension BrokerSessionEvent {
    public var observation: StreamObservation? {
        switch self {
        case .message(let message): .mqttMessage(qos: message.qos, retained: message.retained)
        case .closed: .disconnected
        // This unstructured event can refer to a subscription, QoS 0 write or a confirm.
        // Only the completion of the specific publish operation can disambiguate it.
        case .connected, .acknowledged, .error: nil
        }
    }
}
