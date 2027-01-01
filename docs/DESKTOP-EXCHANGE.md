# Bring your API into the Mac app

[Handbook](README.md) · [Send a first request](WORKBENCH-TOOLS.md#send-a-first-request) · [Troubleshooting](../SUPPORT.md)

Start with a [workspace](#keep-projects-separate) for the project. Then choose the path that matches what you have.

| I have… | Start here |
| --- | --- |
| A pasted command or browser recording | [Preview cURL, HTTPie or HAR](#preview-a-command-or-har-recording) |
| A Postman, Insomnia or Bruno project | [Import files or archives](#commands-and-archive-imports) · [Export to another client](#export-to-another-client) |
| An HTTPie Desktop export | [Import](#import) · [Export](#export) · [Keep Rill editing data](#preserve-additional-rill-edits) |
| A server address | [Set up environment variables](#variables-and-paths) · [Fill a path parameter](#fill-a-path-parameter) |
| A token or a certificate | [Add authentication](#add-authentication) · [Set up TLS](#test-an-internal-https-server) |
| A Rill workspace or backup | [Import, export or restore](#back-up-or-transfer-a-workspace) |
| Two Macs | [Manual folder sync](#manual-folder-sync) · [Account sync](ACCOUNT-SYNC.md) |

## Keep projects separate

A **workspace** holds your requests, collections and environments for a project. A **collection** groups saved requests inside that workspace.

1. Finish any active sends. Click the workspace name in the sidebar. Choose **New workspace**, enter a name and choose **Create**, or select an existing workspace from the menu. Use **File → New Collection** to [create a collection](ASK-RILL.md#create-a-workspace-and-a-collection) inside it.
2. Before a large import, resolve any [save errors](WORKBENCH-TOOLS.md#automatic-saving) and [make a backup](#back-up-or-transfer-a-workspace).
3. Preview the import. Check the destination, request names, warnings and file placeholders. Applying the import saves the changes locally without sending requests.
4. Open one imported request. Check **Auth**, the active environment, attachments and [Preview](WORKBENCH-TOOLS.md#request-preview). Send only after you recognize the destination.

Switching workspaces stops local mock servers and closes the active chat. Each workspace has its own tabs, recovery checkpoints, history and cookie jar. App preferences and configured process environment providers can apply across workspaces.

If a previous version left pending drafts, review them when prompted. Rill keeps conflicting recovered edits as separate copies. Restore unreadable workspaces from a backup first.

## Back up or transfer a workspace

Choose the grid icon for **Workspace tools → Files and integrations**. Pick the operation based on what should happen to the current workspace.

| Goal | Action | What happens |
| --- | --- | --- |
| Keep a private recovery copy | **Create Backup → Workspace Only** or **Include Drafts** | Saves a `.rillbackup` file. It omits auth passwords, tokens and response history. Masked environment values and script text can remain. |
| Recover from a backup | **Restore Backup** | Replaces the current workspace and editors after confirmation. Rill keeps a local copy of the previous workspace. Restored drafts become saved requests. |
| Transfer a project | **Export Rill Workspace** | Writes JSON without response history, request credentials or masked variable values. Check ordinary fields and bodies before sharing. |
| Add a Rill JSON file | **Import Rill Workspace → Apply Import** | Adds the reviewed items to the open workspace with fresh IDs. Your existing requests and drafts stay in place. Incoming history stays out. |

To inspect a backup without replacing your work, create a separate workspace first. After importing a Rill workspace, configure secrets and client identities locally. Review native hooks before enabling them. Mock servers stay stopped until you start them.

## Variables and paths

An environment gives a set of values a name. Change the base URL once to point all requests using it at a different server. Start a [local health endpoint](WORKBENCH-TOOLS.md#set-up-a-mock-by-hand) and copy its base URL, including the port but leaving off `/health`.

1. Press **⇧⌘E** or open **Workspace tools → Request setup → Environments**. Choose **New environment** and name it `Local development`.
2. Choose **Add variable**. In **Key**, enter `base_url`. In **Value**, paste the copied address without a trailing slash. Leave the row enabled and choose **Done**.
3. In the Workbench toolbar, open the environment menu and select **Local development**. In the editor, select a set and choose **Review Switch** to see how it affects your requests. Choose **Switch Environment** to apply the change or **Cancel** to keep the current environment.
4. Open a blank GET request. Set its URL to `{{base_url}}/health`, check the resolved destination in **Preview** and choose **Send**. Expect **200**.

[![Environments editor showing Local development active with base_url and api_version, a second Staging environment and the Duplicate button.](images/environment-editor.png)](images/environment-editor.png)

*Use the address from your own server. The example shows port 8080 and an optional second variable, `api_version`. The **Active in Workbench** label confirms which set your requests use.*

To try another server, **Duplicate** the environment, rename it and update `base_url`. Switch sets in the toolbar and check the destination and credentials before sending. Select **No environment** to stop using environment variables.

### Share defaults and override values

- **Default** supplies shared values to new and unparented environments. **Inherits from** selects a parent. Remove an override to inherit its parent’s value again. An empty override still counts as a value.
- **All variables…** lets you compare values and rename or mask a key across environments. Adding a shared variable can create a local **Defaults** environment.
- **Local only** is on for new environments. Review what can travel before enabling [folder sync](#manual-folder-sync).
- Masking hides values on screen and in ordinary exports. Workspace files, checkpoints and backups can contain the original text. Use [Keychain secrets](#add-authentication) for credentials.

### Fill a path parameter

For `https://example.test/catalog/:item`, open **Parameters → Path parameters**. Set `item` to `lime tea`. The preview should show `/catalog/lime%20tea`. Slashes inside a value are encoded too.

Disable a row to leave the segment unchanged. Use `/\:item` for a literal colon. Duplicate enabled names, blank or dot-only navigation values and unmatched enabled rows fail validation. For a bare host, confirm the scheme in the URL editor. The default is HTTPS.

## Add authentication

Open **Auth → Manage auth** from a request. If you have no profiles, Rill shows a compact introduction. Choose **New profile** to open the full editor, or switch to **Secrets** to save a credential first.

[![The empty Profiles tab in Authentication and secrets with New profile and the Secrets tab.](images/authentication-empty.png)](images/authentication-empty.png)

For a reusable bearer token, use a Keychain secret and a profile.

1. Open **Workspace tools → Request setup → Authentication and Secrets → Secrets**. Choose **New secret** and enter a name such as `testToken`. Paste the token in **New value** and choose **Create secret**.
2. In **Profiles**, choose **New profile**, give it a name, choose **Bearer token** and enter `testToken` in **Secret name**. Choose **Done**.
3. In the request's **Auth** tab, turn off **Use collection authentication** if necessary and select your profile. Review the HTTPS destination before sending. Rill supplies the bearer header.

| Other sign-in methods | What to configure |
| --- | --- |
| **Basic** | Enter the username and use a password secret. |
| **API key** | Choose the key name and header or query location required by the API. |
| **OAuth 2.0** | Enable **Acquire tokens for this profile**. Enter the provider settings, then choose **Client credentials** or **Browser + PKCE** to acquire a token. Use a different secret name for the client secret and the access token. [CLI OAuth](CLI-OAUTH.md) supports automated client credentials. |

You can reference a named secret as `{{secret:testToken}}` in supported fields. The **Use environment variable** setting expects a variable name without braces. Avoid putting credentials in ordinary headers or URLs that you plan to share.

To share authentication within a collection, open the Library, choose **Settings → Rename and edit** beside the collection and select a profile. Choose **None** to clear inherited authentication while keeping request-specific overrides. Requests using collection authentication follow the destination collection when moved. Moving them to **Unfiled** disables inheritance. Duplicates can still reference the original profile.

## Test an internal HTTPS server

Rill checks the server's certificate and hostname with macOS trust by default. If verification fails, confirm the address and ask the server owner for the correct certificate authority (CA) certificate.

1. On the request, open **Auth → Manage TLS → New profile**. You can also open **TLS Profiles** from **Workspace tools → Request setup**. Name the profile.
2. Choose **Custom trust → Add DER/PEM certificate** and select the approved CA certificate. **Also trust system roots** adds macOS trust alongside your custom certificates. Hostname checks stay enabled.
3. If the server also requires a client certificate (mutual TLS), choose **Load from Keychain** and select the identity. **Import PKCS#12** adds a certificate and its private key to your default Keychain.
4. Choose **Done**. Open **Auth** on your request. Under **TLS profile**, select the profile you just created. Check the HTTPS destination and choose **Send**.

An HTTP **401** means the server replied. Check the authentication settings next. For Terminal, see [TLS diagnostics](CLI-TLS-DIAGNOSTICS.md).

When you assign an insecure TLS profile, read the warning before confirming. Rill remembers confirmation on this Mac for that workspace, request, profile and HTTPS origin. Changing the destination or opening an unconfirmed assignment can require a new decision. Switch back to **System trust** when testing is complete.

If a request without a TLS profile fails verification, **Send once without verification** can retry that HTTPS origin. Anyone impersonating the server could read headers, credentials and data. Cancel for unexpected destinations or sensitive requests. The one-time retry skips redirects and workspace cookies. The next send checks the certificate again.

## Commands and archive imports

Choose **File → Import Requests and Collections**. For a single command or a browser recording, [preview the request](#preview-a-command-or-har-recording). For a project, use the matching file option.

| Source | Menu option | What to review |
| --- | --- | --- |
| Postman | **Postman JSON / ZIP…** | Select v2 collections, environments and globals as needed. The Mac importer omits Postman scripts and tests. Recreate checks and hooks in Rill. |
| Insomnia | **Insomnia JSON / YAML / ZIP…** | Use v4 JSON or v5 YAML. Check path variables and authentication. |
| Bruno | **Bruno File / Folder / ZIP…** | Use `.bru` requests. OpenCollection YAML is unsupported. |
| HTTPie Desktop | **HTTPie Desktop JSON…** | [Select requests, drafts and environments](#httpie-desktop-100). |

For copied Postman, Insomnia or HTTPie Desktop data, use **Paste from Clipboard** and select the format.

1. For a Postman or Insomnia archive, select the documents to import. A bad selection blocks the entire batch. Deselect unsupported documents and preview again.
2. Choose **Current workspace** or, when available, **New workspace**. Check the name and which workspace details will change. Choose **Review**.
3. Check the destination, item counts, request names and import notes. Choose **Apply Import** to save the reviewed changes, or **Cancel** to leave the incoming data out.
4. Open one request and verify the environment, authentication and file references. Review any omitted proxy, certificate or protocol settings before sending.

[![Postman import preview for a new workspace. The summary lists 36 requests, the list previews the first 30, and the right pane explains what changes.](images/import-review.png)](images/import-review.png)

*Read the total above the list. This example imports 36 requests even though the preview lists only the first 30. Check **Before you import** for changes to authentication, scripts and variables.*

Postman binds `url.variable` to whole `:name` path segments. Insomnia also accepts `{name}`. Repeated segments share an editable row. Check disabled rows and missing values. See [project review](PROJECT-REVIEW.md) for conversion rules and offline checks.

<details>
<summary>Postman and Insomnia ZIP limits</summary>

Rill skips manifest files and reads archive members in memory. Limits are 4,096 entries, 4 MiB per file, 32 MiB total, 16 path components and 1,024 path bytes. Rill rejects unsafe paths, links, nested archives, encryption and ZIP64.

</details>

### Preview a command or HAR recording

1. Choose **Import request** on Home or **File → Import Requests and Collections → cURL / HTTPie / HAR…**.
2. In **cURL / HTTPie**, paste `curl https://example.test/health` for an offline example. For a browser recording, choose **HAR 1.2 JSON** and paste the log. Keep the original recording private.
3. Choose **Preview import**. For a HAR log, select a **Captured request**. Check the method, URL, authentication and warnings. **Review request data** can show private text.
4. Choose **Cancel** to finish the example without saving. To keep a real request, choose **Open as request** for an unfiled copy or **Apply import** to use the focused collection, falling back to the first collection or **Unfiled**. Neither action sends the request.

To simulate responses from a browser recording, use [Local Mocks](LOCAL-MOCKS.md#use-an-existing-example).

<details>
<summary>Command options and referenced files</summary>

Rill parses supported options without running a shell. It accepts repeated query pairs, typed or nested JSON, form fields and multipart data. Unsupported flags and shell expressions can block conversion. HTTPie `tag==first tag==second` keeps both query values. cURL `-G` moves form pairs into the query. Use `-X GET` to retain an explicit body.

Pasted paths never open automatically. Choose **Select replacement file** for text references such as `-H @file` or `text=@file`. Limit each to 1 MiB, up to 16 files and 8 MiB total. Changing the command clears selections. For binary and multipart placeholders, select files again in **Body**. Inline text becomes part of the saved request.

</details>

### Export to another client

Open **File → Export Requests and Collections** and choose a format. For [HTTPie Desktop](#export), use its selection window. For other formats, start with **Export Masked**.

| Export | Scope |
| --- | --- |
| **HAR Request…** | The current request with a placeholder response. Export sends no traffic. Masked HAR also redacts query values and nonessential headers. |
| **Postman Collection…** or **Postman Environment…** | Export the requests or the active environment separately. |
| **Insomnia Collection…** | The workspace’s requests and the selected environment. |
| **Bruno Bundle…** | A ZIP with requests and supported environments. Form and file bodies can block export. |

Inspect URLs, bodies, paths and ordinary fields before sharing. **Include Auth and Resolved Masked Values** can reveal credentials and private values. Foreign scripts stay out of these exports. File references carry metadata only. Configure secret references on the receiving Mac.

## HTTPie Desktop 1.0.0

### Import

1. Under **File → Import Requests and Collections**, choose **HTTPie Desktop JSON…** or **Paste from Clipboard → HTTPie Desktop JSON…**.
2. Filter and select requests, drafts, empty collections and environments. Omitting every request in a populated collection also omits its authentication. When workspace details are available, clear all content to import only metadata. Choose **Review**.
3. Select the current workspace or a new space and review the name, icon and color. Choose **Review**, check the request list and draft count, then choose **Apply Import**.
4. Open the saved requests from the sidebar. Selected drafts become requests. Imported credentials stay in memory until you apply the import, then move into local credential storage. Supply missing credentials, select an environment and reselect uploads before sending.

### Export

Choose **File → Export Requests and Collections → HTTPie Desktop JSON…**. **Show private items** includes local environments, unfiled requests and drafts in the picker. Edited requests export with current changes.

- **Automatic** chooses a request, environment, collection or workspace. **Collection** preserves grouping for one filed request. Choose **Workspace** to include the name and icon. In that mode, clear all content to export only metadata.
- **Embed environment values** substitutes ordinary and inherited values even if you omit the environment. This may disclose private data. Masked and credential-like values cannot be embedded.
- Review alternate bodies, URLs, filenames, usernames and plain fields. Choose **Save As…** or **Copy as JSON**. The system clipboard receives the full selection.

### Preserve additional Rill edits

**Include Rill editing data for round trips** adds a `rillEditing` object. It distinguishes saved unfiled requests from drafts and retains draft membership, a second form, alternate GraphQL operations, the selected operation, underlying body mode, media types, timeout, disabled variables and extra parent levels. Other tools may discard this object.

On import choose **Restore Rill editing data for unchanged items**. Rill skips annotations whose digest no longer matches. The digest cannot authenticate a file. Annotations omit auth values, masked variable values and upload paths. Alternate content can still contain private text.

| Data | Behavior and limits |
| --- | --- |
| Workspace and collections | Names, supported icons, colors and grouping travel in the corresponding wrappers. A merge into a populated workspace keeps its identity by default. You can replace the name, icon or color independently. A standalone request has no collection. |
| Environments | The default supplies inherited values to the other included environments. Include parents when exporting inherited values. Additional levels flatten. The standard export rejects disabled variables. Editing data can retain them outside the portable entry. A merge preserves an existing default. Local-only flags and supported colors travel with selected environments. |
| Authentication | Basic, bearer and API-key settings, a single variable reference and collection inheritance can travel. Passwords, tokens and Keychain values stay out. Sensitive variables become empty secret entries and common credential-like fields are blanked and disabled. OAuth, custom trust and client identities require separate configuration and can prevent export. |
| Body alternatives | Text, JSON, XML, YAML, GraphQL POST with variables, binary filename and a form can coexist. The file format has one form slot for URL-encoded or multipart content. If both are stored, the active form wins. Otherwise multipart takes precedence. A selected GraphQL operation is reduced to that operation and its referenced fragments. Keep a native backup for the complete source, schema, hooks, tests and timeout settings. |
| Uploads | Export carries filenames only. Reselect files locally. Custom native part formats and content types may be lost or rejected. For file-as-text fields explicitly insert local UTF-8 text up to 1 MiB, or choose entered text instead. Inserted text becomes ordinary saved request data. |

GET and HEAD requests retain the difference between **None**, an explicit empty **Raw text** body and a nonempty body. Some servers reject these payloads. Review URLs, request bodies, alternate bodies, ordinary fields, usernames and filenames for sensitive data before sharing. See [migration checks](PROJECT-REVIEW.md) and the [payload round-trip matrix](../Tests/RillCoreTests/Interchange/PayloadExchangeTests.swift).

For Terminal, use [project review](PROJECT-REVIEW.md) to preview a transfer. `--space-metadata name,icon,color` selects properties to merge. Drafts go into a separate editor checkpoint unless you explicitly use `--save-drafts` for both preview and Apply.

## Manual folder sync

Use **Workspace → Files and integrations → Workspace Integrations → Folder sync**. Choose a dedicated folder on both Macs. Your storage provider copies `Rill Sync.json` between them. Wait for replication to finish before editing from another Mac. A local lock cannot prevent simultaneous changes on different devices.

1. On the first Mac, resolve any save errors. Select collections and environments. Turn off **Local only** for each environment you intend to share. Include its parent to transfer inherited definitions.
2. Choose **Review status**, then **Review JSON**. Check the entire selection before choosing **Publish selection → Publish**. This replaces the previous file.
3. On the other Mac, choose **Review status** and review the incoming JSON. For the first import, choose **Import alongside local → Import**. Rill creates fresh copies. Check URLs and credentials before sending.
4. Review again before each transfer. **Apply folder changes** replaces previously linked items after a local backup. If both sides changed or replacement would discard private settings, import alongside local items and compare. The incoming copy becomes the linked selection.

**Show recovery copies** opens the backups taken before replacement. Use **Restore Backup** in a separate space. **Unlink** keeps both copies and removes the local connection.

Folder sync omits unfiled requests, drafts, Keychain values, profiles, scripts, schemas, local-only environments, marked values and history. Select attachments again. Embedded credentials and unsafe secret references can block publication. Ordinary values and bodies remain plain text. Explicit native backups can retain local data and masked values.
