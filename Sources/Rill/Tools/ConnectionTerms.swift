extension RillTerm {
    static let connectionTerms: [RillTerm] = [
        // Live protocols
        .init(
            "streams", "WebSocket",
            "One open connection lets you and the server send messages to each other.",
            "Use it to send a chat message and watch replies arrive. Check the destination before connecting because Rill includes the selected request’s headers and authentication.",
            aliases: ["WS", "WSS"]),
        .init(
            "streams", "Server-sent events",
            "A server keeps an HTTP response open and sends updates as they happen.",
            "Connect to a feed to watch job progress. If the feed ends, choose Connect again to resume listening.",
            aliases: ["SSE", "text/event-stream"]),
        .init(
            "streams", "GraphQL subscription",
            "A subscription asks the server to send fresh results whenever a matching event happens.",
            "Select the request with your subscription query and variables. The server must support graphql-transport-ws.",
            aliases: ["graphql-transport-ws"]),
        .init(
            "streams", "connection_init",
            "The first GraphQL message introduces the client to the server after the WebSocket opens.",
            "Leave the payload empty unless the service asks for extra details. If it needs a token, reference a named secret in the JSON object.",
            aliases: ["Connection initialization"]),
        .init(
            "streams", "Base64 binary",
            "Base64 represents bytes as text. Rill decodes that text and sends the original bytes in a binary message.",
            "Use this when the server expects binary data. Choose Text if it expects the Base64 characters themselves.",
            aliases: ["Base64 data"]),
        .init(
            "streams", "Ping",
            "A small WebSocket message asks the other end to confirm it is still responding.",
            "Try it when the timeline is quiet. A reply confirms the connection can carry messages.",
            aliases: ["Pong"]),

        // gRPC
        .init(
            "grpc", "Discover by reflection",
            "Rill contacts the gRPC server and asks which services, methods and message formats it supports.",
            "If the server has reflection disabled, load a .proto file or a compiled descriptor set from disk.",
            aliases: ["Server reflection", "Descriptor set", "Load schema…"]),
        .init(
            "grpc", "Call metadata",
            "These key and value pairs travel with a gRPC call, much like headers on an HTTP request.",
            "Use lowercase keys for details such as a request ID. For keys ending in -bin, enter a Base64 value.",
            aliases: ["gRPC metadata"]),
        .init(
            "grpc", "Deadline (seconds)",
            "This limits how long a gRPC call can take, including time spent streaming messages.",
            "Allow enough time for the last expected reply. A short deadline can end a stream that is still receiving data.",
            aliases: ["Deadline"]),
        .init(
            "grpc", "Call mode",
            "A unary method takes one message and returns one. In a streaming method, the client, server or both can send several messages.",
            "Filter the service catalog by mode. For client streaming, choose Finish sending after the last message so the server can finish its reply.",
            aliases: [
                "Unary", "Client streaming", "Server streaming", "Bidirectional", "Finish sending",
            ]),

        // Message brokers
        .init(
            "brokers", "MQTT",
            "Publishers send messages to named topics. A broker forwards them to clients that subscribe to matching topics.",
            "For ActiveMQ, use an enabled MQTT listener. Match its supported version, either 3.1.1 or 5.0.",
            aliases: ["MQTT version", "ActiveMQ", "Publish topic"]),
        .init(
            "brokers", "AMQP 0-9-1",
            "Rill uses this messaging protocol to send to and consume from existing queues.",
            "Confirm that the broker accepts 0-9-1. An endpoint that only supports AMQP 1.0 cannot handle these connections.",
            aliases: ["AMQP", "Destination queue"]),
        .init(
            "brokers", "Virtual host",
            "A virtual host groups queues and permissions inside an AMQP broker. Different virtual hosts can have queues with the same name.",
            "Use the virtual host assigned to your test account. Check it if a queue you expect is missing.",
            aliases: ["Vhost"]),
        .init(
            "brokers", "Existing queue",
            "Subscribing consumes messages from this AMQP queue. Rill acknowledges received messages, which can remove them from the queue.",
            "Use a dedicated test queue so you don’t take messages meant for another application.",
            aliases: ["Existing queue to consume", "Acknowledgement"]),
        .init(
            "brokers", "Quality of service",
            "Rill uses this MQTT setting for both subscribing and publishing. Level 0 sends once without confirmation. Level 1 can deliver duplicates. Level 2 checks for duplicates on that connection.",
            "Use 0 for frequent readings where a missed update is acceptable. Levels 1 and 2 wait for broker confirmation when publishing.",
            aliases: ["QoS"]),
        .init(
            "brokers", "Subscription filter",
            "This pattern chooses which MQTT topics you receive. A plus sign matches one level and # matches all remaining levels.",
            "Use events/+ for events/orders or events/returns. Use events/# to include deeper topics such as events/orders/new.",
            aliases: ["Topic filter", "Wildcard"]),
        .init(
            "brokers", "Retain published message",
            "This asks the MQTT broker to keep the latest message on a topic and deliver it to future subscribers.",
            "Use it for a device’s current state. Leave it off for one-time test messages that could mislead a later subscriber.",
            aliases: ["Retained message"]),
        .init(
            "brokers", "Structured CloudEvent 1.0",
            "Rill wraps your JSON in a standard event format with a source, type, unique ID and timestamp.",
            "Use it when the receiving app expects CloudEvents. The source identifies where the event happened and the type describes what happened.",
            aliases: ["CloudEvent source", "CloudEvent type", "CloudEvents"]),
        .init(
            "brokers", "Bootstrap servers",
            "Rill contacts these initial Kafka brokers to discover the rest of the cluster.",
            "Enter each broker’s host and port, with commas between brokers. Your Mac must also be able to reach the addresses the cluster returns.",
            aliases: ["Kafka"]),
        .init(
            "brokers", "Partition",
            "Kafka splits a topic into separate ordered lists of records called partitions. Rill starts at the current end of each selected list.",
            "Leave this blank to watch all partitions. If a topic has more than 16, enter one partition number to watch.",
            aliases: ["Kafka partition"]),
        .init(
            "brokers", "Group ID",
            "This names a Kafka consumer group. Rill reads the selected partitions directly and leaves the group’s saved reading positions unchanged.",
            "Use a test group ID your account can access. Connect before publishing to see the new records.",
            aliases: ["Consumer group", "Offsets"]),
        .init(
            "brokers", "SASL over TLS",
            "Kafka checks a username and password using SASL/PLAIN. TLS encrypts the connection and verifies the broker’s identity.",
            "Choose this for a Kafka listener configured for SASL/PLAIN with TLS. The plaintext option sends credentials without encryption.",
            aliases: ["SASL/PLAIN username", "SASL over plaintext"]),

        // Credentials and OAuth
        .init(
            "auth", "Use collection authentication",
            "This request follows the collection’s authentication profile, including future changes to that choice.",
            "Turn it on for requests that share a login. Turn it off to use separate authentication for this request.",
            aliases: ["Collection auth", "Inherit authentication"]),
        .init(
            "auth", "Authentication profile",
            "A profile tells Rill which credential to use and how to send it. Multiple requests can share the same profile.",
            "Create a profile when several endpoints use the same login. Changes affect all requests that use it.",
            aliases: ["Auth profile", "Profiles"]),
        .init(
            "auth", "Named secret",
            "A secret saved in Rill has a name in the workspace and a value in macOS Keychain.",
            "Refer to the name in each profile that needs the same token. Replacing its value updates every reference.",
            aliases: ["Named secrets", "Secret name", "Keychain"]),
        .init(
            "auth", "Bearer token",
            "Rill puts the token in the Authorization header. Anyone who has the token may be able to use its permissions.",
            "Use this when the API asks for Bearer authentication. Enter the token itself and let Rill add the Bearer prefix.",
            aliases: ["Bearer"]),
        .init(
            "auth", "API key location",
            "This determines whether Rill puts the API key in a request header or in the URL’s query string.",
            "Follow the API’s instructions for the key name and location. Prefer a header if both are supported because URLs often appear in logs.",
            aliases: ["API key", "Send in"]),
        .init(
            "oauth", "Browser + PKCE",
            "You sign in through a browser. PKCE links the returned authorization code to the app that started the sign-in.",
            "Choose this for a login that needs your approval. Enter the provider’s authorization URL and token URL first.",
            aliases: ["PKCE", "Authorization URL", "Public client"]),
        .init(
            "oauth", "Client credentials",
            "Rill uses the application’s client ID and secret to request an access token directly from the token URL.",
            "Use this for a service that signs in as itself. Keep the client secret and the resulting access token under different secret names.",
            aliases: ["Client authentication", "Client secret", "Token URL"]),
        .init(
            "oauth", "Scope",
            "A scope names a permission the application asks the OAuth provider to grant.",
            "Use the provider’s exact scope names. For a read-only test, ask for just the permission needed to read that resource.",
            aliases: ["OAuth scope", "Scopes"]),

        // TLS
        .init(
            "tls", "System trust",
            "Rill asks macOS to verify the server’s certificate and check that it matches the hostname in your URL.",
            "Start here for a public HTTPS endpoint. For an internal server, check whether your team uses a private certificate authority.",
            aliases: ["Certificate verification", "Server verification"]),
        .init(
            "tls", "Custom trust",
            "This TLS profile lets Rill trust a certificate you supply while continuing to check the server’s hostname.",
            "For an internal API, obtain the approved certificate from your team and add it as a DER or PEM file. Select the saved profile in Auth.",
            aliases: ["Private CA", "Certificate authority", "Add DER/PEM certificate…"]),
        .init(
            "tls", "Also trust system roots",
            "This keeps the certificate authorities trusted by macOS available alongside the certificates you added to this profile.",
            "Turn it off if the profile should accept only chains that lead to one of your chosen certificates.",
            aliases: ["System roots", "Root certificates"]),
        .init(
            "tls", "Insecure development",
            "This TLS profile skips certificate and hostname checks. Another server could impersonate your endpoint and receive your credentials.",
            "For a private test server, use Custom trust with your team’s approved certificate to keep verification enabled.",
            aliases: ["Insecure TLS", "Skip verification"]),
        .init(
            "tls", "Client identity",
            "Mutual TLS lets the server check your identity too. A Keychain identity pairs your client certificate with its private key.",
            "If the service requires a client certificate, select its identity from Keychain or import the PKCS#12 file issued to you.",
            aliases: ["Mutual TLS", "mTLS", "Keychain identity", "Import PKCS#12…"]),

        // Environments
        .init(
            "environment", "Standalone",
            "This environment uses its own variables and has no parent. Changing the workspace default leaves it independent.",
            "Choose this for an isolated test where every environment value should be set explicitly."
        ),
        .init(
            "environment", "Workspace default",
            "This is the parent for environments that follow the default. The active environment is the one currently used for requests.",
            "Put common values in the default. Review which environments follow it before choosing a new default.",
            aliases: ["Make Default", "Follow default"]),
        .init(
            "environment", "Pin to an environment",
            "A pinned environment inherits variables from one specific parent, even if the workspace default changes.",
            "Pin a test environment to Development to follow changes to its variables. Override any values that need to differ.",
            aliases: ["Pinned", "Inherit from", "Inheritance"]),
        .init(
            "environment", "Override variable",
            "An override supplies a different value for an inherited name in this environment. The parent keeps its original value.",
            "Override baseUrl to point a test at a different server. Remove the override to use the parent’s value again.",
            aliases: ["Inherited", "Override"]),
        .init(
            "environment", "Local only",
            "Rill excludes this environment from folder and account sync. You can still use its variables for requests on this Mac.",
            "Use this for a machine-specific address. Keep passwords in named secrets because local environment values can still be plain text."
        ),
        .init(
            "environment", "Mask value",
            "Rill hides values with this variable name across environments. Masked values can still be stored as plain text in the workspace.",
            "Mask a value to keep it off screen during a demo. Use a named secret for credentials that belong in Keychain.",
            aliases: ["Masked", "Masking"]),

        // Integrations and sync
        .init(
            "sharing", "Folder sync",
            "Rill exchanges selected collections and environments through a JSON file in a folder you choose. You start each transfer.",
            "Let your storage provider finish syncing the folder first. Review the JSON for private details before publishing.",
            aliases: ["Sync folder", "Review JSON…"]),
        .init(
            "sharing", "Allow LAN (plaintext HTTP)",
            "This opens the read-only share to other devices on your local network. HTTP sends the access token and shared details without encryption.",
            "Leave it off for testing on this Mac. If another device needs access, use a trusted network and stop sharing when finished.",
            aliases: ["Allow LAN", "Read-only sharing", "Host a snapshot"]),
        .init(
            "sharing", "Local extensions",
            "Extensions supply request templates and mock routes as data. Rill checks that their contents still match what you approved.",
            "Review the manifest and service files before enabling an extension. Changed files need a fresh review.",
            aliases: ["Discover extensions", "Manifest", "Review and enable…"]),
        .init(
            "sync", "Account key",
            "This credential signs you in to the sync server and grants access to every space on the account.",
            "Save it in a password manager when Rill shows it. Use the same account key, server and space to connect another Mac."
        ),
        .init(
            "sync", "Sync automatically while this workspace is open",
            "Rill checks the server for changes and sends edits to linked items after autosave. This includes new requests in linked collections.",
            "Review the first transfer before enabling this. Check ordinary fields and bodies for private data because the server operator can read them.",
            aliases: ["Automatic sync", "Account sync"]),
        .init(
            "environment", "Environment",
            "A named set of values for a particular destination, such as Development or Staging.",
            "Give each environment its own baseUrl. Switch environments to send the same request to a different test server."
        ),
        .init(
            "cookies", "Cookie",
            "A value a server asks Rill to remember and send with later matching requests. It can identify a signed-in session.",
            "After a sign-in, open Cookie Manager and filter by domain to see which cookies the server set.",
            aliases: ["Set-Cookie", "cookies", "cookie jar"]),
        .init(
            "tls", "TLS",
            "TLS protects data on the way to a server. Verifying its certificate helps Rill confirm which server answered.",
            "For an internal test service, ask the service owner which certificate authority to trust before creating a profile.",
            aliases: ["Transport Layer Security", "SSL", "TLS profile"]),
        .init(
            "tls", "Certificate authority",
            "An organization or service that signs certificates. Its root certificate can help your Mac verify a server’s identity.",
            "Use Custom trust when your team supplies a private root certificate for a test server.",
            aliases: ["CA", "root CA", "private CA"]),
        .init(
            "auth", "API key",
            "A credential an API uses to recognize the calling app or account. Treat it like a password.",
            "Check the required key name and location in your API’s instructions, then configure the key in Auth."
        ),
        .init(
            "oauth", "OAuth 2.0",
            "A way for an app to get limited permission to use an API. The provider gives the app a token with the permissions it grants.",
            "Choose the browser flow when the service asks you to sign in. For a service account, check whether the provider supports client credentials.",
            aliases: ["OAuth"]),
        .init(
            "oauth", "Access token",
            "A credential that lets Rill call an API with the permissions granted by the provider. It can expire.",
            "If a previously working request returns 401, check the token’s expiry and permissions before trying again."
        ),
        .init(
            "grpc", "gRPC",
            "A way to call a named operation on a remote service. The service defines the messages each operation accepts and returns.",
            "Load your .proto file or discover the service by reflection, then choose a method and fill in its request message."
        ),
        .init(
            "grpc", "Protocol Buffers",
            "A description of the fields and types in a message, along with a compact format for sending it. A .proto file can also describe service methods.",
            "Load the .proto definition for your version of the service so Rill can turn the JSON you enter into a gRPC message.",
            aliases: ["protobuf", ".proto"]),
        .init(
            "brokers", "Message broker",
            "A service that takes messages from publishers and routes them to other applications.",
            "Connect to a test broker and subscribe to a topic before publishing a sample message.",
            aliases: ["broker", "publisher", "subscriber"]),
        .init(
            "brokers", "ActiveMQ",
            "A message broker that can accept several protocols. The listener enabled on the server determines how Rill can connect.",
            "Ask for the address of the MQTT listener and choose MQTT. An AMQP 1.0 listener is incompatible with Rill’s AMQP 0-9-1 client."
        ),
        .init(
            "brokers", "Kafka",
            "A service that keeps ordered streams of records in named topics. Each topic can be split into partitions.",
            "Enter bootstrap servers and a test topic. Start listening before publishing a sample record."
        ),
        .init(
            "brokers", "Topic",
            "A name that groups related messages. A publisher sends to it and subscribers can read messages from it.",
            "On an MQTT test broker, subscribe to orders/new and publish a sample message to the same topic.",
            aliases: ["Publish topic"]),
    ]
}
