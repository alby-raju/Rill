# Run API tests with Ask Rill

Choose **Ask Rill** in the Mac app or press **⇧⌘J**. Start with **Quick commands** to try a test without an AI account. Choose **IBM Bob** for natural language instructions.

![The Ask Rill window with test setup on the left and the message box at the bottom](images/agent-chat.png)

## Try one request

1. [Start a local health endpoint](wiki/Workbench-Quick-Start.md#create-a-local-api) and copy the server address. Leave the mock running.
2. In **Ask Rill**, choose **GET from a URL**. Paste the address in **Request URL** and append `/health`.
3. Choose **Run this request** and press **⌘Return** or the up arrow.
4. Check that the server matches your local address and the plan has one request. **Edit** lets you make corrections. **Approve & Run** sends the request once.
5. Expect **HTTP 200 × 1** and one pass. When finished, stop the server under **Local Mocks**.

You can also include one address in a message, such as `Run https://api.example.com/health`. Use your own address. An address in the message replaces the one in **Test setup**. Check the destination every time.

## Use your own API

| Source | What to supply | Try saying |
| --- | --- | --- |
| **GET from a URL** | Full URL including the path, without a query, fragment or credentials | `Run this request` |
| **Current request** | Open the request in Workbench first. Choose the environment there. Enter the target server in chat. | `Run this request against https://staging.example.com` |
| **Collection JSON** | Choose a Postman v2 collection and optionally **Add Postman environment…**, or choose a self-contained Rill workspace JSON on its own. | `Run this collection against https://staging.example.com` |

For a request or collection, give only the server, including `https://` and the port if needed. Rill sends every step to that server, retaining paths and parameters. It supplies a missing `{{baseUrl}}`. Resolve other variables in the selected environment or file. **Current request** uses its API definition, authentication profile backed by an ordinary variable and trusted TLS profile, if selected. Check files and requests for credentials or private data before switching servers.

## Connect IBM Bob

1. Follow [IBM's Bob Shell installation and setup](https://bob.ibm.com/docs/shell/getting-started/install-and-setup). Complete the license setup and check that `bob` runs in Terminal. Use the trusted installation approved by your team.
2. Obtain an [IBM Bob inference API key](https://bob.ibm.com/docs/shell/account/api-keys). A general API key also needs the team ID. [Noninteractive Bob Shell](https://bob.ibm.com/docs/shell/getting-started/start-bobshell-non-interactive) requires API credentials even when you are signed in interactively.
3. In Ask Rill, change **Quick commands** to **IBM Bob**. Open the sliders beside the provider if needed. If Rill cannot find Bob, use `command -v bob` in Terminal, click **Choose bob…**, then press **⇧⌘G** in the file picker and paste the full path.
4. Enter the key in **API key for this chat** and the team ID if applicable. Choose **Done** in the settings popover. Rill also recognizes `BOB_API_KEY` and `BOB_TEAM_ID` in the app process environment. Finder launches usually won't see Terminal variables.
5. Attach your collection, set the server and type `Please execute this JSON against the selected server`. Press **⌘Return**, check the plan and approve it.

IBM account policies, logging and usage charges may apply. The integration uses Bob Shell's noninteractive interface. Automated tests use a simulated Bob executable. Verify your installation and account with the local health request first.

### Other choices

- **Quick commands** recognizes the example run and load phrases locally. No model is involved.
- **Apple Intelligence** uses an available on-device model on a compatible Mac with macOS 26 or later.
- **Ollama** needs a running local service at `127.0.0.1:11434`. Enter the exact installed model name under the sliders.

## Repeat a test and read the results

Use a server you have permission to load test. Start small. Try `Load test 20 requests with concurrency 2`. This repeats **each step** 20 times, with up to two requests in flight overall. A three-step collection makes 60 requests. Verify the total before approval. **Stop** cancels outstanding work. It cannot undo a request the server has already handled.

- **Passed / Failed** counts completed requests. A request without explicit checks needs an HTTP 2xx response. A stopped run shows how many requests finished.
- **Checks** counts individual tests. A response may pass one check and fail another. Review the step and status code in each failure.
- **Elapsed** is total run time. **p95 latency** is the time within which at least 95% of measured HTTP responses arrived. Timeouts without an HTTP response are excluded.
- **HTTP 200 × 19** means 19 responses returned 200. Rill calculates these results from the traffic it observed.

## Privacy and limits

- Each message creates a fresh plan. Rill removes the explicit HTTP address before asking the provider to interpret the instruction. Files, environment values, API responses and earlier messages stay out of the model prompt. Keep private information, keys and file paths out of chat. Closing the window clears the conversation and provider settings in Rill.
- Bob runs one turn in a temporary directory with tool groups, MCP and subagents disabled. Rill checks for global lifecycle hooks. Organizational settings may still apply.
- Use one short English instruction, digits for counts, and a single HTTP or HTTPS destination. Rill rejects unsupported model replies. A provider cannot select a file, change the destination or approve a run.
- Load tests accept GET and HEAD only. The maximum is 500 total requests, 10 at once and 30 seconds per request. JSON files are limited to 8 MiB and optional environment files to 4 MiB. Redirects are off. Requests run independently.
- Use [Terminal](CLI.md#use-your-own-server) or [Workbench](WORKBENCH-TOOLS.md) for Keychain credentials, OAuth flows, client certificates, uploads, scripts, chained variables, or larger and more complex test plans. Keep server verification enabled.

## Troubleshooting

| What happened | What to check |
| --- | --- |
| Bob can't plan the test | Check the installed Bob version, Node.js, key, team ID and network. If global hooks are configured, use Quick commands or an approved installation without hooks. |
| The plan was rejected | Use one of the example phrases. Give the count first and concurrency second. Use digits. Keep filenames and secrets in the file picker or settings. |
| A file failed validation | Choose a self-contained collection. Check for missing variables, scripts, uploads and authentication dependencies. See [CLI file runs](CLI-COLLECTIONS.md) for other options. |
| The server returns 401 or 403 | Check credentials and permission for this destination. A Bob key authenticates the planner only. |
| The certificate fails | Check the server name and trust chain. See [CLI certificate setup](CLI-COLLECTIONS.md#ca-trust-and-mutual-tls-from-files) or [Mac TLS profiles](DESKTOP-EXCHANGE.md#test-an-internal-https-server). |
