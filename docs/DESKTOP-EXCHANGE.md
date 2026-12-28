# Bring your API into the Mac app

New to APIs? [Send a local test request](WORKBENCH-TOOLS.md#send-a-first-request) first. If you already have a project, [set up a workspace](#keep-projects-separate) or go straight to the relevant guide.

| What you have | Where to go |
| --- | --- |
| Postman or Insomnia export, Bruno project, HAR recording or pasted command | [Commands and archive imports](#commands-and-archive-imports) |
| HTTPie Desktop export | [HTTPie Desktop 1.0.0](#httpie-desktop-100) |
| Native Rill workspace | **Workspace tools → Files and integrations → Import Rill Workspace** |
| A server URL and credentials | [Set up a server](#variables-and-paths), [sign in](#add-authentication) and [check certificates](#test-an-internal-https-server) |
| A teammate's requests | [Manual folder sync](#manual-folder-sync) or [account sync](ACCOUNT-SYNC.md) |

## Keep projects separate

A **workspace** holds your requests, collections and environments for a project. A **collection** groups saved requests within that workspace.

1. Finish any active sends. Click the workspace name in the sidebar. Choose **New workspace…**, enter a name and choose **Create**. For an existing project, choose its name from the menu instead.
2. Before a large import, resolve any save errors and choose **Workspace tools → Files and integrations → Create Backup**. Keep the backup private. It can include masked text. Credentials and response history stay out.
3. Preview the import. Check the destination, request names, warnings and file placeholders before applying. Importing sends no requests.
4. Select one imported request and review **Auth**, the active environment, attachments and **Preview**. Send only after you recognize the destination. Workbench [saves requests automatically](WORKBENCH-TOOLS.md#automatic-saving) once you apply the import.

In **1.1.0**, you can also [create a workspace and a collection from chat](ASK-RILL.md#create-a-workspace-and-a-collection). Switching workspaces stops your local mock servers and closes the active chat.

Each space has its own saved data, tabs, recovery checkpoints, history and cookie jar. If a previous version left pending drafts, review them when prompted. Rill keeps conflicting recovered edits as separate copies to protect current requests. Restore unreadable spaces from backup first. App preferences and configured process environment providers can apply across spaces.

## Variables and paths

Use an environment to change the server for a whole project. Start with a running [local mock](LOCAL-MOCKS.md).

1. Copy the mock's base URL. Under **Workspace tools → Request setup → Environments**, choose **New environment** and name it `Local`.
2. Add a variable named `base`. Paste the copied address as its value, without a trailing slash. Choose **Done**.
3. Select **Local** for the request. Set the URL to `{{base}}/health`. Check **Preview** and send. Expect **200** if you created the health route.
4. To test another server, duplicate the environment, rename it and replace `base`. Review the destination and credentials after switching. **No environment** stops variable substitution.

**Default** supplies shared values to new and unparented environments. **Inherits from** chooses a parent. Use **All variables…** to compare values and rename or mask a name across environments. Adding a shared variable can create a local **Defaults** environment. Delete an override to inherit again. An empty override still counts as a value.

Masking hides values on screen and in ordinary exports. Workspace files, checkpoints and backups can contain the original text. Use Keychain for credentials.

For `https://example.test/catalog/:item`, set `item` in path parameters. `lime tea` becomes `lime%20tea`. Slashes inside a value are encoded. Disabled rows leave the literal segment. Use `/\:item` for a literal colon. Duplicate enabled names, blank or dot-only navigation values and unmatched enabled rows fail validation. For a bare host, confirm the scheme in the URL editor. The default is HTTPS.

## Add authentication

For a reusable bearer token, use a Keychain secret and a profile.

1. Open **Workspace tools → Request setup → Authentication and Secrets → Secrets**. Choose **New secret** and enter a name such as `testToken`. Paste the token in **New value** and choose **Create secret**.
2. In **Profiles**, choose **New profile**, give it a name, choose **Bearer token** and enter `testToken` in **Secret name**. Choose **Done**.
3. In the request's **Auth** tab, turn off **Use collection authentication** if necessary and select your profile. Review the HTTPS destination before sending. Rill supplies the bearer header.

For **Basic**, add the username and use a password secret. For **API key**, choose the key name and header or query location required by your API. For OAuth, enable **Acquire tokens for this profile** and use **Client credentials** or **Browser + PKCE** with your provider's settings. [CLI OAuth](CLI-OAUTH.md) supports automated client credentials.

You can reference a named secret as `{{secret:testToken}}` in supported fields. The **Use environment variable** setting expects a variable name without braces. Avoid putting credentials in ordinary headers or URLs that you plan to share.

To share authentication within a collection, open its **… → Rename and edit…** settings and choose a profile. Requests using collection authentication follow the destination collection when moved. Moving them to **Unfiled** disables inheritance. Duplicates can still reference the original profile.

## Test an internal HTTPS server

Rill checks the server's certificate and hostname with macOS trust by default. If verification fails, confirm the address and ask the server owner for the correct certificate authority (CA) certificate.

1. Open **Workspace tools → Request setup → TLS Profiles → New profile**. Name the profile.
2. Choose **Custom trust → Add DER/PEM certificate…** and select the approved CA certificate. **Also trust system roots** adds macOS trust alongside your custom certificates. Hostname checks stay enabled.
3. If the server also requires a client certificate (mutual TLS), choose **Load from Keychain** and select the identity. **Import PKCS#12…** adds a certificate and its private key to your default Keychain.
4. Choose **Done**. Open **Auth** on your request. Under **TLS profile**, select the profile you just created. Check the HTTPS destination and choose **Send**.

An HTTP **401** means the server replied. Check the authentication settings next. For Terminal, see [TLS diagnostics](CLI-TLS-DIAGNOSTICS.md).

If a request without a TLS profile fails verification, **Send once without verification** can retry that HTTPS origin. Anyone impersonating the server could read headers, credentials and data. Cancel for unexpected destinations or sensitive requests. The one-time retry skips redirects and workspace cookies. The next send checks the certificate again.

## Commands and archive imports

Open **File → Import Requests and Collections**. Select the matching source.

| Source | What to do |
| --- | --- |
| cURL or HTTPie | Choose **cURL / HTTPie / HAR…**, paste a command such as `curl https://example.test/health`, then choose **Preview import**. Review the result before choosing **Open as request** to add it locally. This example is for preview only. |
| HAR browser recording | Use **cURL / HTTPie / HAR…** to import requests. To simulate recorded responses, use [Local Mocks](LOCAL-MOCKS.md#use-an-existing-example) instead. Keep the original recording private. |
| Postman | Choose **Postman JSON / ZIP…**. Review v2 collections, environments and globals separately. Select **Current workspace** or **New workspace**, choose **Review**, then check the destination, request list and import notes before choosing **Apply Import**. |
| Insomnia | Choose **Insomnia JSON / YAML / ZIP…** for v4 JSON or v5 YAML. |
| Bruno | Choose **Bruno File / Folder / ZIP…** for `.bru` requests. OpenCollection YAML is unsupported. |

**Pasted commands.** Rill parses supported options without running a shell. It accepts repeated query pairs, typed or nested JSON, form fields and multipart data. Unsupported flags and shell expressions can block conversion. HTTPie `tag==first tag==second` keeps both query values. cURL `-G` moves form pairs into the query. Use `-X GET` to retain an explicit body.

**Referenced files.** Pasted paths never open automatically. Choose local replacements for text references such as `-H @file` or `text=@file`. Limit each to 1 MiB, up to 16 files and 8 MiB total. Changing the command clears selections. For binary and multipart placeholders, select files again in **Body**. Inline text becomes part of the saved request.

**Postman and Insomnia archives.** Choose individual documents. A bad selection blocks the whole batch. Deselect unsupported documents and preview again. Rill skips manifest files and reads members in memory. Limits are 4,096 entries, 4 MiB per file, 32 MiB total, 16 path components and 1,024 path bytes. Unsafe paths, links, nested archives, encryption and ZIP64 are rejected.

Imported path variables remain editable. Postman binds `url.variable` to whole `:name` segments. Insomnia also accepts `{name}`. Repeated segments share a row. Review disabled rows and missing values. See [project review](PROJECT-REVIEW.md) for conversion rules and offline checks.

## HTTPie Desktop 1.0.0

### Import

1. Open **File → Import Requests and Collections → HTTPie Desktop JSON…** or **Paste from Clipboard**. Filter and select requests, empty collections and environments. Omitting every request in a populated collection also omits its authentication.
2. Choose the current workspace or a new space. Review the name, icon, color, saved requests and drafts. Clear all content to import only workspace metadata. Apply after review.
3. After **Apply**, selected drafts become requests in the workspace. Open them from the sidebar. Imported credentials stay in memory until Apply, then move into local credential storage. Supply missing credentials, select an environment and reselect uploads before sending.

### Export

Choose **File → Export Requests and Collections → HTTPie Desktop JSON…**. **Show private items** includes local environments, unfiled requests and drafts in the picker. Edited requests export with current changes.

- **Automatic** chooses a request, environment, collection or workspace. **Collection** preserves grouping for one filed request. **Workspace** includes its name and icon. Clear all content to export only metadata.
- **Embed environment values** substitutes ordinary and inherited values even if you omit the environment. This may disclose private data. Masked and credential-like values cannot be embedded.
- Review alternate bodies, URLs, filenames, usernames and plain fields. Choose **Save As** or **Copy as JSON**. The system clipboard receives the full selection.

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
2. Choose **Review status**, then **Review JSON**. Confirm **Publish selection** only after checking the entire selection. It replaces the previous file.
3. On the other Mac, choose **Review status** and review the incoming JSON. Import alongside existing items. Rill creates fresh copies. Check URLs and credentials before sending.
4. Review again before each transfer. If both sides changed or replacement would discard private settings, import alongside local items and compare. The incoming copy becomes the linked selection.

**Show recovery copies** opens the backups taken before replacement. Use **Restore Backup** in a separate space. **Unlink** keeps both copies and removes the local connection.

Folder sync omits unfiled requests, drafts, Keychain values, profiles, scripts, schemas, local-only environments, marked values and history. Select attachments again. Embedded credentials and unsafe secret references can block publication. Ordinary values and bodies remain plain text. Explicit native backups can retain local data and masked values.
