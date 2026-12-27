# Rill manual verification kit

Use this kit to try Rill 1.0.0 on a Mac with Apple silicon running macOS 15 or later. The sample data, credentials and services are synthetic. You need Python 3 (`python3 --version`). The basic server and self-check need no extra packages, Docker or system trust changes.

For **CLI only**, start the server in step 1 and jump to [CLI examples](#cli-examples). For **manual app tests**, use a disposable workspace. Applying an import changes the selected workspace. Creating a named credential or importing a test identity can change your Keychain.

## Start here

1. Unzip `Rill-Verification-Kit.zip` in Downloads. Open Terminal and run the following commands.

   ```sh
   cd ~/Downloads/Rill-Verification-Kit
   mkdir -p results
   python3 server.py
   ```

   In a repository checkout, replace the first line with `cd verification`. Leave this Terminal window open. Startup must print **Rill verification kit ready**. If any port is occupied, startup fails and releases its other ports. All listeners bind to 127.0.0.1. Ctrl+C stops them.

2. Open Rill. Choose **Workspace tools → Files and integrations → Import Rill Workspace** and select `materials/rill-workspace.json`. **Do not select Import HTTPie Desktop JSON, Postman, or command import for this native file.** Review the preview and apply. It contains 19 requests in four clearly named `Kit — …` collections. Existing requests should remain intact. Choose the imported **Verification local** environment so `{{base_url}}` resolves.
3. Run **Kit — Smoke**: every request should pass. Run **Kit — Workflow** in saved order: session creation returns 201; extraction makes the next authenticated profile request pass. Sending the second request alone has no run-local token and should fail before sending.
4. Reset retry state by sending **POST http://127.0.0.1:18990/reset** with body `{}`. Run **Kit — Retry** with **one retry**: attempt 1 returns 503, attempt 2 returns 200; the final run passes with one recovered retry.
5. **Kit — Expected failures is supposed to fail.** It contains a wrong expected status, short timeout, missing authentication and oversized response. Test separately before trying continue-on-failure. A passing **check result** for these unchanged cases is a problem. HTTP 200 can still be correct for the intentional assertion failure: it expects 201, so its response check must fail. Use the failed-check status and **Review checks** to inspect this independently of the HTTP badge.
6. Copy `CHECKLIST.csv` to `results/` and record pass/fail, Rill version, macOS/CPU and notes/screenshots. Close/reopen Rill and retest persistence. Synthetic fixtures exercise functionality; they do not establish full standards conformance or independent broker acceptance.

### Quick self-check (separate from manual acceptance)

Stop `server.py` first. The self-check owns the same ports and stops its services afterward. Choose the first command for the server alone or the second to include the app’s CLI.

```sh
python3 verify.py
python3 verify.py --cli /Applications/Rill.app/Contents/Helpers/rill
```

Use the actual installation path. For the standalone ZIP, supply the full path to its extracted `bin/rill`. From a packaged checkout, use `../dist/Rill.app/Contents/Helpers/rill`. The optional CLI check writes only to a disposable temporary workspace. It does not validate the UI or automatically complete your checklist.

### If import says “Expected a bounded HTTPie Desktop 1.0.0 JSON …”

The HTTPie Desktop importer was selected for a different file format. For the kit workspace use **Workspace tools → Files and integrations → Import Rill Workspace**. Select `materials/rill-workspace.json` and apply the preview, then select **Verification local**. Importer validation errors occur before incoming changes are applied. The welcome screen's **Import request** action is for commands/HAR, not native workspaces.

## Try Ask Rill with the local server

Leave `server.py` running. These optional checks require [Ask Rill setup](https://github.com/alby-raju/Rill/blob/main/docs/ASK-RILL.md). Use synthetic chat and request data only.

### Settings and provider choice

1. With fresh preferences, open **Rill → Settings**. Confirm **General** opens over Workbench. Choose **AI agents** and verify Apple Intelligence is selected. On a compatible Mac running macOS 26 or later, check that the on-device model is ready. If unavailable, confirm Rill explains why and keeps Apple Intelligence selected.
2. Open **IBM Bob**. Confirm that Apple Intelligence remains selected. If Bob Shell is installed, use **Choose…** to select its executable. Enter a dummy key and confirm **Use IBM Bob** becomes available. Leave it unpressed. Choose **Clear** beside **Bob Shell**. The path should clear and the masked key should remain. Use **×** in the key field to remove the dummy key. Restore the path if needed.
3. Choose **Done**, then reopen **Rill → Settings** in the same window. Confirm it starts on **General**. Press Escape, then repeat after relaunch. From chat, verify that **AI settings** or **Set up AI** opens **AI agents** directly.

Only choose **Use IBM Bob** if you intend to connect your IBM account. IBM receives chat and limited API summaries even for local tests. Your IBM account terms apply. If you test Bob with a key entered in Settings and no `BOB_API_KEY` in Rill’s environment, quit and reopen Rill. Verify the key is gone and Apple Intelligence is selected.

### Conversation and draft review

1. In Workbench, create a GET request for `http://127.0.0.1:18990/json`. Open **Ask Rill** in the toolbar. Confirm the compact chat floats over Workbench and leaves its pane widths unchanged.
2. Ask “What can you do?” and “What should I check on this request?” Press **Return** or **⌘Return** to send each message. Expect API guidance without any calls to the test server.
3. Expand and collapse the chat. Close it and reopen it from the toolbar. Confirm the compact chat retains your conversation.
4. Ask “Set Accept to application/json.” Check that **Cancel** leaves the request unchanged. Ask again and choose **Apply change**. Confirm the header appears on the request and no API request has run. Close and reopen the request to verify that the header was saved.

With Apple Intelligence, compare the chat footer with **AI settings** after a reply. Expect the last model call’s count. **Intent** and **Answer** or **Edit** use separate calls. Compatible builds show live updates on macOS 27 or later or a final transcript count on macOS 26.4 or later. If counting is unsupported, expect no count.

### Request and collection runs

Choose **New chat**, then **Test with AI** on the open GET request. Expect `Run my current request` in the message field.

1. Send the suggested message. Confirm one local request for `/json`. Choose **Edit** and verify the test hasn’t started. Replace the message with “Could you run my current request?”, send it and choose **Approve & Run**. Expect one HTTP 200. Ask “What does that status mean?” Check that the answer describes the result without repeating the request.
2. Send `GET http://127.0.0.1:18990/health`. Review and approve the new plan. Expect one HTTP 200.
3. Send `performance test this`. Confirm 10 requests to `/health`, one at a time. Approve and expect 10 HTTP 200 responses.
4. Send `With concurrency two, run twenty iterations`. Confirm the same server, 20 requests and up to two at once. Approve and expect 20 HTTP 200 responses.
5. Use the paperclip (**Attach JSON**) to select `materials/postman-collection.json` and `materials/postman-environment.json` together. You can also drop the collection into chat and attach the environment separately.
6. Send `run this attached JSON file`. When asked for the server, reply `http://127.0.0.1:18990`. Review the three requests, approve and expect three passes.
7. Send `load test this`. The POST in **Echo JSON** must block the test before any API traffic. Load tests accept only GET and HEAD.

## Endpoint directory

Main base URL: **http://127.0.0.1:18990**.

| Method and path | What to verify | Expected result |
|---|---|---|
| GET `/health` | Basic connectivity | 200, `ok: true` |
| GET `/json` | JSON tree/pretty/raw, checks, search/copy | 200; id 42, two items, Unicode |
| Any supported HTTP method `/echo?tag=one&tag=two&empty=` | Repeated query, enabled headers, URL encoding | Returns method, query arrays, headers, body text/base64/byte count |
| POST `/echo` | Raw JSON, form, multipart and binary bodies | Inspect exact body/base64 and Content-Type; server doesn't parse multipart into fields |
| POST `/session` | Start chained workflow | 201; token `rill-demo-token`, user id `user-42` |
| GET `/profile` | Extraction/substitution | 200 with `Authorization: Bearer rill-demo-token`; 401 without |
| GET `/auth/basic` | Basic auth editor/profile | Username `rill`, password `demo-password`; 200, wrong/missing values 401 |
| GET `/auth/bearer` | Bearer auth editor/profile | Token `rill-demo-token`; 200, missing/wrong token 401 |
| GET `/auth/api-key` | API key auth editor/profile | Header `X-API-Key: rill-demo-key`; 200, missing/wrong key 401 |
| POST `/oauth/token` | OAuth client credentials | URL-encoded grant_type=client_credentials, client_id=rill, client_secret=demo-password (or Basic auth); returns demo bearer token; wrong credentials fail |
| GET `/status/201`, `/status/404`, `/status/500` | Status checks | Requested status |
| GET `/flaky?key=manual` | Retries | First request per key is 503, later requests 200; reset before repeating |
| POST `/reset` | Reset flaky counters | 200; clears only fixture state |
| GET `/delay/3` | Timeout/cancel and UI responsiveness | Responds after 3 seconds; timeout 1 second must fail |
| GET `/bytes/614400` | Preview truncation vs retained/exported bytes | 600 KiB of `x`; preview should disclose truncation |
| GET `/bytes/17825792` | 16 MiB HTTP response limit | Must fail instead of displaying a successful complete response |
| GET `/xml`, `/html`, `/image` | Response format rendering | XML, synthetic HTML, 1px PNG respectively |
| GET `/invalid-json` | Invalid JSON handling | HTTP 200 but invalid JSON; formatting/schema checks must not silently pass |
| GET `/redirect` | Explicit redirect policy | Native HTTP follows this same-origin redirect to `/json` (200); inspect the effective URL. Cross-origin redirects are refused; generated clients conservatively disable redirects. |
| GET `/unknown` | Error inspection | 404 JSON |

All credentials above are deliberately public dummy strings. Auth requests in the supplied collection use literal headers to stay portable. **To verify the actual auth UX**, duplicate those requests, remove the explicit Authorization/X-API-Key header and configure the corresponding Auth controls. Test correct, incorrect and missing credentials. Use a uniquely named demo Keychain secret if testing reusable profiles; delete it yourself afterward.

For OAuth client-credentials UI testing use token endpoint `http://127.0.0.1:18990/oauth/token`, client ID `rill` and a demo named secret containing `demo-password`. Browser PKCE is not provided by this kit and still needs a separate provider.

## Bodies, editors and persistence

- Close all tabs. Check that the home screen fills the main pane, **Library** reopens the workspace, and **Browse all** opens the tools list. Verify the keyboard shortcuts for Find Request and Ask Rill with no tabs open.
- Paste the local server URL with a port and repeated query fields. Compare the host, port, path and parameters in light and dark mode. Use ⌘L, edit a query value, undo it, then compare the actual request with the preview. Repeat in stacked and side-by-side layouts.
- Send a request, select **Headers** on its response, switch to another request and return. Confirm **Body** opens. Select **Headers** again and resend. Confirm the new body appears and the divider stays put.

- POST `/echo`, raw JSON: paste `materials/payload.json`, format, search, wrap, zoom, undo and send. Check Unicode and exact body bytes.
- Form fields: `name=Rill demo`, `tag=one`, `tag=two`, plus a disabled field. Echo must show form Content-Type and only enabled values.
- Multipart: add a text field and select `uploads/sample.txt` plus `uploads/sample.bin` through Rill's file picker. Inspect boundary/content-disposition and body size in the echo. Files are not automatically attached by import.
- Binary: select `uploads/sample.bin`; echoed `bodyBytes` must be **1024**. Rename/change the file after selecting it; Rill must require reselection instead of silently sending different content.
- XML: use `uploads/sample.xml`; choose application/xml.
- Schema: `payload.schema.json` accepts `payload.json` and rejects `payload-invalid-schema.json` (wrong name type/negative quantity). For response validation use a schema matching `/json`, or import the OpenAPI definition.
- Hooks: paste the contents of `pre-hook.json` / `post-hook.json` into the corresponding hook editor and enable explicitly. The pre-hook adds an `X-Request-ID` UUID. These files are Rill JSON operations, not JavaScript or Postman SDK scripts.
- Create a blank request, close its tab immediately and confirm the request remains in the workspace. Reopen it, change a header and quit immediately. Relaunch and check the header. Successful saves should require no confirmation on close or quit. Verify ordering, search, resize, appearance and keyboard navigation after restart.
- Right-click a request tab or use the Request menu for **Close All Tabs**, **Close Tabs to the Left** and **Close Tabs to the Right**. Left and right are relative to the clicked tab. The Request menu uses the active tab. Edit multiple requests, including a pinned one. Explicit bulk close should include pinned tabs, keep the latest changes and leave saved requests intact. **Reopen Closed Tab** retains the last 20 tabs.
- If a save fails, verify that **Save failed** is visible and the edits remain available. Resolve a temporary storage error and choose **Retry saving**. Check the result after relaunch. A competing revision must block an overwrite.
- Use disposable data for deletion and backup restoration. Check that cancelling import or restore leaves existing requests intact. When opening a workspace containing legacy draft checkpoints, verify the recovery review and confirm that conflicting recovered edits become separate copies.

## Import/export, definitions and negative files

| File | How to use | Expected |
|---|---|---|
| `rill-workspace.json` | Native import | Four collections, 19 requests, local environment |
| `postman-collection.json`, `postman-environment.json` | Postman import | Three requests and a base_url variable environment; native checks/hooks are not included in this interchange sample |
| `insomnia-v4.json` | Insomnia import | Health request and base environment |
| `health.bru` | Bruno file import | One health request |
| `request.har` | HAR import | One GET /json request |
| `commands.txt` | Paste each command separately into command import | cURL POST and HTTPie GET |
| `openapi.json` | API definition import | Health and JSON operations with linked response expectations |
| `openapi-updated.json` | Refresh the same source using replacement contents/location | Adds POST /echo; existing unchanged operations retain IDs/local edits |
| `invalid-json.json` | Native import/JSON editor | Clear rejection; existing workspace unchanged |
| `invalid-duplicate-ids.json` | Native import | Duplicate identity rejection; existing workspace unchanged |
| `mock-routes.json` | Mock tool route import / CLI --routes | GET /demo returns mocked=true; POST /orders returns 201/id42 |

Export the sample requests to each supported format, then import into a separate empty workspace. Compare enabled fields, bodies, auth policy, Unicode and grouping; read every omission warning. Back up before testing restore. Backup/restore and malformed-file tests should never overwrite the original on failure. No hostile executable or foreign script is included.

## GraphQL, SSE and WebSocket

These run on **port 18991**, not the main API port.

| Tool | Endpoint / input | Expected |
|---|---|---|
| GraphQL | `http://127.0.0.1:18991/graphql`; `query.graphql`, `graphql-variables.json` | HTTP responder returns `data.echo` containing supplied variables and `data.query`; introspection returns a small synthetic schema with hello(recipient) |
| GraphQL error | `http://127.0.0.1:18991/graphql-errors` | GraphQL errors despite HTTP 200 |
| Introspection disabled | `http://127.0.0.1:18991/graphql-disabled` | Visible refusal rather than a fabricated schema |
| Subscription | `ws://127.0.0.1:18991/subscription`; `subscription.graphql`, graphql-transport-ws | Acknowledgement, data value 1 and complete |
| Subscription negative | `ws://127.0.0.1:18991/subscription-no-ack` | Acknowledgement timeout, clean closure |
| WebSocket | `ws://127.0.0.1:18991/echo` | Text/binary echo, ping; disconnect and reopen |
| SSE | `http://127.0.0.1:18991/sse` | Named update event, Unicode, persistent/reset IDs, multi-line data |
| SSE negatives | `/sse-bad`, `/sse-stall` | MIME rejection; cancel a stalled stream |

The GraphQL fixture is a synthetic protocol responder, **not a general GraphQL execution engine**. Its schema/query behavior intentionally exercises Rill's plumbing rather than GraphQL business logic. Stream payloads are synthetic and may be displayed safely.

## MQTT, AMQP, CloudEvents

These are **wire-level fixtures, not production brokers**. They test local controls, frame handling and timelines; persistence, cluster behavior, independent interoperability and real TLS/auth must still be checked separately.

- MQTT: `mqtt://127.0.0.1:18992`, version 3.1.1 or 5. Subscribe and publish on `rill/demo` **in the same connection**. Test QoS0/1/2, retained flag and payload `{"hello":"Rill"}`. `reject/#` is an intentional subscription rejection. WS transport: `ws://127.0.0.1:18991/mqtt`.
- AMQP: `amqp://127.0.0.1:18993`, vhost `/`, username/password `demo`/`demo`, existing queue **existing**, default exchange. Subscribe then publish in the same session. Queue **missing** must fail; a credential containing `reject` deliberately fails authentication. No queue creation occurs.
- CloudEvents: use `cloudevent.json` as a structured payload, or enter source `urn:rill:verification`, type `dev.rill.order.created` and data `{"orderId":42}` in Rill's composer. Test valid JSON and invalid JSON. MQTT5 can carry its content type; MQTT3 cannot carry that metadata.
- Kafka: this kit does **not** provide a Kafka broker. Use an independently operated test cluster for latest-only consumption, acknowledged publishing, TLS/SASL and no-offset-commit acceptance. Never use production data for destructive checks.

## Optional gRPC — real HTTP/2 server

The default kit needs only Python's standard library. gRPC is optional and needs the external `grpcio` package in a disposable virtual environment:

```sh
python3 -m venv .venv
.venv/bin/python -m pip install -r grpc-requirements.txt
```

This follows the [official Python installation guide](https://grpc.io/docs/languages/python/quickstart/) and [generic handler API](https://grpc.github.io/grpc/python/grpc.html). Install the exact [grpcio version](grpc-requirements.txt) supplied with this kit. No generated Python protobuf files are needed: handlers echo the serialized EchoMessage bytes. No reflection or TLS endpoint is provided here.

To check the installed CLI from this kit folder, run

```sh
.venv/bin/python -B verify_grpc.py --cli /Applications/Rill.app/Contents/Helpers/rill
```

The verifier starts its own plaintext HTTP/2 service on an ephemeral loopback port. It uses synthetic data, a disposable home and an explicit empty workspace. Each of the four methods runs with both a source file and a descriptor set. The checks cover exact request bytes, response counts and content, stream half-close, local and bundled imports, metadata including binary values, redaction, a denied RPC, rejected inputs, and disabled reflection in both v1 and v1alpha. Each mode also runs against a stalled handler for a one-second deadline and a separate interrupt. The JSON result identifies the tested executable by SHA-256. The CLI sends one request per call. Use the app to exercise multiple sends.

For manual testing, start `.venv/bin/python grpc_server.py`. In Rill load `materials/echo.proto`, connect to **grpc://127.0.0.1:18994**, choose `rill.kit.Echo` and paste `grpc-message.json`:

- Unary: one identical response.
- ServerStream: three identical responses then completion.
- ClientStream: send two messages, Finish sending; returns the final message.
- Bidi: one echo for each sent message; Finish sending ends the call.

Deadlines and Cancel must terminate cleanly. The server bounds message size to 1 MiB, concurrency to eight calls and client/bidi streams to 100 messages. For reflection, custom trust and mTLS acceptance use a separately configured real service.

## Optional HTTP TLS/mTLS

Requires an installed `openssl` executable. In a separate Terminal, from this kit folder:

```sh
mkdir -p results
python3 support/tls-fixture.py results/tls
```

In a repository checkout replace `support/tls-fixture.py` with `../scripts/tls-fixture.py`. It generates disposable two-day certificates and serves HTTPS on **localhost:18750** and mutual TLS on **localhost:18751** and **localhost:18752**. Leave it running. Stop with Ctrl+C when finished. Regenerate expired certificates.

From a second Terminal in the same kit folder, first check that default trust rejects the test issuer.

```sh
rill request https://localhost:18750/json
```

Now trust the fixture's certificate authority (CA) just for the command. The following two requests should return HTTP 200. The second also presents a client identity to one exact HTTPS origin.

```sh
rill request https://localhost:18750/json --ca-cert results/tls/ca.pem
rill request https://localhost:18751/client-rsa --ca-cert results/tls/ca.pem \
  --ssl-client-origin https://localhost:18751 \
  --ssl-client-cert results/tls/client.pem --ssl-client-key results/tls/client.key
```

Change `localhost` to `127.0.0.1` in the first command to check hostname rejection. Try the second with just the URL and `--ca-cert results/tls/ca.pem` to confirm that a missing client identity fails. See [TLS diagnostics](https://github.com/alby-raju/Rill/blob/main/docs/CLI-TLS-DIAGNOSTICS.md).

For [OAuth client credentials](https://github.com/alby-raju/Rill/blob/main/docs/CLI-OAUTH.md) use this fixture's HTTPS service. The token endpoint and API each need the test CA. The following public dummy value is only for this test. Expect HTTP 200 from the protected API.

```sh
RILL_OAUTH_SECRET_KIT=fixture-oauth-secret rill request https://localhost:18750/oauth/protected \
  --ca-cert results/tls/ca.pem --oauth-ca-cert results/tls/ca.pem \
  --oauth-origin https://localhost:18750 --oauth-endpoint https://localhost:18750/oauth/token \
  --oauth-client-id fixture-oauth-client --oauth-client-secret-name kit --oauth-scope orders.read
```

In the app, create a custom-trust profile using `results/tls/ca.der` or `ca.pem`. The `/json` endpoint on port 18750 should return `{"message":"TLS fixture"}`. For the optional Keychain test, import `client.p12` with dummy password **rill-fixture**, select it in the TLS profile and test mutual TLS. Remove the test identity from Keychain afterward. Keep the private key files local. Do not add the CA to system trust.

## CLI examples

Use [the CLI setup guide](https://github.com/alby-raju/Rill/blob/main/docs/CLI.md#installation-and-discovery) to make `rill` available, or replace `rill` with the full path to `/Applications/Rill.app/Contents/Helpers/rill` or the extracted standalone `bin/rill`. Keep `server.py` running in the first window. Open a second Terminal in the same kit folder. The examples explicitly select kit files and need no desktop import.

### Send a request and test authentication

```sh
mkdir -p results
api=http://127.0.0.1:18990
rill request GET "$api/health"
RILL_SECRET_KIT_TOKEN=rill-demo-token rill request "$api/auth/bearer" \
  -H 'Authorization: Bearer {{secret:kit-token}}'
```

Expect HTTP 200 twice. The example sets a public dummy token for just one command. A request to `"$api/auth/bearer"` without the header should return 401 and exit 3. Use a private input method or your CI secret store for real credentials.

### Run a Postman collection

First check the files and preview one request. These commands do not send traffic.

```sh
collection=materials/postman-collection.json
variables=materials/postman-environment.json
rill preflight "$collection" --environment-file "$variables"
rill run "$collection" --environment-file "$variables" --request '/Health' \
  --server "$api" --dry-run --show-origins
```

Check for `http://127.0.0.1:18990`. Then send just Health, followed by the whole collection.

```sh
rill run "$collection" --environment-file "$variables" --request '/Health' --server "$api"
rill run "$collection" --environment-file "$variables" --server "$api" \
  --progress always --report ./results/smoke.html --report-format html
```

Expect one passing request followed by three passing requests. Open `results/smoke.html` locally to review the run. Pick a fresh filename if you repeat it. The `--server` option sends all selected requests to the chosen server, including their headers and bodies.

### Run saved requests from the supplied workspace

Use this workspace for the following commands. The reset request clears the local retry counter.

```sh
rill list --workspace materials/rill-workspace.json
rill run-collection 'Kit — Smoke' --workspace materials/rill-workspace.json --detail
rill run-collection 'Kit — Workflow' --workspace materials/rill-workspace.json --detail
curl -X POST http://127.0.0.1:18990/reset -d '{}'
rill run-collection 'Kit — Retry' --workspace materials/rill-workspace.json --retries 1 --detail
rill run-request 'Intentional assertion failure' --workspace materials/rill-workspace.json --detail
rill perf Health --workspace materials/rill-workspace.json --count 20 --concurrency 2 --detail
```

The intentional assertion failure should exit 4. Check with `echo $?` immediately after the command. Timeouts, transport errors and response limits exit 3, usage errors exit 2, Ctrl+C exits 130 and successful runs exit 0. Add `--report results/run.json`, `--report results/run.xml --report-format junit`, `--report results/run.md --report-format markdown`, `--allure results/allure` or `--json` to a saved test run as needed. Output files refuse overwrite unless explicit.

`rill mock-serve --routes materials/mock-routes.json --port 18995` starts a separate mock endpoint. It stops with Ctrl+C.

## Disposable Git, sharing and extensions

Use a **copy** of the kit workspace for these actions and choose a fresh folder under `results/` for Git. Git init/status/export/commit should affect only that selected folder. Review entered field/body/environment content before committing, even though this kit contains only synthetic values. No push is required.

Start a read-only local share with a generated token file in results; GET without a token must fail, and the authorized pull must contain a sanitized snapshot with fresh identities. Never choose an existing workspace as the pull destination. Stop the share and confirm the listener closes.

Select `materials/plugins` as the extension root. The `rill-kit` extension offers a health request template and two mock routes. It is **data only**. Before explicit approval, services should be disabled; after approval the health template imports with a fresh request ID. Work on a copy: alter a service file after approval and confirm that content changes invalidate approval. Disable the extension afterward. No executable plugin code is supplied.

## Reporting findings

Record the request name, steps, expected and actual results, app version, macOS version, CPU, screenshot or redacted report and whether the issue survives restart. Use CHECKLIST.csv as a template. **Nothing is pre-marked passed.** Fresh-machine, real-provider, format conformance and accessibility checks require separate evidence.

For [release verification](https://github.com/alby-raju/Rill/blob/main/docs/RELEASE.md), record the revision and SHA-256 digests of the app disk image and standalone CLI ZIP. Check the downloaded files against `SHA256SUMS`. Test both the installed app and the extracted CLI, including their bundled resources. Keep **A18** open until the Developer ID signed, notarized release artifacts pass Gatekeeper and upgrades preserve Keychain access on Apple silicon. Ad hoc CI builds cannot establish that result.
