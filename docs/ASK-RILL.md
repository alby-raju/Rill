# Ask Rill

[← Handbook](README.md) · [Work offline](#find-instructions-offline) · [Providers](#use-apple-intelligence) · [Privacy and limits](#privacy-and-limits) · [Troubleshooting](#troubleshooting)

Open **Ask Rill** on Home or the request toolbar, or press **⇧⌘J**. Type a question and press **Return** or **⌘Return**. Keep credentials and private data out of chat.

| What do you want to do? | Where to start |
| --- | --- |
| Learn a task without a model | [Look up instructions](#find-instructions-offline). Try *How do I create a workspace?* |
| Make a change without a model | [Create a workspace or collection](#create-a-workspace-and-a-collection). Review the name before applying it. |
| Test the open collection without a model | [Review the requests](#run-a-saved-collection). Approving the run sends traffic to the listed destinations. |
| Use a model to explain or change a request | Set up [Apple Intelligence](#use-apple-intelligence) or [IBM Bob](#connect-ibm-bob), then [review an edit](#understand-and-edit-a-request). |
| Ask for a test in your own words | [Try one request](#try-one-request), [ask for a saved request by name](#run-a-saved-request-by-name) or [attach a collection](#use-your-own-api). |
| Revisit a result or remove an old conversation | [Read the results](#repeat-a-test-and-read-the-results) or [manage chat history](#find-a-previous-answer). |

## Find instructions offline

**1.1.0** · Rill can answer questions about using the app from its built-in [handbook](README.md). No model or internet connection is needed for a matching guide answer.

1. Choose **New chat**. Select **How to start** and press **Return**, or ask “How do I create a workspace?” or “How do I set up IBM Bob?”
2. Read the steps in chat. Choose **Read in Rill Help** to open the source topic. Asking for instructions leaves your workspace unchanged.
3. Ask “What next?” for a related topic, or use **Related topics** in the guide. If a suggestion appears, select it to put it in the message field. Edit it before pressing **Return**.

![Ask Rill answering a workspace question with the source guide, four steps and a suggested action](images/agent-guide.png)

For more detail after a guide answer, try “Explain step 2”. With a configured provider, Rill passes that question and the guide topic to the model. This explanation has no access to workspace data, prior chat or actions. To create a workspace or collection after reading its guide, ask “Can you do that for me?” and supply a name.

To keep a search on your Mac, use **Help → Rill Offline Help**. If a question has no guide match or includes a URL or attachment, Rill can ask your selected provider to interpret the message. **Contact & feedback** opens GitHub forms in your browser.

In **Rill 1.0.0**, open **Help → Rill Offline Help** directly. For a question about an API or your own data, check [which information your provider receives](#privacy-and-limits) before sending it.

## Create a workspace and a collection

**1.1.0** · A workspace separates a project's requests, cookies and history. A collection groups requests inside the current workspace. These two short commands work locally, even without an AI provider.

1. Finish any active sends and start a chat without attachments. Ask “Create a workspace called Sandbox”. Choose a fresh name if Sandbox already exists.
2. Check **Create local workspace** and the name. Choose **Create and switch** to save your current work and open Sandbox. Switching stops your local mock servers and closes the current chat. Choose **Edit message** to revise the proposal without switching.
3. Reopen **Ask Rill** in Sandbox. Ask “Create a collection called Receipts”.
4. Review **Create collection** and the name, then choose **Apply change**. Look for **Receipts** in the sidebar. You can now [add a request and run the collection](WORKBENCH-TOOLS.md#run-a-saved-collection).

If you leave out the name, reply with just the name or type `Cancel` when prompted. Rill asks you to review the name before creating anything.

```mermaid
flowchart TD
    Q["How do I create a workspace?"] --> H["Read the steps in chat"]
    H --> S["Read in Rill Help"]
    C["Create a workspace called Sandbox"] --> R["Review the name and switch"]
    R -->|Edit message| D["Keep working here"]
    R -->|Create and switch| W["Open Sandbox"]
```

To do this by hand in either version, open the workspace menu in the sidebar, choose **New workspace…**, enter the name and choose **Create**. Use **File → New Collection** inside that workspace.

## Work across Rill

**1.1.0** · For model-assisted actions, [Apple Intelligence](#use-apple-intelligence) is the default on compatible Macs with macOS 26 or later. You can [connect IBM Bob](#connect-ibm-bob) in Settings. The selected model proposes one action at a time. Rill looks up the items on your Mac. Use the names in your workspace, even with all tabs closed.

In the Library, **What can you do?** and **Plan a load test** suggest a message. You can edit it before sending. Opening a suggestion preserves an existing draft.

| Try asking | What happens |
| --- | --- |
| “List my collections” | See a local summary. Use a collection name to ask about its requests. |
| “Rename the Receipts collection to Orders” | Review the original name and the proposed name. |
| “Switch to the Staging environment” | Confirm the environment before using it for other requests. |
| “Move List orders to Receipts” | Check the request and destination collection. Transfers that affect inherited authentication require Workbench. |
| “Switch to dark mode” | Review the appearance change. You can also ask about editor size, wrapping and pane layout. |
| “Take me to Local Mocks” | Choose **Open** to continue in the native tool. |

**Apply change** saves the displayed edit. **Open** takes you to a tool where you complete the task. Check the card before continuing. **Edit message** returns to your wording without applying the proposal. For a task with several steps, review each change and ask for the next step separately.

<details>
<summary>Review an environment change before applying it</summary>

[![Switch to Staging prepares a change from no environment to Staging and offers Edit message or Apply change.](images/agent-environment-light.png)](images/agent-environment-light.png)

Check the active environment again before your next send. A change can affect both the server and the credentials.

</details>

### What you can change in chat

- **Library** — Create or rename a collection. Create a GET request with an optional URL, rename a request, duplicate it or move it to another collection. Use exact titles for these changes.
- **Request setup** — Change the method, replace a text or JSON body, edit a supported header, set a timeout in seconds or set an expected status code. You can assign an existing authentication or TLS profile to an eligible HTTPS request.
- **Environments and mocks** — Create a local environment, rename one, select it or clear the selection. You can also create a mock project. Starting a listener and editing routes happen in Local Mocks.
- **Preferences** — Change appearance, pane layout, editor font size, line wrapping or same-origin redirects.

For tasks such as importing a file, configuring certificates, editing credentials, connecting to a message broker or restoring a backup, ask Rill to open the relevant tool. You choose the files, credentials and final settings there.

## Find a previous answer

Use **Expand** for a larger chat and **Collapse** to return to the compact panel. **Close** hides the chat. **New chat** clears the active conversation and attachments.

Choose the clock in **Ask Rill** to open **Chat history**. Search questions and replies, then select a conversation. Expand the panel to keep your results beside the transcript. The back arrow returns to the current chat with your draft intact. Browsing an old conversation is read-only and sends nothing to an AI provider or API.

**Save chats** starts on for each local workspace. Rill keeps up to 50 conversations and 200 completed question and reply pairs in total, removing older entries as needed. It saves the displayed question, answer or short action summary, provider name and time. Rill omits unsent drafts, errors, attachments, file names, raw run destinations and editable proposals. Text that you paste or that the model repeats can still contain sensitive data.

Rill encrypts the archive on this Mac with a key in macOS Keychain. Workspace exports, account sync and folder sync exclude the archive. If the key becomes unavailable, Rill cannot read that history.

- Turn off **Save chats** before sending a message to pause recording. Existing history stays available. Turning it back on starts a new saved conversation. Paused turns are never added retroactively.
- Use the trash button in a transcript to delete one saved chat, or **Clear history** to remove all saved chats for the current workspace. To also clear the active model context, return to Ask Rill and choose **New chat**.

## Understand and edit a request

Open a request and ask “What does this API do?” Follow up with “Which status codes should I test?” In **1.0.0**, keep the request open.

In **1.1.0**, you can also try “Explain Admin Summary” from Home. Rill shows the method, server, recognizable parts of the path and what the endpoint likely does. It flags relevant settings, such as a body on a GET request. This is an inference from the saved request. Check the API documentation to confirm it.

Rill creates this overview on your Mac. It hides query values and replaces unfamiliar path segments with an ellipsis. The overview stays in the live chat. Apple Intelligence can use a general hint about the likely purpose and the resolved request’s settings to explain it and answer follow-up questions. For a collection, it sees summaries of up to six steps. Rill keeps this hint out of requests to IBM Bob. For follow-up questions like “Which status codes should I test?”, the model can use the method, authentication type, payload format and a summary of recent results.

Ask for one change at a time. The last two examples require Rill 1.1.0.

| Your message | What to review |
| --- | --- |
| “Change this request to POST.” | The original and proposed HTTP methods. |
| “Add a JSON body for a sample order with a quantity and an item name.” | The complete replacement payload and its media type. |
| “Remove the body.” | Removal of the entire text or JSON payload. |
| “Set Accept to application/json.” | The header name and new value. |
| “Remove the Accept header.” | The header to remove. |
| “Change List orders to POST.” | The saved request, its collection and the new method. |
| “Use the Sandbox TLS profile for List orders.” | The saved profile and destination for an HTTPS request. Omit the profile name to choose one locally. |

Review the proposed edit. Choose **Apply change** to update the request. Choose **Cancel** or **Edit message**, depending on the review, to leave it unchanged. Workbench saves an applied change [automatically on this Mac](WORKBENCH-TOOLS.md#automatic-saving). To send the updated request, ask for a run and review the separate plan. If the request changes during review, ask again on the intended request.

You can add or replace up to 16 KiB of JSON or plain text. To preserve fields from an existing payload, edit them in Workbench. In 1.1.0, you can assign an existing authentication profile to an eligible HTTPS request. Use Workbench for templates, structured forms, uploads, credentials, masked headers and sending requests that require a client certificate. The assistant cannot delete saved requests or collections.

Supported header edits include `Accept`, `Accept-Language`, `Cache-Control`, `Content-Language`, `Content-Type`, `If-Match`, `If-Modified-Since`, `If-None-Match`, `If-Unmodified-Since`, `Prefer`, `User-Agent`, `X-Correlation-ID` and `X-Request-ID`. Rill rejects edits to duplicate, disabled or protected fields.

## Run a saved request by name

**1.1.0** · From Home, ask “Run Login” or “Load test Admin Summary”. You can use your own words, even with all tabs closed. The selected model interprets your message and recent conversation. Rill looks up the name in the current workspace on this Mac. An exact title takes priority over partial matches.

If the Orders and Receipts collections both have a Login request, try “Run Login in Receipts”. When the name is ambiguous or only a close match, choose from the suggestions. Requests show the method, collection and a masked endpoint. Collections show a folder and request count. For more than five choices, filter by name or use **Previous** and **Next**. Choose **Edit message** to clarify. Picking a request for a run opens the review without sending it.

If a saved request has no URL, add one in Workbench. If Rill cannot resolve the server, check the environment or supply a server address without a path. Naming another request starts a fresh review in the same chat.

Check the request, destination, active environment, checks and traffic count. A name like “Staging Login” does not switch environments. Choose **Edit** to revise your message or **Approve & Run** to confirm the configuration and send the request. A changed request invalidates a pending approval.

Follow up with “Load test this” for a GET or HEAD request. Say “Run my current request” to switch to the open tab. After changing tabs or editing the workspace, you can start a fresh request in the same chat.

## Run a saved collection

Use the collection shortcut in **1.1.0** to prepare a run locally. In **1.0.0**, use the [collection runner](WORKBENCH-TOOLS.md#run-a-saved-collection) or [attach a JSON file](#use-your-own-api).

1. Open a saved collection. Choose **Test collection with Ask Rill** or choose **Test collection** in a new chat with the collection open. Both shortcuts prepare a review on your Mac without contacting a provider.
2. Check the collection name, environment and request count. The plan includes every request once, even rows hidden by a filter. Each step can use a different server. Check every method and destination.
3. Choose **Cancel** to send nothing, or **Approve & Run** to send the reviewed requests. After a change to the collection, start a fresh review.

[![The Store API review shows two GET requests on one server, the active environment and the Cancel and Approve & Run controls.](images/collection-review.png)](images/collection-review.png)

*This review includes List customers and List orders. The unfiled Service health request stays out of the run.*

If you see **Resume Ask Rill**, your draft, attachments or review are waiting for you in chat. Resolve any missing URLs or variables in Workbench before trying again.

### Ask for a collection by name

You can also ask by name from any tab. Try “Execute Checkout” or “Run the Checkout collection”. A collection saved in your workspace needs no JSON attachment. To see what it contains first, ask “Explain Checkout”. The overview covers up to ten requests.

“Run the collection” uses the open collection, the parent of the current request or the only saved collection. If several collections could fit, choose a collection in chat. A collection lookup never falls back to a similarly named request.

“Run all collections” prepares one review across the current workspace, in collection order. It includes the requests filed in those collections and skips **Unfiled**. The 500-request limit applies to the combined run. Review every destination before approving.

<details>
<summary>Compare a single collection with a run across collections</summary>

[![Review collections lists six requests across two servers and excludes unfiled requests.](images/agent-collections-dark.png)](images/agent-collections-dark.png)

This example spans two servers. Check each origin before approval, even if the requests share an environment.

</details>

To direct every step to one server, try “Run Checkout against https://staging.example.com”. Supply only the scheme, host and optional port. Verify that **every** request’s data and credentials may go to that server before choosing **Approve & Run**.

## Try one request

1. [Set up a local health check](WORKBENCH-TOOLS.md#set-up-a-mock-by-hand). Leave the mock running and the GET request open.
2. Choose **Test with AI**. It fills the empty message field with `Run my current request`. You can change that message before sending it.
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

Remove the attachments before switching back to a saved request or collection or asking for a draft change. Changing attachments or switching providers resets the context for follow-up questions.

![Reviewing the server and three requests in a collection](images/agent-review.png)

## Use Apple Intelligence

1. On a compatible Mac with macOS 26 or later, open **System Settings → Apple Intelligence & Siri**. Turn on Apple Intelligence and wait for the model to download.
2. In chat, choose **AI settings** or **Set up AI**. From the app menu, choose **Rill → Settings → AI agents**.
3. Check that **Apple Intelligence** is ready. Choose **Done** to return to chat and [try a local request](#try-one-request).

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
5. Enter the **API key** and, for a general key, the **Team ID**. Choose **Use IBM Bob** when ready, then **Done**. Open the [local health request](#try-one-request) and ask “Walk me through this request.”

![Bob Shell path, key and activation controls in AI agents](images/ai-bob.png)

Your choice applies to all workspaces on this Mac. Select **Apple Intelligence** to switch back at any time.

Rill remembers the path and team ID. The key you enter stays in memory until you click **×** in the key field or quit Rill. Blank fields use `BOB_API_KEY` and `BOB_TEAM_ID` from the app’s environment if available. Finder launches usually won’t inherit Terminal variables. After you quit, Rill starts with Apple Intelligence unless you previously activated Bob and both its executable and an environment key are available.

## Repeat a test and read the results

In **1.1.0**, ask “What happened with Checkout?” to bring back the latest run for that request or collection without sending it again. A preview alone has no results. Rill can recall up to 20 recent run receipts in the live chat. **New chat**, changing attachments or switching providers resets that context. [Chat history](#find-a-previous-answer) keeps short summaries when recording is on.

After a GET or HEAD, ask `load test this` or `performance test this`. By default, Rill plans 10 repetitions of **each step**, one request at a time.

You can give the count and concurrency in either order. `Load test 20 requests with concurrency 2` and `With concurrency two, run twenty iterations` both repeat each step 20 times with up to two requests in flight overall. A three-step collection makes 60 requests.

Only load test servers you have permission to use. Review the destination and total before approving. **Stop** cancels outstanding work. It cannot undo requests the server has already handled.

- **Passed / Failed** counts completed requests. A request without explicit checks needs an HTTP 2xx response. A stopped run shows how many requests finished.
- **Checks** counts individual tests. A response may pass one check and fail another. Review the step and status code in each failure.
- **Elapsed** is total run time. **p95 latency** is the time within which at least 95% of measured HTTP responses arrived. Timeouts without an HTTP response are excluded.
- **HTTP 200 × 19** means 19 responses returned 200. Rill calculates these results from the traffic it observed.

## Privacy and limits

- **Local help in 1.1.0.** Matching guide answers, the direct creation commands above and the open collection shortcut work on your Mac. Use **Help → Rill Offline Help** to search the guide directly.
- **Chat context.** For a model-assisted turn, the selected model receives your message with the explicit HTTP address removed and a short history of recent messages, AI replies and action summaries. Rill can include its available tools, counts of saved items, the kind of item used last, whether a collection is attached, and settings such as layout, redirect handling and whether an environment is selected. For the open request and a request discussed earlier, Rill can include the method, authentication type, body format and counts of headers, parameters and assertions. It can also include expected and observed status codes, check totals and latency. Apple Intelligence can receive hints about the likely purpose and which saved items match names in your message.
- **Private data.** Workspace lookup and the picker stay on this Mac. Rill does not include the workspace list, internal IDs, raw request URLs, field values, credentials, environment values, files or response bodies in its summaries. Names and other details you type into chat can reach your selected provider. Use synthetic examples. Verify AI explanations against the actual request and results in Rill.
- **Bob Shell.** Each turn runs in a temporary directory with [tool groups](https://bob.ibm.com/docs/shell/core-concepts/tools), MCP and subagents disabled. Rill checks for global [lifecycle hooks](https://bob.ibm.com/docs/shell/configuration/lifecycle-hooks). Bob Shell can keep [task history and logs](https://bob.ibm.com/docs/shell/configuration/configuring) independently. Deleting local chat history has no effect on Bob’s records.
- **Execution.** Rill validates proposed actions locally. A provider cannot select a file, supply a server address or approve a run. Attached collections use one server. [Saved collections](#run-a-saved-collection) can use several. Review each destination before approving. A server can receive credentials already loaded in Workbench and literal values from requests or collections. This also applies when you change servers. Ask Rill does not look up additional Keychain or shell secrets to run a test.
- Load tests accept GET and HEAD only. The maximum is 500 total requests, 10 at once and 30 seconds per request. JSON files are limited to 8 MiB and optional environment files to 4 MiB. Redirects are off. Requests run independently.
- Use [Terminal](CLI.md#use-your-own-server) or [Workbench](WORKBENCH-TOOLS.md) for named Keychain secrets, OAuth flows, client certificates, uploads, scripts, chained variables, or larger and more complex test plans. Keep server verification enabled.

## Troubleshooting

| What happened | What to check |
| --- | --- |
| I need instructions without an AI provider | Open **Help → Rill Offline Help**. In 1.1.0, try a [how-to question](#find-instructions-offline) in chat. |
| Apple Intelligence is unavailable | Check **Rill → Settings → AI agents** for the reason. On a compatible Mac, check the macOS version, turn on Apple Intelligence and allow the model download to finish. |
| Bob can’t respond | Check the Bob Shell executable, Node.js version, license, key, team ID and network. If global hooks are configured, use an approved installation without hooks or choose Apple Intelligence on a compatible Mac. |
| The assistant needs more context | Describe what the endpoint should do using synthetic examples. Restate relevant details from earlier in a long conversation. |
| A change was rejected | Check the open draft, remove any collection attachment, and request one supported change. Use Workbench to edit protected fields. |
| The plan was rejected | Describe one test at a time. Label the counts, for example `20 requests` and `2 at a time`. Use the paperclip for files and keep secrets out of chat. |
| A file failed validation | Choose a self-contained collection. Check for missing variables, scripts, uploads and authentication dependencies. See [CLI file runs](CLI-COLLECTIONS.md) for other options. |
| The server returns 401 or 403 | Check credentials and permission for this destination. A Bob key authenticates the AI session only. |
| The certificate fails | Check the server name and trust chain. See [CLI certificate setup](CLI-COLLECTIONS.md#ca-trust-and-mutual-tls-from-files) or [Mac TLS profiles](DESKTOP-EXCHANGE.md#test-an-internal-https-server). |

[Handbook](README.md) · [Get help or report a problem](../SUPPORT.md)
