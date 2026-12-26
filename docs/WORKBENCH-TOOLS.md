# Workbench editing and optional services

## Workspace, collection and request tabs

Choose **Tabs → Open Workspace Tab** to manage collections, drafts and variable values in the current local space. Open a collection by clicking its name in the sidebar. Use the disclosure arrow to expand or collapse its contents. In a collection tab you can search requests, create one, manage inherited authentication or change the collection itself.

Control-click a tab to pin it, close it or close a group. Shift-Command-T reopens a recently closed tab. Tab order, selection and pins are checkpointed separately in each space. On a request, **Duplicate Request** creates a saved copy in the same collection. **Duplicate as Draft** opens an unsaved copy with the current edits outside the collection. An inherited profile becomes an explicit selection. Review credentials before sending a copy.

## Form encodings

Switch between form and multipart in the body editor to keep the ordered text fields, repeated names and disabled rows. Changing a text field in either encoding updates both. Files remain attached to the multipart variant and are omitted from URL-encoded data. If an imported request has two different sets of fields, **Use Saved Fields** keeps both alternatives. **Replace Fields** copies the other set over the selected encoding and links future edits.

## GraphQL

In the request’s GraphQL tab, turn on **Use GraphQL JSON POST**. Supply an operation name when the document contains multiple operations. Edit the query and JSON variables independently. **Format query** lays out selection sets while retaining string contents and comments. **Format JSON** formats the variables. Disabling GraphQL retains the query for later editing.

- Use **Load schema JSON offline** for an introspection result containing `data.__schema.types` or `__schema.types`. The editor accepts an 8 MiB snapshot. Old name-only snapshots can be browsed, but cannot supply missing return or input types.
- **Introspect endpoint** makes an explicit request using the selected connection settings. Opting into endpoint-change introspection also sends those settings to edited endpoints while the editor is visible. Imports disable it. A change to the address, effective environment, path or query parameters, headers, authentication or TLS profile invalidates the current schema. The editor stores a tag for those settings. With protected inputs the tag is private to this launch. After a restart, or for an older snapshot, confirm **Use saved schema with current settings** or load the schema again.
- Type in a selection, argument, input object, enum, directive, variable or fragment position. Press Control-Space to request suggestions. The editor follows the parent type, ignores aliases, filters impossible fragment types and checks argument and variable compatibility. Completion examines up to 128 KiB around the caret. Schema-name search remains available.
- Open **Checks…** for diagnostics with line numbers. Local checks cover syntax, operation roots, subscription rules, fields, required inputs, OneOf objects, variable values, fragments and selection sets. They also compare merged response keys, including argument order, return shapes and mutually exclusive branches. Introspected directives are checked for location, repeatability, arguments and variable use.
- **Checks…** also lets you choose a local input rule per custom scalar, including UUID, timestamp, absolute URL, number, string, Boolean, array or object. Rill recognizes selected UUID and timestamp specification URLs without fetching them. Other scalar types default to server-defined behavior. Overrides last until the schema reloads. Introspection cannot provide arbitrary server coercion code or directive execution logic. The server makes the final decision.
- For an older endpoint that rejects newer introspection fields, enable **Use legacy introspection** under **Checks…** and explicitly request the schema again. This omits OneOf, scalar specification URLs and directive repeatability. Queries are bounded to 1 MiB, 32,768 tokens and 64 levels per selection or value, with additional work limits on fragment expansion. Formatting requires parseable GraphQL. Unresolved templates can prevent checking or formatting.

## Request preview

Open **Preview** and select Summary, Raw HTTP, Body, cURL, HTTPie or a client language. Edits refresh the selected view after a short delay. **Copy** and **Export…** use the displayed text. Select Body to filter a JSON, XML or HTML document.

The automatic preview runs native preparation locally without sending traffic, reading Keychain, consulting cookies or opening uploads. It uses file placeholders. Query values, custom headers and body data are masked by default. Hostnames and literal paths remain visible. **Reveal values** can expose sensitive request data. Named secrets, masked variables and credential headers stay masked. Client examples omit TLS profiles. Live previews allow up to 1 MiB of inline body data and 2 MiB of rendered text.

### Capture all prepared bytes

1. Choose **Complete request…** and inspect the draft address and selected file paths.
2. Choose **Read files and credentials, then reveal** only when it is safe to display private data. Rill prepares one local snapshot including eligible cookies, credentials, masked variables and enabled uploads. The request stays unsent. The same bytes and multipart boundary are reused across all views. A changed or unavailable upload fails preparation.
3. Use **Copy** or **Export** for the complete HTTP message, headers, body bytes or displayed text. Copy also offers the request line and URL. Binary and large bodies appear in reversible base64 pages. **Body bytes** and **HTTP message** always include all original body bytes across pages. Search applies to the displayed page. Inline client and shell snippets have a 1 MiB body limit and decline unsupported TLS profiles. Binary shell examples use the macOS base64 decoder.
4. Close the snapshot when done. Draft and workspace changes dismiss it. Copied values and exported files remain available outside the app. Keep them private.

Both views show the prepared HTTP/1.1 representation. A later send can change dynamic values, cookies, multipart boundaries, transport headers or the negotiated protocol. A response transcript also reflects the status, headers and body retained by the application. Truncated history cannot restore omitted data.

## Inspect and transform messages

- Use the response actions menu to copy the URL, status, status and headers, retained body or complete retained response. Export the headers, body or retained message separately. Text selections can be copied directly. Control-click or Command-click links in request previews and responses to copy the resolved URL, open it, create a clean draft, duplicate the current draft or duplicate a saved request in its collection. Check the destination before duplicating credentials. Relative links use the prepared request URL or final response URL. In the body, GraphQL and field editors, Rill expands the URL template and path parameters locally. It removes the query and fragment and declines to resolve a base that requires a masked value or secret.
- Choose **Render** for complete HTML responses up to 2 MiB. Toggle it off for source. The offscreen parser rebuilds tables, headings, lists and other document structures with an allowlist of local CSS. The isolated web view disables page JavaScript and persistent website storage. Scripts, forms, remote resources, frames, custom fonts and network-bearing styles are excluded. Images use alternative text. Links open the action menu. **Reader** uses native text layout without document styles.
- To interact with a trusted site, use the globe button and review the full URL before choosing **Open live page**. This makes a fresh GET in a temporary browser. Rill accepts HTTPS or numeric loopback, drops fragments and leaves out the query unless you include it. The URL may still reveal private values. The page can run JavaScript, load third-party resources, show challenges and submit forms. Top-level navigation stays on the reviewed origin. Your API headers, cookies, files, credentials, TLS overrides and POST data stay separate. This page may differ from the captured response. Rill never executes the stored HTML. End the session to discard browser storage.
- The magnifying-glass tool supports literal or regular-expression search, case matching, previous and next matches and one or all replacements. Use `$0` for a whole match, `$1` through `$99` for captures and `$$` for a literal dollar. Apply changes to editable text explicitly. For received messages, the tool edits a temporary copy. Copy a match, copy all results or export the result before closing. Received bytes remain unchanged.
- Filter a complete document with JSONPath such as `$.items[?(@.price < 10)].name`, XML XPath such as `//item/@id` or HTML XPath such as `//a/@href`. **Work on filtered result** turns that output into the working copy. **Reset** restores the opening text. Search is bounded to 16 MiB and 50,000 matches. JSONPath allows 8 MiB documents, XML and HTML XPath allow 2 MiB. Query and time limits apply. External entities, DTDs and extension functions are unavailable.

## Variables

Choose the braces button beside the URL or press Option-Command-V. Use the arrow to go to a definition. The pencil opens actions for the selected name.

- Add a shared name from the environment table. When needed, Rill creates a local **Defaults** environment and attaches existing roots. Values entered there flow to new environments and can be overridden. Existing private values stay in their original environment. A mask covers every definition and override of that name, including in environments added later. Masking protects display and export. Use a named Keychain secret for secret storage.
- **Apply rename** updates matching definitions across environments, saved requests, unsaved drafts, nested references, request profiles, extraction destinations and native hook operations. Review the counts first. A name collision or stale workspace prevents application. History, foreign scripts and schema snapshots stay unchanged.
- Choose a numbered location to **Inline value** in the active draft. This places the resolved value in ordinary text. Values that depend on a masked variable or a named secret cannot be inlined. Use **Escape reference** to retain a literal expression. Existing escaped occurrences are excluded from these operations.
- With `key` set to `value`, `{{key}}` expands to `value`, `\{{key}}` sends `{{key}}`, and `\\{{key}}` sends `\value`. Each pair of backslashes before a token contributes one literal backslash. An odd remaining backslash prevents lookup. Inside JSON-encoded native hook source, escape backslashes for JSON too.

## Draft from a description

![Provider choice and editable request in a synthetic workspace](images/request-suggestion.png)

Choose **File → Draft from Description** (Command-I) for a new draft. To work in an existing tab, select the wand beside its URL or start with `? ` in the address field. A plain first word followed by a space also starts a description unless it is a supported command. Press Return or choose **Review…** to open the prompt editor. Choose a provider and click **Generate** when ready. Typing and opening the editor send nothing. No model or hosted account comes with Rill.

- **Apple Intelligence** uses an available [on-device language model](https://developer.apple.com/documentation/foundationmodels/generating-content-and-performing-tasks-with-foundation-models) on a compatible Mac running macOS 26 or later.
- **Ollama** uses the [generate endpoint](https://docs.ollama.com/api/generate), normally `http://127.0.0.1:11434/api/generate`. Enter the name of an installed model. Rill requests one JSON response with streaming disabled. Rill supplies instructions for the request format.
- **Custom endpoint** accepts the prompt contract below. Enter an HTTP or HTTPS loopback address with an explicit port and path, for example `http://127.0.0.1:8080/suggest`.

For network providers, only `127.0.0.1` and `[::1]` are accepted. Credentials, query strings, fragments and redirects are refused. **Remember endpoint** saves the address, provider type and model name on this Mac. **Forget** removes them.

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

Only `method` and `url` are required. For a text payload use string fields `body` and `contentType`. Templates, file attachments, credential headers, profiles and hooks are rejected. Prompts are limited to 16 KiB and replies to 256 KiB. **Regenerate** requests a replacement and preserves the current suggestion on failure. Edit the JSON and inspect the destination before choosing **Save as Draft** or **Open New Draft**. This checkpoints a standalone draft without inherited authentication. With an inline description you can also choose **Update Current Tab…**. Confirm replacement only if you want to discard the previous draft contents. The tab keeps its identity and collection. Old credentials, inherited authentication, files, headers and hooks are cleared. Saving the request and sending it are separate actions.

## Updates and recovery

**Rill → Check for Updates** reads the project's public [GitHub releases](https://github.com/alby-raju/Rill/releases). It compares numeric version components and development sequence numbers for up to 100 recent entries. It ignores drafts, invalid version tags and links supplied by release descriptions. The app displays the installed version and build. Automatic daily checks are off by default.

Development builds cannot install upgrades automatically. Use the [release verification guide](RELEASE.md) for a manual install. Keep your previous app and make a workspace backup before switching versions. App recovery does not restore data or credentials.

On an eligible Developer ID build, installation is a **second opt-in**. It requires a user-owned, writable `Rill.app` directly in `/Applications` or `~/Applications`. The updater never requests administrator privileges. Automatic installation considers only a newer stable version with an immutable GitHub release and an architecture-matched, SHA-256-described signed disk image. The updater verifies the digest, publisher, code signatures, notarization, Gatekeeper assessment, app identity, architecture and version. Publisher verification can contact Apple. Scheduled checks skip releases missing an eligible installer. Manual checks show the newest matching version even when it lacks an installer. A failed verification stops installation. Pending installations can be canceled before quitting.

The switch occurs only at a clean quit after workspace and draft saves succeed. The app exchanges directories atomically, retains the previous copy in the displayed hidden recovery folder and reverses the exchange if post-install verification fails. After a successful switch, **Restore previous app** verifies the retained copy and schedules the reverse exchange for the next clean quit. If the new app cannot start, use Finder’s **Go to Folder** with the recovery folder path recorded before quitting, then restore the retained app manually. Never delete the only working copy.

Development verification covers synthetic release metadata, checksums, loopback provider behavior and disposable directory exchanges, including failed verification and rollback. A publisher-signed, notarized end-to-end upgrade still needs release acceptance.
