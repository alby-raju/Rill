# Send and test requests in the Mac app

A **request** is a message you send to a server. Its **method** describes the action, its **URL** gives the destination and its **body** holds any data you send. A **response** includes a status code, headers and usually a body.

[First request](#send-a-first-request) · [Run a collection](#run-a-saved-collection) · [Find a tool](#find-your-tools) · [Browse help](#use-the-offline-guide) · [Handbook](README.md)

Choose the wave logo at the top left to go Home without closing your tabs. The grid opens **Workspace tools**, the clock opens **Response history**, the play button opens the collection runner and the tray opens **Cookie Manager**. Help and Settings are at the bottom left.

## Send a first request

**Using the 1.0.0 download?** [Set up a mock by hand](#set-up-a-mock-by-hand). If you already have an API, choose **New request → Blank request**, enter its full URL and set the expected status in **Checks**.

**In 1.1.0**, try a local health check straight from Home. No account or credentials are needed.

![The Rill 1.1.0 Home screen with Send sample request, New request, Import request and Ask Rill](images/welcome-light.png)

1. Choose **Send sample request**. Rill saves **Local health check** under **Unfiled**, starts **Rill sample API** on this Mac and sends `GET /health`.
2. Look at **Checks** on both sides. The expected and actual statuses are `200`. Select **View reply** for the JSON body.
3. Choose **Try 201**, then **Send**. The API still returns `200`. The failed check displays both numbers.
4. Choose **Use 200**, then **Send**. The check passes again.

Choose **Local Mocks** to inspect calls or stop the server. Quitting or switching workspaces stops it too. **Restart sample** starts it on an available port and sends again. When requests exist, **Open Library** on Home takes you back to them.

If you change only the expected status, Rill remembers it on the next run. If you customize the request or its mock routes, starting the sample from Home preserves your edits and creates a fresh example.

## Set up a mock by hand

Use these steps in 1.0.0 or to practice creating your own routes. Everything runs on your Mac.

1. Open **Workspace tools → Sessions and testing → Local Mocks**. Choose **New project** and leave **Port** at `0` so Rill picks a free port.
2. Choose **Add route**. Keep **GET**, set the path to `/health` and **Status** to `200`. Enter `{"ok":true}` in the **Response** body.
3. Choose **Start**. When the project shows **Listening**, choose **Copy URL**, then **Done**. The server keeps running.
4. Choose **New request**. If prompted for a collection, choose **Unfiled**. Choose **Blank request**, keep **GET**, paste the copied address and add `/health`.
5. Check the live preview against the address, including the port. Choose **Send** or press ⌘Return. Expect status **200** and body `{"ok":true}`.
6. In **Checks**, enter an expected status of `200`. Send again and look for a passing check. Rill saves the request automatically.

![A saved request with its expected status, passing check and sample JSON response](images/workbench-dark.png)

If the server returns **404**, compare the method and path with the mock route. If the connection fails, check that the project is **Listening** and use its latest URL. Keep the mock running for the next exercise or [try a slow response or an error](LOCAL-MOCKS.md#test-a-failure).

## Read the URL and response

Press ⌘L to focus the address. Try `http://127.0.0.1:8080/health?detail=full` to see how the scheme, host, port, path and query are distinguished. Colors leave the text intact. A long or complex URL, a request description or Increase Contrast can use plain text.

Use the layout control to stack the panes or show them side by side. The same shades identify navigation, the request and the response in both layouts. Responses open on **Body** except for the guided sample, which opens on **Checks**. After inspecting **Headers** in request A, switch to B and back to A. A’s response reopens on **Body** if the session still holds it. Changing the request, environment or saved credentials clears its current response. **Response history** keeps earlier results within your retention settings.

In **Workflow**, review the proposed assertion or capture before adding it. For example, a small JSON response containing `{"ok":true}` can suggest checking `$.ok` or capturing it as `isHealthy`. Adding a rule edits the saved request. Send again to run the check.

### Compare two JSON responses

1. Send two requests that return JSON. Open the clock in the left sidebar or choose **Workspace tools → Sessions and testing → Response History**.
2. Select the first response. Choose **Compare JSON with…**, then select the second by request name and time.
3. Review the changed paths and values in **Semantic JSON comparison**. A minus sign marks the first response and a plus sign marks the second.

Both responses need their complete JSON bodies. Object key order and number formatting do not affect the result. Keep comparisons private if they contain real API data.

## Automatic saving

Workbench saves new requests, including blank ones, and subsequent edits in the local workspace. Closing a tab or quitting finishes pending saves without a confirmation dialog. Reopen the request to continue editing. Saving never sends the request to its API.

If a save fails, Rill keeps your edits in memory. Keep the workspace open, check **Save failed**, fix the reported issue and choose **Retry saving**. If another copy changed the workspace, saving pauses to protect the newer version. Preserve your edits privately before comparing the two versions.

URLs, headers, payloads and ordinary variables can contain plain text. Use [authentication and named secrets](DESKTOP-EXCHANGE.md#add-authentication) for credentials. If you turned on [automatic account sync](ACCOUNT-SYNC.md), edits to selected items can transfer after they are saved locally.

## Plan a test in chat

1. Open the `/health` request and choose **Test with AI**. Check the suggested message before pressing **Return**.
2. Verify that the plan shows one request to your local server. Choose **Approve & Run**.
3. Ask “What should I check on a health endpoint?” To measure latency on your practice server, ask “Can you run that ten times, one at a time?” Check the new plan before approving.

For model-assisted chat, set up [Apple Intelligence](ASK-RILL.md#use-apple-intelligence) or [IBM Bob](ASK-RILL.md#connect-ibm-bob). Keep credentials out of messages.

**Rill 1.1.0** adds [saved requests by name](ASK-RILL.md#run-a-saved-request-by-name). You can also open a collection and choose **Test collection with Ask Rill** without a model. The [review](ASK-RILL.md#run-a-saved-collection) includes even the requests hidden by a filter. Check each destination before approving.

## Run a saved collection

A collection groups requests you want to repeat together. The runner uses the saved workspace. Resolve any save errors before starting.

1. Choose **File → New Collection** and name it `Practice`.
2. Choose **New request**, select **Practice** and create a **Blank request**. Set up the same GET address and expected status as above.
3. Open **Workspace tools → Sessions and testing → Collection Runner**. The **Run and compare** window opens on the **Collection** tab.
4. Choose **Practice** in the **Collection** menu. It starts with the active collection or **All requests**. Check the name before running. **All requests** includes unfiled requests and can contact unrelated servers.
5. Choose **Run selected targets**. Inspect the result for the health request. **Export results** saves a report. **Cancel** stops the remaining work.
6. Return to **Local Mocks** and choose **Stop**. After restarting a project on port `0`, update saved addresses or [set a base URL variable](DESKTOP-EXCHANGE.md#variables-and-paths).

**Use run-local cookies** lets a login carry over during that run. **Environment matrix** repeats a collection across selected environments. **Load test** sends repeated requests. A sample without checks needs an HTTP 2xx response to pass. To test an expected error, add a status check for that error. Use only authorized test targets. For scripts and automation, see [CLI collection runs](CLI-COLLECTIONS.md).

## Find your tools

| Goal | Open |
| --- | --- |
| Use a different server, token or client certificate | **Workspace tools → Request setup** and the [connection guide](DESKTOP-EXCHANGE.md) |
| [Compare two JSON responses](#compare-two-json-responses) or check cookies | **Workspace tools → Sessions and testing → Response History** or **Cookie Manager** |
| Import a collection or pasted command | **File → Import Requests and Collections** and the [import guide](DESKTOP-EXCHANGE.md#commands-and-archive-imports) |
| Test WebSocket, server-sent events, gRPC or a broker | **Workspace tools → Protocols** and [protocol limits](FEATURES.md#live-and-broker-protocols) |
| Back up a workspace | **Workspace tools → Files and integrations → Create Backup** |
| Work offline | **Help → Rill Offline Help** |

## Use the offline guide

In **1.0.0**, choose **Help → Rill Offline Help** and search for the tool. The [handbook](README.md) has the expanded steps for **Rill 1.1.0**.

1. In 1.1.0, choose **Help → Rill Offline Help** or **Home → Explore the guide**.
2. Press **⌘F** and enter a topic such as `workspace`, `import` or `TLS`. Browse results with the arrow keys and press **Return** to open one.
3. Follow the numbered steps. Choose **Related topics** for more detail or **Back** (⌘[) to return.
4. Where available, **Ask Rill** opens a suggested message for review. You can edit it before sending. You can also [ask for guide instructions in chat](ASK-RILL.md#find-instructions-offline) without setting up a model.

Choose **Done** to close help. **Contact & feedback** opens [support options](../SUPPORT.md). The links go to GitHub in your browser.

## Workspace, collection and request tabs

Choose **Request → Tabs → Open Workspace Tab** for collections, autosave status and variables. Click a collection name to open it. The disclosure arrow hides or shows its requests. Right-click the collection to rename, move or edit its authentication.

In **1.0.0**, Command-click or Shift-click requests to select them, then use the selection menu to copy, move, duplicate or delete.

### Rename and organize requests in 1.1.0

Double-click a request in the sidebar or right-click it and choose **Rename request**. With one row selected, you can also press **Return** to start renaming. Type to replace the name, or click within it to edit part of it. Press **Return** or click another row to save. **Escape** cancels. An empty name keeps the previous one.

Use Command-click to select requests across collections or Shift-click for a range. **Select all visible requests** selects the rows currently shown in the sidebar. Drag any selected row onto a collection or **Unfiled** to move the whole selection. Press **Escape** to clear a multi-selection.

![Three selected requests and the selection menu in the sidebar](images/sidebar-selection.png)

Right-click a selected row or open the selection menu at the bottom of the sidebar to act on the selected requests.

- **Move to collection…** keeps each request’s open edits and history. **Copy to collection…** leaves the originals in place. Choose an existing collection, **Unfiled** or **New collection**. For a new collection, enter a name and choose **Create and move** or **Create and copy**.
- **Duplicate requests** (⌘D) makes a copy of each request in its original collection. Check authentication before sending a moved or copied request.
- **Move earlier** and **Move later** change the order. **Delete requests…** or the Delete key opens a confirmation with the number of selected requests.

### Tab shortcuts

Control-click a tab to pin or close it. ⇧⌘T reopens a closed tab. ⌘N starts a blank request, ⌘L focuses its URL and ⇧⌘[ or ⇧⌘] switches tabs. **Duplicate Request** creates a copy in the same collection and can carry over authentication. Check the destination before sending.

## Request preview

Open **Preview** to inspect a summary, raw HTTP, the body, cURL, HTTPie or client code. This local view uses placeholders for uploads and credentials. It leaves cookies and Keychain alone. Query values, custom headers and bodies are masked by default. Hostnames and literal paths remain visible. **Reveal values** can disclose private data. Named secrets, masked variables and credential headers stay masked.

**Copy** and **Export…** use displayed text. Client examples omit TLS profiles. Live previews allow 1 MiB of inline data and 2 MiB of rendered text.

### Capture all prepared bytes

1. Choose **Complete request…** and check the destination and file paths.
2. **Read files and credentials, then reveal** creates an unsent snapshot including eligible cookies, credentials, masked variables and uploads. Do this only in private.
3. Copy or export the complete HTTP message, headers, body or displayed text. Binary and large bodies appear as base64 pages. **Body bytes** and **HTTP message** include all pages. Search covers the displayed page only. Inline snippets allow 1 MiB and reject unsupported TLS settings.
4. Close the snapshot. Copies on the clipboard and exported files remain outside Rill.

The snapshot shows a prepared HTTP/1.1 message. A later send can change cookies, dynamic values, multipart boundaries, transport headers or protocol.

## Inspect and transform messages

- **Headers** shows response metadata. **Copy all** includes repeated names and can expose cookies. The response menu exports retained bytes. See [retention and headers](FEATURES.md#response-retention-and-headers).
- **Render** displays complete HTML up to 2 MiB offline. It removes scripts, forms, frames and remote resources. **Reader** shows text without document styles.
- For an HTML reply, select the globe (**Open live web session**) in **Body**. Review the HTTPS or numeric loopback address. Check **Include the original query string** only if you intend to send those values.
- Choose **Open live page** to make a fresh GET in a temporary browser. The page can run scripts and load third-party resources. Rill leaves out your API credentials, cookies, files, TLS overrides and POST data. Choose **End session** to clear browser storage.
- Command-click or right-click links for available actions. A new request starts without credentials. Duplicates can keep authentication. Check the resolved destination first.
- **Search and filter** supports regular expressions, JSONPath such as `$.items[?(@.price < 10)].name` and XPath such as `//item/@id` or `//a/@href`. Use `default:` for a root XML default namespace. Filters require a complete document. JSONPath accepts up to 8 MiB, XML or HTML up to 2 MiB. External entities and extension functions are disabled.
- In **Search, replace and filter**, use `$0` for a whole match, `$1` through `$99` for captures and `$$` for a dollar sign. Choose **Work on filtered result** to edit that copy. **Reset** restores the original. Received bytes stay unchanged. Search allows 16 MiB and 50,000 matches.

## Variables

Use `{{base}}/health` to reuse a server address. [Create the variable](DESKTOP-EXCHANGE.md#variables-and-paths), then press ⌥⌘V to visit its definition or choose an action.

- **Apply rename** updates definitions and matching references across requests, profiles, extraction and native hooks. Review the counts. History, imported scripts and schemas stay unchanged.
- **Inline value** writes the resolved value into ordinary text. Masked and secret-dependent values cannot be inlined.
- **Escape reference** sends literal text. If `key` is `value`, then `{{key}}` sends `value`, `\{{key}}` sends `{{key}}`, and `\\{{key}}` sends `\value`. Escape backslashes again in JSON hook source.

## Form encodings

Switch between URL-encoded forms and multipart to reuse ordered text fields. Files stay with multipart. For imported alternatives, **Use Saved Fields** keeps separate values. **Replace Fields** copies the other set into the selected encoding and links future edits.

## GraphQL

1. In **GraphQL**, enable **Use GraphQL JSON POST**. Enter a query and JSON variables. Choose an operation name when the document has multiple operations. Use **Format query** and **Format JSON** to tidy them.
2. Choose **Load schema JSON offline** for a saved introspection result or **Introspect endpoint** to contact the selected server. Automatic introspection can send current settings to edited endpoints. Imports disable it.
3. Press Control-Space for suggestions and open **Checks…** for line-numbered diagnostics. Check fields, required inputs, variables, fragments, operation roots, directives and response keys before sending.

A changed URL, environment, parameters, headers, authentication or TLS profile invalidates the schema. After reopening, review **Use saved schema with current settings** or reload. Snapshots accept `data.__schema.types` or `__schema.types` up to 8 MiB.

**Checks…** includes local custom scalar rules and **Use legacy introspection** for older servers. Legacy mode omits OneOf, scalar specification URLs and directive repeatability. The server decides final validity. Completion examines 128 KiB around the cursor. Query limits are 1 MiB, 32,768 tokens and 64 levels per selection or value. Unresolved templates can prevent formatting or checking.

## Draft from a description

![Provider choice and editable request in an example workspace](images/request-suggestion.png)

Choose **File → Draft from Description…** (⌘I) for a new draft. In an existing tab, use the wand or type `? ` followed by a description in the URL field. Review the prompt before **Generate**. Leave out secrets because a provider can log or forward prompts. Rill includes no hosted model.

- **Apple Intelligence** uses an available [on-device language model](https://developer.apple.com/documentation/foundationmodels/generating-content-and-performing-tasks-with-foundation-models) on a compatible Mac running macOS 26 or later.
- **Custom endpoint** accepts the prompt contract below. Enter an HTTP or HTTPS loopback address with an explicit port and path, for example `http://127.0.0.1:8080/suggest`.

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

Review the suggestion or choose **Regenerate**. Adding it as a new request gives you a separate copy without inherited authentication. **Update Current Tab…** replaces the current request and clears old credentials, inherited authentication, files, headers and hooks. Workbench saves the accepted request locally. Sending requires a separate action.

## Updates and recovery

Choose **Rill → Check for Updates** to compare the installed build with [GitHub releases](https://github.com/alby-raju/Rill/releases/latest). Daily checks are off by default. Resolve any save errors and make a private workspace backup before upgrading. Restoring an app cannot restore your data or credentials.

- For a manual upgrade, download the Apple silicon disk image and follow the [release instructions](RELEASE.md). Keep the last working copy.
- Automatic installation needs a separate opt-in on an eligible Developer ID build. It requires a writable, user-owned `Rill.app` directly in `/Applications` or `~/Applications`. It never requests administrator privileges.
- The updater checks for an immutable, newer stable release and a signed arm64 disk image. It verifies the digest, publisher, signature, notarization, Gatekeeper assessment, app identity and version. Verification may contact Apple. Failed verification blocks installation.
- The switch happens on a clean quit after saves succeed. You can cancel first. Record the displayed recovery folder. Rill keeps the previous app there and reverses a failed verification after the switch.
- **Restore previous app** verifies the retained copy and schedules restoration on the next clean quit. If Rill cannot start, use Finder's **Go to Folder** with the recorded path and restore that copy manually.
