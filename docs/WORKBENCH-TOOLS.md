# Send and test requests in the Mac app

A **request** is a message you send to a server. Its **method** describes the action, its **URL** gives the destination and its **body** holds any data you send. A **response** includes a status code, headers and usually a body.

Choose the wave logo at the top left to go Home and keep your tabs open. The grid below it opens **Workspace tools**. The clock opens **Response history**, the play button opens the collection runner and the tray opens **Cookie Manager**. These shortcuts stay visible when you hide Collections. Help and Settings are at the bottom left.

Once you’ve saved a request, choose **Open Library** on Home to see your requests and collections. Under **Quick actions**, choose **New request**, **Import request** or **Ask Rill**. You can also send a sample, open **Response history** or **Environments**, or choose **Explore the guide** for offline help.

![Home screen with request actions, Ask Rill and workspace shortcuts](images/welcome-light.png)

## Send a first request

In a build with **Send sample request**, choose it on Home. Rill saves **Local health check** under **Unfiled** and starts **Rill sample API** on this Mac. It sends `GET /health` and opens **Checks** on both sides of the editor. The status is `200` and the check passes. **View reply** shows the JSON body.

Choose **Try 201** to change what you expect, then **Send**. The API still returns `200`. The failed check displays both numbers. Choose **Use 200 → Send** to restore the passing check. **Local Mocks** opens the project so you can inspect calls or choose **Stop**. Rill shuts the server down on quit or a workspace switch. **Restart sample** starts it on an available port and sends again.

## Set up a mock by hand

For the published 1.0.0 app or your own routes, create the server yourself.

1. Start a [local health check](wiki/Workbench-Quick-Start.md#create-a-local-api) and copy its address. Everything runs on your Mac.
2. Choose **New request → Blank request**. If prompted for a collection, choose **Unfiled**. Select **GET**, paste the address and add `/health`.
3. Check the live preview against the address, including the port. Choose **Send** or press ⌘Return. Expect status **200** and body `{"ok":true}`.
4. In **Checks**, enter an expected status of `200`. Send again and look for a passing check. Rill saves the request automatically.

If the server returns **404**, compare the method and path with the mock route. If the connection fails, check that the project is **Listening** and use its latest URL. Keep the mock running for the next exercise.

## Read the URL and response

Press ⌘L to focus the address. Try `http://127.0.0.1:8080/health?detail=full` to see how the scheme, host, port, path and query are distinguished. Colors leave the text intact. A long or complex URL, a request description or Increase Contrast can use plain text.

Use the layout control to stack the panes or show them side by side. The same shades identify navigation, the request and the response in both layouts. Responses open on **Body** except for the guided sample, which opens on **Checks**. After inspecting **Headers** in request A, switch to B and back to A. A’s response reopens on **Body** if the session still holds it. Changing the request, environment or saved credentials clears its current response. **Response history** keeps earlier results within your retention settings.

In **Workflow**, review the proposed assertion or capture before adding it. For example, a small JSON response containing `{"ok":true}` can suggest checking `$.ok` or capturing it as `isHealthy`. Adding a rule edits the saved request. Send again to run the check.

## Automatic saving

Workbench saves new requests, including blank ones, and subsequent edits in the local workspace. Closing a tab or quitting finishes pending saves without a confirmation dialog. Reopen the request to continue editing. Saving never sends the request to its API.

If a save fails, Rill keeps your edits in memory. Keep the workspace open, check **Save failed**, fix the reported issue and choose **Retry saving**. If another copy changed the workspace, saving pauses to protect the newer version. Preserve your edits privately before comparing the two versions.

URLs, headers, payloads and ordinary variables can contain plain text. Use [authentication and named secrets](DESKTOP-EXCHANGE.md#add-authentication) for credentials. If you turned on [automatic account sync](ACCOUNT-SYNC.md), edits to selected items can transfer after they are saved locally.

## Plan a test in chat

[Ask Rill](ASK-RILL.md) defaults to on-device Apple Intelligence on compatible Macs. You can [connect IBM Bob](ASK-RILL.md#connect-ibm-bob) in **Settings → AI agents**. Ask “What should I check on a health endpoint?” Name a saved request to review changes from any tab. You can also [change settings and open tools](ASK-RILL.md#work-across-rill).

On the open `/health` request, choose **Test with AI**. The chat floats over Workbench. Press **Return** to send the suggested message. Check the server and path, then choose **Approve & Run**.

To test a collection once, open it in the Library and choose **Test collection with Ask Rill**. Review the count and each destination, including requests hidden by the filter. Choose **Approve & Run** when you’re ready.

From Home, you can ask for a collection by name. “Run all collections” prepares a single review of all filed requests in this workspace.

From Home you can [ask for a saved request](ASK-RILL.md#run-a-saved-request-by-name) or [run a saved collection](ASK-RILL.md#run-a-saved-collection) with all tabs closed. Try “Run the Practice collection”. If prompted, pick the collection by name and request count. Check every destination before approving. Ask “What happened with Practice?” to see the last run in this chat without sending it again.

Ask “How would I measure latency?” To try a load test, ask “Can you run that ten times, one at a time?” Review the new plan before approving it.

## Run a saved collection

A collection groups requests you want to repeat together. The runner uses the saved workspace. Resolve any save errors before starting.

1. Choose **File → New Collection** and name it `Practice`.
2. Choose **New request**, select **Practice** and create a **Blank request**. Set up the same GET address and expected status as above.
3. Open **Workspace tools → Sessions and testing → Collection Runner**. On **Collection**, set **Saved collection** to **Practice**. Check this carefully because **All saved requests** can include unrelated servers.
4. Choose **Run selected targets**. Inspect the result for the health request. **Export results** saves a report. **Cancel** stops the remaining work.
5. Return to **Local Mocks** and choose **Stop**. After restarting a project on port `0`, update saved addresses or [set a base URL variable](DESKTOP-EXCHANGE.md#variables-and-paths).

**Use run-local cookies** lets a login carry over during that run. **Environment matrix** repeats a collection across selected environments. **Load test** sends repeated requests. A sample without checks needs an HTTP 2xx response to pass. To test an expected error, add a status check for that error. Use only authorized test targets. For scripts and automation, see [CLI collection runs](CLI-COLLECTIONS.md).

## Find your tools

| Goal | Open |
| --- | --- |
| Use a different server, token or client certificate | **Workspace tools → Request setup** and the [connection guide](DESKTOP-EXCHANGE.md) |
| Compare responses or check cookies | **Workspace tools → Sessions and testing → Response History** or **Cookie Manager** |
| Import a collection or pasted command | **File → Import Requests and Collections** and the [import guide](DESKTOP-EXCHANGE.md#commands-and-archive-imports) |
| Test WebSocket, server-sent events, gRPC or a broker | **Workspace tools → Protocols** and [protocol limits](FEATURES.md#live-and-broker-protocols) |
| Back up a workspace | **Workspace tools → Files and integrations → Create Backup** |
| Work offline | **Help → Rill Offline Help** |

## Workspace, collection and request tabs

Choose **Request → Tabs → Open Workspace Tab** for collections, autosave status and variables. Click a collection name to open it. The disclosure arrow hides or shows its requests. Right-click the collection to rename, move or edit its authentication.

Double-click a request in the sidebar or right-click it and choose **Rename request**. With one row selected, you can also press **Return** to start renaming. Type to replace the name, or click within it to edit part of it. Press **Return** or click another row to save. **Escape** cancels. An empty name keeps the previous one.

Use Command-click to select requests across collections or Shift-click for a range. **Select all visible requests** selects the rows currently shown in the sidebar. Drag any selected row onto a collection or **Unfiled** to move the whole selection. Press **Escape** to clear a multi-selection.

![Three selected requests and the selection menu in the sidebar](images/sidebar-selection.png)

Right-click a selected row or open the selection menu at the bottom of the sidebar to act on the selected requests.

- **Move to collection…** keeps each request’s open edits and history. **Copy to collection…** leaves the originals in place. Choose an existing collection, **Unfiled** or **New collection**. For a new collection, enter a name and choose **Create and move** or **Create and copy**.
- **Duplicate requests** (⌘D) makes a copy of each request in its original collection. Check authentication before sending a moved or copied request.
- **Move earlier** and **Move later** change the order. **Delete requests…** or the Delete key opens a confirmation with the number of selected requests.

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
- **Open live page** uses a new temporary browser session. Review the HTTPS or numeric loopback destination and optional query. The page can execute scripts and load third-party resources. Rill makes a fresh GET without your API credentials, cookies, files, TLS overrides or POST data. End the session to clear browser storage.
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
