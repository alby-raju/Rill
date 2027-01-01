extension RillTerm {
    static let requestTerms: [RillTerm] = [
        .init(
            "request", "Method",
            "The action a request asks the server to perform. GET usually reads data, POST submits it, and DELETE asks to remove it.",
            "Check your API’s instructions before sending. Changing the method can change data on the server.",
            aliases: ["HTTP", "GET", "POST", "PATCH", "PUT", "DELETE"]),
        .init(
            "request", "URL",
            "The address for a request, including the scheme, host, optional port, path and query.",
            "In https://example.test/orders?page=2 the path is /orders and the query is page=2.",
            aliases: ["URI", "scheme", "host"]),
        .init(
            "request", "Variables",
            "Names that stand in for values. The selected environment can supply different values for the same name.",
            "Set baseUrl to your test server’s address and use {{baseUrl}}/orders as the request URL.",
            aliases: ["placeholder", "template"]),
        .init(
            "request", "Default URL scheme",
            "The prefix Rill uses when you enter an address without a scheme.",
            "Choose HTTPS for encrypted connections. An explicit scheme in the URL takes precedence."
        ),
        .init(
            "payload", "JSON",
            "A text format for structured data. Objects hold named values in braces. Arrays hold lists in square brackets.",
            "A customer record could look like {\"id\":42,\"active\":true}. Put double quotes around field names.",
            aliases: ["application/json"]),
        .init(
            "payload", "Wrap",
            "Shows a long line on multiple screen lines without adding line breaks to the data.",
            "Turn it on to read long values without scrolling sideways."),
        .init(
            "payload", "Raw text",
            "A body you write directly in the editor. The selected content type tells the server what format to expect.",
            "Choose JSON for a JSON document. Choose a form when the API expects named fields."),
        .init(
            "payload", "Content-Type",
            "A header that identifies the format of the body, such as text/plain or application/json.",
            "If a server returns 415, check that the body and the content type agree.",
            aliases: ["MIME", "media type"]),
        .init(
            "response", "Regex",
            "A regular expression is a search pattern that can match many different strings.",
            "Try [0-9]+ to find one or more digits. Turn Regex off to search for the exact characters.",
            aliases: ["regular expression"]),
        .init(
            "response", "JSONPath",
            "An expression that selects part of a JSON response. The dollar sign starts at the whole document.",
            "Use $.items[0].name to see the name on the first item in an items array."),
        .init(
            "response", "XPath", "A path that selects nodes from an XML or HTML document.",
            "Use //item/@id to find the id attributes of item elements.",
            aliases: ["XML XPath", "HTML XPath"]),
        .init(
            "response", "Pretty JSON",
            "Adds indentation and line breaks so the structure of a JSON response is easier to read.",
            "Turn it off to inspect the original formatting."),
        .init(
            "response", "Render",
            "Displays the downloaded HTML as an offline page. Rill blocks scripts and external resources in this view.",
            "Use this to review layout. A live web session makes a separate request."),
        .init(
            "response", "Reader", "Displays the text of an HTML reply without the page’s styling.",
            "Use it if a response is difficult to read with its original colors or layout."),
        .init(
            "response", "Include the original query string",
            "Sends the parameters after the question mark when opening a live page.",
            "Leave this off if the URL includes a token or private search text."),
        .init(
            "response", "KiB",
            "A kibibyte is 1,024 bytes. Rill uses these units to set limits on response sizes.",
            "Enter 1024 KiB for 1 MiB. The preview cannot show more than the amount downloaded.",
            aliases: ["kibibyte", "kilobyte", "MiB", "mebibyte", "megabyte"]),
        .init(
            "history", "Session history",
            "Recent exchanges that Rill holds in memory while you work.",
            "Use history to compare two sends. Enable snapshots if you want records after quitting."
        ),
        .init(
            "history", "Response snapshots",
            "Records of responses stored on this Mac so they can be reviewed in another session.",
            "Check the separate body setting if you also need the content of a response."),
        .init(
            "graphql", "Use GraphQL JSON POST",
            "Sends the GraphQL operation and variables as JSON using the POST method.",
            "Enable it when your query and variables are ready. Turning it off lets you return to the ordinary request body."
        ),
        .init(
            "graphql", "Introspect on endpoint changes",
            "Asks a GraphQL server for its schema when the endpoint changes. That can send a network request.",
            "Enable it for a trusted development endpoint if you want to keep the available field names up to date.",
            aliases: ["introspection"]),
        .init(
            "checks", "Native hook",
            "A set of Rill operations that run at a defined point in a request workflow.",
            "Read the operations and check what they change before enabling a hook.",
            aliases: ["pre-request", "json-operations-v1"]),
        .init(
            "checks", "Check linked API contract",
            "Compares a response with what the linked API definition describes for this operation.",
            "Use it to catch an unexpected response format even when the server returns a successful status."
        ),
        .init(
            "checks", "Use this request’s latest response as the passing example",
            "Uses the latest reply as the example of data you expect the check to accept.",
            "Confirm the reply is correct first. A server error usually makes a poor example of a normal response."
        ),
        .init(
            "environment", "Changes only",
            "Hides rows that are the same in the two environments being compared.",
            "Use it to see which values would change when switching from Development to Staging."),
        .init(
            "environment", "Inheritance",
            "A child environment can use values from its parent. A value defined in the child takes precedence.",
            "Put common values in a parent and override the server address in each child.",
            aliases: ["parent", "override"]),
        .init(
            "oauth", "Acquire tokens for this profile",
            "Configures the profile to obtain an OAuth access token from the provider.",
            "Use the flow and token URL supplied by your API administrator. Check the scope before signing in.",
            aliases: ["OAuth 2.0", "access token"]),
        .init(
            "auth", "Authentication method", "The way a request proves who you are to an API.",
            "Choose the method required by the server. An API key, a bearer token and a username with a password are different credentials.",
            aliases: ["basic authentication", "API key"]),
        .init(
            "tls", "Certificate verification",
            "Checks the server’s certificate against trusted authorities and the requested host name.",
            "For an internal service, ask for its approved certificate authority and add it to a TLS profile.",
            aliases: ["TLS", "HTTPS", "CA", "Server verification", "Saved TLS profile"]),
        .init(
            "brokers", "MQTT version",
            "The version of the MQTT protocol Rill uses to communicate with a broker.",
            "Match the version supported by the listener. In Rill, MQTT 5 supports message metadata."
        ),
        .init(
            "import", "Restore Rill editing data for unchanged items",
            "Reapplies editor details that the file format does not normally describe.",
            "Enable this to recover settings such as timeouts or alternate body fields when importing a file previously exported by Rill."
        ),
        .init(
            "export", "Embed environment values",
            "Writes environment values into the exported file, where someone else could read them.",
            "Leave this off when sharing a template that should contain only variable names."),
        .init(
            "export", "Include Rill editing data for round trips",
            "Adds extra information to help restore the original editor settings on a later import.",
            "Use it if you plan to bring the export back into Rill. Review the file before sharing it."
        ),
        .init(
            "export", "Include auth, cookie, API key and masked variable values",
            "Includes sensitive values in the generated command or code when available.",
            "Keep this off when sharing examples or pasting commands into a ticket."),
        .init(
            "runner", "Iteration", "One pass through a collection of requests.",
            "Iteration 2 refers to the second pass. An attempt number counts tries at one step within a pass."
        ),
        .init(
            "runner", "Attempt",
            "One try at a request, including a retry. A step marked Not run has no attempt.",
            "An attempt can fail even with HTTP 200 if a check did not pass."),
        .init(
            "runner", "Body fingerprint",
            "A short representation of the response data that Rill uses to detect differences between environments.",
            "A timestamp alone can cause a difference. Check whether the differing field matters to your test.",
            aliases: ["fingerprint", "body comparison"]),
        .init(
            "request", "Parameters",
            "Values that change which resource you request or how the server filters the response.",
            "Use a path value for an order ID and a query value for a page number."),
        .init(
            "headers", "Headers",
            "Extra information sent alongside a request or response, such as the format of the body.",
            "Check Content-Type to see how to read the body. Accept tells the server which formats you can read."
        ),
        .init(
            "auth", "Auth", "How a request identifies you or proves that it can access an API.",
            "Check the API’s instructions for the kind of credential to use. Store sensitive values as named secrets."
        ),
        .init(
            "response", "Response body",
            "The content the server sent back, separate from the status and headers.",
            "Check the response Content-Type to see whether to expect JSON, text or a file."),
        .init(
            "response", "Request preview",
            "Shows what Rill expects to send with the current draft. Opening it makes no network request.",
            "Check the destination before sending. Cookies and secrets are applied at send time."),
        .init(
            "response", "Sent request",
            "The request associated with this reply. The draft in your editor may have changed since the send.",
            "Check the method and destination here when troubleshooting an unexpected response."),
        .init(
            "request", "Path parameters",
            "Values that fill named parts of a URL path. Each usually identifies a particular resource.",
            "For /orders/:id, enter 42 for id to request /orders/42."),
        .init(
            "request", "Query parameters",
            "Key and value pairs in the URL after the question mark. They often tell the server which results to return.",
            "Add limit with the value 10 to request a shorter list if your API supports it."),
        .init(
            "headers", "Request headers",
            "Extra information sent with a request, such as the format you accept or the language you prefer.",
            "Set Accept to application/json to request JSON. Content-Type describes what you send.",
            aliases: ["Accept", "Content-Type"]),
        .init(
            "payload", "Body",
            "The content you send with the request, such as a JSON document or a file.",
            "To create a customer, choose a format your API accepts and enter the customer details."
        ),
        .init(
            "payload", "Multipart",
            "A request body divided into named parts. Each part can carry a file or a field value.",
            "Use this for an upload that needs both a file and its description.",
            aliases: ["form data"]),
        .init(
            "graphql", "GraphQL",
            "An API query language that lets you ask for a specific set of fields.",
            "Write a query and provide its variables as JSON. Enable GraphQL JSON POST before sending."
        ),
        .init(
            "graphql", "Schema",
            "The list of available types, fields and operations for a GraphQL API.",
            "Load a schema to check whether a field exists and accepts the arguments in your query."
        ),
        .init(
            "graphql", "Use legacy introspection",
            "Requests less detail about a GraphQL schema for servers that reject newer introspection fields.",
            "Try this if schema loading fails on an older server. Request the schema again to apply it."
        ),
        .init(
            "checks", "Checks",
            "Rules that compare the response with what you expected. Rill reports whether they passed.",
            "Set Expected status to 200 to catch unexpected status codes.",
            aliases: ["Response checks", "assertion"]),
        .init(
            "checks", "Expected status",
            "The HTTP status code you expect back from the server.",
            "For a successful creation endpoint, your API might specify 201 instead of 200."),
        .init(
            "checks", "Timeout",
            "How long to wait for a request to finish before cancelling it.",
            "A timeout can happen after the server received your request. Check before repeating a write."
        ),
        .init(
            "checks", "Body contains",
            "A check for a piece of text in the response body.",
            "Use a distinctive phrase. To verify the value of a specific field, add a JSON rule."),
        .init(
            "checks", "Workflow",
            "Steps that check a response, reuse its values or decide which request to run next.",
            "Capture an order ID from a create request and reuse it in the next request."),
        .init(
            "checks", "Assertions",
            "Tests of a response value against a rule you choose.",
            "Check that a returned ID exists before using it in another request."),
        .init(
            "checks", "Capture variables",
            "Extracts values from a response for later steps.",
            "Capture a returned order ID as orderId and use {{orderId}} in the next URL."),
        .init(
            "mocks", "Port",
            "The number after the host in a local server address. It tells Rill which service should receive the request.",
            "Choose Automatic to use a free port, or Custom to keep the same port. Copy the URL after starting."
        ),
        .init(
            "mocks", "Routes",
            "Rules that match an incoming request to a mock response.",
            "Create a GET route for /health and return status 200 to test a health check.",
            aliases: ["mock server", "route settings"]),
        .init(
            "basics", "Search Rill",
            "Press ⌘K to find requests, tools, settings and help on this Mac.",
            "Type cookies and press Return to open Cookie Manager."),
        .init(
            "basics", "Workspace tools", "Browse tools by category and read what each one does.",
            "Choose Sessions and testing to find Local Mocks or Cookie Manager."),
        .init(
            "api", "Spec locations", "Documentation paths on the same server, checked in order.",
            "Select /swagger.json to fill in the address. Load spec starts the download."),
        .init(
            "api", "Private API access",
            "Optional sign-in and certificate settings for downloading the spec.",
            "Choose the exact HTTPS spec URL before using a token or client certificate."),
        .init(
            "api", "Server certificate",
            "macOS checks that you are connecting to the intended server.",
            "If your team runs a private certificate authority, use its CA file to verify the server."
        ),
        .init(
            "api", "Sign in to download", "Credentials for the document download.",
            "A documentation token can be different from the credentials used to send requests."),
        .init(
            "api", "OpenAPI",
            "A document describing an HTTP API, including paths, operations and expected data.",
            "Import a definition to explore the available operations and create requests.",
            aliases: ["API definitions"]),
        .init(
            "response", "Timeline",
            "Shows the sequence of events for a request.",
            "Compare the start and end times to see where a request spent time."),
        .init(
            "response", "HTTP status",
            "A code the server returns to describe the outcome of a request.",
            "200 usually means success. A check can still fail if the response content is unexpected.",
            aliases: ["status code", "HTTP 200"]),
        .init(
            "ask-rill", "AI agents",
            "Assistants that can suggest requests or help review a workspace. Their capabilities depend on the selected provider.",
            "Check the provider and the proposed action before sharing data or approving changes."),
        .init(
            "request", "Request",
            "A message you send to an API. It includes a method and an address, and can include headers and a body.",
            "For a list of orders, try the GET method and the orders URL provided by the API."),
        .init(
            "response", "Response",
            "The server’s reply to your request. It usually includes a status code, headers and a body.",
            "If you receive 404, check that the server address and path point to the resource you meant to request."
        ),
        .init(
            "payload", "Form fields",
            "A way to send fields in a request body as key and value pairs. Special characters are encoded so the server can separate the fields.",
            "Choose this format when the API calls for application/x-www-form-urlencoded and enter each field on its own row.",
            aliases: ["application/x-www-form-urlencoded", "urlencoded"]),
        .init(
            "payload", "Binary file",
            "Rill sends the bytes of one file as the entire body. The service decides which file types it accepts.",
            "Choose the file and set the content type your API expects. Use Multipart when you also need to send named fields."
        ),
    ]
}
