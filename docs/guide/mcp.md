<!-- Generated from Sources/Rill/Resources/Help.json by scripts/handbook.py -->

# MCP

[← Handbook](../README.md) · [Configuration and integration](../CLI-AGENTS.md#connect-a-local-mcp-client) · [More examples](../CLI-AGENTS.md#mcp-use-cases)

[Connect a client](mcp.md#connect-a-local-mcp-client) · [IBM Bob Shell](mcp.md#set-up-mcp-in-ibm-bob-shell) · [ChatGPT desktop](mcp.md#set-up-mcp-in-chatgpt-desktop) · [Approvals](mcp.md#review-mcp-approvals) · [Use cases](mcp.md#try-mcp-workflows) · [Troubleshooting](mcp.md#troubleshoot-mcp)

## Connect a local MCP client

With Rill 1.3.0 for Mac, an agent can use the Model Context Protocol (MCP) to inspect a project and propose API checks. Your client starts the Rill CLI directly. Rill’s desktop can stay closed.

1. Choose a trusted native Rill workspace or Postman v2 collection in a JSON file up to 8 MiB. Start with a disposable copy. Names, IDs and destinations may be shared with the client.
2. Find the absolute paths to the 1.3.0 CLI and your JSON file. For an installed command, run command -v rill in Terminal. For a source build, run swift build --product RillCLI, then append /RillCLI to the path printed by swift build --show-bin-path.
3. Open the IBM Bob Shell or ChatGPT desktop topic below. The client launches the executable with mcp --project and the file path as separate arguments. It uses standard input and output, so you need no server URL or listening port.
4. In a fresh chat, ask “Use Rill to list the requests and collections in this project. **Send** nothing and make no changes.” Check that the names match your file and list_targets reports sendsRequests as false.

> [!NOTE]
> Use a client you trust to display the review and wait for your decision. Its other tools may have their own file or network access. Keep passwords, keys and tokens out of chat and configuration.

**Related**　[Set up MCP in IBM Bob Shell](mcp.md#set-up-mcp-in-ibm-bob-shell) · [Set up MCP in ChatGPT desktop](mcp.md#set-up-mcp-in-chatgpt-desktop) · [Review MCP approvals](mcp.md#review-mcp-approvals) · [Try MCP workflows](mcp.md#try-mcp-workflows) · [Troubleshoot MCP](mcp.md#troubleshoot-mcp) · [Install the CLI in Terminal](share-and-connect.md#install-the-cli-in-terminal)

## Set up MCP in IBM Bob Shell

Start here to use Rill from Bob Shell. To use Bob as a provider inside the Rill app, open the related Ask Rill topic instead.

1. In the project folder where you start Bob, open or create .bob/mcp.json. If it already has servers, keep them and add just the rill entry under mcpServers.
2. Replace both example paths with absolute paths on your Mac. Keep each argument separate, even if a path contains spaces.

   ```json
   {
     "mcpServers": {
       "rill": {
         "command": "/absolute/path/to/RillCLI",
         "args": [
           "mcp",
           "--project",
           "/absolute/path/to/customers.json"
         ]
       }
     }
   }
   ```

3. Check the command before trusting the folder. Start bob chat there and sign in if asked.
4. Ask “Use Rill to list my collections without sending anything.” If Bob requests List Targets permission, choose Approve Once. Check the names before asking for a preview.

> [!NOTE]
> This file applies to the project. Keep personal paths out of shared repositories. Selecting Approve Once lets Bob call the tool. Rill still requires a separate decision to send or save.

**Related**　[Connect a local MCP client](mcp.md#connect-a-local-mcp-client) · [Review MCP approvals](mcp.md#review-mcp-approvals) · [Try MCP workflows](mcp.md#try-mcp-workflows) · [Connect IBM Bob](ask-rill.md#connect-ibm-bob)

## Set up MCP in ChatGPT desktop

Use a local Codex project on the Mac that holds the CLI and the project file. This setup applies to local chats in that project. Hosted chats need a separate connection.

1. Open or create .codex/config.toml inside the project folder. Keep the other settings. If a rill server already exists, edit its table so you have only one copy.
2. Replace the executable and JSON paths with absolute paths on this Mac.

   ```toml
   [mcp_servers.rill]
   command = "/absolute/path/to/RillCLI"
   args = ["mcp", "--project", "/absolute/path/to/customers.json"]
   ```

3. Review the configuration before trusting the folder. Open it as a local project in ChatGPT desktop and start a fresh Codex chat.
4. Ask “Use Rill to list my requests. Do not send or change anything.” Look for list_targets and check that the result matches the project.

> [!NOTE]
> The client can block a tool before Rill opens its form. A blocked tool gives no evidence about whether the service is ready. Keep the project local and leave trust protections enabled.

**Related**　[Connect a local MCP client](mcp.md#connect-a-local-mcp-client) · [Review MCP approvals](mcp.md#review-mcp-approvals) · [Try MCP workflows](mcp.md#try-mcp-workflows) · [Troubleshoot MCP](mcp.md#troubleshoot-mcp)

## Review MCP approvals

Discovery and previews send no API requests. Your client may ask for tool permission first. Only the separate Rill confirmation authorizes the action shown.

1. Read the environment, methods, destinations and attempt limits. To open the review in Bob, choose Approve Once for the tool when prompted.
2. For a single send, check **Send** this request once and submit. To decline, leave the box off and submit. Saving a draft or changing a mock requires its own decision.
3. Compare saved paths offline checks a public ID such as 42. It shares matching request IDs only. In a Mac dialog, check the box and choose Compare paths to allow it, or choose Cancel to decline.
4. Ask to cancel an unused preview. To interrupt a running collection in Bob or a local Codex chat, focus the chat and press Esc. Check the service before repeating a request that may already have arrived.

> [!NOTE]
> Reviews expire after five minutes and forms after two. For a client without forms, you can add "--native-approval" last in args and reconnect. The optional Mac dialog defaults to Cancel and closes after one minute. A refusal ends that review.

**Related**　[Try MCP workflows](mcp.md#try-mcp-workflows) · [Troubleshoot MCP](mcp.md#troubleshoot-mcp) · [Connect a local MCP client](mcp.md#connect-a-local-mcp-client)

## Try MCP workflows

Try one prompt at a time in the connected client. Substitute names from your project. The examples use a native workspace and public test data.

1. “**Preview** Customer lookup in Customer regression on Staging. Set region to west just for this run. Stop before sending.” An override needs an editable field.
2. “Run the cookie and JWT customer regressions once each on Staging for customer 42. Which steps passed, failed or were skipped?” Review each collection separately.
3. “**Preview** a load test of Customer lookup on Staging with 20 GETs and at most two in flight. Wait for my decision.” Only load test a service you control.
4. “Draft a POST to http://127.0.0.1:8080/customers with JSON `{"name":"Ada"}` and check for 201. Show me the preview only.” Use your own test port. You can later send once and decide separately whether to save.
5. “Create a temporary local mock for `GET /health` returning 200. Start it, run only my public Health check against it once, inspect its calls and stop it.” Verify the preview points to the loopback mock.

> [!NOTE]
> Postman v2 projects support a saved request or folder. Use a native workspace for one-run inputs, login sessions, load tests, temporary requests and local mock management.

**Related**　[Review MCP approvals](mcp.md#review-mcp-approvals) · [Troubleshoot MCP](mcp.md#troubleshoot-mcp) · [Run a collection](test-and-automate.md#run-a-collection) · [Build a local mock API](test-and-automate.md#build-a-local-mock-api)

## Troubleshoot MCP

Start with the last tool result. A failed check, an unapproved run and a missing reply call for different next steps.

1. No tools appear? Check the project folder, trust decision, executable and file paths. Restart the connection and ask for the project list again.
2. Project changed? Reconnect the Rill MCP server in the client. Check the new destination in a fresh preview. Listing targets in the old session cannot reload the file.
3. Missing input? Select the right collection and request. Use only listed editable fields. If the field is unavailable, stop and update the saved project before previewing again.
4. Login failed? A 401 alone cannot identify bad credentials. Check the local profile and service logs. For mutual TLS, check the exact HTTPS origin and Keychain access. Keep certificate verification enabled.
5. No reply after dispatch? Receipt and effects are unknown. Check server state before retrying. A repeat run still omits raw headers and bodies.

> [!NOTE]
> If you declined or the review expired, no approval remains. Start a new preview only when you want another run.

**Related**　[Connect a local MCP client](mcp.md#connect-a-local-mcp-client) · [Review MCP approvals](mcp.md#review-mcp-approvals) · [Use a token or authentication profile](send-and-inspect.md#use-a-token-or-authentication-profile) · [Fix certificate and mutual TLS errors](send-and-inspect.md#fix-certificate-and-mutual-tls-errors)

---

[Back to chapter links](#mcp) · [All topics](../README.md)
