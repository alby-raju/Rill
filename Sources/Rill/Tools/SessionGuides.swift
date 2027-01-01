extension RillGuide {
    static let collectionRun = RillGuide(
        "runner",
        "How do I run a collection?",
        "Run a group of requests in order and check the results together. Each attempt sends a real request.",
        "Check the collection and active environment. Start with one iteration and no retries.",
        "Use Delay to space requests. Execution limit caps attempts, including retries.",
        "Choose Run collection. Review failed checks before repeating a request that changes data.")

    static let matrixRun = RillGuide(
        "runner",
        "How do I compare servers?",
        "A matrix repeats one collection with a separate set of variables for each environment.",
        "Check each server in the request editor before running. Then choose the collection here.",
        "Select two test environments. Start with one concurrent environment and one iteration.",
        "Choose Run matrix. Compare the same step across both sets of results.")

    static let loadTest = RillGuide(
        "runner",
        "How do I measure response times?",
        "Repeat one request against a server you have permission to load test.",
        "Choose a read-only request and verify its environment. Start with just a few requests.",
        "Concurrency limits simultaneous requests. Ramp spreads their starts over time.",
        "Choose Run load test. Review errors and slow responses before increasing the load.")

    static let cookies = RillGuide(
        "cookies",
        "Where do cookies come from?",
        "Servers return cookies in a Set-Cookie header. Rill can reuse matching cookies during this session.",
        "Send a request to a test endpoint that sets a cookie, then search for its domain or name.",
        "Use Current request to check which cookies match the selected URL.",
        "Keep values hidden when sharing your screen. Check for a manual Cookie header if a session behaves unexpectedly."
    )

    static let mocks = RillGuide(
        "mocks",
        "How do I test without a backend?",
        "A mock server returns a reply you define on this Mac.",
        "Choose New project, then Add route. Set GET /health and a 200 response. Rill picks a free port.",
        "Choose Start, then Copy URL. In a GET request, paste the URL and append /health.",
        "Send it, go back to Routes and open Calls. Choose Stop when finished. Closing this window leaves the server running."
    )

    static let history = RillGuide(
        "history",
        "What changed between replies?",
        "History lets you revisit a response without sending the request again.",
        "Send the same request twice, then find both entries by name.",
        "Compare two retained JSON bodies to see which values changed.",
        "For future sessions, review Snapshots in Settings. Keeping response bodies can save private data."
    )

    static let websocket = RillGuide(
        "streams",
        "How do I exchange live messages?",
        "A WebSocket keeps one connection open for messages in both directions.",
        "Review the selected request’s headers and Auth. Check the ws or wss destination before connecting.",
        "Choose Connect. Send text or base64 data, or use Ping to check the connection.",
        "Watch the timeline, then Disconnect. Choose Server-sent events for a one-way feed.")

    static let sse = RillGuide(
        "streams",
        "How do I watch an SSE feed?",
        "Server-sent events stream updates from a single HTTP request. There is no message to compose.",
        "Use a request with the right Auth and headers. Check the destination before sharing them.",
        "Enter the HTTP or HTTPS stream URL and choose Connect. The server should return text/event-stream.",
        "Watch the timeline as events arrive. Disconnect to finish. If the feed ends, reconnect manually."
    )

    static let subscription = RillGuide(
        "streams",
        "How do I follow a GraphQL event?",
        "A subscription streams results for the selected GraphQL query over a WebSocket.",
        "Select a GraphQL request with a subscription operation and its variables.",
        "Check the ws or wss endpoint and headers. Add a connection_init object if required.",
        "Choose Connect and watch for results. The server must support graphql-transport-ws.")

    static let grpc = RillGuide(
        "grpc",
        "How do I call a service?",
        "gRPC uses a service definition to turn your JSON input into a Protobuf message.",
        "Enter the server address. Use grpcs for TLS.",
        "Load a .proto file or descriptor set, or use reflection if the server offers it.",
        "Select a method, check the input and metadata, then start the call. Review messages and status."
    )

    static let mqtt = RillGuide(
        "brokers",
        "How do I follow an MQTT topic?",
        "A broker routes messages to subscribers. For ActiveMQ, ask for an enabled MQTT listener and its version.",
        "Enter that listener’s address and credentials, then Connect. Use a dedicated test topic.",
        "In Subscribe, try events/# to watch matching topics.",
        "In Publish, send a test message to events/example and check the timeline. Disconnect when done."
    )

    static let amqp = RillGuide(
        "brokers",
        "How do I read a test queue?",
        "This connection requires AMQP 0-9-1. An AMQP 1.0 endpoint is incompatible.",
        "Ask for a disposable queue and the correct broker endpoint, virtual host and credentials.",
        "Connect and enter the existing queue in Subscribe. Consuming acknowledges messages and can remove them.",
        "Use Publish only after confirming the destination queue.")

    static let kafka = RillGuide(
        "brokers",
        "How do I watch a Kafka topic?",
        "Inspect new records from the end of each partition without committing offsets.",
        "Enter the bootstrap servers and existing topic. Check connection security and credentials.",
        "Choose Connect and inspect. New messages appear in the timeline.",
        "To test publishing, verify the topic and partition first. Disconnect when done.")

    static let api = RillGuide(
        "api",
        "Where do I start with OpenAPI?",
        "An API definition describes the operations, inputs and responses a service supports.",
        "Drop a JSON or YAML file, paste the text or enter an address. Try the sample to explore offline.",
        "Pick a request and choose Check example to test the sample response offline.",
        "Choose Set up this request or Set up all requests. Review the server, sign in if needed and save. Choose Send when ready."
    )

    static let schema = RillGuide(
        "api",
        "Does my JSON match the schema?",
        "A schema describes the keys, types and values a document may contain.",
        "Enter a schema and a sample JSON instance. Try requiring an object, then compare {} and [].",
        "Choose Validate instance or use the current response to check an actual reply.",
        "Read the reported paths and unsupported rules before relying on the result.")

    static let apiMocks = RillGuide(
        "api",
        "How do I turn examples into routes?",
        "Mock routes let you exercise an API definition with sample responses on your Mac.",
        "Start a new project here or generate one from an operation in Definitions.",
        "Choose a route to check its path, status code and response body.",
        "Start the mock project and send a test request to its local address.")

    static let inspection = RillGuide(
        "api",
        "Will inspection send anything?",
        "You can inspect a response you already have or explicitly send new requests.",
        "Use Inspect current response headers to review the last reply locally.",
        "For an active probe, check the target, method and sample count. Only use an authorized test service.",
        "Choose Send explicit probe requests only when ready for network traffic.")
}
