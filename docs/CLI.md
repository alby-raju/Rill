# Get started with the Rill CLI on Mac

The command-line interface (CLI) lets you send requests and run API tests from Terminal. You can follow the local example without opening Rill, creating an account or contacting an external service.

[Handbook](README.md) · [All commands](CLI-REFERENCE.md) · [Request options](CLI-REQUESTS.md) · [Collection options](CLI-COLLECTIONS.md)

| What do you have? | Start here |
|---|---|
| A Mac with Apple silicon running macOS 15 or later | [Install the command](#installation-and-discovery) |
| Rill in Applications | [Preview a request without setting up PATH](#preview-a-request-with-the-bundled-cli) |
| A URL | [Send one request](#send-one-http-request) |
| A Postman collection in JSON | [Run one request, a folder or the whole file](#run-your-first-collection) |
| A real API with authentication or a private certificate | [Target your server](#use-your-own-server) |
| A Rill workspace | [Run saved tests](#run-saved-tests) |
| A failing test | [Read the result](#terminal-run-experience) or [troubleshoot](#troubleshooting) |

## Preview a request with the bundled CLI

If Rill is already in Applications, you can try the bundled command immediately. Open **Terminal** and paste the two commands.

```sh
/Applications/Rill.app/Contents/Helpers/rill --version
/Applications/Rill.app/Contents/Helpers/rill request GET https://example.test/health --offline
```

Look for the installed version, **GET** and `"sendsRequests" : false`. The example address is a placeholder. This checks request preparation without contacting a server.

## Installation and discovery

The published 1.0.0 app and CLI require Apple silicon (`arm64`) and macOS 15 or later. Check the chip and macOS version in **Apple menu → About This Mac**. Choose the [app disk image or standalone CLI ZIP](https://github.com/alby-raju/Rill/releases/tag/v1.0.0). If a command is missing, [check which version Terminal found](#troubleshooting).

Open **Terminal** with Command-Space, type `Terminal` and press Return. Choose **one** setup below. Paste each block and press Return. The first command previews the install. The second creates a link named `rill` in your personal `~/.local/bin` folder.

**Using the app** — Drag Rill from the disk image into Applications first.

```sh
/Applications/Rill.app/Contents/Helpers/rill install --dry-run
/Applications/Rill.app/Contents/Helpers/rill install
```

**Using the standalone ZIP** — Double-click the ZIP. Move the extracted folder somewhere permanent and leave `bin`, `Resources` and `Frameworks` together. In Terminal type `cd` followed by a space, drag that folder from Finder into Terminal and press Return. Then run these commands.

```sh
./bin/rill install --dry-run
./bin/rill install
```

Keep the app or folder in place. Rill leaves existing files and shell settings alone. To choose another directory use `install --bin-dir DIRECTORY`.

### Make the command available in every tab

`PATH` is the list of folders Terminal searches for commands. If the installer prints a PATH instruction, the following block adds the default folder for the current tab and future tabs in zsh, the default Mac shell. It appends one line to your own `~/.zshrc` if needed. For a custom directory use the export line printed by the installer instead.

```zsh
export PATH="$HOME/.local/bin:$PATH"
grep -qxF 'export PATH="$HOME/.local/bin:$PATH"' ~/.zshrc 2>/dev/null ||
  printf '\n%s\n' 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
```

```sh
command -v rill
rill --version
rill doctor
rill help run
```

Look for your `rill` path and the `--request` and `--server` options. A missing `protoc` warning affects compiling gRPC schemas. You can still run HTTP tests. See [shell completion and source builds](CLI-REFERENCE.md#installation-and-discovery).

**Want a one-command demo?** In the extracted ZIP folder run `bash demo-cli.sh`. From a packaged source checkout use `bash scripts/demo-cli.sh`. Four requests pass, then an intentionally wrong token produces HTTP 401 and one retry. The demo stops its temporary server automatically.

## Start a local practice server

```mermaid
sequenceDiagram
    participant C as Tab 2 · rill request
    participant M as Tab 1 · rill mock-serve
    C->>M: GET /health
    M-->>C: 200 OK
    C->>M: POST /orders
    M-->>C: 201 Created
```

In your **first Terminal tab**, paste this entire block. It creates a temporary folder and starts a mock API that only accepts connections from your Mac. The sample token `demo-only` has no value outside this example.

```sh
cd "$(mktemp -d)"
cat > routes.json <<'JSON'
[
  {"method":"GET","path":"/health","status":200,"body":"ok"},
  {"method":"POST","path":"/orders","status":201,"body":"created"},
  {"method":"GET","path":"/me","status":200,"body":"Demo user",
   "requestHeaders":[{"name":"Authorization","value":"Bearer demo-only"}]},
  {"method":"GET","path":"/me","status":401,"body":"Unauthorized"}
]
JSON
rill mock-serve --routes ./routes.json --port 0
```

Copy the printed address, including the port number after the colon. It looks like `http://127.0.0.1:54321`. Leave this tab running.

In a **second tab** (Command-T), paste this block. At the prompt, paste the address you copied and press Return. Keep using this tab for the practice steps.

```zsh
cd "$(mktemp -d)"
read -r 'api?Paste the local server address here and press Return> '
```

<a id="ad-hoc-http-requests-development-source"></a>

## Send one HTTP request

`"$api"` inserts the address you just entered. The first command checks a request offline. The next two send a GET to read the health status and a POST to create a sample order.

```sh
rill request GET "$api/health" --offline
rill request GET "$api/health"
rill request POST "$api/orders" --json-field 'item=Notebook' --json-field 'quantity:=2'
```

Expect HTTP **200** and **201**. Rill normally shows a summary. Add `--body-stdout` to see the response itself, or `--json` for a machine-readable summary. A body can contain secrets.

## Run your first collection

A collection is a list of requests. Paste the whole block to create a small Postman v2.1 file. It has one public request and a folder containing one authenticated request. The example uses a dummy address so you can practise changing servers.

```sh
cat > collection.json <<'JSON'
{
  "info": {
    "name": "Practice",
    "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json"
  },
  "item": [
    {"name":"Health","request":{"method":"GET","url":"http://demo.invalid/health"}},
    {"name":"Accounts","item":[
      {"name":"Me","request":{
        "method":"GET","url":"http://demo.invalid/me",
        "auth":{"type":"bearer","bearer":[{"key":"token","value":"{{token}}"}]}
      }}
    ]}
  ]
}
JSON
```

First check the file and preview the destinations. Neither command sends a request. `--secret-env token=DEMO_TOKEN` tells Rill where to look for the value of `{{token}}` when the test runs.

```sh
rill preflight ./collection.json --secret-env token=DEMO_TOKEN
rill run ./collection.json --server "$api" --secret-env token=DEMO_TOKEN --dry-run --show-origins
```

Confirm both steps point to your local server. Send the single request, then its folder, then the whole file. `export` makes a shell variable available to subsequent commands. Use only this fake token with the practice server.

```sh
export DEMO_TOKEN=demo-only
rill run ./collection.json --server "$api" --secret-env token=DEMO_TOKEN --request '/Accounts/Me'
rill run ./collection.json --server "$api" --secret-env token=DEMO_TOKEN --folder '/Accounts'
rill run ./collection.json --server "$api" --secret-env token=DEMO_TOKEN \
  --progress always --report ./results.html --report-format html
unset DEMO_TOKEN
open ./results.html
```

Expect **PASSED** with two request visits in the final run. The report opens locally. Use a fresh report filename for another run.

Paths start at the collection root and names are case-sensitive. An individual request inherits authentication, but earlier login requests outside the selection do not run. See [duplicate names and JSON pointers](CLI-SELECTION.md) and [cookie login chains](CLI-COLLECTIONS.md#cookie-login-chains).

**Optional practice** — Turn the local health request into a saved Rill test. The first command sends it and saves its observed status as the expectation in a new plaintext file. Check the status before reusing it. The next commands list the test and run it by name.

```sh
rill request "$api/health" --save-test ./test.json
rill list --workspace ./test.json
rill run-request 'Ad-hoc request · HTTP 200' --workspace ./test.json
```

When finished, return to the first tab and press **Control-C** to stop the server.

### Bind Postman file attachments

For an upload, run `rill run ./collection.json --dry-run --json` to find file slots. Rill ignores paths embedded in an export. Supply an [attachment manifest](CLI-COLLECTIONS.md#bind-postman-file-attachments) with `--attachments FILE`.

## Use your own server

Replace the example addresses, names and files below. The `.test` addresses are placeholders. Use a test environment where you have permission to send requests. To change folders, type `cd` and a space, drag the folder into Terminal and press Return. `./collection.json` means the file in that folder. Quote paths containing spaces.

```sh
api=https://staging.example.test
rill request GET "$api/health" --no-follow
rill run ./collection.json --env-var "baseUrl=$api" --dry-run --show-origins
```

- **URLs containing `{{baseUrl}}`** use `--env-var "baseUrl=$api"`. Match the exact variable name. Add `--environment-file ./environment.json` for a Postman environment export.
- **Hard-coded URLs** use `--server "$api"` to replace the scheme, host and port while keeping paths and queries. Every selected request can send credentials and data to that one server. Check the selection and preview first. Original variables still need values. HTTPS cannot be downgraded to HTTP.
- **Sending** starts when you remove `--dry-run --show-origins`. A deferred step needs information available only during execution. Preview cannot verify credentials or negotiate TLS.

### Bearer tokens and API keys

Use a trusted HTTPS service. In zsh, enter the token at the hidden prompt. A secret store in CI can set the same variable. Keep real tokens out of command history and JSON files.

```zsh
read -rs 'RILL_SECRET_API_TOKEN?Bearer token> '
```

Press Return after entering the token. For one request, `{{secret:api-token}}` reads `RILL_SECRET_API_TOKEN`. For a Postman file, bind its existing `{{token}}` variable explicitly. Choose the command that matches your API.

```sh
export RILL_SECRET_API_TOKEN
rill request GET "$api/me" -H 'Authorization: Bearer {{secret:api-token}}'
rill run ./collection.json --server "$api" --request '/Accounts/Me' \
  --secret-env token=RILL_SECRET_API_TOKEN
unset RILL_SECRET_API_TOKEN
```

For an API key use your service's header name, for example `-H 'X-API-Key: {{secret:api-token}}'`. For automatic token acquisition and renewal, follow [OAuth client credentials](CLI-OAUTH.md).

### CA trust and mutual TLS from files

An HTTPS certificate error occurs before an HTTP response. Check the hostname, Mac clock and certificate dates. If your team uses a private certificate authority (CA), get its approved CA file. For mutual TLS (mTLS), the server also asks for your client certificate and key.

```sh
rill request GET "$api/health" --ca-cert ./team-ca.pem
rill run ./collection.json --server "$api" --ca-cert ./team-ca.pem \
  --secret-env token=API_TOKEN
rill request GET "$api/health" --ca-cert ./team-ca.pem \
  --ssl-client-origin "$api" --ssl-client-p12 ./client.p12 \
  --ssl-passphrase-file ./passphrase.txt
```

The middle command assumes your secret store supplies `API_TOKEN`. The CA file replaces system roots. Add `--include-system-roots` if you need both. Keep verification enabled. See [TLS errors](CLI-TLS-DIAGNOSTICS.md) or [PEM keys and multiple identities](CLI-COLLECTIONS.md#ca-trust-and-mutual-tls-from-files).

## Run saved tests

Use these commands for requests already in Rill. Saved commands use the **default** Mac workspace unless you pass `--workspace FILE`. Switching workspaces in the Mac app leaves the CLI default unchanged. List your requests and search by name first.

```sh
rill list
rill search Health
```

Check the request and collection names, destination and saved environment. Replace the examples with your names or IDs. The next two commands send traffic.

```sh
rill run-request Health --environment Staging
rill run-collection Smoke --environment Staging --detail
```

Add `--workspace ./workspace.json` for a specific workspace, `--auth-profile NAME` or `--tls NAME` for saved profiles, or `--server ORIGIN` to change the destination. macOS may prompt for Keychain access. For a [native file run](CLI-COLLECTIONS.md#run-a-native-rill-file) without Keychain, try `rill run ./workspace.json --format native --collection Smoke --dry-run`.

## Terminal run experience

Watch each completed attempt and its HTTP status. Runs normally stop on the first failure. Use `--continue-on-failure` to continue, `--detail` for individual checks, `--progress never` for a final summary or `--json` for automation. See [progress, retries and reports](CLI-REFERENCE.md#terminal-run-experience).

Run `echo $?` immediately after a command to see its exit code.

| Code | Meaning for `request` and test runs |
|---|---|
| 0 | Success |
| 2 | Invalid input or configuration |
| 3 | Connection, TLS or runtime failure, or a non-2xx response to `request` |
| 4 | A test run failed a check. Without explicit checks, expect HTTP 2xx. |
| 130 | Cancelled with Control-C |

## Troubleshooting

| Symptom | Check |
|---|---|
| Command missing or option unknown | Run `type -a rill` and `rill --version`. Check for an old alias or another installation earlier on PATH. |
| File missing | Run `pwd` to see your current folder and `ls` to list its files. |
| Missing variable | Check spelling, capitalization and whether the variable was exported in this tab. |
| Script blocked | Run `rill preflight ./collection.json --script-inventory --detail`. [Supported translation](CLI-COLLECTIONS.md#offline-collection-preflight) covers a limited subset. |
| HTTP 401 or 403 | The server responded. Check the token, permissions, scope and target environment. |
| TLS failure | Check the [certificate diagnostic](CLI-TLS-DIAGNOSTICS.md) before changing trust settings. |

Still stuck? [Ask a question or report a CLI bug](../SUPPORT.md#if-a-terminal-command-failed). Keep credentials, workspace files and private hostnames out of public posts.

## HTTPie-style terminal commands

### Building requests

`rill http --offline :8080/items name=Notebook quantity:=2` previews an HTTPie-style request. These commands can print raw credentials and bodies. They have [separate syntax](CLI-REQUESTS.md#building-requests) and [exit codes](CLI-REQUESTS.md#output-and-automation).
