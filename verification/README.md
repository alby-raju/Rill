# Rill manual verification kit

Test Rill on your Mac with a local API, four collections and a checklist. All examples use synthetic data and test credentials. To try just one request, follow the [Rill handbook](https://github.com/alby-raju/Rill/blob/main/docs/README.md) and use **Send sample request** on Home.

| I want to… | Start here |
| --- | --- |
| Check the kit or an installed CLI automatically | [Quick self-check](#quick-self-check-separate-from-manual-acceptance) |
| Try the Mac app | [Start the server](#start-the-local-server) and [import the sample workspace](#run-the-four-collections-in-the-mac-app) |
| Run commands without importing anything in the app | [Start the server](#start-the-local-server) and [open a second Terminal window](#cli-examples) |
| Check a specific feature | [Ask Rill](#try-ask-rill-with-the-local-server) · [Endpoints](#endpoint-directory) · [Editors](#bodies-editors-and-persistence) · [Imports](#importexport-definitions-and-negative-files) · [Sharing](#disposable-git-sharing-and-extensions) |
| Test other protocols | [GraphQL and streams](#graphql-sse-and-websocket) · [Brokers](#mqtt-amqp-cloudevents) · [gRPC](#optional-grpc--real-http2-server) · [TLS](#optional-http-tlsmtls) |
| Record manual results | [Checklist](CHECKLIST.csv) · [Reporting findings](#reporting-findings) |

## Start here

**Source version** · Rill 1.3.1 (build 19)

Use an Apple silicon Mac with macOS 15 or later and Python 3. The basic server and self-check need only the Python standard library.

Download `Rill-Verification-Kit.zip` from [GitHub Releases](https://github.com/alby-raju/Rill/releases/latest) and unzip it in Downloads. Open Terminal and run these commands. From the repository root, replace the first line with `cd verification`.

```sh
cd ~/Downloads/Rill-Verification-Kit
python3 --version
mkdir -p results
```

### Quick self-check (separate from manual acceptance)

Stop `server.py` first. The self-check starts and stops its own services on ports 18990–18993. Choose **one** command from the [kit folder](#start-here).

| Check | Command | Expected result |
| --- | --- | --- |
| Local services | `python3 verify.py` | One `PASS` line for the HTTP, GraphQL and SSE tests |
| Local services and the installed CLI | `python3 verify.py --cli /Applications/Rill.app/Contents/Helpers/rill` | A second `PASS` line for runs, retries, imports, extensions and reports |

For a standalone CLI, supply the full path to its extracted `bin/rill`. From a packaged checkout, use `../.build/development/Rill.app/Contents/Helpers/rill`. The CLI check uses a temporary workspace. You still need to test the app by hand and record results in your checklist.

### Start the local server

From the [kit folder](#start-here), run the following command and leave the window open.

```sh
python3 server.py
```

Look for **Rill verification kit ready** and four addresses on `127.0.0.1`. If a port is busy, startup fails and releases the other ports. Press **Control-C** to stop all four services when finished.

For Terminal only, skip to [CLI examples](#cli-examples). For the app, continue below.

### Run the four collections in the Mac app

1. Use a disposable workspace. Importing changes the selected workspace. Creating a named credential or importing a test identity can also change your Keychain.
2. Choose **Workspace tools → Files and integrations → Import Rill Workspace**. Select `materials/rill-workspace.json`. Review the preview for **19 requests in four collections**, then apply. Confirm existing requests remain intact.
3. Select **Verification local**. Check that `{{base_url}}` resolves to `http://127.0.0.1:18990`.
4. Open **Workspace tools → Sessions and testing → Collection Runner**. On the **Collection** tab, select one named collection at a time and choose **Run selected targets**.

| Collection | How to run it | What to expect |
| --- | --- | --- |
| Kit — Smoke | Run all 12 requests. | All 12 pass. |
| Kit — Workflow | Keep the two requests in saved order. | `POST /session` returns 201. The second request uses the extracted token and returns 200. On its own, it should fail before sending. |
| Kit — Retry | Send `POST http://127.0.0.1:18990/reset` with body `{}` first. Set **Retries** to `1`. | The first attempt returns 503. The second returns 200 and the run reports one recovered retry. |
| Kit — Expected failures | Reset **Retries** to `0`. Try each request separately, then turn off **Stop on failure** to run the group. | All four should fail. Expect a status mismatch, a timeout, a 401 and a response over the size limit. |

Open **Intentional assertion failure** in the request editor and choose **Send**. The server returns **200** but the check expects **201**. Choose **Review checks** to see why the check failed. Close and reopen Rill to check persistence, then [record your results](#reporting-findings).

### If import says “Expected a bounded HTTPie Desktop 1.0.0 JSON …”

You selected the HTTPie Desktop importer. It rejects the file before applying changes. Return to [Import Rill Workspace](#run-the-four-collections-in-the-mac-app). **Import request** on Home opens the cURL, HTTPie command and HAR importer.

## Try Ask Rill with the local server

Keep `server.py` running for the request tests. Use synthetic chat and request data only.

### Check the built-in guide without a model

Press **⇧⌘J**. In a clean conversation, type `workspace` and press Return. With **Local tools · Inference off**, verify the draft stays in place. Choose **Search Help**, open the workspace topic and close the guide. The draft and active workspace should be unchanged. Choose **New chat** to clear it.

### Settings and provider choice

These checks use Rill 1.2.0 with an English locale, fresh preferences and no provider keys in the launch environment. No external account is needed. Use only the dummy key below and choose **Keep local** every time.

1. Open **Rill → Settings**. Confirm **General** opens over Workbench. Choose **AI agents** and check that Apple Intelligence is selected. On a compatible Mac running macOS 26 or later, check the device status. If unavailable, confirm Rill explains why.
2. Inspect **IBM Bob**. Apple Intelligence should still have the checkmark. If Bob Shell is installed, use **Choose…** to select the trusted executable. Enter `kit-dummy-key` and check that **Enable IBM Bob** becomes available. Leave it unpressed. Choose **Clear** beside **Bob Shell**. The path should clear and the masked key should remain. Use **×** in the key field to remove the dummy key.
3. Choose **Done** and reopen **Rill → Settings** in the same window. Check that it starts on **General**. Press Escape. In Ask Rill, use **AI settings** to open **AI agents** directly.
4. In **Google Gemini**, check that **Gemini 3.8 Flash** appears with no editable model field. Enter `kit-dummy-key` and choose **Enable Google Gemini**. Verify **AI chat enabled**. Return to chat and check the provider name, **Preview** and **Ask each time**. Type `What is HTTP 404?` and press **Return**. Check the provider and message. Verify that **Share once** and **Share for this chat** appear, then choose **Keep local**. The draft should remain editable and no answer should appear.
5. In **AI settings**, turn on **Include up to four recent conversation turns when sharing**. Submit the same draft. Check the new notice about recent turns and choose **Keep local**. Click the power icon in the chat footer. Verify **Local tools · Inference off** and confirm the sharing checkbox resets.
6. Open **OpenAI** and check for **GPT-5.4 mini**. Enter `kit-dummy-key` and choose **Enable OpenAI**. Choose **Clear** and verify the preview turns off. Enter the dummy key again, enable the preview and quit Rill. After relaunch, verify that the selected provider is remembered, the entered key is gone and inference is off.

For optional [live provider checks](https://github.com/alby-raju/Rill/blob/main/docs/ASK-RILL.md#test-a-live-provider-on-your-mac), use your own authorized account and a disposable workspace. These calls may incur charges. Review each **Share once** separately. Check **AI settings → Last turn diagnostics** before changing settings. Record the provider, model, phase, outcome and whether the answer matched your evidence. Keep credentials and private messages out of reports. Turn off the preview before the local request checks below.

### Conversation and draft review

1. Create a GET request for `http://127.0.0.1:18990/json` in Workbench. Open **Ask Rill** and check that the compact panel leaves pane widths unchanged.
2. Choose **Explain request** and compare the method and checks with your selection. Verify that the test server has received no request.
3. Expand and collapse the chat. Close it and reopen it from the toolbar. Confirm the explanation is still present.
4. Open a second window. Verify that the first conversation is absent and no review from the first window is available there. Return to the first window.

### Request and collection runs

1. Choose **New chat** and then **Test with AI** on the GET request. Check the method, server and scope directly in the review. Choose **Cancel**. Verify that the server received nothing.
2. Open the review again, choose **Approve & Run** once and expect one HTTP 200. Choose **Local tools → Recent results**. Reading the result must not repeat the send.
3. In Workbench, expect status 201 and send once. Open **Run evidence** and check that actual 200 and expected 201 appear. Restore the original check.
4. Choose **New chat**. Attach `materials/postman-collection.json` and `materials/postman-environment.json` with **Attach JSON**. Choose **Review file** and select a single GET operation.
5. If asked for the server, enter `http://127.0.0.1:18990` in the local server field. Verify the operation and origin before approving it. Check that the server receives only that operation.
6. Remove the collection. Verify that the environment and prior approval are cleared. For a whole-collection review, open the imported collection and choose **Test collection with Ask Rill**. Check the full membership and cancel without sending.

## Endpoint directory

Use `http://127.0.0.1:18990` as the base URL while the [kit server](#start-the-local-server) is running.

| Method and path | What to verify | Expected result |
|---|---|---|
| GET `/health` | Basic connectivity | 200, `ok: true` |
| GET `/json` | JSON tree/pretty/raw, checks, search/copy | 200; id 42, two items, Unicode |
| GET `/echo?tag=one&tag=two&empty=` | Repeated query, enabled headers, URL encoding | Returns method, query arrays, headers, body text/base64/byte count |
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

All credentials above are public test values. The supplied requests use literal headers. To test the **Auth** controls, duplicate those requests, remove the explicit `Authorization` or `X-API-Key` header and configure authentication in the app. Test correct, incorrect and missing credentials. For reusable profiles, create a uniquely named test secret and delete it from Keychain afterward.

For OAuth client-credentials UI testing use token endpoint `http://127.0.0.1:18990/oauth/token`, client ID `rill` and a demo named secret containing `demo-password`. Browser PKCE is not provided by this kit and still needs a separate provider.

## Bodies, editors and persistence

### Navigation and responses

- With the kit imported, close all tabs. On Home, **Open Library** should show your saved requests and **Browse all tools** should open the tools list. Check **⌘K** for Find Request and **⇧⌘J** for Ask Rill with no tabs open.
- Paste the local server URL with a port and repeated query fields. Compare the host, port, path and parameters in light and dark mode. Use ⌘L, edit a query value, undo it, then compare the actual request with the preview. Repeat in stacked and side-by-side layouts.
- Send a request, select **Headers** on its response, switch to another request and return. Confirm **Body** opens. Select **Headers** again and resend. Confirm the new body appears and the divider stays put.

### Request bodies and checks

Send each body to `POST /echo` and compare the returned fields to your input.

| Body | Try this | Check the reply |
| --- | --- | --- |
| Raw JSON | Paste `materials/payload.json`. Format, search, wrap, zoom and undo. | Compare Unicode and exact body bytes. |
| Form | Enter `name=Rill demo`, `tag=one`, `tag=two` and a disabled field. | Look for the form content type and only the enabled fields. |
| Multipart | Add a text field, then select `uploads/sample.txt` and `uploads/sample.bin` in the file picker. Importing leaves files unattached. | Inspect the boundary, content disposition and body size. |
| Binary | Select `uploads/sample.bin`. Repeat with a copy that you rename or change after selection. | Expect `bodyBytes` to be `1024`. Rill should require reselection for a changed file. |
| XML | Use `uploads/sample.xml` and select `application/xml`. | Check the echoed `Content-Type` and XML. |

In `materials/`, check that `payload.schema.json` accepts `payload.json` and rejects `payload-invalid-schema.json` (wrong name type and negative quantity). For response validation use a schema matching `/json`, or import the OpenAPI definition.

To test native hooks, paste `materials/pre-hook.json` and `materials/post-hook.json` into the corresponding editors and enable them explicitly. The pre-hook adds an `X-Request-ID` UUID. Both files contain Rill JSON operations.

### Saving and recovery

- Create a blank request, close its tab immediately and confirm the request remains in the workspace. Reopen it, change a header and quit immediately. Relaunch and check the header. Successful saves should require no confirmation on close or quit. Verify ordering, search, resize, appearance and keyboard navigation after restart.
- Right-click a request tab or choose **Request → Tabs** for **Close All Tabs**, **Close Tabs to the Left** and **Close Tabs to the Right**. Left and right are relative to the clicked tab. The Request menu uses the active tab. Edit multiple requests, including a pinned one. Explicit bulk close should include pinned tabs, keep the latest changes and leave saved requests intact. **Reopen Closed Tab** retains the last 20 tabs.
- If a save fails, verify that **Save failed** is visible and the edits remain available. Resolve a temporary storage error and choose **Retry saving**. Check the result after relaunch. A competing revision must block an overwrite.
- Use disposable data for deletion and backup restoration. Check that cancelling import or restore leaves existing requests intact. When opening a workspace containing legacy draft checkpoints, verify the recovery review and confirm that conflicting recovered edits become separate copies.

## Import/export, definitions and negative files

Find these files in `materials/`. For API definitions, open **Workspace tools → Sessions and testing → API Definitions and Tools**.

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
| `mock-routes.json` | Paste the route array into **Local Mocks → JSON** and choose **Apply JSON**, or use `rill mock-serve --routes`. | GET `/demo` returns `{"mocked":true}`. POST `/orders` returns 201 with ID 42. |

Export the sample requests to each supported format, then import into a separate empty workspace. Compare enabled fields, bodies, auth policy, Unicode and grouping; read every omission warning. Back up before testing restore. Backup/restore and malformed-file tests should never overwrite the original on failure. No hostile executable or foreign script is included.

## GraphQL, SSE and WebSocket

Use **port 18991** for these tests. The query and variables files are in `materials/`.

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

The GraphQL service returns synthetic replies to test how Rill handles protocol messages. Check application-specific queries against an independent GraphQL service.

## MQTT, AMQP, CloudEvents

These local services exercise controls, frame handling and timelines. Test persistence, cluster behavior, interoperability, TLS and authentication separately with real brokers.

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

[Install the CLI](https://github.com/alby-raju/Rill/blob/main/docs/CLI.md#installation-and-discovery), or replace `rill` with `/Applications/Rill.app/Contents/Helpers/rill` or the full path to the extracted standalone `bin/rill`. Keep [the kit server](#start-the-local-server) running in the first window. Open a second Terminal in the [same kit folder](#start-here). Run the examples in order so the shell keeps the `api` variable. They use kit files directly and need no desktop import.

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

Run the smoke and workflow collections, then clear the server’s retry counter before testing recovery. Expect three passing runs. The last one should recover after a single retry.

```sh
rill list --workspace materials/rill-workspace.json
rill run-collection 'Kit — Smoke' --workspace materials/rill-workspace.json --detail
rill run-collection 'Kit — Workflow' --workspace materials/rill-workspace.json --detail
curl -X POST http://127.0.0.1:18990/reset -d '{}'
rill run-collection 'Kit — Retry' --workspace materials/rill-workspace.json --retries 1 --detail
```

Next, check that a failed assertion produces exit code **4**. The server returns 200, while the saved request expects 201.

```sh
rill run-request 'Intentional assertion failure' --workspace materials/rill-workspace.json --detail
echo $?
```

Finally, send 20 health requests with up to two in flight at a time.

```sh
rill perf Health --workspace materials/rill-workspace.json --count 20 --concurrency 2 --detail
```

See [run exit codes](https://github.com/alby-raju/Rill/blob/main/docs/CLI.md#terminal-run-experience) for other outcomes. To save a [run report](https://github.com/alby-raju/Rill/blob/main/docs/RUN-INVESTIGATION.md), add `--report results/run.json`, `--report results/run.xml --report-format junit`, `--report results/run.md --report-format markdown` or `--allure results/allure` to a saved collection run. Use a fresh output path. For JSON in Terminal, add `--json`.

`rill mock-serve --routes materials/mock-routes.json --port 18995` starts a separate mock endpoint. It stops with Ctrl+C.

## Disposable Git, sharing and extensions

Use a **copy** of the kit workspace for these actions and choose a fresh folder under `results/` for Git. Git init/status/export/commit should affect only that selected folder. Review entered field/body/environment content before committing, even though this kit contains only synthetic values. No push is required.

Start a read-only local share with a generated token file in results; GET without a token must fail, and the authorized pull must contain a sanitized snapshot with fresh identities. Never choose an existing workspace as the pull destination. Stop the share and confirm the listener closes.

Select `materials/plugins` as the extension root. The `rill-kit` extension offers a health request template and two mock routes. It is **data only**. Before explicit approval, services should be disabled; after approval the health template imports with a fresh request ID. Work on a copy: alter a service file after approval and confirm that content changes invalidate approval. Disable the extension afterward. No executable plugin code is supplied.

## Reporting findings

Copy [CHECKLIST.csv](CHECKLIST.csv) to `results/` before recording results. For each check, record the request name, steps, expected and actual results, app version, macOS version, chip and whether the issue survives a restart. Include a screenshot with synthetic data or a redacted report. Follow the [reporting guide](https://github.com/alby-raju/Rill/blob/main/SUPPORT.md) before sharing anything publicly.

**Nothing is pre-marked passed.** Fresh-machine, real-provider, format conformance and accessibility checks require separate evidence.

For [release verification](https://github.com/alby-raju/Rill/blob/main/docs/RELEASE.md), record the revision and SHA-256 digests of the app disk image and standalone CLI ZIP. Check the downloaded files against `SHA256SUMS`. Test both the installed app and the extracted CLI, including their bundled resources. Keep **A18** open until the Developer ID signed, notarized release artifacts pass Gatekeeper and upgrades preserve Keychain access on Apple silicon. Ad hoc CI builds cannot establish that result.
