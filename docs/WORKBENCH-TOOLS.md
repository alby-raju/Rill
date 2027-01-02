# Send and test requests in the Mac app

[Handbook](README.md) · [Bring your API into Rill](DESKTOP-EXCHANGE.md) · [Troubleshooting](../SUPPORT.md)

Send a request to a local API, see why a check passes or fails, then save the test in a collection. The example needs no account, credentials or external server.

| I want to… | Go to |
| --- | --- |
| Try a request | [Use the sample](#send-a-first-request) · [Build a mock by hand](#set-up-a-mock-by-hand) · [Import a request](DESKTOP-EXCHANGE.md#commands-and-archive-imports) |
| Understand a reply | [Read the response](#read-the-url-and-response) · [Check a field](#check-a-field-or-reuse-it-in-a-later-step) · [Compare JSON](#compare-two-json-responses) · [Search or filter](#search-or-filter-the-response) |
| Repeat a test | [Run a collection](#run-a-saved-collection) · [Plan a test in chat](#plan-a-test-in-chat) |
| Set up a request | [Preview](#request-preview) · [Variables](#variables) · [Forms](#form-encodings) · [GraphQL](#graphql) · [Draft from a description](#draft-from-a-description) |
| Manage my work | [Tabs and collections](#workspace-collection-and-request-tabs) · [Saving](#automatic-saving) · [Updates and recovery](#updates-and-recovery) |
| Find a control | [Workspace tools](#find-your-tools) · [Keyboard shortcuts](#tab-shortcuts) · [Offline Help](#use-the-offline-guide) |

## Send a first request

1. Choose the **wave icon** at the top left to go Home. Choose **Send sample request**. If you see **Open Library**, look below the action cards for the sample button.
2. Rill starts **Rill sample API** on your Mac and sends `GET /health`. Look for **Local health check** under **Unfiled**. In the request’s **Checks** tab, **Expected status** is `200`.
3. The response opens on **Body** with the JSON reply `{"status":"ok","message":"Hello from Rill!"}`. Choose **Checks** in the response pane to see **Status equals 200**.
4. Choose **Try 201**, then **Send**. Open **Checks** in the response pane. The server still returns `200`. The check fails because you expected `201`.

[![Local health check expects 201, receives HTTP 200 and shows one failed check with a Use 200 button.](images/sample-failure-dark.png)](images/sample-failure-dark.png)

**Make the check pass again.** Choose **Use 200**, then **Send**. Open **Checks** in the response pane to see the passing result. Changing the expectation alone doesn’t send another request.

Keep the server running to [run the test in a collection](#run-a-saved-collection). When you finish, choose **Local Mocks → Stop**. Quitting Rill or switching workspaces also stops the server. **Restart sample** starts it on an available port and sends again.

Rill remembers edits to the expected status. If you customize the request or its mock routes, starting the sample from Home preserves your edits and creates a fresh example.

**Using Rill 1.0.0?** Follow the manual setup below. If you already have an API, [build a request](guide/send-and-inspect.md#build-and-send-a-request) or [import one](DESKTOP-EXCHANGE.md#commands-and-archive-imports).

## Set up a mock by hand

This exercise creates a separate local server. You choose its route and the JSON it returns.

1. Open **Workspace tools → Sessions and testing → Local Mocks**. Choose **New project** and leave **Port** on **Automatic** so Rill picks a free port. For a fixed address, choose **Custom**, enter a number from 1 to 65535 and choose **Apply**.
2. Choose **Add route**. Keep **GET**, set the path to `/health` and **Status** to `200`. Enter `{"ok":true}` in the **Response** body.
3. Choose **Start**. When the project shows **Listening**, choose **Copy URL**, then close Local Mocks. The server keeps running.
4. Choose **New request**. If prompted for a collection, choose **Unfiled**. Choose **Blank request**, keep **GET**, paste the copied address and add `/health`.
5. Check the live preview against the address, including the port. Choose **Send** or press ⌘Return. Expect status **200** and body `{"ok":true}`.
6. In **Checks**, enter an expected status of `200`. Send again and look for a passing check. Rill saves the request automatically.

| What happened? | What to check |
| --- | --- |
| **404** | Compare the method and path with the route. After editing a route, choose **Restart** and copy the current URL again. |
| Connection failed | Confirm that the project shows **Listening** and that the request uses `http://` and the current port. |
| **200** with a failed check | Open the response’s **Checks** tab and compare the expected and actual values. |

Keep the mock running to [run a collection](#run-a-saved-collection) or [simulate a slow response or an error](LOCAL-MOCKS.md#test-a-failure). Choose **Stop** when finished.

## Read the URL and response

Press **⌘L** to focus the URL. The method tells the server what to do. The URL identifies the destination. The request body carries any data you send.

For example, `http://127.0.0.1:8080/health?detail=full` uses the scheme `http`, host `127.0.0.1`, port `8080`, path `/health` and query `detail=full`. Use your mock’s actual port. Long or complex addresses, descriptions and Increase Contrast can turn off color highlighting.

The picker and **Send** use the method’s color. For a custom method, choose **Custom method**, enter its name, pick a color and choose **Apply**. Rill remembers the color for that exact spelling on this Mac. **Edit custom method** lets you change the color. Gray clears the saved color. **Remove and use GET** changes only the current request.

Choose **Request and response layout** next to the environment selector. **Automatic** adapts to the window width. Choose **Stacked** to put the response below the request, or **Side by side** to compare them across the window.

[![A sample customer request in Side by side layout. The request expects 200 and the response shows HTTP 200, one passing check and the formatted JSON body.](images/workbench-dark.png)](images/workbench-dark.png)

*In this customer API example, compare the expected status on the left with the actual status above the JSON on the right.*

| Response tab | What to look for |
| --- | --- |
| **Body** | The data the server returned. The guided sample opens here with the JSON reply. |
| **Headers** | Metadata such as content type and cookies. |
| **Checks** | Which expectations passed or failed. |
| **Request** | Details of the request that produced this reply. |
| **Timeline** | Elapsed time at each recorded transport event. DNS, connection and TLS timings aren’t measured separately. |
| **Preview** | [What a new send would use](#request-preview). Available in Workbench. |

Switch to another request and back to reopen a retained response on **Body**. Editing the request, changing environments or updating credentials clears the current reply. The clock icon opens **Response history**, which keeps earlier results within your [retention settings](FEATURES.md#response-retention-and-headers).

### Find text and adjust zoom

Press **⌘F** with the cursor in a text editor or **⌥⌘F** to search the response. Type a phrase, use the arrows to move between matches and choose **Aa** to match case. Choose **Done** to close Find.

Use **−** and **+** above the text to zoom from 70% to 200% in steps of 10 percentage points. Click the percentage to reset to 100%. Request bodies and GraphQL editors share one zoom setting. Responses and Response History share another.

### Read the run evidence

Open **Run evidence** alongside a response. Expand **Attempt** where available to inspect recorded checks, whether captures were committed and where inputs came from. The identifiers are scoped to that run. A 2xx status alone tells you nothing about whether an assertion passed. Check the failed rule against the response that actually ran. If the outcome is unknown, verify the server’s state before repeating the request.

### Verify a check before applying it

1. In **Checks** or **Workflow**, choose **Verify a check**. Select **JSON equals**. Enter `$.ok` as the path and `true` as the expected JSON.
2. Keep both statuses at `200`. Enter `{"ok":true}` as the passing body and `{"ok":false}` as the failing body. You can also use this request’s latest response as the passing example.
3. Choose **Compare examples**. Confirm that the proposed assertion distinguishes the two bodies. Review any extra status requirement. An exact status can narrow a file run’s default acceptance of any 2xx.
4. Choose **Apply to draft** to keep the rule or **Cancel** to discard it. The comparison sends no requests. Check [automatic saving](#automatic-saving) before using the change elsewhere.

Keep secrets out of the expected value and selector. Rill discards the local examples when the sheet closes. The saved rule retains its selector and expected value as plain text.

### Check a field or reuse it in a later step

Open **Workflow → Rules & extraction** (**Rules** in a narrow pane). Review the suggested rule, then choose **Add assertion** to test a value or **Capture variable** to reuse it.

| Which server did you start? | JSON path | Expected JSON for **JSON equals** | Variable name for a **JSON** capture |
| --- | --- | --- | --- |
| [Home sample](#send-a-first-request) | `$.status` | `"ok"` | `healthStatus` |
| [Manual mock](#set-up-a-mock-by-hand) | `$.ok` | `true` | `isHealthy` |

In Workflow, **Verify a JSON capture** tests a path on this request’s latest response. Enter the path and variable name, choose **Check path** and review the result. **Apply to draft** saves the rule without copying the response value.

Adding a rule edits the saved request. Send again to test it. Captures from a successful step are available to later steps in the run. They leave your saved environment unchanged.

### Compare two JSON responses

1. Send two requests that return JSON. Press ⌘K and search for Response History or choose **Workspace tools → Sessions and testing → Response History**.
2. Select the first response. Choose **Compare JSON with**, then select the second by request name and time.
3. Review the changed paths and values in **Semantic JSON comparison**. A minus sign marks the first response and a plus sign marks the second.

Both responses need their complete JSON bodies. Object key order and number formatting do not affect the result. Keep comparisons private if they contain real API data.

## Automatic saving

Rill saves new requests, including blank ones, and edits in the current workspace. Close a tab and reopen the request to pick up where you left off. Saving sends no request to the API. If [automatic account sync](ACCOUNT-SYNC.md) is on, saved changes to selected items can transfer to another Mac.

- **Save failed** — Keep the workspace open. Click **Save failed** in the status bar, fix the reported issue and choose **Retry Saving**. If quitting displays **Some changes have not been saved**, choose **Cancel** to keep your edits. **Quit Without Saving** discards in-memory changes.
- **Another copy changed the workspace** — Saving pauses to protect the newer version. Preserve your edits privately before comparing the copies.

When changing environments, choose **Review Switch**. A short summary fits in a compact dialog. Review **Local impact** before choosing **Switch Environment** or moving a request. Check for a new destination, a change to inherited authentication or a missing input. Confirm the resolved URL in [Preview](#request-preview) before sending.

URLs, headers, payloads and ordinary variables can contain plain text. Use [authentication and named secrets](DESKTOP-EXCHANGE.md#add-authentication) for credentials.

## Plan a test in chat

Open the `/health` request and choose the flask icon (**Test with AI**). Rill opens a local review of that request. Confirm the method, environment, credentials and destination. Choose **Cancel** to leave it unsent or **Approve & Run** for one run. If there is already a message draft, attachment or pending review, finish or discard that work first.

- Open **Local tools** beside the message field in Ask Rill for [request details](ASK-RILL.md#understand-and-edit-a-request), [recent results](ASK-RILL.md#repeat-a-test-and-read-the-results) and **Offline Help**.
- Open a collection and choose **Test collection with Ask Rill** for a [local collection review](ASK-RILL.md#run-a-saved-collection). Check all destinations, including requests hidden by filters.
- To [test an attached operation](ASK-RILL.md#use-your-own-api), choose **Attach JSON** and **Review file**. Select an operation if prompted and enter the server separately. A typed filename grants no access.

For a saved request or collection, check whether the review includes [Workbench cookies](ASK-RILL.md#check-session-cookies). A login can affect later requests. A failed request or check stops remaining steps in a shared session.

These controls work without a model. To ask a follow-up in Rill 1.2.0, open **AI settings** below the message box and [enable the English chat preview for this session](ASK-RILL.md#enable-the-chat-preview). Check the request above the message field. Try `Which checks failed on the last run?` Compare the answer with **Run evidence**. [Last turn diagnostics](ASK-RILL.md#read-last-turn-diagnostics) describe the model interaction.

For an external provider, [choose what to share](ASK-RILL.md#choose-what-to-share). **Keep local** retains your draft. **Share once** sends one message. **Share for this chat** also sends later messages with the listed types of context until you choose **Stop sharing** or end the chat. Review each proposed edit or run separately. If Rill offers several steps, check which request each one affects before choosing **Review next step**.

## Run a saved collection

A collection groups requests to repeat together. Use either running `/health` example above. The runner takes a snapshot of the current workspace. Resolve any save errors before starting.

1. Copy the full URL from the working request, including the port and `/health`.
2. Choose **File → New Collection** (⇧⌘N). Name it `Practice` and choose **Create**.
3. Choose **New request**, select **Practice** in the **Collection** menu and choose **Blank request**. Keep **GET**, paste the full URL and set **Checks → Expected status** to `200`.
4. Choose the **play icon** on the left to open **Collection Runner**. In **Run and compare**, select the **Collection** tab and choose **Practice**. Check the name before continuing. **All requests** includes unfiled requests and can contact unrelated servers.
5. Choose **Run selected targets**. Under **Results**, look for a passing health check. **Export results** saves a report. **Cancel** or closing the window stops further work.
6. When finished, return to **Local Mocks → Stop**. Restarting with **Automatic** can change the address. Update saved URLs or [use a base URL variable](DESKTOP-EXCHANGE.md#variables-and-paths).

| To test… | Choose |
| --- | --- |
| A login followed by an authenticated request | **Use run-local cookies** to share cookies across requests and iterations within each run or environment. |
| The same collection on multiple servers | **Environment matrix** and select the environments. Review each destination before sending. |
| Repeated requests to one authorized test server | **Load test** and choose the request. Native collection, matrix and load steps require HTTP 2xx unless you explicitly check the status. To expect an error, add a status check for it. |

For automation, see [CLI collection runs](CLI-COLLECTIONS.md). To diagnose a failure, see [Investigate a run](RUN-INVESTIGATION.md).

## Find your tools

Choose the **grid icon** below Search to browse **Workspace tools** by category. Use **Search Rill** (⌘K) to find a request, saved spec or tool such as Response History. The tray and play icons open Cookie Manager and Collection Runner directly. Help and Settings are at the bottom left.

[![The Workspace tools search field sits above category tabs for Request setup, Sessions and testing, Protocols, and Files and integrations.](images/workspace-tools.png)](images/workspace-tools.png)

| Goal | Open |
| --- | --- |
| Use a different server, token or client certificate | **Workspace tools → Request setup** and the [connection guide](DESKTOP-EXCHANGE.md) |
| [Compare two JSON responses](#compare-two-json-responses) or check cookies | **Workspace tools → Sessions and testing → Response History** or **Cookie Manager** |
| Import a collection or pasted command | **File → Import Requests and Collections** and the [import guide](DESKTOP-EXCHANGE.md#commands-and-archive-imports) |
| Test WebSocket, server-sent events, gRPC or a broker | **Workspace tools → Protocols** and [protocol limits](FEATURES.md#live-and-broker-protocols) |
| Back up a workspace | **Workspace tools → Files and integrations → Create Backup** |
| Work offline | **Help → Rill Offline Help** |

## Use the offline guide

The [handbook](README.md) and Offline Help share the same topics.

1. Choose **Help → Rill Offline Help**. You can also choose **Home → Explore the guide**.
2. Press **⌘F** and enter a topic such as `workspace`, `import` or `TLS`. Browse results with the arrow keys and press **Return** to open one.
3. Follow the numbered steps. Choose **Related topics** for more detail or **Back** (⌘[) to return.
4. In Ask Rill, open **Local tools → Offline Help** to [search the same topics](ASK-RILL.md#find-instructions-offline). With inference off, **Search Help** searches the first 256 characters of a draft locally and keeps the draft in place.

Choose **Done** to close help. **Contact & feedback** opens [support options](../SUPPORT.md). The links go to GitHub in your browser.

## Workspace, collection and request tabs

Choose **Request → Tabs → Open Workspace Tab** for collections, autosave status and variables. Click a collection or request name once to open it. The disclosure arrow hides or shows a collection’s requests. Right-click a collection to move it or edit its authentication.

### Rename and organize requests

Click a row in the Library or an open collection to open that record. Double-clicking opens it once.

Double-click a collection or request name in the sidebar to rename it. You can also select one row and press **Return**, or right-click a request and choose **Rename request**. Type to replace the name, or click within it to edit part of it. Press **Return** or click another row to save. **Escape** cancels. An empty name keeps the previous one.

Use Command-click to select requests across collections or Shift-click for a range. **Select all visible requests** selects the rows currently shown in the sidebar. Drag any selected row onto a collection or **Unfiled** to move the whole selection. Press **Escape** to clear a multi-selection.

[![List customers, Create customer and List orders highlighted with checkmarks in the sidebar.](images/sidebar-selection.png)](images/sidebar-selection.png)

Right-click any highlighted row to act on all selected requests.

- **Move to collection…** keeps each request’s open edits and history. **Copy to collection…** leaves the originals in place. Choose an existing collection, **Unfiled** or **New collection**. For a new collection, enter a name and choose **Create and move** or **Create and copy**.
- **Duplicate requests** (⌘D) makes a copy of each request in its original collection. Check authentication before sending a moved or copied request.
- **Move earlier** and **Move later** change the order. **Delete requests…** or the Delete key opens a confirmation with the number of selected requests.

### Tab shortcuts

Control-click a tab to pin or close it. **Duplicate Request** creates a copy in the same collection and can carry over authentication. Check the destination before sending.

| Action | Shortcut |
| --- | --- |
| Start a blank request | ⌘N or ⌘T |
| Focus its URL | ⌘L |
| Send or cancel | ⌘Return or ⌘. |
| Find a request | ⌘K |
| Previous or next tab | ⇧⌘[ or ⇧⌘] |
| Close or reopen a tab | ⌘W or ⇧⌘T |

## Request preview

Before a reply arrives, **Live preview** occupies the response pane. After a send, choose **Preview** there. Start with **Summary** to check the destination, then use the format menu for **Raw HTTP**, **Body**, cURL, HTTPie or client code.

- The local preview uses placeholders for uploads and credentials. It leaves cookies and Keychain alone.
- Rill masks query values, custom headers and bodies by default. Hostnames and literal paths remain visible.
- **Reveal values** can expose private data. Named secrets, masked variables and credential headers stay masked.

**Copy** and **Export** use displayed text. Client examples omit TLS profiles. Live previews allow 1 MiB of inline data and 2 MiB of rendered text.

### Capture all prepared bytes

1. Choose **Complete request** and check the destination and file paths.
2. **Read files and credentials, then reveal** creates an unsent snapshot including eligible cookies, credentials, masked variables and uploads. Do this only in private.
3. Copy or export the complete HTTP message, headers, body or displayed text. Binary and large bodies appear as base64 pages. **Body bytes** and **HTTP message** include all pages. Search covers the displayed page only. Inline snippets allow 1 MiB and reject unsupported TLS settings.
4. Close the snapshot. Copies on the clipboard and exported files remain outside Rill.

The snapshot shows a prepared HTTP/1.1 message. A later send can change cookies, dynamic values, multipart boundaries, transport headers or protocol.

## Inspect and transform messages

- Open **Headers** for response metadata. **Copy all** includes repeated names and can expose cookies. The response menu exports retained bytes. See [retention and headers](FEATURES.md#response-retention-and-headers).
- To inspect HTML offline, choose **Body → Render**. Rill displays complete HTML up to 2 MiB and removes scripts, forms, frames and remote resources. **Reader** shows text without document styles.

### Open a live web session

1. For an HTML reply, select the globe (**Open live web session**) in **Body**. Review the HTTPS or numeric loopback address. Check **Include the original query string** only if you intend to send those values.
2. Choose **Open live page** to make a fresh GET in a temporary browser. The page can run scripts and load third-party resources. Rill leaves out your API credentials, cookies, files, TLS overrides and POST data. Choose **End session** to clear browser storage.

Command-click or right-click links for available actions. A new request starts without credentials. Duplicates can keep authentication. Check the resolved destination first.

### Search or filter the response

**Search and filter** supports regular expressions, JSONPath such as `$.items[?(@.price < 10)].name` and XPath such as `//item/@id` or `//a/@href`. Use `default:` for a root XML default namespace. Filters require a complete document. JSONPath accepts up to 8 MiB, XML or HTML up to 2 MiB. External entities and extension functions are disabled.

In **Search, replace a copy and filter**, use `$0` for a whole match, `$1` through `$99` for captures and `$$` for a dollar sign. Choose **Work on filtered result** to edit that copy. **Reset** restores the original. Received bytes stay unchanged. Search allows 16 MiB and 50,000 matches.

## Variables

Use `{{base_url}}/health` to reuse a server address. [Create the variable](DESKTOP-EXCHANGE.md#variables-and-paths), then press ⌥⌘V to visit its definition or choose an action.

- **Apply rename** updates definitions and matching references across requests, profiles, extraction and native hooks. Review the counts. History, imported scripts and schemas stay unchanged.
- **Inline value** writes the resolved value into ordinary text. Masked and secret-dependent values cannot be inlined.
- **Escape reference** sends literal text. If `key` is `value`, then `{{key}}` sends `value`, `\{{key}}` sends `{{key}}`, and `\\{{key}}` sends `\value`. Escape backslashes again in JSON hook source.

## Form encodings

Switch between URL-encoded forms and multipart to reuse ordered text fields. Files stay with multipart. For imported alternatives, **Use Saved Fields** keeps separate values. **Replace Fields** copies the other set into the selected encoding and links future edits.

## GraphQL

1. In **GraphQL**, enable **Use GraphQL JSON POST**. Enter a query and JSON variables. Choose an operation name when the document has multiple operations. Use **Format query** and **Format JSON** to tidy them.
2. Open **Schema**. Choose **Load JSON** for a saved introspection result or **Introspect endpoint** to contact the selected server. **Introspect on endpoint changes** can send credentials to edited endpoints while the editor is visible. Imports disable this option.
3. Press Control-Space for suggestions and open **Checks** for line-numbered diagnostics. Check fields, required inputs, variables, fragments, operation roots, directives and response keys before sending.

A changed URL, environment, parameters, headers, authentication or TLS profile invalidates the schema. After reopening, review **Use saved schema with current settings** or reload. Snapshots accept `data.__schema.types` or `__schema.types` up to 8 MiB.

**Checks** includes local custom scalar rules and **Use legacy introspection** for older servers. Legacy mode omits OneOf, scalar specification URLs and directive repeatability. The server decides final validity. Completion examines 128 KiB around the cursor. Query limits are 1 MiB, 32,768 tokens and 64 levels per selection or value. Unresolved templates can prevent formatting or checking.

## Draft from a description

Choose **File → Draft from Description…** (⌘I) for a new draft. In an existing tab, use the wand or type `? ` followed by a description in the URL field. Use the question mark and space deliberately, for example `? List sample orders`. Spaces in an ordinary address leave it in URL mode. Use [Import](DESKTOP-EXCHANGE.md#commands-and-archive-imports) for cURL commands.

The draft tool has its own model selection, independent of the [chat preview](ASK-RILL.md#enable-the-chat-preview). It supports Apple Intelligence and local endpoints. Review your description before **Generate**. Leave out secrets because a provider can log or forward prompts.

- **Apple Intelligence** uses an available [on-device language model](https://developer.apple.com/documentation/foundationmodels/generating-content-and-performing-tasks-with-foundation-models) on a compatible Mac running macOS 26 or later.
- **Custom endpoint** accepts the prompt contract below. Enter an HTTP or HTTPS loopback address with an explicit port and path, for example `http://127.0.0.1:8080/suggest`.

[![The Draft from a description window with Apple Intelligence selected, an empty prompt and a separate editor for reviewing the request.](images/request-suggestion.png)](images/request-suggestion.png)

Review the suggestion or choose **Regenerate**. **Create request** or **Open as new request** saves a separate copy without inherited authentication. **Update Current Tab…** replaces the request and clears its old credentials, inherited authentication, files, headers, hooks and checks. Workbench saves the accepted request locally. Sending requires a separate action.

<details>
<summary>Custom endpoint requirements and JSON example</summary>

The custom endpoint must use `127.0.0.1` or `[::1]`. Rill refuses credentials, query strings, fragments and redirects. **Remember endpoint** saves the address and provider type on this Mac. **Forget** removes them.

For a custom endpoint, **Generate** sends one JSON POST containing only your prompt. The app does not attach a workspace, cookies or credentials. A local provider may log or forward your prompt according to its configuration. Review that provider before use and omit secrets.

```json
{"prompt":"List the sample items."}
```

The expected response is a JSON object like this one. Rill also accepts this JSON as a string in a top-level `response` or `content` field.

```json
{
  "name": "List items",
  "method": "GET",
  "url": "https://example.test/items",
  "headers": {"Accept": "application/json"}
}
```

Only `method` and `url` are required. A text payload can include `body` and `contentType`. Templates, attachments, credential headers, profiles and hooks are rejected. Prompts are limited to 16 KiB and replies to 256 KiB.

</details>

## Updates and recovery

Choose **Rill → Check for Updates…** to compare the installed build with [GitHub releases](https://github.com/alby-raju/Rill/releases/latest). Daily checks are off by default. Resolve any save errors and make a [private workspace backup](DESKTOP-EXCHANGE.md#back-up-or-transfer-a-workspace) before upgrading. Restoring an app cannot restore your data or credentials.

- For a manual upgrade, download the Apple silicon disk image and follow the [release instructions](RELEASE.md). Keep the last working copy.
- Automatic installation needs a separate opt-in on an eligible Developer ID build. It requires a writable, user-owned `Rill.app` directly in `/Applications` or `~/Applications`. It never requests administrator privileges.
- The updater checks for an immutable, newer stable release and a signed arm64 disk image. It verifies the digest, publisher, signature, notarization, Gatekeeper assessment, app identity and version. Verification may contact Apple. Failed verification blocks installation.
- The switch happens on a clean quit after saves succeed. You can cancel first. Record the displayed recovery folder. Rill keeps the previous app there and reverses a failed verification after the switch.
- **Restore previous app** verifies the retained copy and schedules restoration on the next clean quit. If Rill cannot start, use Finder's **Go to Folder** with the recorded path and restore that copy manually.
