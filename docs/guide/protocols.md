<!-- Generated from Sources/Rill/Resources/Help.json by scripts/handbook.py -->

# Protocols

[← Handbook](../README.md) · [Protocol support and limits](../FEATURES.md)

[GraphQL](protocols.md#write-a-graphql-query) · [Live streams](protocols.md#watch-a-live-stream) · [gRPC](protocols.md#call-a-grpc-service) · [Message brokers](protocols.md#connect-to-a-message-broker)

## Write a GraphQL query

Use the GraphQL tab to build a JSON POST request. A schema can help check names, fields and types.

1. Enter the endpoint, select GraphQL and turn on **Use GraphQL JSON POST**. Write the query and an operation name if needed.
2. Enter variables as a JSON object. Load a saved schema offline or explicitly request introspection from an authorized endpoint.
3. Use Control-Space for completion and Escape to dismiss it. Review validation messages.
4. Check the destination and Auth, then send. Inspect the response for both data and errors.

> [!NOTE]
> Automatic schema loading on endpoint changes is optional. Imports turn that setting off. Use Live Protocols for subscriptions.

<details>
<summary>Screenshot · Locate the GraphQL switch and editors</summary>

[![Use GraphQL JSON POST is off above the Query and Variables editors. Turn it on to send the query.](../images/graphql.png)](../images/graphql.png)

</details>

**Example for the chat preview**　“How do I use live streams?”

**Related**　[Watch a live stream](protocols.md#watch-a-live-stream) · [Check an API definition](test-and-automate.md#check-an-api-definition) · [Build and send a request](send-and-inspect.md#build-and-send-a-request)

## Watch a live stream

Live Protocols shows messages as they arrive for WebSocket, server-sent events and GraphQL subscriptions.

1. Select a request and verify its URL, authentication and TLS profile.
2. Open **Workspace tools** → Protocols → Live Protocols. Choose the protocol and connect.
3. Inspect the timeline. For binary WebSocket sends, provide base64. GraphQL subscriptions use graphql-transport-ws.
4. Disconnect to stop the session. Closing the tool also stops it.

> [!NOTE]
> The timeline is temporary and capped at 1,000 events or 8 MiB. SSE retry metadata does not trigger automatic replay.

**Example for the chat preview**　“Open Live Protocols”

**Related**　[Write a GraphQL query](protocols.md#write-a-graphql-query) · [Call a gRPC service](protocols.md#call-a-grpc-service) · [Connect to a message broker](protocols.md#connect-to-a-message-broker)

## Call a gRPC service

Use a local service definition or reflection to choose a method and prepare a Protobuf JSON message.

1. Open **Workspace tools** → Protocols → gRPC. Load .proto files and import folders, or a descriptor set.
2. For a trusted server, use grpcs or https for verified TLS. Use reflection if the service supports it.
3. Select the service, method and mode. Enter Protobuf JSON, metadata and a deadline. Choose Start.
4. For client streams use **Send**, then Finish sending. Cancel closes the call.

> [!NOTE]
> Metadata keys ending in -bin require base64. The message limit is 1 MiB. This tool uses system trust and does not use custom HTTP TLS profiles.

**Example for the chat preview**　“Open gRPC”

**Related**　[Watch a live stream](protocols.md#watch-a-live-stream) · [Fix certificate and mutual TLS errors](send-and-inspect.md#fix-certificate-and-mutual-tls-errors) · [Connect to a message broker](protocols.md#connect-to-a-message-broker)

## Connect to a message broker

Use Message Brokers to inspect or publish messages with a broker you are authorized to access.

1. Open **Workspace tools** → Protocols → Message Brokers. Select MQTT, AMQP or Kafka and review the connection and TLS settings.
2. For MQTT, use a filter to subscribe and a concrete topic to publish. QoS 0 confirms a write only.
3. For AMQP 0-9-1, use an existing queue. Consuming can acknowledge and remove messages.
4. For Kafka, inspect recent offsets without committing or joining a consumer group. Review the target before publishing.

> [!NOTE]
> Message settings and timelines are temporary. Use CloudEvents for structured JSON where supported. Work with a disposable test topic or queue first.

**Example for the chat preview**　“Open Message Brokers”

**Related**　[Watch a live stream](protocols.md#watch-a-live-stream) · [Call a gRPC service](protocols.md#call-a-grpc-service) · [Fix certificate and mutual TLS errors](send-and-inspect.md#fix-certificate-and-mutual-tls-errors)

---

[Back to chapter links](#protocols) · [All topics](../README.md)
