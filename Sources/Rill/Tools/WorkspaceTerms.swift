extension RillTerm {
    static let workspaceTerms: [RillTerm] = [
        .init(
            "cookies", "Cookie Manager", "Inspect or remove cookies from this session.",
            "Choose Current request to check which cookies match the selected URL."),
        .init(
            "api", "Operation ID", "The identifier the spec gives this request.",
            "Search for addPet to find the operation even when the summary changes."),
        .init(
            "api", "Sign-in", "How this request proves its identity to the API.",
            "Choose a saved profile or provide credentials for the reviewed HTTPS server."),
        .init(
            "api", "Expected response", "The status the spec documents for a successful request.",
            "A create request might return 201. Check your API before setting the expected status."),
        .init(
            "api", "Offline example", "Check a sample response locally without contacting the API.",
            "Choose a request with a documented 200 response and select Check example."),
        .init(
            "api", "Request body", "The data sent with this request.",
            "Review generated JSON and replace sample values with test data before sending."),
        .init(
            "api", "Server", "The base address Rill uses for this request.",
            "Choose a listed server or enter a test server with its path prefix."),
        .init(
            "basics", "Help", "Read the built-in guide and browse explanations on this Mac.",
            "Hold Option and click a highlighted label to see an example."),
        .init(
            "basics", "Settings", "Change appearance, response limits and workspace preferences.",
            "Adjust the preview limit to control how much of a large reply appears in the editor."),
        .init(
            "welcome", "Rill Home", "Return to the start screen without closing open tabs.",
            "Use Open Library to pick up a saved request."),
        .init(
            "history", "Response history",
            "Inspect earlier responses and compare saved JSON snapshots.",
            "Choose two snapshots of the same request to see what changed."),
        .init(
            "runner", "Collection runner", "Run a collection of saved requests in sequence.",
            "Check the environment before starting a run."),
        .init(
            "api", "Test an API spec",
            "Explore the requests described by an OpenAPI or Swagger document.",
            "Try a sample spec to check an example offline."),
        .init(
            "ask-rill", "Ask Rill", "Open Ask Rill with ⇧⌘J to draft a request or explain a reply.",
            "Try asking for an explanation of an HTTP status code."),
        .init(
            "request", "New request", "Start a request from scratch or choose a template.",
            "Create a GET request and enter a URL before sending."),
        .init(
            "request", "Import request", "Turn a command into an editable request.",
            "Paste a cURL command and review its headers before saving."),
        .init(
            "ask-rill", "AI assistants", "Choose a provider or connect another app to Rill.",
            "Choose Other MCP app to copy settings for a compatible client."),
        .init(
            "api", "Application or spec URL",
            "An app address starts a search. A direct link loads a single document.",
            "For an app at /orders, choose Application URL to look under that path."),
        .init(
            "welcome", "Send sample request",
            "Starts a small server on your Mac and asks it for a health check. You can see a real reply without setting up an account.",
            "Open Checks in the response pane, choose Try 201 and send again. The server still returns 200, so you can see what a failed check looks like.",
            aliases: ["Local health check", "GET /health"]),
        .init(
            "basics", "API",
            "A set of rules for two programs to exchange data. A request asks the API to do something. The response tells you what happened.",
            "A store app might ask its API for a list of orders and receive the list as JSON.",
            aliases: ["application programming interface"]),
        .init(
            "basics", "Endpoint",
            "The address of a particular service or resource. The HTTP method tells the server what you want to do there.",
            "GET /orders might list orders, while POST /orders might create one. Check the full URL and method before sending.",
            aliases: ["destination", "URL", "HTTP method"]),
        .init(
            "workspace", "Workspace",
            "A separate project on this Mac with its own requests, collections, cookies and history. Some app settings apply across projects.",
            "Create a sandbox workspace for experiments. Switching workspaces stops the local mock servers you started.",
            aliases: ["Default workspace"]),
        .init(
            "collection", "Collection",
            "A group of requests you can run together inside one workspace. Members can share an authentication profile.",
            "Put login and order lookup in the same collection to test them in sequence. Check Auth after moving a request.",
            aliases: ["New collection"]),
        .init(
            "collection", "Unfiled",
            "Requests here belong to the workspace and have no collection.",
            "Drag a request onto a collection in the sidebar to include it in that collection’s runs."
        ),
        .init(
            "backup", "Workspace Only",
            "Creates a backup of saved workspace items. Drafts, response history and authentication credentials are left out.",
            "Choose this for a copy of saved work before importing another collection. Keep the file private because URLs and bodies can contain sensitive text.",
            aliases: ["Create Backup", "Restore Backup"]),
        .init(
            "backup", "Include Drafts",
            "Adds work in progress to the backup. When restored, these drafts become requests.",
            "Use this if you want to keep an unfinished request. Check its destination and credentials after restoring."
        ),
        .init(
            "accessibility", "Reduce Motion",
            "A macOS preference that limits movement in Rill’s illustrations and effects. Requests still run at their usual speed.",
            "Turn on Reduce Motion under System Settings → Accessibility → Display.",
            aliases: ["animation"]),
        .init(
            "accessibility", "Keyboard focus",
            "The control that will receive your next keystroke. A highlighted border or insertion point often shows where it is.",
            "Tab usually moves forward and Shift-Tab moves back. When you see an inline suggestion, Tab accepts it first.",
            aliases: ["Tab", "Shift-Tab", "keyboard shortcuts"]),
        .init(
            "chat-history", "Save chats",
            "Keeps an encrypted history of conversations in this workspace on your Mac. Turning it off pauses recording and keeps earlier chats.",
            "Use the clock in Ask Rill to read or delete a saved conversation. Sharing recent turns with a provider is a separate choice.",
            aliases: ["chat history"]),
        .init(
            "chat-history", "Resume review",
            "Reopens an action that is waiting for your decision in the active chat. Reading a saved conversation cannot restore an approval.",
            "Review the destination and request count again before approving. Starting a new chat clears the pending review.",
            aliases: ["Resume chat", "pending review"]),
        .init(
            "ask-rill", "AI provider",
            "The model or service that answers your questions in Ask Rill. Apple runs on your Mac. External providers receive the messages and context you agree to share.",
            "For OpenAI or Google Gemini, choose your provider in AI agents and enter its API key there. Keep the key out of messages.",
            aliases: ["OpenAI", "Google Gemini", "model"]),
        .init(
            "apple", "Apple Intelligence",
            "An optional model that runs on a compatible Mac. It can answer questions or suggest a draft without sharing the prompt with an external provider.",
            "Check availability in Settings → AI agents → Apple. If you later send a request, it goes to the server shown in the request editor.",
            aliases: ["on-device model"]),
        .init(
            "bob", "IBM Bob",
            "An external assistant that Rill can reach through Bob Shell. The shell is a program installed on your Mac.",
            "Choose your approved Bob Shell executable in AI agents. A general API key also requires the team ID.",
            aliases: ["Bob Shell", "Team ID", "inference key"]),
        .init(
            "ask-rill", "Local tools",
            "Built-in actions that let you inspect your work without enabling a chat model.",
            "Choose a local tool to inspect the selected request when you want to keep a question off external services."
        ),
        .init(
            "ask-rill", "Approve & Run",
            "Authorizes the reviewed run to send real requests. Permission to share a chat message is a separate decision.",
            "Check the server, method and number of sends. Choose Cancel if you only wanted to see the plan.",
            aliases: ["AI actions", "approve run"]),
        .init(
            "ask-rill", "Keep local",
            "Declines to send the proposed message and context to the external provider.",
            "Choose this if you notice private information in your message. Remove it before retrying or use Local tools."
        ),
        .init(
            "ask-rill", "Share once",
            "Lets the selected external provider receive this message and the context listed in the review for one turn.",
            "Use this for a single question. Rill will ask again before sharing another message.",
            aliases: ["one turn"]),
        .init(
            "ask-rill", "Share for this chat",
            "Allows future messages and the listed context to go to the same provider without another sharing prompt in this conversation.",
            "Choose Stop sharing below the message box or start a new chat to bring back the prompt.",
            aliases: ["Stop sharing"]),
        .init(
            "ask-rill", "Include up to four recent conversation turns when sharing",
            "Adds recent exchanges from this conversation to the context an external provider can receive. A turn is a question and its reply.",
            "This can help with a follow-up like “Why did that fail?” Leave it off if earlier messages contain private details.",
            aliases: ["recent turns", "chat context"]),
        .init(
            "import", "cURL / HTTPie",
            "Two command-line tools for making HTTP requests. Rill reads a pasted command to extract its request without running the command.",
            "Paste a sample from your API documentation and choose Preview import. Verify the URL and remove any private tokens before saving.",
            aliases: ["curl", "terminal command"]),
        .init(
            "import", "HAR 1.2 JSON",
            "An HTTP Archive is a file of recorded web traffic. The request importer lets you pick a request without adding the recorded reply to history.",
            "Use a browser recording to recreate a request. Inspect it for private cookies, headers and query values first.",
            aliases: ["HTTP Archive", "network log"]),
        .init(
            "import", "Apply Import",
            "Adds the items shown in the import review to the chosen workspace. Opening the preview alone leaves the workspace unchanged.",
            "Check the destination and import notes first. Recreate any omitted Postman tests as Rill checks.",
            aliases: ["Postman collection", "Preview import"]),
        .init(
            "export", "Export Masked",
            "Writes a copy with recognized sensitive values hidden. Plain text in URLs, bodies and other fields may still contain secrets.",
            "Open the exported file privately and check it before sharing. Anyone using the copy may need to configure their own credentials.",
            aliases: ["masked export", "masking"]),
        .init(
            "export", "Redacted",
            "A placeholder such as [redacted] indicates that Rill hid a value in this view or copy. The original request can still contain that value.",
            "A redacted header in Preview can still be sent. Disable the header if the server should not receive it.",
            aliases: ["redaction", "redacted prepared request"]),
        .init(
            "api", "Operation",
            "One action described by an API definition, usually identified by an HTTP method and a path.",
            "GET /orders and POST /orders are different operations. Choose the one that matches your request.",
            aliases: ["operationId", "OpenAPI operation"]),
        .init(
            "api", "Linked contract",
            "Connects a request to an operation in an API definition so Rill can compare the prepared request and response with the documented rules.",
            "A response can return HTTP 200 and still fail the contract if a required field is missing.",
            aliases: ["contract check", "link operation"]),
        .init(
            "api", "JSON Schema",
            "Rules that describe what a JSON value should look like. The instance is the actual JSON you want to check.",
            "If the schema requires a number, an age written as the string “42” fails validation. Use Validate instance to check your example.",
            aliases: ["Validate instance", "Validate current response", "field type"]),
        .init(
            "api", "Passive header review",
            "Checks headers in a response you already have. It sends no additional requests.",
            "Use this to look for possible issues before deciding whether to run active checks. Review each finding in context.",
            aliases: ["Inspect current response headers"]),
        .init(
            "api", "Active probes",
            "Sends additional test requests to the target you enter. These checks use GET or HEAD without the selected request’s authentication or scripts.",
            "Confirm you have permission to test that server. Double-check the destination before choosing Send explicit probe requests.",
            aliases: ["explicit target URL"]),
        .init(
            "api", "Samples",
            "How many requests a rate probe sends in sequence to the selected target.",
            "Choose 3 to compare the status codes from three requests. Each sample makes a real request.",
            aliases: ["rate probe"]),
        .init(
            "mocks", "Use scenario state",
            "Lets a mock remember a stage between calls. Each scenario begins at “start”. A route can require a particular stage and move to the next one when it matches.",
            "Return “pending” on the first call and set Next state to “ready”. Require “ready” on the route that returns the final result.",
            aliases: ["Required state", "Next state", "Reset scenarios and calls"]),
        .init(
            "mocks", "Match exact UTF-8 request body",
            "Requires the incoming body to match the bytes of the text you entered. Spaces, line breaks and the order of JSON fields matter.",
            "Leave this off if different clients format the same JSON differently.",
            aliases: ["expected request body"]),
        .init(
            "mocks", "Disconnect",
            "Closes the mock connection without sending a reply. This simulates a dropped connection.",
            "Use it to see how a client handles a lost connection. To test an HTTP error instead, set a status such as 503 and leave Disconnect off.",
            aliases: ["mock fault"]),
        .init(
            "basics", "HTTP",
            "The set of rules a web client and server use to exchange requests and responses. HTTPS protects the connection with TLS.",
            "If your API provides an https:// address, keep that scheme when setting the URL.",
            aliases: ["Hypertext Transfer Protocol", "HTTPS"]),
        .init(
            "mocks", "Mock server",
            "A local service that answers requests with responses you choose. It lets you test an app while the real API is unavailable.",
            "Add a GET /orders route, choose a response and start the server. Use the displayed local address for the request.",
            aliases: ["local mock"]),
    ]
}
