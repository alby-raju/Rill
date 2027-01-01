extension RillGuide {
    static let request = RillGuide(
        "request",
        "How do I send my first request?",
        "A request pairs an action, such as GET, with the address of an API.",
        "Choose a collection or Unfiled. Start with a blank GET request.",
        "Paste a test URL. For a local mock, append /health to its address if that route exists.",
        "Check the resolved destination in Preview. Choose Send and look for the HTTP status.")

    static let parameters = RillGuide(
        "request",
        "Where do I put a parameter?",
        "A path parameter identifies a resource. Query parameters usually filter or sort results.",
        "For a path like /customers/:id, set id to 42 under Path parameters.",
        "Add a query key such as limit and a value such as 10. Untick a row to omit it.",
        "Check the URL in Preview. Use Auth for credentials.")

    static let headers = RillGuide(
        "headers",
        "Which header should I use?",
        "Headers give an API extra information about your request.",
        "Choose Add header. Type part of a name and press Tab to finish it, or browse the list. Escape keeps what you typed.",
        "Try Accept with application/json to request JSON. Content-Type describes the body you send.",
        "Untick a row to skip it. Use Auth for reusable credentials.")

    static let body = RillGuide(
        "payload",
        "How do I send JSON?",
        "The body is the data sent to the server. Choose the format the endpoint expects.",
        "For a JSON endpoint, choose POST, then Raw text and JSON.",
        "Try {\"name\":\"Sandbox\"} and choose Format JSON. Check quotes and braces if formatting fails.",
        "Review the body and Content-Type in Preview before sending.")

    static let graphql = RillGuide(
        "graphql",
        "How do I check a GraphQL query?",
        "Write an operation and check its syntax before sending it. A schema also lets Rill check field names and types.",
        "Try query { __typename } and supply variables as a JSON object if needed.",
        "Load a schema file for local validation. Open Checks to review diagnostics.",
        "Enable Use GraphQL JSON POST before requesting introspection or sending the query.")

    static let auth = RillGuide(
        "auth",
        "How will this request sign in?",
        "Auth supplies credentials to the API. A TLS profile controls how Rill verifies the server.",
        "Check whether the request inherits its collection’s authentication.",
        "Select a saved profile or configure credentials for this request. Use a named secret for tokens.",
        "Confirm the destination and TLS profile before sending.")

    static let checks = RillGuide(
        "checks",
        "How do I test the reply?",
        "Checks compare the server’s reply with the result you expect.",
        "Enter an expected status, such as 200. Leave any unused checks blank.",
        "Send the request and open Checks on the response side. Compare expected and actual values.",
        "Use Workflow to test specific JSON fields or capture a value.")

    static let workflow = RillGuide(
        "checks",
        "How do I reuse a result?",
        "A capture takes a value from one reply for use in a later request. Assertions test the reply.",
        "Send a request that returns JSON. Find the field you need in the response.",
        "Add a capture, name it customerId and verify its path against that reply.",
        "Use {{customerId}} in a later step. Run the collection in the intended order.")

    static let preview = RillGuide(
        "request",
        "What will be sent?",
        "Preview resolves the request locally so you can check the destination before sending.",
        "Check the method, host and path. Fix unresolved variables in the selected environment.",
        "Switch from Summary to inspect the request in another format. Some values are masked.",
        "Cookies, files and secrets can be applied at send time. Review any revealed content before copying."
    )

    static let response = RillGuide(
        "response",
        "How do I read the reply?",
        "The status, duration and size summarize the latest exchange.",
        "Look in Body for the result and Headers for the format and server metadata.",
        "Use Checks to compare the reply with expectations. Open Request to inspect what ran.",
        "Use Timeline to see the order of transport events and the elapsed time for each milestone."
    )

    static let commandImport = RillGuide(
        "request",
        "Can I try a command safely?",
        "Rill reads a supported request command as data. You can inspect the result before sending.",
        "Choose Insert example or paste a command with private values removed.",
        "Select Preview import. Review the URL, headers, file inputs and any warnings.",
        "Open or apply the request, then check Auth before choosing Send.")

    static let commandExport = RillGuide(
        "request",
        "How do I reuse this request?",
        "Generate a command or a client example for the request you have open.",
        "Pick a target, then choose Generate from current request. Check for private values and missing inputs.",
        "Copy it to your own editor. Replace placeholders locally and confirm the destination before running."
    )

    static let importReview = RillGuide(
        "import",
        "What am I adding?",
        "Review the destination and proposed changes before importing anything.",
        "Check names, warnings and any settings the format cannot carry over. Keep the original file.",
        "Apply only the changes you intend. Check each imported destination and reconnect credentials locally before sending."
    )

    static let draft = RillGuide(
        "ask-rill",
        "How should I describe a request?",
        "Start with the action, the endpoint and the response you expect.",
        "Try “GET /health on my local test server and expect 200.” Leave credentials and private payloads out.",
        "Review the proposed method, destination and checks before using the draft.")

    static let find = RillGuide(
        "accessibility",
        "How do I find a request?",
        "Search by name to get back to a request or another item in the workspace.",
        "Type part of a name. Check the matching collection and method.",
        "Open a request to inspect it. Choosing Use Environment switches the active environment. Press ⌘K to search again."
    )

    static let home = RillGuide(
        "welcome", "How do I try Rill?",
        "A sample request lets you explore a whole API call on this Mac.",
        "Choose Send sample request to create a local mock and a saved GET request.",
        "Read the JSON in Body. Open Checks in the response pane to compare the status with the expected value.",
        "Choose Try 201, then Send. Open Checks again to see the failure and restore 200.")

    static let oauth = RillGuide(
        "oauth", "How do I get a token?",
        "OAuth lets an identity provider issue a token for this profile.",
        "Enter the approved endpoints, client ID and scopes from the provider.",
        "Use Client credentials for a service or Browser + PKCE for interactive sign-in. Both contact the provider.",
        "Select the profile in Auth. Verify the API destination before using the token.")

    static let method = RillGuide(
        "request", "When should I add a method?",
        "Use a custom method when your API requires a verb outside the standard list.",
        "Enter the exact spelling and case from the API documentation, such as PROPFIND.",
        "Choose a color and apply the change. Check the destination and body before sending.")

    static let multipart = RillGuide(
        "payload", "How do I add a file or a value?",
        "A multipart body sends several named parts in one request.",
        "Enter the field name expected by the API. Select text, JSON or a file.",
        "For a file, check the filename and content type. Review all parts before sending.")

    static let livePage = RillGuide(
        "response", "What does a live session open?",
        "A temporary browser makes a fresh GET and can run the site’s scripts.",
        "Check the address and leave private query parameters out. Only open a site you trust.",
        "The browser has separate cookies. Choose End Session to return to the review.")

    static let exportItems = RillGuide(
        "export", "Which items will I export?",
        "Choose what to include in a portable JSON file.",
        "Clear the filter to review everything you checked, including any private items.",
        "Review sensitive data before copying or saving the file. Keep it in a private location.")

    static let responseHeaders = RillGuide(
        "response", "What did the server return?",
        "Response headers describe the reply and how clients should handle it.",
        "Check Content-Type to understand the body. Look at Cache-Control to see how long it may be reused.",
        "A Set-Cookie header can add a session cookie. Check Cookie Manager before sending again.")

    static let sentRequest = RillGuide(
        "response", "Which request produced this reply?",
        "Review the prepared request from this exchange, even after editing the draft.",
        "Check the method and path. Some values are masked and the transport may add headers.",
        "Review URLs for private data before sharing. Use the editor’s Preview to check a new draft."
    )

    static let timeline = RillGuide(
        "response", "Where did the time go?",
        "The timeline shows when each recorded transport event occurred.",
        "Read the times as elapsed milliseconds. Subtract adjacent times to measure the gap between those events.",
        "DNS, connection and TLS times are not shown separately.")

    static func responseSection(_ section: String) -> Self {
        switch section {
        case "Headers": .responseHeaders
        case "Request": .sentRequest
        case "Checks": .checks
        case "Timeline": .timeline
        case "Preview": .preview
        default: .response
        }
    }

    static func requestSection(_ section: String) -> Self {
        switch section {
        case "Headers": .headers
        case "Body": .body
        case "GraphQL": .graphql
        case "Auth": .auth
        case "Checks": .checks
        case "Workflow": .workflow
        default: .parameters
        }
    }
}
