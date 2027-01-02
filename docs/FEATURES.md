# What you can do with Rill

[← Handbook](README.md) · [Mac app](#working-with-requests-and-responses) · [CLI](#ad-hoc-cli-requests) · [Collections](#direct-collection-file-execution) · [Protocols](#live-and-broker-protocols) · [Test coverage](#release-acceptance)

**Source version** · Rill 1.5.0 (build 23)

Rill lets you send requests, save working examples and check that an API still behaves as expected. The Mac app and CLI share a request engine. A separate [browser editor](WEB.md) runs on a private server. No account is required for local work.

After [installing Rill](../README.md#install-rill-on-mac), choose **Rill → Copy Rill version** to check your build. See [the changelog](../CHANGELOG.md) for differences between releases.

## New in 1.5.0

- Click a request in an open collection to start editing it. To rename it, double-click in the sidebar or use **Rename request** from its context menu.
- Press **⌘K** or click Search and type immediately. Arrow keys move through results. Escape returns to the same workspace.
- Keep your split position as you change tabs. Selection and menus respond with short transitions that respect Reduce Motion.
- When an OpenAPI parameter cannot be represented, review the warning before importing. Unsupported optional fields start disabled. Resolve required inputs before sending. Refresh keeps linked requests when a malformed declaration prevents the operation from loading.

## New in 1.4.1

- Select requests or collections without losing space at the bottom of the sidebar. Right-click any highlighted row for group actions or press **Escape** to clear the selection.
- Press **⌘K** to open Search Rill in a single rounded panel. Home uses more compact cards for **Test an API spec** and **Ask Rill**.
- See file, URL and saved definition options together in **Test an API spec**. In **Local Mocks**, the project menu opens above its button inside the window.
- Choose **Check for Updates** in the Rill menu to see progress, the installed build and recovery controls in one window.

## New in 1.4.0

- Start with [Test an API spec](guide/test-and-automate.md#check-an-api-definition) on Home. Open a file, paste text or look up a spec by URL. Check local examples before setting up one request or the full API.
- Search saved requests, specs, tools and Help with ⌘K. Open Cookie Manager from the sidebar. Use Command-click or Shift-click to select collections and right-click to review deletion.
- Choose [Automatic or Custom](LOCAL-MOCKS.md#make-a-working-example) in Local Mocks. Enter a fixed port next to the selector, then choose **Apply**.
- [Connect a coding agent](CLI-AGENTS.md#start-with-an-api-spec) to a spec, check examples offline and review several read-only requests together.

## New in 1.3.1

- Native collection, matrix and load tests fail on unexpected non-2xx responses. For a negative test, add a status check for the exact error you expect.
- The workbench can reuse a Secure cookie issued over HTTP on the same localhost port. Cookie Manager shows which cookies match the selected request.
- Clearing a collection profile switches off inherited authentication. Rill remembers confirmed insecure TLS assignments for the same request and HTTPS destination on this Mac.
- Large JSON responses labeled as plain text get syntax highlighting. Collection and request tabs share a height, menu actions fit their labels and update actions align in the footer.
- Open **Auth → Manage auth** to create a reusable profile. The compact window expands when you choose **New profile**. **Manage TLS** opens the separate certificate settings.
- [Review local files](CLI-AGENTS.md#review-local-files), confirm several edits to one mock together and identify pending reviews after an unsupported change.
- [Share a redacted recipe](RUN-INVESTIGATION.md#share-a-reproduction-recipe) and inspect the first changed request visit or the readers of a skipped capture.
- [Preview MCP setup](CLI-AGENTS.md#preview-local-setup), narrow input discovery, reload the same project and inspect the latest findings offline.

## New in 1.3.0

| Task | Where to start |
| --- | --- |
| Check an API from a coding agent | [Connect IBM Bob Shell or a local Codex project in ChatGPT desktop](guide/mcp.md) to the Mac CLI. Ask for an offline preview and review the destination before sending. |
| Try a change without editing the saved request | [Override an editable field for one run or use a local mock](CLI-AGENTS.md#mcp-use-cases) in a native workspace. |
| Check where a request will go | Compare the environment you’re editing with the active one. Choose **Review Switch** to see the impact before switching. |
| Find your way around the workbench | Run the [built-in example](guide/start-here.md#send-your-first-request) to see the JSON reply on **Body**. Click **?** for an offline guide or Option-click a supported label for an explanation. |

## New in 1.2.0

| Task | Where to start |
| --- | --- |
| Ask about a request or suggest an edit | Press **⇧⌘J** and open **AI settings** to [enable the English chat preview](ASK-RILL.md#enable-the-chat-preview). Check the selection and review each proposed change. |
| Try a provider | Choose [Apple Intelligence](ASK-RILL.md#use-apple-intelligence), [Google Gemini or OpenAI](ASK-RILL.md#connect-google-gemini-or-openai) or [IBM Bob](ASK-RILL.md#connect-ibm-bob). Rill selects the model for OpenAI and Gemini. [Test a live turn](ASK-RILL.md#test-a-live-provider-on-your-mac) and inspect [diagnostics](ASK-RILL.md#read-last-turn-diagnostics). |
| Investigate a failed run | [Inspect evidence for the recorded attempt](WORKBENCH-TOOLS.md#read-the-run-evidence) or [read recent results](ASK-RILL.md#repeat-a-test-and-read-the-results). |
| Test an assertion offline | [Compare a passing and a failing example](WORKBENCH-TOOLS.md#verify-a-check-before-applying-it). |
| Spot a change of destination or authentication | Check **Local impact** when [moving requests](WORKBENCH-TOOLS.md#rename-and-organize-requests) or editing an environment. In the CLI, [compare two saved workspaces offline](CLI-REFERENCE.md#compare-two-workspaces-offline). |
| Review a request without a model | Choose **Test with AI** on a [saved request](ASK-RILL.md#try-one-request), [review a collection](ASK-RILL.md#run-a-saved-collection) or [select an operation from an attached file](ASK-RILL.md#use-your-own-api). |
| Get instructions offline | Open [Help](ASK-RILL.md#find-instructions-offline) or type a question with inference off and choose **Search Help**. |

Chat is off each time Rill starts. For external providers, [choose what to share](ASK-RILL.md#choose-what-to-share) with **Keep local**, **Share once** or **Share for this chat**. **Stop sharing** restores prompts. Including recent chat text is optional. Review each workspace change or API run separately. Models can still lose track of follow-ups. [Report a missed follow-up](../SUPPORT.md#if-ask-rill-loses-the-thread) to help improve chat.

## Everyday API work

| I want to… | Start here |
| --- | --- |
| Try Rill without a real API | [Create a local server and send a GET](WORKBENCH-TOOLS.md#set-up-a-mock-by-hand) |
| Group requests and run them together | [Mac collection runner](WORKBENCH-TOOLS.md#run-a-saved-collection) |
| Use different servers or sign in | [Environments](DESKTOP-EXCHANGE.md#variables-and-paths), [authentication](DESKTOP-EXCHANGE.md#add-authentication) and [certificate setup](DESKTOP-EXCHANGE.md#test-an-internal-https-server) |
| Import another tool's requests | [Desktop exchange](DESKTOP-EXCHANGE.md) and [migration checks](PROJECT-REVIEW.md) |
| Run a command or automate a test | [CLI quick start](CLI.md), [single requests](CLI-REQUESTS.md) and [collection files](CLI-COLLECTIONS.md) |
| Understand a request or review a run | [Ask Rill local tools](ASK-RILL.md) |
| Draft a request in plain language | [Optional local model setup](WORKBENCH-TOOLS.md#draft-from-a-description) |
| Share saved work | [Manual folder sync](DESKTOP-EXCHANGE.md#manual-folder-sync) or [private account sync](ACCOUNT-SYNC.md) |

## Working with requests and responses

Open **Workspace tools** in the sidebar or **Workspace → Browse Tools…**. Use **Request setup** for servers and sign-in. **Sessions and testing** contains history, cookies, local mocks, collection runs and API definitions.

- **New request** offers blank, REST, JSON, bearer token and GraphQL templates. ⌘N starts a blank request. Workbench [saves new requests and edits automatically](WORKBENCH-TOOLS.md#automatic-saving) in the local workspace. **Preview** checks the prepared request locally. **Complete request** can read uploads and credentials after confirmation.
- **Send** supports standard and custom methods, repeated query fields, headers and raw, form, multipart or binary bodies. Explicit GET and HEAD bodies use HTTP/1.1. Some servers reject these. Redirects stay on the same origin. The timeout range is 1–300 seconds.
- **Checks** lets you set an expected status, body match or time limit. An HTTP response can arrive even when a check fails. **Create test** adds a request using the received status as the expectation. Review it before running it.
- **Cookie Manager** shows which cookies match the selected address, path and HTTPS requirement. An explicit `Cookie` header takes precedence. App cookies clear on quit. Runner sessions, CLI sessions and different environments use separate cookie stores.
- **Authentication and Secrets** supports Basic, bearer tokens, header or query API keys, reusable profiles, named Keychain secrets, OAuth client credentials and browser-assisted PKCE.
- **TLS Profiles** supports system trust, private DER or PEM certificates and Keychain client identities. Rill requires explicit permission to skip checks. Keep verification enabled for private data.

### Response retention and headers

Use **Headers** to copy a single value or **Copy all** for names and values in display order, including repeated headers. This omits the status line and body. Headers and replies can contain secrets.

To [compare two JSON replies](WORKBENCH-TOOLS.md#compare-two-json-responses), open **Response History**, select a response and choose **Compare JSON with**.

Switching tabs can restore the last reply from session history. Editing a request, changing its environment or authentication, closing a tab, clearing history or reaching the limit can remove that link. Saved snapshots remain separate.

| Default limit | What it means |
| --- | --- |
| 32 MiB workspace | Keep a private backup before large imports. |
| 16 MiB HTTP response | A large reply can hit a transport limit. |
| 512 KiB preview | A preview can be shorter than the retained response. **Export** writes the retained bytes unchanged. |
| 50 entries or 32 MiB of session history | Older replies can disappear. Export important results before clearing history. |
| 20 recently closed tabs | Use ⇧⌘T to reopen a tab. Closing a tab keeps its request in the workspace. |

**Pretty JSON** can indent a partial preview. It cannot recover missing data. Use [search, JSONPath, XPath and offline HTML rendering](WORKBENCH-TOOLS.md#inspect-and-transform-messages) on retained content. For HTML, the globe opens a destination review. **Open live page** makes a new network request.

### Collection import and navigation

Use **File → Import Requests and Collections**. Preview the proposed changes before applying them. [Desktop exchange](DESKTOP-EXCHANGE.md) covers cURL, HTTPie commands and Desktop 1.0.0, Postman v2, Insomnia v4 JSON or v5 YAML, HAR and Bruno `.bru` files, folders and ZIPs. Support varies by format. Unusual authentication, bodies, scripts and transport settings may warn or block. Reselect local files. Bruno OpenCollection YAML is unsupported.

Flattened imports preserve breadcrumb names and inherited authentication. Folders containing only subfolders become part of the name. Empty leaf folders and parents with their own requests remain collections. A missing body, an explicitly empty body and a nonempty body remain distinct.

Click the arrow beside a collection to collapse it. Search temporarily expands matches. Command-click or Shift-click to select multiple requests. Moves keep edits and pinned tabs. Closing a tab keeps the latest request in the workspace.

## Ad-hoc CLI requests

Use [`rill request`](CLI-REQUESTS.md) for one API call. It blocks cross-origin redirects. Saved profiles require an explicit workspace.

Use [`rill http` or `rill https`](CLI-REQUESTS.md#building-requests) for HTTPie-style syntax, typed fields, streaming, formatting and resumable downloads. Redirects stop by default. With `--follow`, an eligible cross-origin GET or HEAD starts with fresh headers and no credentials. Optional [HTTPie runtime integration](TERMINAL-INTEGRATION.md) covers plugins and session migration.

## Direct collection-file execution

[Run a JSON collection](CLI-COLLECTIONS.md) without opening the app. Start with `rill run collection.json --dry-run --show-origins` to review a Postman collection without sending it. [Select a single request](CLI-SELECTION.md), folder or collection. Review server overrides, file attachments and process secrets before live execution.

| File type | Behavior |
| --- | --- |
| Postman v2 JSON | The selected scope is prepared before traffic. Default checks expect 2xx. Binary and multipart bodies require explicit bindings. Scripts are blocked by default. See the [supported translation subset](SCRIPT-SUBSET.md). |
| Rill v1 workspace with `--format native` | The runner validates configuration first, then expands workflow-dependent values each step. Unchecked responses require 2xx. Uploads, foreign scripts and saved client-identity lookups can block execution. |

Both support JSON or CSV data rows, process-only secrets, scoped private CAs and PEM or PKCS#12 client identities. File identities require exact HTTPS origins. See [TLS diagnostics](CLI-TLS-DIAGNOSTICS.md) and [OAuth acquisition and renewal](CLI-OAUTH.md) for separate API and token endpoint trust.

## Runs, contracts and interchange

- **Workflows** support status, header, body and JSON checks, extraction, iterations, pacing, retries and same-collection branches. A successful retry can pass while earlier failures remain visible. Environment matrices isolate values. Load tests provide bounded metrics.
- **Reports** include redacted JSON, Markdown, JUnit, Allure and offline HTML. Allure needs a viewer. Empty, canceled or exhausted runs cannot pass. [Run investigation](RUN-INVESTIGATION.md) covers comparisons, CI annotations and explicit raw snapshots.
- **Native hooks** use finite `json-operations-v1` operations for request edits, checks, branching, logging and values. Limits include 256 KiB of source, 16 nesting levels and 1,024 operations. Imported JavaScript stays disabled. See [script compatibility](COMPATIBILITY.md).
- **API definitions** accept Swagger 2 and OpenAPI 3 JSON or YAML, local references, generated requests and previewed refresh. Rill does not automatically fetch external references. Schema checks cover selected types, required fields, properties, arrays, ranges, combinations and local references. Full dialect conformance remains unverified.
- **Local Mocks** simulates responses, delays, failures and scenarios on this Mac. [Reuse mock projects](LOCAL-MOCKS.md) between the app and CLI. Review examples before sharing them. Header indicators and opt-in active probes cannot establish that a service is secure.
- **Client examples** include cURL, HTTPie, Python, Node, Java, Go, Rust and C#. Review generated source and unsupported TLS or body combinations before using it.

## Live and broker protocols

Open **Workspace tools → Protocols**. Select a request first for **Live Protocols**. Use a test service you control. Publishing or acknowledging a message can change server state.

| Tool | Available subset | Not implied |
|---|---|---|
| GraphQL | [Query and variable formatting, schema checks and context completion](WORKBENCH-TOOLS.md#graphql), explicit or opt-in endpoint introspection, offline schema loading and graphql-transport-ws subscriptions with init/ack/ping/pong/complete | Full IDE/language server, legacy subscriptions-transport-ws, automatic resume/resubscribe |
| WebSocket / SSE | Native bounded sessions, text/binary/ping, fragmented frames, incremental named/id/data SSE events | Automatic reconnect/replay guarantees. SSE retry metadata does not start hidden traffic |
| gRPC | Selected proto/descriptor sources, well-known imports, reflection v1/v1alpha, all four call modes, metadata/deadlines, system TLS/plaintext | Full external protobuf conformance. Custom HTTP TLS profiles are not shared with this baseline. CLI sends one message and half-closes. The desktop app supports interactive streaming. |
| MQTT | 3.1.1/5 over TCP/TLS/WS, QoS0/1/2, acknowledgement/rejection and retained publishing | Persistent-session replay, crash-surviving exactly-once delivery, will configuration, topic aliases, shared subscriptions or enhanced auth |
| AMQP | 0-9-1, SASL/PLAIN, verified TLS, existing queue consume/ack and default-exchange confirmed publishing | Non-destructive queue browsing, arbitrary exchange/topology administration or all authentication families |
| Kafka | Native librdkafka-backed latest-only consumption without offset commit/store, acknowledged publish, plaintext/TLS and SASL/PLAIN | Group balancing, admin/schema registry, SCRAM/custom trust/client identity support or an atomic cluster snapshot. |
| CloudEvents | Structured JSON 1.0 envelopes, parsed data and supported transport content type | Binary bindings or an arbitrary extension catalog. MQTT3 cannot carry the structured metadata configuration |

Typical limits are 1 MiB per event and 1,000 events or 8 MiB per timeline. Libraries can allocate or decompress data before Rill checks the decoded size. MQTT, AMQP and Kafka tools are available in the Mac app.

## CLI and integrations

See the [command reference](CLI-REFERENCE.md) for available operations, reports and exit codes. In **Workspace Integrations**, Git actions use an explicitly selected checkout and make no remote calls. Review fields and bodies before committing. Read-only sharing defaults to token-protected loopback. LAN HTTP is plaintext. Extensions require approved hashes and provide data-only templates or mock routes.

## Release acceptance

Use [release downloads](https://github.com/alby-raju/Rill/releases/latest) for a signed Mac disk image with the CLI included. See [updates and recovery](WORKBENCH-TOOLS.md#updates-and-recovery) before switching versions.

The [capability checklist](CAPABILITIES.csv), [test guide](TESTING.md) and [verification kit](../verification/README.md) distinguish automated coverage from manual and independent service checks. Use the [roadmap](../ROADMAP.md) for planned work.
