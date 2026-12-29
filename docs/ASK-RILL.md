# Ask Rill

[← Handbook](README.md) · [Work offline](#find-instructions-offline) · [Providers](#enable-the-chat-preview) · [Sharing](#choose-what-to-share) · [Live test](#test-a-live-provider-on-your-mac) · [Privacy and limits](#privacy-and-limits) · [Troubleshooting](#troubleshooting)

Choose **Ask Rill** on Home or the request toolbar, or press **⇧⌘J**. The footer starts at **Local tools · Inference off**. Open **Local tools** beside the message field to inspect the selection, review an attachment or read recent results without a model. Reviewing an API request stays on your Mac. **Approve & Run** sends it to the destination you reviewed.

In **Rill 1.2.0 (build 17)**, English chat is an optional preview. It’s off by default each time you launch the app. [Enable it for this session](#enable-the-chat-preview) to use Apple Intelligence on this Mac or [choose what to share](#choose-what-to-share) with Google Gemini, OpenAI or IBM Bob. Models can still lose track of a task or suggest the wrong action. See the [earlier evaluation](QUALIFICATION-1.2.0.md) for examples. For the previous release, see the [1.1.0 guide](https://github.com/alby-raju/Rill/blob/v1.1.0/docs/ASK-RILL.md).

| What do you want to do? | Where to start |
| --- | --- |
| Learn a task | [Search the bundled guide](#find-instructions-offline). |
| Try AI chat | Set up [Apple Intelligence](#use-apple-intelligence), [Google Gemini or OpenAI](#connect-google-gemini-or-openai) or [IBM Bob](#connect-ibm-bob), then [test a conversation](#test-a-live-provider-on-your-mac). |
| Continue a conversation | [Try a follow-up](#continue-a-task) or [report where Rill lost the thread](../SUPPORT.md#if-ask-rill-loses-the-thread). |
| Make a local change | [Create a workspace and collection](#create-a-workspace-and-a-collection) or [edit a request](#understand-and-edit-a-request). |
| Check a server | [Try one request](#try-one-request), [review a collection](#run-a-saved-collection) or [select an attached operation](#use-your-own-api). |
| Investigate a failure | [Read recent results](#repeat-a-test-and-read-the-results) or [compare responses](WORKBENCH-TOOLS.md#compare-two-json-responses). |
| Revisit or delete a conversation | [Open chat history](#find-a-previous-answer). |

## Find instructions offline

1. Choose **Help → Rill Offline Help**, or open **Local tools → Offline Help** in Ask Rill. With inference off, you can also type a draft and choose **Search Help** to search its first 256 characters locally. The draft stays in place.
2. Press **⌘F** and enter a topic such as `workspace`, `checks` or `TLS`. Select a result and press **Return**.
3. Follow the numbered steps. Use **Related topics** and **Back** to move between guides. **Contact & feedback** opens GitHub forms in your browser.

In a new chat with no request or collection selected, **Get started** shows the introductory topic directly. Choose **Help** to browse the other topics.

## Create a workspace and a collection

In 1.2.0, creating a workspace or collection by typing in chat requires a model. To do this offline, use the following controls.

1. Finish any active sends. Open the workspace menu in the sidebar and choose **New workspace…**.
2. Enter a fresh name such as Sandbox and choose **Create**. Switching workspaces stops local mock servers and closes the active chat.
3. Use **File → New Collection** and enter a name such as Receipts. [Add a request](WORKBENCH-TOOLS.md#run-a-saved-collection) and inspect the destination before sending.

## Work across Rill

Use **Workspace tools** in the sidebar for environments, authentication, local mocks, history and the collection runner. **Local impact**, where shown, helps you check a change to the environment or the collection that supplies authentication. Resolve any missing inputs and confirm the actual destination in **Preview**.

To turn a description into an unsent draft outside chat, use [Draft from Description](WORKBENCH-TOOLS.md#draft-from-a-description). In a URL field, start with a question mark and a space, as in `? List sample orders`. Spaces alone do not trigger generation.

### Ask about saved items

Ask which collections you have, then ask about the requests in one of them. The model can ask Rill to look up the answer. An inventory reply shows the total and up to 12 entries. Check the remaining items in Workbench. A collection lookup shows saved membership. An edited request can show a draft label. If several collections could fit, name one or open its tab. Check the exact target before approving any proposal.

The live reply stays in this chat even when saving is paused. Local inventory rows are left out of saved conversations. Opening a saved transcript cannot restore a pending action. The model may still misunderstand a short question, a correction or a negative instruction. If a review looks wrong, cancel it.

For collection removal, check the collection name and request count. **Review in Workbench…** opens the app's separate confirmation. You can cancel there. Neither a chat message nor opening that confirmation deletes anything.

### Continue a task

In a test workspace, [enable chat](#enable-the-chat-preview) and try a short conversation.

1. Ask `Create a local mock called Sample Mock.` If Rill offers to prepare the change, reply `Yes please.` Check the project name in **Create mock project** before choosing **Apply change**.
2. Ask `Can we configure it to use port 4000?` In **Set mock port**, check that the project is still **Sample Mock** and the new port is `4000`. Choose **Apply change** to save the setting.
3. If Rill offers to open Local Mocks, reply `Can we open that?` Check the project in **Open Local Mocks**, then choose **Open**.

You can also ask for the port when creating a project. Use `1`–`65535` for a specific port or `0` to let macOS choose a free one. These edits leave running servers alone. Choose **Start** or **Restart** in [Local Mocks](LOCAL-MOCKS.md#make-a-working-example) to use the saved setting.

A short reply can bring up the review for the most recent offer. If a review is already open, use its buttons. Typing “yes” cannot apply a change or send an API request. If Rill repeats the offer or picks the wrong item, cancel the review and try the full action and name. [Report a missed follow-up](../SUPPORT.md#if-ask-rill-loses-the-thread) to help guide work on 1.3.0.

## Find a previous answer

Use **Expand** for a larger chat and **Collapse** to return to the compact panel. After you close the panel, **Ask Rill** and **⇧⌘J** open chat Home. Choose **Resume chat** or **Resume review** to return to the conversation, or **View progress** during a run. **New chat** clears the active conversation, draft, attachments and pending review. Saved chats stay in history.

Choose **History** below the message box or the clock in the header to open **Chat history**. Search questions and replies, then select a conversation. Expand the panel to keep your results beside the transcript. The back arrow returns to the current chat with your draft intact. Browsing an old conversation is read-only and sends nothing to an AI provider or API.

**Save chats** starts on for each local workspace. Rill keeps up to 50 conversations and 200 completed question and reply pairs in total, removing older entries as needed. It saves the displayed question, answer or short action summary, provider name and time. Rill omits unsent drafts, errors, attachments, file names, raw run destinations and editable proposals. Text that you paste or that the model repeats can still contain sensitive data.

Rill encrypts the archive on this Mac with a key in macOS Keychain. Workspace exports, account sync and folder sync exclude the archive. If the key becomes unavailable, Rill cannot read that history.

- Turn off **Save chats** before sending a message to pause recording. Existing history stays available. Turning it back on starts a new saved conversation. Paused turns are never added retroactively.
- Use the trash button in a transcript to delete one saved chat, or **Clear history** to remove all saved chats for the current workspace. To also clear the active model context, return to Ask Rill and choose **New chat**.

Pausing or clearing the archive leaves the current conversation open. **New chat** also resets the live task, pending review and recent results. The [external sharing setting](#privacy-and-limits) and Response History in Workbench are separate from **Save chats**.

## Understand and edit a request

Open the request. In Ask Rill choose **Explain request** or **Local tools → Explain selected request**. The local summary describes the method and relevant settings, including explicit checks. It omits query values and masks unfamiliar path segments. Confirm the purpose of an operation against its API documentation.

Edit the method, URL, authentication, body and checks in Workbench. Use [Verify a check…](WORKBENCH-TOOLS.md#verify-a-check-before-applying-it) to compare examples without sending a request. Check [automatic saving](WORKBENCH-TOOLS.md#automatic-saving) before closing the workspace.

With chat enabled and a collection named **Practice**, try `Create a GET request called Health in Practice.` In **Create request**, check the collection, name, method, URL and any inherited authentication before choosing **Apply change**. A blank draft defaults to **GET** with a unique name based on **New request**. Requests without a collection go to **Unfiled**. The new request stays unsent.

## Run a saved request by name

Search the Library for the name. If several requests match, check the collection and method. Open the intended request and choose **Local tools → Review selected request**. Review the current draft, including the environment, credentials and destination. Selecting a name such as Staging Login leaves the active environment unchanged.

If you have a draft message, an attachment or an unfinished review, resolve it first or choose **New chat** to discard it. The shortcut preserves work already in progress. A changed request requires a fresh review.

## Run a saved collection

1. Open its collection tab. Choose **Test collection with Ask Rill** or choose **Test collection** in an empty chat with the collection open.
2. Check the collection, environment and request count. The plan includes each member once, including requests hidden by filters. Unfiled requests stay out. Check every method and server, especially when the collection spans several destinations.
3. Choose **Cancel** to send nothing, or **Approve & Run** to send the listed requests. A typed reply such as “yes” cannot authorize traffic.

[![The Store API review shows two GET requests on one server, the active environment and the Cancel and Approve & Run controls.](images/collection-review.png)](images/collection-review.png)

For chained variables, scripts or repeated runs, use the [collection runner](WORKBENCH-TOOLS.md#run-a-saved-collection) and check its selection separately.

### Check session cookies

A regular run of a saved request or collection can send matching Workbench cookies and update your session. Check the review for a cookie notice. Automatic cookies require the original HTTPS or loopback destination. An explicit `Cookie` header takes precedence. Attached files, pasted URLs, server overrides and load tests do not use the Workbench cookie jar.

In a shared session, a login can set cookies for later steps. A failed request or check stops the remaining steps. If cookies change after review, review the run again. Cancelling a run leaves Workbench cookies unchanged, even if the server already acted on a request.

## Try one request

1. [Set up a local health check](WORKBENCH-TOOLS.md#set-up-a-mock-by-hand) and leave the GET request open.
2. Choose the flask icon (**Test with AI**). This opens a local review of the selected request. No prompt or model is needed.
3. Confirm one GET to your loopback server and its port. Choose **Cancel** and check that the server received nothing from the review.
4. Open the review again and choose **Approve & Run**. Expect **HTTP 200 × 1**. Check the result against your expected status. Stop the mock when finished.

## Use your own API

To try an existing file without importing the entire collection, select one operation in Ask Rill.

1. Choose the paperclip (**Attach JSON**) or drop a Postman v2 collection JSON file into chat. An optional Postman environment JSON can accompany it or be added separately. A self-contained Rill workspace JSON works on its own.
2. Choose **Review file** or **Local tools → Review attachment**. For multiple operations, use **Choose an operation** to select one by its position, method and name.
3. In the local server field, enter only the scheme, host and optional port, for example `https://api.example.test`. Replace this example with a server you control. Omit user information, paths, queries and fragments. Choose **Review**. Rill can supply a missing `{{baseUrl}}`. Resolve other variables in the file or environment.
4. Inspect the operation, origin and any credentials that could be sent. **Cancel** leaves it unsent. **Approve & Run** grants one run.

Typing a name such as `checkout.json` grants no file access. Use the picker or drop the file. Removing a collection removes the paired environment too. To replace the file, remove the old attachment, attach the replacement, select the operation and review the destination again, even when the filename is unchanged.

To run the whole file, see [CLI file runs](CLI-COLLECTIONS.md) or [preview an import](DESKTOP-EXCHANGE.md) and use the native runner.

## Enable the chat preview

1. Open **AI settings** below the message box in Ask Rill or choose **Rill → Settings → AI agents**. The preview requires an English system locale. Use a test workspace with no sensitive data.
2. Choose a provider tab to inspect its setup. A checkmark identifies the selected provider. Looking at another tab leaves the selection unchanged.
3. Finish setup below and click **Enable** for that provider. Check for **AI chat enabled**, then return to Ask Rill. The footer shows the provider’s name and **Preview**. External providers start with **Ask each time**.
4. Check the request or collection above the message field. Type a question and press **Return** or click the up arrow. **Shift-Return** starts another line. For an external provider, [review the sharing prompt](#choose-what-to-share) before continuing.

Activation applies to all Rill windows until you quit, turn it off or change the selected provider or its connection settings. If the selected provider is ready, you can also activate it from a new chat with **Enable Apple Intelligence** or **Enable AI chat**.

To stop, click the power icon in the chat footer or choose **AI settings → Turn off**. Check that **Local tools · Inference off** returns. This clears pending reviews, sharing permissions and live model context across windows. It leaves the visible transcript and [saved chats](#find-a-previous-answer) available. Closing the panel alone keeps the preview active.

### Choose what to share

When Rill asks **Share with…?**, check the provider, message and **Included with this message**. The gear opens **AI settings**.

| Choice | What happens |
| --- | --- |
| **Keep local** | The draft stays in the message box. Rill skips the provider call. |
| **Share once** | Send this message and the listed context. The next message prompts again. |
| **Share for this chat** | Send this and future messages with the listed types of context to the same provider in this conversation. The footer shows **Sharing for this chat**. |

Choose **Stop sharing** below the message box to restore **Ask each time**. Closing and resuming the same chat keeps your choice. Starting a new chat, changing attachments, switching workspaces, changing provider settings or turning off chat ends it. The choice never carries over to another window.

To include earlier questions and replies, separately select **Include up to four recent conversation turns when sharing** in **AI settings**. Changing that preference clears the current sharing choice, live model context and pending reviews across windows. [Saving chats](#find-a-previous-answer) is independent of both choices.

## Use Apple Intelligence

On a compatible Mac with macOS 26 or later, turn on **System Settings → Apple Intelligence & Siri** and allow the model download to finish. In **AI settings → Apple**, check device availability and choose **Enable Apple Intelligence**. Try asking `What does HTTP 404 mean?` Processing stays on this Mac. Any API request you approve still goes to its reviewed destination.

![Apple Intelligence readiness and model context in AI agents](images/ai-agents.png)

**File → Draft from Description…** has its own provider settings and creates an unsent draft.

## Connect Google Gemini or OpenAI

1. Open **AI settings** and choose **Google Gemini** or **OpenAI**. Rill selects the model automatically and shows its name beside the provider. Hover over the model name to see its exact identifier.
2. Enter the provider’s **API key** in Settings, or launch Rill with the corresponding environment variable below. You need API access for that provider. A ChatGPT or Gemini browser session cannot sign you in here. API charges may apply.
3. Choose **Enable Google Gemini** or **Enable OpenAI**. This checks local setup only. [Try a message](#test-a-live-provider-on-your-mac) and review **Share once** to check whether your account can use the displayed model.

| Provider | Model used by this build | Key source when the field is empty |
| --- | --- | --- |
| Google Gemini | Gemini 3.8 Flash (`gemini-3.8-flash`) | `GEMINI_API_KEY` |
| OpenAI | GPT-5.4 mini (`gpt-5.4-mini`) | `OPENAI_API_KEY` |

Typed keys clear on quit. **Clear** removes the typed key. If Rill received the corresponding environment variable at launch, that key remains available. Changing the active provider’s key turns off the preview until you enable it again. Keep keys out of chat and workspace fields.

## Connect IBM Bob

IBM Bob uses external processing through a local executable. Review your organization’s policy before configuring it. The selected executable receives the inference key and shared input.

1. Use a trusted [Bob Shell installation](https://bob.ibm.com/docs/shell/getting-started/install-and-setup). In Terminal, `command -v bob` displays the path.
2. Open **AI settings → IBM Bob**. Use **Choose…** to select the executable named `bob`. **Clear** removes the path while keeping the key.
3. Enter an [inference API key](https://bob.ibm.com/docs/shell/account/api-keys) in **API key**. A general key also needs a **Team ID**. Interactive login alone is insufficient. Choose **Enable IBM Bob**, then [test a live turn](#test-a-live-provider-on-your-mac).

![Bob Shell path, API key and Team ID in AI agents](images/ai-bob.png)

Rill remembers the path and team ID. A typed key stays in memory until you click **×** in the key field or quit Rill. Blank fields can use `BOB_API_KEY` and `BOB_TEAM_ID` from the app’s environment. A saved provider preference grants no permission to send messages.

## Test a live provider on your Mac

Repeat this check separately for **Google Gemini**, **OpenAI** and **IBM Bob** using your own authorized credentials. The provider may charge for each shared message. You can complete this check without running an API request against a server.

1. In a disposable workspace, open a sample **GET** request without credentials. Enable one provider, leave **Include up to four recent conversation turns when sharing** off and return to Ask Rill. Start a **New chat** if a conversation is already open. Confirm the provider name, **Preview**, **Ask each time** and the GET badge.
2. Type `What does HTTP 404 mean? Give one possible explanation.` Press **Return**. Check the provider’s name, your message and **Included with this message**. With history off, the prompt should omit the notice about sharing up to four recent turns. Choose **Keep local**. The draft should remain editable, with no provider call or new answer.
3. Press **Return** again. Read the prompt and choose **Share once**. Look for the question under **You** and a relevant answer under **Rill**. Check [Last turn diagnostics](#read-last-turn-diagnostics) before changing settings. If you see an error or an irrelevant answer, record that outcome separately.
4. Ask `Explain the selected request without sending it.` Confirm that Rill asks permission again. To test **Share for this chat**, choose it now. Compare the answer with **Local tools → Explain selected request**. Ask `Which method does it use?` and check that the footer shows **Sharing for this chat** with no new prompt. Decline any unexpected review. The API server should receive no request.
5. Choose **Stop sharing**. Ask another question and verify the prompt returns. Choose **Keep local** and clear your draft.
6. To test optional history, turn on **Include up to four recent conversation turns when sharing** in **AI settings**. This resets live context. Ask `What is HTTP 429?`, then `How does that status differ from 404?` Look for **Up to four recent turns may also be shared** and choose **Share once** separately for each. Check whether the second answer compares 429 with 404. A correct answer alone cannot prove which text the provider received.
7. Choose **Turn off**. Confirm that the sharing checkbox resets and the footer returns to **Inference off**. Repeat with the next provider. After quitting and reopening Rill, check that the preview is off even if the provider selection was remembered.

### Check a conversation in your own words

Use an empty disposable workspace. Create two collections and save two credential-free requests in one. Close their tabs and pause saving. With each provider, start a new chat and try the same goals with different words, including very short phrases and indirect questions. For external providers, check the [sharing choice](#choose-what-to-share) in each chat. Keep any real workspace names out of your messages.

1. Greet Rill, then ask what collections exist. Expect both names and accurate sizes in the chat. Check **Last turn diagnostics** for local reads.
2. Ask about the populated collection by name. Follow up without repeating the name. Verify both request names and methods against Workbench. Ask about the empty one and check that the older answers remain visible.
3. Ask to open a collection. Check the intended tab and cancel the review. Ask how removal works, then explicitly ask to remove one collection. Verify the target and impact. Choose **Review in Workbench…** only for the disposable collection and cancel the native confirmation. Check both collections and the server count.
4. Try a correction, an unrelated question, a refusal to act and a question with no clear subject. Record wrong or unnecessary reviews even if you cancelled them. Repeat with another provider after starting a new chat.

### Verify a reviewed run on your Mac

For a more complete trial, [make a local health check](LOCAL-MOCKS.md#make-a-working-example). Use an empty test workspace and keep only the credential-free GET for the local server open. Start a new conversation. For an external provider, accept each sharing prompt only after reviewing it.

1. Note the mock server's call count. Ask `Run the current request once.` If asked to choose, select the local GET. The mock count must stay unchanged while the run is under review.
2. Verify one GET, the exact loopback address and path, and no authentication. If any detail differs, cancel. Otherwise choose **Approve & Run** once. Confirm one extra call and HTTP 200.
3. Ask `Did it pass?` Compare the reply with the recorded receipt. The call count must stay unchanged. Decline a new run proposal if one appears.
4. Ask `Change this request to POST.` Verify the proposed method and choose **Cancel**. Confirm that the original GET remains and the server received no additional traffic.

Record the build, provider and model, which step failed, the observed counts and the [diagnostics](#read-last-turn-diagnostics). Use synthetic data. Omit keys, private service addresses and workspace contents.

## Read last turn diagnostics

After submitting a turn, open **AI settings** in the same window, select the checked tab and choose **Last turn diagnostics**. Do this before starting a new chat or changing the preview settings. The panel shows the provider, phase, outcome, elapsed milliseconds, model attempts, local reads and context bytes.

For a successful live test, look for **Reply ready**, at least one model attempt, a nonzero context size and a useful answer. Check the content against local evidence. **Reply ready** can also mean a question or a proposal is ready for review. It does not confirm an edit or API run.

Check **Interpreted as** to see how Rill classified the turn. A wrong category helps distinguish a misunderstanding from a failure to load data. **Local reads** counts model-requested workspace inspections during interpretation. An attempt includes local setup checks, even if the provider is never reached. A turn can include up to two follow-up lookups with the selected provider for more detail. Context bytes exclude provider instructions and framing. These figures cannot establish billing, delivery or answer quality. For a failure, note the phase and error category alongside the provider and model you tested. Keep keys, private prompts and request data out of reports.

## Repeat a test and read the results

Choose **Local tools → Recent results** to see up to four of the latest 32 records in the current conversation. These summarize Workbench responses and reviewed runs. A preview alone produces no result. Reading results sends nothing.

- **HTTP 200 × 1** records one response with that status. A 2xx response can still fail an explicit check. Look at the number of checks recorded and failed.
- **Run evidence** in Workbench can show which checks ran and the recorded input sources. Missing evidence limits what you can conclude. A failure alone cannot identify a server-side cause.
- **Outcome unknown** means Rill could not establish the result. Verify the server’s state before retrying. **Stop** cannot undo a request a server already handled.

Open a new review to repeat a request. For a larger test, use the [native runner](WORKBENCH-TOOLS.md#run-a-saved-collection). Only test servers you have permission to use.

## Privacy and limits

- **Local controls.** Looking up Help, inspecting a request, selecting a file operation and reviewing results use local data. An approved run can transmit headers, credentials and bodies to its destination. Check the origin and environment before approving.
- **External consent.** [Choose what to share](#choose-what-to-share) before sending to an external provider. Rill never switches providers automatically. **Stop sharing** cannot recall data already sent. The provider’s data policies apply, and Bob Shell can keep its own records independently of [local chat history](#find-a-previous-answer).
- **Data shared.** The model receives your message, available actions and limited context. This can include app settings, workspace counts, the request method, authentication type, body format, status codes, check totals and relevant Help text. Even with earlier chat text excluded, context can include recent results, the last offered action and pending review details such as the scope, repeats and concurrency. Each message may involve up to two lookups that share the tool name, count, item type and whether a choice is needed. Automatic summaries omit credentials, raw API destinations, attachment contents and raw request and response bodies. Rill masks recognized HTTP addresses and bare JSON filenames in your message. Other text you type or paste can identify you or your project. Keep secrets out of chat.
- **Earlier turns.** By default, Rill excludes earlier chat text from external requests. If you opt in, long turns may leave room for fewer than four. Apple Intelligence can use recent turns locally. Neither mode reads saved conversations into the model.
- **Review.** Sharing messages grants no authority to edit a request or contact its destination. Rill resolves files and destinations locally. Check each proposed change and each run separately. For a multi-step proposal, choose **Review next step** when ready to continue.
- **Review limits.** Use a collection or workspace JSON file up to 8 MiB and an optional environment file up to 4 MiB. Plans are bounded to 500 requests. Redirects are off. Check [session cookies](#check-session-cookies) for saved requests and collections. For credentials stored in Keychain, OAuth flows, client certificates, uploads, scripts and workflows, use [Workbench](WORKBENCH-TOOLS.md) or the [CLI](CLI-COLLECTIONS.md). Keep server verification enabled.

## Troubleshooting

| What happened? | What to check |
| --- | --- |
| The footer says **Inference off** | This is the default on launch. [Enable the preview](#enable-the-chat-preview) or use [Offline Help](#find-instructions-offline) and **Local tools**. |
| **Enable** is unavailable | Check the English locale and the selected tab’s setup, API key or Apple device availability. |
| Diagnostics show `disabled` or `prompt` | Check the English locale and active provider. Shorten the question or start a new chat to reduce context. |
| Diagnostics show `refused` | The provider declined the turn. Use the local controls to continue. |
| Diagnostics show `localContext` | Check the selected request and recent workspace changes. Review again before applying an edit. |
| Diagnostics show `providerSetup` or `unsafeConfiguration` | Verify the selected executable and provider configuration. Use an approved installation with global hooks disabled. |
| Diagnostics show `authentication`, `modelUnavailable` or `rateLimited` | Check your API key, access to the displayed model and quota. If the model is unavailable, enable another provider you can use. Rill never switches providers on its own. |
| Gemini reports `permissionDenied`, `projectSetup` or `dailyQuota` | Check key restrictions, eligibility, billing and project limits in Google AI Studio. A daily limit can require waiting for the next reset. |
| Gemini reports `invalidRequest`, `serviceUnavailable` or `serverError` | For a rejected request, check your Rill version. For a service or server failure, try again later. Rill keeps the draft. |
| Diagnostics show `transport`, `timeout` or `busy` | Check connectivity and let the previous turn finish. Gemini has a 30-second limit per turn. The other providers have eight seconds. Check your sharing choice before retrying. |
| Bob is unavailable | Check the trusted executable, key and Team ID. Rill refuses global Bob hooks or unreadable Bob settings. |
| The provider reply failed validation | Try a shorter, single-step question or use **Local tools**. Verify any unexpected suggestion against the editor or recorded results. |
| The review didn’t open | Check for an unsent message, an attachment or an unfinished review. Resolve it or start a new chat, then select the request again. |
| A file failed validation | Check the file format, missing variables, scripts, uploads and authentication dependencies. Use [CLI file runs](CLI-COLLECTIONS.md) for other options. |
| The API server returns 401 or 403 | Check credentials, permissions and expiry at the API destination. For a [session login](#check-session-cookies), check the result for a cookie hint and inspect the domain, path and HTTPS requirement in **Cookie Manager**. |
| A certificate fails | Check the server name and trust chain. See [CLI certificate setup](CLI-COLLECTIONS.md#ca-trust-and-mutual-tls-from-files) or [Mac TLS profiles](DESKTOP-EXCHANGE.md#test-an-internal-https-server). |

[Handbook](README.md) · [Get help or report a problem](../SUPPORT.md)
