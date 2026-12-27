# Ask Rill about an API

Choose **Ask Rill** on the home screen or request toolbar, or press **⇧⌘J**. You can also find it in the Library or under **Workspace tools → Sessions and testing**.

The chat floats over Workbench. Use **Expand** for more room and **Collapse** to return to the compact panel. **Close** hides the chat. **New chat** clears the active conversation and attachments. Saved conversations remain in [Chat history](#find-a-previous-answer).

[Apple Intelligence](#use-apple-intelligence) is the default. It runs on a compatible Mac with macOS 26 or later. If it’s unavailable, Rill explains what to check. Only you can [connect IBM Bob](#connect-ibm-bob).

Ask about HTTP APIs, testing or using Rill. Press **Return** or **⌘Return** to send a message. Keep secrets out of chat.

Start with “What can you do?” You can ask a question before opening a request or choosing a server. The assistant can ask for clarification, explain an API concept or suggest a next step. Rill asks you to review each draft change and each API run separately.

![Ask Rill with a welcome wave and a message box for questions and JSON attachments](images/agent-chat.png)

## Find a previous answer

Choose the clock in **Ask Rill** to open **Chat history**. Search questions and replies, then select a conversation. Expand the panel to keep your results beside the transcript. The back arrow returns to the current chat with your draft intact. Browsing an old conversation is read-only and sends nothing to an AI provider or API.

**Save chats** starts on for each local workspace. Rill keeps up to 50 conversations and 200 completed question and reply pairs in total, removing older entries as needed. It saves the displayed question, answer or short action summary, provider name and time. Rill omits unsent drafts, errors, attachments, file names, raw run destinations and editable proposals. Text that you paste or that the model repeats can still contain sensitive data.

Rill encrypts the archive on this Mac with a key in macOS Keychain. Workspace exports, account sync and folder sync exclude the archive. If the key becomes unavailable, Rill cannot read that history. The disposable preview keeps chats in memory until quit.

- Turn off **Save chats** before sending a message to pause recording. Existing history stays available. Turning it back on starts a new saved conversation. Paused turns are never added retroactively.
- Use the trash button in a transcript to delete one saved chat, or **Clear history** to remove all saved chats for the current workspace. To also clear the active model context, return to Ask Rill and choose **New chat**.

## Understand and edit a request

Open a request in Workbench. Ask “What does this method do?” and follow up with “Which status codes should I test?” The assistant can use the method, authentication type, payload format and a summary of recent results. Describe the intended behavior in your own words when the answer depends on a private path or field.

Ask for one change at a time. Here are examples for an unsent draft.

| Your message | What to review |
| --- | --- |
| “Change this request to POST.” | The original and proposed HTTP methods. |
| “Add a JSON body for a sample order with a quantity and an item name.” | The complete replacement payload and its media type. |
| “Remove the body.” | Removal of the entire text or JSON payload. |
| “Set Accept to application/json.” | The header name and new value. |
| “Remove the Accept header.” | The header to remove. |

Review the proposed edit. Choose **Apply change** to update the open request or **Cancel** to leave it unchanged. Workbench saves an applied change [automatically on this Mac](WORKBENCH-TOOLS.md#automatic-saving). To send the updated request, ask for a run and review the separate plan. If the request changes during review, ask again on the intended request.

You can add or replace up to 16 KiB of JSON or plain text. To preserve fields from an existing payload, edit them in Workbench. Use Workbench for templates, structured forms, uploads, authentication and masked headers. The assistant cannot delete saved requests or collections.

Supported header edits include `Accept`, `Accept-Language`, `Cache-Control`, `Content-Language`, `Content-Type`, `If-Match`, `If-Modified-Since`, `If-None-Match`, `If-Unmodified-Since`, `Prefer`, `User-Agent`, `X-Correlation-ID` and `X-Request-ID`. Rill rejects edits to duplicate, disabled or protected fields.

## Try one request

1. [Start a local health endpoint](wiki/Workbench-Quick-Start.md#create-a-local-api) and copy its address. Leave the mock running.
2. Open a GET request to that address with `/health` appended. Choose **Test with AI**. It fills the empty message field with `Run my current request`. You can change that message before sending it.
3. Press **Return**. Check that the plan shows your local server and one request. Choose **Edit** to revise the message or **Approve & Run** to send the request.
4. Expect **HTTP 200 × 1** and one pass. Ask “What does that status tell me?” Keep the mock running for a [load test](#repeat-a-test-and-read-the-results), or stop it in **Local Mocks**.

## Use your own API

| What you want to do | What to send |
| --- | --- |
| Send a GET | Paste the full URL, including the path. Omit credentials, query strings and fragments. |
| Test the request open in Workbench | “Could you run my current request?” uses the draft and selected environment. |
| Try the open request on another server | `Run my current request against https://staging.example.com` |
| Test an attached collection | `Run this collection against https://staging.example.com` |

Replace the example server with yours. For a request or collection that already has paths, supply only the scheme, host and optional port. Rill keeps the paths and parameters. Check that the destination may receive the request headers, credentials and bodies before approving.

To attach a file, click the paperclip (**Attach JSON**) or drop a collection into chat. Use one Postman v2 collection JSON file. You can select its optional Postman environment JSON at the same time or attach it separately. A self-contained Rill workspace JSON works on its own.

With a new attachment, send `run this attached JSON file` or `Run this collection`. Rill asks for the target server. Reply with just the server address, such as `https://staging.example.com`. Rill supplies a missing `{{baseUrl}}`. Resolve other variables in the environment or file.

Remove the collection before switching back to a single request or asking for a draft change. Changing attachments or switching providers resets the context for follow-up questions.

![Reviewing the server and three requests in a collection](images/agent-review.png)

## Use Apple Intelligence

Turn on Apple Intelligence in **System Settings → Apple Intelligence & Siri** and let the model download. In Rill, choose **AI settings** or **Set up AI** in chat to go directly to **AI agents**. You can also open **Rill → Settings** over your workspace. Opening Settings from the app menu always starts on **General**. Select **AI agents**, check that **Apple Intelligence** is ready, then choose **Done** to return to chat.

![Apple Intelligence readiness and model context in AI agents](images/ai-agents.png)

Rill explicitly uses Apple’s [on-device SystemLanguageModel](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel). Once the model is available, you can chat offline. Rill does not route this inference to Private Cloud Compute or fall back to IBM Bob. An approved test still sends request data to its target.

Apple describes [unlimited foreground requests](https://developer.apple.com/videos/play/wwdc2026/8011/?time=806) for this on-device model. Background activity may slow down when the Mac is busy. Chat with Apple Intelligence uses no IBM credits. An API you test can have its own fees and limits.

### Read the token count

The chat footer shows how much of the model’s [context window](https://developer.apple.com/documentation/foundationmodels/managing-the-context-window) the current call uses. **Settings → AI agents** shows the current or last call. Instructions, chat, API context and output share that space. Rill limits generated output to 512 tokens per call.

The count can reset during one reply. **Intent** identifies what you’re asking for. **Answer** or **Edit** starts a fresh call to write the reply or propose a change.

With a compatible build of Rill, macOS 27 or later updates the count as Apple generates the response. On macOS 26.4 or later, Rill can also count the completed transcript when live updates are unavailable. If the system or build doesn’t support counting, Rill omits the count.

## Connect IBM Bob

Choose IBM Bob if you want to use your IBM account. Rill never switches to Bob automatically. IBM receives chat and limited API summaries when you use Bob, even when testing a local API. Check your IBM account terms and team policy before use.

1. Follow [IBM's Bob Shell installation and setup](https://bob.ibm.com/docs/shell/getting-started/install-and-setup). Use Node.js 24 or later. Complete the license setup and check that `bob` runs in Terminal. Use the trusted installation approved by your team.
2. Obtain an [IBM Bob inference API key](https://bob.ibm.com/docs/shell/account/api-keys). A general API key also needs the team ID. [Noninteractive Bob Shell](https://bob.ibm.com/docs/shell/getting-started/start-bobshell-non-interactive) requires API credentials even when you are signed in interactively.
3. In **Rill → Settings → AI agents**, click **IBM Bob** to view setup. Apple Intelligence stays active while you configure Bob.
4. Check the **Bob Shell** path. Use `command -v bob` in Terminal to locate the executable and **Choose…** to select it. **Clear** removes the path and keeps the key.
5. Enter the **API key** and, for a general key, the **Team ID**. Choose **Use IBM Bob** when ready, then **Done**. Return to chat and ask “What can you do?” before trying the [local health request](#try-one-request).

![Bob Shell path, key and activation controls in AI agents](images/ai-bob.png)

Your choice applies to all workspaces on this Mac. Select **Apple Intelligence** to switch back at any time.

Rill remembers the path and team ID. The key you enter stays in memory until you click **×** in the key field or quit Rill. Blank fields use `BOB_API_KEY` and `BOB_TEAM_ID` from the app’s environment if available. Finder launches usually won’t inherit Terminal variables. After you quit, Rill starts with Apple Intelligence unless you previously activated Bob and both its executable and an environment key are available.

## Repeat a test and read the results

After a GET or HEAD, ask `load test this` or `performance test this`. By default, Rill plans 10 repetitions of **each step**, one request at a time.

You can give the count and concurrency in either order. `Load test 20 requests with concurrency 2` and `With concurrency two, run twenty iterations` both repeat each step 20 times with up to two requests in flight overall. A three-step collection makes 60 requests.

Only load test servers you have permission to use. Review the destination and total before approving. **Stop** cancels outstanding work. It cannot undo requests the server has already handled.

- **Passed / Failed** counts completed requests. A request without explicit checks needs an HTTP 2xx response. A stopped run shows how many requests finished.
- **Checks** counts individual tests. A response may pass one check and fail another. Review the step and status code in each failure.
- **Elapsed** is total run time. **p95 latency** is the time within which at least 95% of measured HTTP responses arrived. Timeouts without an HTTP response are excluded.
- **HTTP 200 × 19** means 19 responses returned 200. Rill calculates these results from the traffic it observed.

## Privacy and limits

- **Chat context.** The selected model receives your message with the explicit HTTP address removed and a short history of recent messages, AI replies and action summaries. Rill can include the open request’s method, authentication type, body format, counts of headers, parameters and assertions, expected and observed status codes, check totals and latency. When a collection is attached, Rill indicates its presence.
- **Private data.** Rill leaves raw request URLs, field values, names, credentials, environment data, files and response bodies out of the context it builds. Anything you type can still disclose private information. Use synthetic examples. Verify AI explanations against the actual request and results in Rill.
- **Bob Shell.** Each turn runs in a temporary directory with [tool groups](https://bob.ibm.com/docs/shell/core-concepts/tools), MCP and subagents disabled. Rill checks for global [lifecycle hooks](https://bob.ibm.com/docs/shell/configuration/lifecycle-hooks). Bob Shell can keep [task history and logs](https://bob.ibm.com/docs/shell/configuration/configuring) independently. Deleting local chat history has no effect on Bob’s records.
- **Execution.** Rill validates proposed actions locally. A provider cannot select a file, set the destination or approve a run. Use one HTTP or HTTPS destination per plan. Review the source before approving. The target can receive a credential already loaded for the current request, as well as literal values in the request or collection. This also applies when you change servers. Ask Rill does not look up additional Keychain or shell secrets to run a test.
- Load tests accept GET and HEAD only. The maximum is 500 total requests, 10 at once and 30 seconds per request. JSON files are limited to 8 MiB and optional environment files to 4 MiB. Redirects are off. Requests run independently.
- Use [Terminal](CLI.md#use-your-own-server) or [Workbench](WORKBENCH-TOOLS.md) for named Keychain secrets, OAuth flows, client certificates, uploads, scripts, chained variables, or larger and more complex test plans. Keep server verification enabled.

## Troubleshooting

| What happened | What to check |
| --- | --- |
| Apple Intelligence is unavailable | Check **Rill → Settings → AI agents** for the reason. On a compatible Mac, check the macOS version, turn on Apple Intelligence and allow the model download to finish. |
| Bob can’t respond | Check the Bob Shell executable, Node.js version, license, key, team ID and network. If global hooks are configured, use an approved installation without hooks or choose Apple Intelligence on a compatible Mac. |
| The assistant needs more context | Describe what the endpoint should do using synthetic examples. Restate relevant details from earlier in a long conversation. |
| A change was rejected | Check the open draft, remove any collection attachment, and request one supported change. Use Workbench to edit protected fields. |
| The plan was rejected | Describe one test at a time. Label the counts, for example `20 requests` and `2 at a time`. Use the paperclip for files and keep secrets out of chat. |
| A file failed validation | Choose a self-contained collection. Check for missing variables, scripts, uploads and authentication dependencies. See [CLI file runs](CLI-COLLECTIONS.md) for other options. |
| The server returns 401 or 403 | Check credentials and permission for this destination. A Bob key authenticates the AI session only. |
| The certificate fails | Check the server name and trust chain. See [CLI certificate setup](CLI-COLLECTIONS.md#ca-trust-and-mutual-tls-from-files) or [Mac TLS profiles](DESKTOP-EXCHANGE.md#test-an-internal-https-server). |
