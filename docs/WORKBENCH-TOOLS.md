# Workbench editing and optional services

## GraphQL

In the request’s GraphQL tab, turn on **Use GraphQL JSON POST**. Supply an operation name when the document contains multiple operations. Edit the query and JSON variables independently. **Format query** lays out selection sets while retaining string contents and comments. **Format JSON** formats the variables. Disabling GraphQL retains the query for later editing.

- Use **Load schema JSON offline** for an introspection result containing `data.__schema.types` or `__schema.types`. The editor accepts an 8 MiB snapshot. Old name-only snapshots can be browsed, but cannot supply missing return or input types.
- **Introspect endpoint** makes an explicit request using the selected connection settings. Opting into endpoint-change introspection also sends those settings to edited endpoints while the editor is visible. Imports disable it. The editor stops using a snapshot when the endpoint changes.
- Type in a selection, argument, input object, enum or variable position for suggestions. Press Control-Space to request completion. The manual schema-name search remains available. Context completion examines at most 128 KiB before the cursor.
- Local checks report syntax, roots, nested fields, input types, required arguments, variable values, fragment references and selection errors. These checks are advisory. The server determines custom scalar coercion, custom directive behavior, field merging and execution. Queries are bounded to 1 MiB, 32,768 tokens and 64 levels per selection or value. Formatting requires parseable GraphQL. Unresolved templates can prevent checking or formatting.

## Request preview

Open **Preview** and select Summary, Raw HTTP, Body, cURL, HTTPie or a client language. Edits refresh the selected representation after a short delay. Use **Copy** for the current text or the search button to inspect its contents. Control-click or Command-click links to open, copy or create a draft. Relative links use the prepared preview URL. Select Body for filters that expect a complete JSON or XML document.

Raw HTTP illustrates HTTP/1.1 before the transport adds cookies or negotiates the actual protocol. The preview runs native preparation locally. It never sends traffic, reads Keychain or opens an upload. Files are represented by placeholders. Generated multipart boundaries, dynamic values and actual transfer headers can differ. Client examples omit TLS profiles. Inline previews are limited to 1 MiB of body data and 2 MiB of rendered text.

By default, query values, custom headers and the body are masked. Hostnames and literal paths remain visible. **Reveal values** can expose sensitive request data. Named secrets, masked environment variables and credential headers stay masked. Review every snippet before copying it. The separate **Generate Command** workflow can explicitly read selected files and credentials.

## Variables

Choose the braces button beside the URL or press Option-Command-V. Use the arrow to go to a definition. The pencil opens actions for the selected name.

- **Apply rename** updates matching definitions across environments, saved requests, unsaved drafts, nested references, request profiles, extraction destinations and native hook operations. Review the counts first. A name collision or stale workspace prevents application. History, foreign scripts and schema snapshots stay unchanged.
- Choose a numbered location to **Inline value** in the active draft. This places the resolved value in ordinary text. Values that depend on a masked variable or a named secret cannot be inlined. Use **Escape reference** to retain a literal expression. Existing escaped occurrences are excluded from these operations.
- With `key` set to `value`, `{{key}}` expands to `value`, `\{{key}}` sends `{{key}}`, and `\\{{key}}` sends `\value`. Each pair of backslashes before a token contributes one literal backslash. An odd remaining backslash prevents lookup. Inside JSON-encoded native hook source, escape backslashes for JSON too.

## Draft from a description

**File → Draft from Description** is optional and requires a separately configured local provider. No model or hosted account comes with Rill. Enter an HTTP or HTTPS loopback address with an explicit port and path, for example `http://127.0.0.1:8080/suggest`. Only `127.0.0.1` and `[::1]` are accepted. Credentials, query strings, fragments and redirects are refused. **Remember endpoint** saves the validated address on this Mac. **Forget** removes it.

**Generate** sends one JSON POST containing only your prompt. The app does not attach a workspace, cookies or credentials. A local provider may log or forward your prompt according to its configuration. Review that provider before use and omit secrets.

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

Only `method` and `url` are required. For a text payload use string fields `body` and `contentType`. Templates, file attachments, credential headers, profiles and hooks are rejected. Prompts are limited to 16 KiB and replies to 256 KiB. **Regenerate** requests a replacement and preserves the current suggestion on failure. Edit the JSON and inspect the destination before choosing **Save as Draft**. This checkpoints a standalone draft without inherited authentication. Sending requires a separate action.

## Updates and recovery

**Rill → Check for Updates** reads the project's public [GitHub releases](https://github.com/alby-raju/Rill/releases). It compares numeric version components and development sequence numbers for the most recent 30 entries. It ignores drafts, invalid version tags and links supplied by release descriptions. The app displays the installed version and build. Automatic daily checks are off by default.

Development builds cannot install upgrades automatically. Use the [release verification guide](RELEASE.md) for a manual install. Keep your previous app and make a workspace backup before switching versions. App recovery does not restore data or credentials.

On an eligible Developer ID build, installation is a **second opt-in**. It requires a user-owned, writable `Rill.app` directly in `/Applications` or `~/Applications`. The updater never requests administrator privileges. Automatic installation considers only a newer stable version with an immutable GitHub release and an architecture-matched, SHA-256-described signed disk image. The updater verifies the digest, publisher, code signatures, notarization, Gatekeeper assessment, app identity, architecture and version. Publisher verification can contact Apple. A failed verification stops installation. Pending installations can be canceled before quitting.

The switch occurs only at a clean quit after workspace and draft saves succeed. The app exchanges directories atomically, retains the previous copy in the displayed hidden recovery folder and reverses the exchange if post-install verification fails. After a successful switch, **Restore previous app** verifies the retained copy and schedules the reverse exchange for the next clean quit. If the new app cannot start, use Finder’s **Go to Folder** with the recovery folder path recorded before quitting, then restore the retained app manually. Never delete the only working copy.

Development verification covers synthetic release metadata, checksums, loopback provider behavior and disposable directory exchanges, including failed verification and rollback. A publisher-signed, notarized end-to-end upgrade still needs release acceptance.
