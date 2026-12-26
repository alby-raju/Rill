# Local workspaces and desktop exchange

## Keep projects separate

Use the workspace menu in the sidebar to create, rename or switch spaces. The default workspace keeps its original location. Each additional space has its own workspace file, editor checkpoint, tabs, request history and cookie jar. Rill saves changes and checkpoints drafts before switching. Finish an active send before switching. Workspace names and the last choice are local preferences. Application settings and explicitly configured process environment providers still apply across spaces.

The collection menu lets you choose an icon, duplicate a saved collection and its saved requests, or choose an authentication profile. Requests can inherit the collection profile, opt out or use a different profile or credentials. Moving an inheriting request changes which collection supplies its auth. A duplicate can still reference the same auth profile. Check the destination before sending.

## Variables and paths

**All variables** in the environment editor compares variable definitions across environments. Enter a value to create an override. Remove it to fall back to the parent. An empty value is an override. **Default** makes new and unparented environments inherit that environment. An explicit parent can provide another level of fallback. Choose no environment on the request to send without environment variables. Duplicating an environment creates an independent set of rows.

Use the eye control to hide a value in the editor and table. This also redacts masked values in the default command and client previews and ordinary exports. Masking is a display aid. The local workspace, recovery files and backups can contain the plain value. Use a named secret for a credential. A request can transmit a resolved value and a response can echo it.

For a URL such as `https://example.test/catalog/:item`, edit `item` under path parameters. A name can use ASCII letters, digits, underscores or dashes. Renaming the row updates matching segments. An enabled row with `lime tea` becomes `lime%20tea` and embedded slashes are encoded. Disabled rows leave the literal segment. Use `/\:item` for a literal colon. Query values are independent. Empty or dot-only navigation values, duplicate enabled rows and enabled rows without a matching segment fail validation.

## HTTPie Desktop 1.0.0

1. Under **File → Import Requests and Collections**, choose **HTTPie Desktop JSON** for a file or use **Paste from Clipboard**. Filter the proposed items and select the requests, empty collections and environments you want. Removing all requests from a nonempty collection also removes its auth from this import.
2. Review the conversion before Apply. No request runs during import. Workspace drafts become unfiled saved requests with new identities. Incoming credentials are staged separately until Apply. Rill stores imported auth values and nonempty secret variables in the corresponding local credential store. Set missing credentials locally. Select the intended environment before sending.
3. Under **File → Export Requests and Collections**, choose **HTTPie Desktop JSON**. **Show private items** reveals local environments, unfiled requests and unsaved drafts. A draft takes precedence over its saved request. Use **Automatic** for a standalone request or environment, a single collection or a mixed workspace. Choose **Collection** to retain grouping for one filed request, or **Workspace** to include the workspace name and icon. Choose **Save As** or **Copy as JSON**.

**Embed environment values** substitutes ordinary values from the active environment into request text. This can reveal private data, including inherited values, even if you leave the environment itself out of the selection. Masked and credential-like variables are unavailable for embedding. A missing variable can block export. Copying puts the entire selection on the system clipboard.

| Data | Behavior and limits |
| --- | --- |
| Workspace and collections | Names, supported icons, colors and grouping travel in the corresponding wrappers. A merge keeps an existing nonempty workspace's identity. A standalone request has no collection. |
| Environments | The default supplies inherited values to the other included environments. Include parents when exporting inherited values. Additional levels flatten. Rill rejects disabled variables. A merge preserves an existing default. Local-only flags and supported colors travel with selected environments. |
| Authentication | Basic, bearer and API-key settings, a single variable reference and collection inheritance can travel. Passwords, tokens and Keychain values stay out. Sensitive variables become empty secret entries and common credential-like fields are blanked and disabled. OAuth, custom trust and client identities require separate configuration and can prevent export. |
| Body alternatives | Text, JSON, XML, YAML, GraphQL POST with variables, binary filename and a form can coexist. The file format has one form slot for URL-encoded or multipart content. If both are stored, the active form wins, otherwise multipart takes precedence. A selected GraphQL operation is reduced to that operation and its referenced fragments. Keep a native backup for the complete source, schema, hooks, tests and timeout settings. |
| Uploads | Export carries filenames only. Reselect files locally. Custom native part formats and content types may be lost or rejected. For file-as-text fields explicitly insert local UTF-8 text up to 1 MiB, or choose entered text instead. Inserted text becomes ordinary saved request data. |

Review URLs, request bodies, alternate bodies, ordinary fields, usernames and filenames for sensitive data before sharing. See [migration checks](PROJECT-REVIEW.md) for tested examples.

## Commands and archive imports

Paste a cURL command in the URL field to open the command importer, or use **cURL / HTTPie / HAR** in the import menu. Inspect the command and review its request before applying. The parser decodes supported ANSI-C dollar-quoted escapes as UTF-8 without invoking a shell. Shell expressions and unsupported options can fail conversion.

For Postman or Insomnia exports, select the corresponding JSON or ZIP menu item. Insomnia also accepts YAML. ZIP selection supports Postman v2 collections, environments and globals, and Insomnia v4 JSON or v5 YAML. Choose individual documents. A conversion error in a selected document blocks the batch. Unselect unsupported documents and review again. Archive members are checked in memory. Metadata files such as `archive.json` and `manifest.json` are skipped. Limits are 4,096 entries, 4 MiB per file, 32 MiB total, 16 path components and 1,024 path bytes. Unsafe paths, nested archives, links, encryption and ZIP64 are rejected.

## Manual folder sync

Open **Workspace → Files and integrations → Workspace Integrations → Folder sync**. Choose a dedicated folder on this Mac or in storage you already synchronize. Rill uses a single `Rill Sync.json` file and a local file lock. It has no provider login or background transfer. A separate provider controls replication, access and retention. Wait for it to finish and avoid simultaneous edits on different devices. A local lock cannot prevent a provider from replacing a file after a check.

1. Save drafts. On the first Mac select saved collections and environments. An environment becomes eligible only when **Local only** is explicitly off. Select the parent too to share its values. Choose **Review status**, inspect **Review JSON**, then confirm **Publish selection**. Publishing replaces the previous file's full selection.
2. On a second Mac select the same folder. **Review status** shows incoming counts and request names. Review the JSON before importing alongside existing items. Imported items have fresh identities. Nothing runs on receipt. Inspect URLs, variable references and auth before sending.
3. On either Mac, **Review status** compares local and folder content with the last manual transfer. Local changes allow publishing. Folder changes can replace the linked items after review. If both changed or replacing would discard private settings, import alongside local items. The imported copy becomes the new linked selection. Compare the copies and choose which items to publish next.
4. **Show recovery copies** opens the local backup directory. Before an import Rill saves the previous local workspace. Before replacing a published file it saves the previous folder selection. To inspect a backup safely, create a separate local workspace and use **Restore Backup** there. Backups omit credential values and response history. **Unlink** removes the local association while keeping both copies. A missing linked file requires recovery or deliberate relinking.

Sync omits unfiled requests, drafts, Keychain values, profiles, scripts, schemas, local-only environments, marked values and history. Active binary or multipart bodies, unresolved file-as-text fields, embedded URL credentials and unsafe secret references can prevent publication. Ordinary values and request bodies remain plain text. A local-only flag governs folder sync and private-item selection. Explicit native exports and backups can still contain local data. Backups preserve ordinary masked values for recovery. Protect the destination accordingly.
