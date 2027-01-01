extension RillGuide {
    static let requestSignIn = RillGuide(
        "api", "How do I sign in?",
        "The spec describes the credentials the API expects. It does not supply your token.",
        "Choose an HTTPS server and select Set up this request.",
        "Choose a matching profile or enter credentials from your API provider. Leave them blank to configure Auth later."
    )
    static let expectedResponse = RillGuide(
        "api", "What should a successful request return?",
        "Rill looks for a documented status from 200 to 299.",
        "When none is listed, confirm the expected status with your API team.",
        "You can still set up the request and set Expected status in the editor.")
    static let offlineExample = RillGuide(
        "api", "How do I check an example?",
        "Rill uses local sample data. No credentials or network connection are needed.",
        "Choose a request with a documented success status, then select Check example.",
        "A sample can illustrate the spec but cannot confirm how a live server responds.")

    static let universalSearch = RillGuide(
        "basics", "What can I find in Rill?",
        "Press ⌘K to search this workspace, tools, settings and help on this Mac.",
        "Try a request name, part of a URL, or a word like cookies.",
        "Use ↑ and ↓ to select a match. Return opens it. Escape closes search.",
        "To browse by category, choose the grid below Search in the sidebar.")

    static let specLocations = RillGuide(
        "api", "Where will Rill look?",
        "Rill checks the paths shown on this server in order and stops when it finds a spec.",
        "Choose Application URL for an app under a path such as /orders.",
        "Select a listed path to fill in its exact URL without downloading anything.",
        "Choose Find spec to search, or Load spec for an exact URL.")

    static let privateSpec = RillGuide(
        "api", "How do I open a private spec?",
        "An HTTPS spec can require sign-in, a trusted server certificate or both.",
        "To sign in or use a client identity, select the exact HTTPS document first.",
        "If your team uses a private certificate authority, choose its CA file.",
        "Download credentials stay separate from sign-in for API requests unless you choose to reuse them."
    )

    static let mockPort = RillGuide(
        "mocks", "Which port should I use?",
        "Automatic chooses a free local port at each start.",
        "Choose Custom if another app expects a fixed address. Enter a number from 1 to 65535 and choose Apply.",
        "If the server is already running, restart it and copy the updated URL.")

    static let tools = RillGuide(
        "basics",
        "Which tool do I need?",
        "Choose a tool for the task you want to try. The question mark beside each title opens its own guide.",
        "New to Rill? Try a local server in Local Mocks, then send a request to it.",
        "Use Request setup for environments, credentials and certificate trust.",
        "Run a collection to test saved requests. For live messages, choose a tool under Protocols."
    )

    static let collection = RillGuide(
        "collection",
        "How do I group requests?",
        "Collections keep related requests together and can provide shared authentication.",
        "Give the collection a name such as Store API. Add a request or move one into it.",
        "Check which requests inherit authentication. Set individual exceptions in Auth.",
        "Open the collection to find a request or run the group from Collection Runner.")

    static let environments = RillGuide(
        "environment",
        "Which values will my request use?",
        "The active environment supplies variables to requests. Selecting a row here lets you edit it independently.",
        "Create an environment and add a variable such as baseUrl. Use {{baseUrl}}/health in your request.",
        "Compare inherited values and overrides. Use Review Switch to check the impact before activating a different environment.",
        "Confirm the resolved server in Preview.")

    static let inheritance = RillGuide(
        "environment",
        "Should I inherit values?",
        "Inheritance lets several environments reuse the same settings. A local value can override a shared one.",
        "Choose Standalone to keep a separate set of values, or follow the workspace default for shared settings.",
        "Select a specific parent to stay linked to it if the default changes.",
        "After creating the environment, review its variables before switching.")

    static let profiles = RillGuide(
        "auth",
        "How do I reuse a login?",
        "An authentication profile describes how to send a credential. Several requests can share one profile.",
        "Save a test token in Secrets. Choose New profile and give it a name.",
        "Choose Bearer token if the API expects it. Reference the secret by name.",
        "Select the profile in Auth and check the destination before sending.")

    static let secrets = RillGuide(
        "auth",
        "Where should I store a token?",
        "A named secret keeps the value in Keychain so requests can refer to it by name.",
        "Choose New secret. Enter a name like testToken and paste the token in the value field.",
        "Choose Create secret. Select the name in a profile or use {{secret:testToken}} in a supported field.",
        "Replacing a value affects every reference to that name.")

    static let tls = RillGuide(
        "tls",
        "Do I need a TLS profile?",
        "Most HTTPS servers work with system trust. Use a profile for a private certificate authority or a client identity.",
        "Choose New profile. For private trust, add an approved DER or PEM certificate under Custom trust.",
        "For mutual TLS, select your identity from Keychain. Keep certificate verification on.",
        "Select the profile in the request’s Auth tab and retry. Check the hostname if verification fails."
    )

    static let trust = RillGuide(
        "tls",
        "Which certificate do I need?",
        "A private server may use a certificate authority that your Mac does not yet trust.",
        "Verify the hostname and get the approved CA certificate from the service owner.",
        "Choose Custom trust and add the certificate. Save the profile and retry with verification enabled."
    )

    static let identity = RillGuide(
        "tls",
        "What is a client identity?",
        "Some services use mutual TLS to verify your Mac as well as the server.",
        "Use a PKCS#12 identity issued to you and its import password. Importing adds it to Keychain.",
        "Select the identity in your TLS profile, then choose that profile in Auth.")

    static let backup = RillGuide(
        "backup",
        "Should I include drafts?",
        "A backup saves a local copy of your workspace for recovery.",
        "Choose Workspace Only for saved requests. Include Drafts also keeps work in progress as requests on restore.",
        "Keep the file private. Ordinary fields may contain sensitive data, even when authentication passwords are omitted.",
        "Use Restore Backup to review the contents before replacing workspace data.")

    static let git = RillGuide(
        "sharing",
        "How do I track changes locally?",
        "A Git export lets you compare revisions of the workspace in a local repository.",
        "Choose a dedicated folder. Initialize a repository if needed, then export the current workspace.",
        "Review workspace.json for private URLs, headers and bodies. Check Status before committing reviewed files."
    )

    static let folder = RillGuide(
        "sharing",
        "How do I exchange files?",
        "Folder sync lets you review differences between local workspace data and a folder.",
        "Choose a dedicated folder. Check which items will change and resolve conflicts.",
        "Review the JSON for sensitive values before publishing or importing changes.")

    static let sharing = RillGuide(
        "sharing",
        "How do I share a copy?",
        "A read-only share lets another client retrieve a copy while the server is running.",
        "Review the data and network scope. Keep the share local unless you intend network access.",
        "Generate a token and start the share. Treat the token as a password.",
        "Stop the share when the other client has saved its copy.")

    static let extensions = RillGuide(
        "sharing",
        "What does enabling an extension do?",
        "Extensions provide data such as request templates and mock routes.",
        "Choose a directory and select Discover. Inspect each service and its contents.",
        "Only enable a manifest you trust. Review it again if the file changes.")

    static let sync = RillGuide(
        "sync",
        "How do I sync a workspace?",
        "Account sync is optional. It lets you transfer workspace data between devices.",
        "Keep a private backup before your first sync. Verify the account and workspace.",
        "Review changes and resolve conflicts before applying them. Configure local credentials on each device."
    )

    static let settings = RillGuide(
        "accessibility",
        "Where do I change the display?",
        "General controls how Rill looks on this Mac. Changes apply immediately.",
        "Choose a light or dark appearance, or follow your Mac.",
        "Use Response limits for large replies and Snapshots to decide what stays on disk.")

    static let assistantSetup = RillGuide(
        "ask-rill", "Which assistant setup should I use?",
        "Choose an in-app provider for Ask Rill or connect Rill as a local tool in another app.",
        "Use the folder setup for Bob Shell or ChatGPT desktop.",
        "For another client, check that it supports local MCP over stdio and the mcpServers format. Copy the settings into that client.",
        "Keep Rill in its current location so the client can find its helper.")

    static let agents = RillGuide(
        "ask-rill",
        "How do I start with Ask Rill?",
        "Choose an available provider to ask for help with an API or draft an action.",
        "Review the provider and where it processes messages. Configure its requirements before starting a chat.",
        "Try a question without private data. Review attachments, destinations and proposed changes before approving actions."
    )

    static let limits = RillGuide(
        "response",
        "Why is a reply cut short?",
        "Download controls how much response data Rill can receive. Preview limits what the editor displays.",
        "Check both limits. A larger preview can only display data within the download limit.",
        "Send again to test a change. Set Exchanges to keep above zero if you want to compare replies this session."
    )

    static let snapshots = RillGuide(
        "history",
        "What will stay on this Mac?",
        "Snapshots let you inspect previous replies after reopening Rill.",
        "Enable recording to keep response metadata. Only keep bodies when needed, since they may contain private data.",
        "Turning recording off keeps older snapshots. Use Clear history to remove them.")

    static let chat = RillGuide(
        "ask-rill",
        "What can I ask Rill?",
        "Ask about an API concept or describe what you want to change in this workspace.",
        "Try “Which environment is active?” or “What does a 401 response mean?”",
        "Review what you share with a provider. Keep tokens and private data out of prompts.",
        "Check the proposed target and effects before approving an action.")

    static let chats = RillGuide(
        "chat-history",
        "How do I resume a chat?",
        "Find a previous conversation in this workspace.",
        "Search for a name or phrase and open the matching chat.",
        "Check the current environment and request before following an earlier suggestion.")
}
