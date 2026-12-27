# Features and supported limits

This describes the MVP's implemented scope. Automated tests and an implemented control do not establish complete standards conformance or fresh-machine/provider acceptance. The [capability checklist](CAPABILITIES.csv) retains individual acceptance criteria; use the [manual kit](../verification/README.md) to exercise workflows.

## Everyday API work

Open **Workspace tools** from the sidebar or **Workspace → Browse Tools…**. Use **Request setup** for environments, authentication, and TLS, and **Sessions and testing** for response history, Cookie Manager, the runner, local mocks, and API definitions.

| Area | Available | Boundaries |
|---|---|---|
| Workspace | Collections, request CRUD/copy/move/order within and between collections, search, tabs/pins/reopen, separate drafts, inherited environments, checkpoints and backups | Checkpoints can lose edits since the last successful write. Closed-tab history retains the last 20 tabs. Backups omit credentials. |
| Bulk request actions | Command-click individuals or Shift-click a range. Use the selection menu to duplicate, copy, move, or delete | Select all visible requests is under Collection actions. Moving retains request IDs, pinned tabs, and drafts. Deleting confirms the selected count and affected drafts. |
| Tab controls | Close one/all/left/right, one bulk Save All/Discard Changes/Cancel prompt | Explicit bulk actions include pinned tabs. Closing never deletes saved requests; Cancel keeps the whole target set open. |
| Editors | Native undo, find, wrap, zoom, JSON/template styling/completion and lossless JSON formatting | Completion is not a language server. File uploads require local reselection if identity/size/time changes. |
| HTTP | Standard and custom HTTP methods, repeated query fields, ordered header merging, raw/form/multipart/binary bodies | Explicit GET/HEAD payloads use a dedicated HTTP/1.1 connection. Header/body representability is validated before send. Redirects are same-origin only; timeout is 1–300 seconds. |
| Cookies | Automatic capture and replay for matching Workbench HTTP sends. Cookie Manager can filter, reveal, delete, or clear cookies | Private in-memory jar clears on quit. Collection/matrix runners offer run-local cookies, and file runs use `--cookies`. Each run/environment gets an isolated jar, separate from Workbench. Development-source ad-hoc requests can reuse an encrypted cookie session scoped to one origin. |
| Authentication | Basic, Bearer, header/query API key, reusable profiles, named Keychain secrets, client-credentials OAuth and browser PKCE | Providers may have additional requirements. CLI OAuth is client credentials; PKCE remains desktop/browser-assisted. |
| TLS | System trust, custom DER/PEM anchors, local Keychain identities and scoped PEM/PKCS#12 file-run identities | No silent insecure fallback. Explicit insecure profiles need per-send confirmation; saved-profile CLI execution also requires `--allow-insecure`; file runs have explicit `--insecure`. The [OAuth token endpoint](CLI-OAUTH.md) uses separate system trust or an explicit CA bundle. |
| Inspection | JSON, XML, offline HTML or source, text, binary and raster previews. Regex search, JSONPath, XPath, URL actions, headers, checks, prepared request, timeline, export, history and semantic comparison | Rendering never runs scripts or fetches resources. HTTP status and validation are distinct. Timings cover total duration and transport milestones. |

Default bounds include a 32 MiB workspace, 16 MiB HTTP response, 512 KiB preview, 32 MiB/50-entry session history and bounded durable snapshots. Preview and retention limits are distinct from transport acceptance; truncation must remain visible. Explicit raw exports can contain sensitive data.

### Working with requests and responses

- **New request** opens a chooser for a blank request, REST, JSON, bearer token or GraphQL. Choose a destination collection or **Unfiled** before creating the request. **⌘N** starts a blank request immediately.
- Right-click a collection or click its **…** button. **Rename and edit…** changes its name, icon, color and inherited authentication. Use **Move collection up** or **Move collection down**, or drag a collection onto another collection to take its position.
- Use **Preview** before sending or alongside the last result. It resolves the active environment, masks query and custom header values, and shows deferred credentials or uploads. Dynamic values can change. Open Cookies to check which rules apply to the URL.
- In **Checks**, enter an expected status, a body match or a timeout. Choose **Expand…** for a multiline body match. Changes go straight into the current draft. In a very short pane, **Edit response checks…** opens the same editor.
- In **Live Preview**, **Summary** shows as many headers as fit. **Expand…** shows the full list and longer values in a larger view with the same masking. **Complete request…** is a separate action that can read files and credentials after confirmation.
- Press **⌘L** to edit the URL, **⌥⌘V** to insert a variable or visit its definition and **⇧⌘[** or **⇧⌘]** to switch tabs. The tab strip shows the method and last available status. Section menus keep hidden tabs accessible in compact panes.
- **⌥⌘F** searches the displayed response text. Formatting colors only the visible JSON region and a small margin. **Create test** opens a separate draft with an expected status. Review its checks and press **⌘S** to keep it.

### HTTPie Desktop files

Choose **HTTPie Desktop JSON** from the import or export menu. Filter requests, collections and environments before converting credentials. Review the proposed import before Apply. Copy the export as JSON or save it as a request, collection, environment or workspace. The supported 1.0.0 subset includes path parameters, inherited auth, icons, environment flags, alternate bodies, file placeholders, forms and GraphQL POST queries with variables. See [desktop exchange and local workspaces](DESKTOP-EXCHANGE.md) and [migration evidence](PROJECT-REVIEW.md).

The export picker hides drafts, unfiled requests and local environments until you choose **Show private items**. Auth passwords stay out of the file. Credential-like fields are blanked and disabled. Masked and sensitive environment fields become empty secret entries. Review URLs, bodies, ordinary variables, filenames and user names before sharing. Native tests, session state, history, file contents and Keychain values do not travel with HTTPie files. Use **Create Backup** to retain native workspace settings.

### Response retention and headers

- In **Headers**, the copy button on each row copies its value. **Copy all** copies all names and values in display order, including repeated names. It leaves out the status line and body. A **Copied** message confirms a successful clipboard write. Response headers can contain secrets.
- Switch between open requests to restore each one's latest response from session history. Editing a request, changing its environment or authentication context, closing the tab, clearing history, or reaching the retention limit can remove this association. Saved snapshots remain separate.
- Select text to copy a range. The response menu copies the effective URL, masked prepared headers, response headers, or status and headers with retained bytes. Response data can include secrets. **Pretty JSON** indents a partial preview without inventing a missing suffix. **Export** writes retained bytes unchanged.
- Use **Search and filter** on the response body, headers, prepared request, timeline or checks. In Preview, choose **Body** to filter expanded request text. **Reveal values** may expose sensitive content. Filters and search work together. For example, filter JSON with `$.items[?(@.price < 10)].name`, then search the result. JSONPath accepts unique-key documents up to 8 MiB, including wildcards, recursive descent, slices and comparisons. XML and HTML XPath accept up to 2 MiB. Try `//a/@href` or `count(//item)`. Use the prefix `default:` for a default XML namespace declared on the root. External entities, DTDs and extension functions are unavailable.
- In an editable code or value field, use **Search, replace and filter** for one match or **Replace all**. With **Regex**, `$0` inserts the whole match and `$1` the first capture. Clear any filter before replacing. Review edits and choose **Apply changes** or **Cancel**. Search accepts up to 16 MiB and 50,000 matches, with a 750 ms matching budget.
- For complete HTML up to 2 MiB, **Render** switches from source to offline formatted text, lists and links. Images show alternative text. Scripts, form submission, stylesheets, frames and resource loading are disabled.
- ⌘-click or right-click a link to copy its URL or open it in a browser. Response links also offer **Create New Draft**, **Duplicate as Draft** and, for a saved collection request, **Duplicate in Collection**. Relative links resolve against the effective response URL. New drafts start without credentials. Duplicates keep the current headers, authentication, body and TLS settings. Check the destination before sending.
- Type in **Headers** to see matching standard and workspace names. Common headers offer suggested values. Rill never learns header value suggestions from earlier requests.
- **Follow same-origin redirects on Send** in response settings controls interactive requests. The terminal sender has its own redirect options.
- **Cookie Manager** explains whether a cookie matches the selected URL before redirects. Check the domain, path, and HTTPS requirement if a login works only with a manual header. An enabled `Cookie` header takes precedence over the session jar. The response's **Request** tab masks cookie values.

## Ad-hoc CLI requests

Development source includes [HTTPie-style terminal commands](CLI.md#httpie-style-terminal-commands) for raw console workflows. They use the macOS libcurl sender, with explicit opt-in to a separate [HTTPie runtime](TERMINAL-INTEGRATION.md) for plugins and session migration. Terminal requests can include GET and HEAD payloads and distinct repeated headers.

The 0.4.6 preview adds method inference, localhost shortcuts, offline preview, query and nested JSON fields, file-backed headers, stdout streaming, JSON/XML formatting, explicit CONNECT and SOCKS5 proxies, redirect limits, strong-ETag download resume, and encrypted HTTPS sessions for selected headers and authorization. Cross-origin redirects stay blocked. Saved environments, auth and TLS profiles require an explicit workspace. See the [CLI guide](CLI.md#ad-hoc-http-requests-development-source).

## Direct collection-file execution

Development builds include [live terminal results](CLI.md#terminal-run-experience), [one-request selection](CLI-SELECTION.md), explicit process secrets and server overrides.

Rill supports `rill run COLLECTION.json` for a conservative Postman v2 JSON subset. It prepares the whole selected collection/folder before traffic, uses transient credentials and the shared collection/workflow engines, and supports explicit globals/environment files, temporary overrides, retries, reports and cancellation. Default runs give every request an explicit HTTP 2xx check. The runner blocks unsupported transport representations and blocks foreign scripts by default. It supports Postman binary and multipart bodies with [explicit file bindings](CLI.md#bind-postman-file-attachments). An exact `--folder` path selects a nested subtree while retaining ancestor auth/script/transport checks; excluded folders are not checked. No personal workspace or Keychain import is required. Opt in to [bounded script translation](SCRIPT-SUBSET.md), including scoped string mutations, status tests, conditional skip/branching and string extraction. The [16-case Newman corpus](../scripts/script-conformance/README.md) covers a finite subset. Offline `preflight --script-inventory` reports redacted inherited source locations and construct-level diagnostics alongside lexical hints; see [script compatibility](COMPATIBILITY.md). Native `--format native` reads an explicit v1 workspace file with collection/environment selection, process-only secrets and shared assertions/extraction/finite hooks. It validates selected configuration before traffic, then expands workflow-dependent requests per step; unchecked responses require HTTP 2xx. Uploads, foreign scripts and saved client-identity lookups block; explicit scoped identity files can satisfy native TLS requirements. Both file formats support bounded custom CA, PEM/PKCS#12 identities, password files and explicit insecure mode, with exact HTTPS origin matching and no Keychain import or lookup. The file runner supports up to 16 origins per run with `--ssl-client-map` and encrypted PKCS#8 PEM keys with passphrase files. Both file formats accept bounded JSON/CSV iteration data with globals (Postman) < collection/environment < row < explicit override precedence, per-row isolation and shared execution/report budgets. See the [CLI guide](CLI.md).

## Runs, contracts and interchange

- **Workflow:** status/header/body/JSON assertions, transactional extraction, iterations/pacing/retries, same-collection branching/stop, environment matrix isolation and bounded load metrics. Recovered retries pass the final visit while earlier failed attempts remain visible.
- **Hooks:** opt-in `json-operations-v1` supports finite set/request/header/body/condition/assert/branch/log/crypto/clock/UUID operations. It is not JavaScript or a foreign SDK. Source is capped at 256 KiB, nesting at 16, operations at 1,024, logs at 32/16 KiB, with bounded values and cooperative execution checks. This is not an OS sandbox.
- **Reports:** redacted JSON, Markdown, JUnit and Allure results. Development source also exports self-contained offline HTML with request/state filters and timing bars. Allure needs an external viewer. Empty/cancelled/exhausted runs cannot pass.
- **Definitions:** Swagger 2/OpenAPI 3 JSON/YAML, local references, request/positive-contract generation and identity-preserving previewed refresh. External references are not fetched automatically.
- **Schema:** an explicit subset of type/required/properties/additionalProperties, enum/const, array items, numeric/string/array/object limits, nullable, allOf/anyOf/oneOf and local JSON Pointer references. Unsupported rules must not silently pass; full dialect conformance is not claimed.
- **Mocks/inspection:** saved loopback mock projects with route forms/JSON drafts, query/header/body predicates, scenarios, delay/disconnect faults, editor-independent listeners, bounded call journals and a shared desktop/CLI project format (development source; see [Local mocks](wiki/Local-Mocks.md)), passive header indicators and separately enabled bounded active probes. This is not full DAST or proof that an endpoint is secure.
- **Formats:** native Rill; cURL/HTTPie commands; HTTPie Desktop 1.0.0; Postman v2.0/v2.1 collections/environments; Insomnia v4 JSON/v5 YAML; HAR; Bruno `.bru` file/folder/ZIP. Support differs by representation. Scoped variables, uncommon auth/body variants, cookies, plugins, transport settings and scripts may warn or reject. Bruno OpenCollection YAML is not implemented. File references are not attached files. Postman unselected upload placeholders are retained with warnings; enabled uploads require local file selection before Send.
- **Client generation:** cURL/HTTPie plus Python requests/httpx, Node fetch/axios, Java HttpClient/OkHttp, Go, Rust and C#. These are frozen-request source programs, not installed SDKs or universal wire-equivalence guarantees. Some header/body/TLS combinations reject explicitly; review generated source before sharing or execution.

## Live and broker protocols

| Tool | Available subset | Not implied |
|---|---|---|
| GraphQL | [Query and variable formatting, schema checks and context completion](WORKBENCH-TOOLS.md#graphql), explicit or opt-in endpoint introspection, offline schema loading and graphql-transport-ws subscriptions with init/ack/ping/pong/complete | Full IDE/language server, legacy subscriptions-transport-ws, automatic resume/resubscribe |
| WebSocket / SSE | Native bounded sessions, text/binary/ping, fragmented frames, incremental named/id/data SSE events | Automatic reconnect/replay guarantees; SSE retry metadata does not start hidden traffic |
| gRPC | Selected proto/descriptor sources, well-known imports, reflection v1/v1alpha, all four call modes, metadata/deadlines, system TLS/plaintext | Full external protobuf conformance. Custom HTTP TLS profiles are not shared with this baseline. CLI sends one message and half-closes; desktop supports interactive streaming. |
| MQTT | 3.1.1/5 over TCP/TLS/WS, QoS0/1/2, acknowledgement/rejection and retained publishing | Persistent-session replay, crash-surviving exactly-once delivery, will configuration, topic aliases, shared subscriptions or enhanced auth |
| AMQP | 0-9-1, SASL/PLAIN, verified TLS, existing queue consume/ack and default-exchange confirmed publishing | Non-destructive queue browsing, arbitrary exchange/topology administration or all authentication families |
| Kafka | Native librdkafka-backed latest-only consumption without offset commit/store, acknowledged publish, plaintext/TLS and SASL/PLAIN | Group balancing, admin/schema registry, SCRAM/custom trust/client identity support or an atomic cluster snapshot. |
| CloudEvents | Structured JSON 1.0 envelopes, parsed data and supported transport content type | Binary bindings or an arbitrary extension catalog; MQTT3 cannot carry the structured metadata configuration |

Sessions/timelines have deadlines and bounded retention. Typical event payloads cap at 1 MiB and timelines at 1,000 events/8 MiB; library allocation/decompression can happen before Swift inspects a decoded message. Exact adapter bounds are enforced in code. Independently operated services still need acceptance evidence; synthetic broker fixtures are not production brokers.

## CLI and integrations

[CLI.md](CLI.md) covers the command matrix, terminal summaries/detail, JSON migration, exit codes, reports and explicit output rules. MQTT/AMQP/Kafka are desktop workbenches in this MVP.

Git init/status/export/commit operate only on an explicitly selected portable checkout; no remote commands run. Review entered fields/bodies/environment values before committing. Read-only sharing defaults to token-protected loopback; explicit LAN HTTP is plaintext. Native extension API v1 approves exact hashes of data-only request-template/mock-route services. It never loads arbitrary Java/native executable plugins.

## Release acceptance

The published preview and CI development builds use ad hoc signatures. [Release preparation](RELEASE.md) supports Developer ID signing and notarization. Verification still requires signed artifacts, Gatekeeper checks on fresh Macs and upgrades that preserve Keychain access. VoiceOver, keyboard navigation, contrast, reduced motion, independent services and full capability sign-off remain separate [roadmap](../ROADMAP.md) items.

### Collection import and navigation

Imports retain the distinction between omitted, empty and nonempty text bodies, including GET and HEAD. See the [exchange guide](DESKTOP-EXCHANGE.md) and [wire tests](../Tests/RillCoreTests/HTTP/PayloadReadTests.swift).

Sidebar collection headers can be collapsed and expanded. Their state is saved locally; search temporarily expands collections without overwriting the saved state. Selection and the open request editor remain independent of sidebar expansion.

### Grouping-only import containers (0.4.5 development)

Flattened imports omit parent containers that contain only subfolders; child collections retain their breadcrumb names and inherited authentication. Intentional empty leaf folders and parents with their own requests remain. Existing saved collections are not automatically deleted; the change applies to new imports.

Development-source [run investigation](RUN-INVESTIGATION.md) adds versioned JSON/NDJSON, structural source navigation, typed failure kinds, scoped deterministic templates, execution deadlines, reviewed config defaults, redacted CI annotations and baseline comparison. Payload/header capture is an explicit raw snapshot option; ordinary reports retain their allowlist. Missing data stays unknown.
