# Get started with the Rill CLI on Mac

[Handbook](https://github.com/alby-raju/Rill/blob/main/docs/README.md) · [Command reference](CLI-REFERENCE.md) · [MCP setup and use cases](CLI-AGENTS.md#connect-a-local-mcp-client) · [Troubleshooting](#troubleshooting)

Use Terminal to send a request, run a collection and open a test report. The practice API runs entirely on your Mac. You need no account, credentials or external server.

| I want to… | Start here |
| --- | --- |
| Try Rill from the Mac app or standalone ZIP | [Preview a request](#preview-a-request-with-the-bundled-cli) or [install the command](#installation-and-discovery) |
| Run a project from a coding agent | [Connect a local MCP client and preview a run with Rill 1.3.0](CLI-AGENTS.md) |
| Practice with sample data | [Start a local server](#start-a-local-practice-server) → [Send a request](#send-one-http-request) → [Run a collection](#run-your-first-collection) |
| Build a request from a URL | [Request options](CLI-REQUESTS.md) · [HTTPie-style commands](#httpie-style-terminal-commands) |
| Test my own API | [Set the server](#use-your-own-server) · [Tokens and keys](#bearer-tokens-and-api-keys) · [Certificates](#ca-trust-and-mutual-tls-from-files) |
| Run tests I already have | [Postman JSON](CLI-COLLECTIONS.md#direct-postman-v2-file-runs) · [Exported Rill file](CLI-COLLECTIONS.md#run-a-native-rill-file) · [Saved workspace](#run-saved-tests) |
| Understand a failure | [Read the summary and exit code](#terminal-run-experience) · [Compare reports](https://github.com/alby-raju/Rill/blob/main/docs/RUN-INVESTIGATION.md) |

## Preview a request with the bundled CLI

If Rill is in **Applications**, you can try the CLI before installing the shorter `rill` command. Press ⌘Space, type `Terminal` and press Return. Paste these two lines.

```sh
/Applications/Rill.app/Contents/Helpers/rill --version
/Applications/Rill.app/Contents/Helpers/rill request GET https://example.test/health --offline
```

Look for your version, `"method" : "GET"` and `"sendsRequests" : false`. Rill prepared the request without connecting to the example address.

## Installation and discovery

Check **Apple menu → About This Mac** for Apple silicon and macOS 15 or later. Choose **one** [download](https://github.com/alby-raju/Rill/releases/latest). The first command previews the change. The second creates a link in `~/.local/bin` so you can type `rill`.

### Mac app

Drag Rill from the disk image to **Applications**. In Terminal, run these commands.

```sh
/Applications/Rill.app/Contents/Helpers/rill install --dry-run
/Applications/Rill.app/Contents/Helpers/rill install
```

### Standalone CLI

Unzip the archive and move the whole folder somewhere permanent. Keep `bin`, `Resources` and `Frameworks` together. In Terminal, type `cd` followed by a space, drag the folder from Finder into Terminal and press Return.

```sh
./bin/rill install --dry-run
./bin/rill install
```

**Try the bundled demo.** From the extracted folder, run `bash demo-cli.sh`. Four requests pass. A deliberately wrong token then produces HTTP 401, one retry and exit code 4 for that test. The script checks the result and stops the temporary server. From a source checkout with a packaged app, use `bash scripts/demo-cli.sh`.

### Make the command available in every tab

Keep the app or CLI folder in place. The installer leaves existing files and shell settings alone. To use a different directory, add `--bin-dir DIRECTORY` to the install commands.

If the installer prints an `export PATH` line, paste it into the current tab. This tells the shell where to find `rill`. For future tabs in zsh, add that same line once to `~/.zshrc`. With the default directory, you can use this line.

```zsh
export PATH="$HOME/.local/bin:$PATH"
```

Check the active command and its available options.

```sh
command -v rill
rill --version
rill doctor
rill help run
```

Look for the intended path and the `--request` and `--server` options. A missing `protoc` warning affects compiling gRPC schemas. HTTP tests still work. See [shell completions and source builds](CLI-REFERENCE.md#installation-and-discovery).

## Start a local practice server

Use two Terminal tabs. **Tab 1** serves the example replies. **Tab 2** sends requests and runs tests. These examples use zsh, the default Mac shell.

### Tab 1 · Start the server

Paste the whole block. It creates a temporary folder and defines four replies. The last route handles a missing or incorrect token.

```sh
cd "$(mktemp -d)" && cat > routes.json <<'JSON'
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

Rill picks a free port. Copy the **entire address** it prints, such as `http://127.0.0.1:54321`. Leave this tab running.

### Tab 2 · Set the address

Press ⌘T. Paste these lines, then enter the address from Tab 1 at the prompt. This tab gets its own temporary folder for the test files.

```zsh
cd "$(mktemp -d)"
read -r 'api?Paste the local server address here and press Return> '
```

Keep using Tab 2 for the next two sections. If you restart the server, repeat this step with its new address.

<a id="ad-hoc-http-requests-development-source"></a>

## Send one HTTP request

Use the [address from Tab 1](#start-a-local-practice-server) stored in `$api`. The first command previews the request. The next two contact your local server.

```sh
rill request GET "$api/health" --offline
rill request GET "$api/health"
rill request POST "$api/orders" --json-field 'item=Notebook' --json-field 'quantity:=2'
```

| Command | What to look for |
| --- | --- |
| Offline preview | `"sendsRequests" : false` |
| `GET /health` | HTTP **200** and a two-byte reply, `ok` |
| `POST /orders` | HTTP **201**. The sample server returns `created` without storing the order. |

By default, `request` prints a summary. Add `--json` for automation or `--body-stdout` for the raw reply. Raw output can expose secrets. See [request options and downloads](CLI-REQUESTS.md#ad-hoc-http-requests).

## Run your first collection

Start the [practice server](#start-a-local-practice-server) first. In Tab 2 you'll check two requests together, one public and one with a bearer token. The example uses Postman v2.1 JSON and a placeholder host that you'll replace at run time.

### 1. Create the file

Paste this entire block into the temporary folder in Tab 2.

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

### 2. Check the file and destinations

```sh
rill preflight ./collection.json --secret-env token=DEMO_TOKEN
rill run ./collection.json --server "$api" --secret-env token=DEMO_TOKEN --dry-run --show-origins
```

Look for **2 requests** and **0 blockers** in preflight. In the run plan, confirm both steps point to the local address. Neither command sends traffic or reads `DEMO_TOKEN`. A **deferred** check needs information that will be available during the run.

### 3. Test one request

Supply a fake token for this command only. The server expects `demo-only` and replies **200**.

```sh
DEMO_TOKEN=demo-only rill run ./collection.json --server "$api" \
  --secret-env token=DEMO_TOKEN --request '/Accounts/Me'
```

Try changing `demo-only` to `wrong` in that command. Expect HTTP **401** and a failed check. Run `echo $?` immediately afterward to see exit code **4**.

To run the folder, replace `--request '/Accounts/Me'` with `--folder '/Accounts'`. Paths are case-sensitive. A selected request inherits its parent settings, but earlier login steps outside the selection do not run. See [selecting a request](CLI-SELECTION.md) and [cookie login chains](CLI-COLLECTIONS.md#cookie-login-chains).

### 4. Run both requests and open the report

```sh
DEMO_TOKEN=demo-only rill run ./collection.json --server "$api" \
  --secret-env token=DEMO_TOKEN --progress always \
  --report ./results.html --report-format html && open ./results.html
```

Look for **PASSED** and two passing **Request visits**. The [HTML report](CLI-COLLECTIONS.md#offline-html-reports) opens locally. Choose a fresh report filename for each run.

<details>
<summary><strong>Optional · Save the health check as a Rill test</strong></summary>

The first command sends the request and saves the observed status as the expectation in a new plaintext file. Confirm the response was 200 before reusing it. The next commands list the test and run it by name.

```sh
rill request "$api/health" --save-test ./test.json
rill list --workspace ./test.json
rill run-request 'Ad-hoc request · HTTP 200' --workspace ./test.json
```

The saved URL uses this server's current port. Read about [portable tests and their limits](CLI-REQUESTS.md#ad-hoc-http-requests) before saving real data.

</details>

**Finish the exercise.** Return to Tab 1 and press Control-C to stop the server. Keep any files you want to reuse before leaving the temporary folder.

## Use your own server

In Terminal, switch to the folder containing your collection. Replace `https://staging.example.test` with an approved test server. Include only the scheme, host and optional port.

```sh
api=https://staging.example.test
rill request GET "$api/health" --no-follow
```

The second command sends a request and stops at the first response. For a collection, choose the preview that matches your URLs.

| Your collection uses… | Preview the destinations |
| --- | --- |
| A variable such as `{{baseUrl}}` | `rill run ./collection.json --env-var "baseUrl=$api" --dry-run --show-origins` |
| A Postman environment export | `rill run ./collection.json --environment-file ./environment.json --dry-run --show-origins` |
| Fixed URLs that should all go to one server | `rill run ./collection.json --server "$api" --dry-run --show-origins` |

**Check every destination before sending.** `--server` replaces the scheme, host and port of every selected HTTP request. Paths and queries stay intact. The chosen server receives the requests’ data and credentials. Original variables must still resolve and HTTPS cannot be downgraded to HTTP. A preview cannot verify credentials or negotiate TLS. Remove `--dry-run --show-origins` when ready to send.

### Bearer tokens and API keys

Use a trusted HTTPS service and keep real tokens out of shell history and JSON files. In zsh, run this command, type the token at the hidden prompt and press Return.

```zsh
read -rs 'RILL_SECRET_API_TOKEN?Bearer token> '
```

Run `export RILL_SECRET_API_TOKEN` in the same tab, then choose **one** method. Your CI secret store can supply the variable directly.

| Input | Command |
| --- | --- |
| Bearer header | `rill request GET "$api/me" -H 'Authorization: Bearer {{secret:api-token}}'` |
| API key header | `rill request GET "$api/me" -H 'X-API-Key: {{secret:api-token}}'` |
| Postman variable `{{token}}` | `rill run ./collection.json --server "$api" --request '/Accounts/Me' --secret-env token=RILL_SECRET_API_TOKEN` |

Replace the header name or request path as needed. Run `unset RILL_SECRET_API_TOKEN` when finished. For automatic token acquisition and renewal, follow [OAuth client credentials](CLI-OAUTH.md).

### CA trust and mutual TLS from files

If your team uses a private certificate authority (CA), get its approved CA file and use it to verify the server.

```sh
rill request GET "$api/health" --ca-cert ./team-ca.pem
```

For mutual TLS, the server also requests a client identity. This example uses a password-protected PKCS#12 file scoped to your server.

```sh
rill request GET "$api/health" --ca-cert ./team-ca.pem \
  --ssl-client-origin "$api" --ssl-client-p12 ./client.p12 \
  --ssl-passphrase-file ./passphrase.txt
```

The CA file replaces system roots. Add `--include-system-roots` if you need both. Keep verification enabled. See [certificate diagnostics](CLI-TLS-DIAGNOSTICS.md) or [collection runs, PEM keys and multiple identities](CLI-COLLECTIONS.md#ca-trust-and-mutual-tls-from-files).

### Bind Postman file attachments

Run `rill run ./collection.json --dry-run --json` to find upload slots. Rill ignores local file paths inside an export. Supply an [attachment manifest](CLI-COLLECTIONS.md#bind-postman-file-attachments) with `--attachments FILE`.

## Run saved tests

Saved commands use the **Default workspace** even if you switched workspaces in the Mac app. Add `--workspace ./workspace.json` to each command for a specific file. List the saved names and IDs first.

```sh
rill list
rill search Health
```

Review the destinations and environment in the app. Replace the names below with yours, or use IDs for duplicate names. These commands send traffic and may prompt for Keychain access.

```sh
rill run-request Health --environment Staging
rill run-collection Smoke --environment Staging --detail
```

Use `--auth-profile NAME` or `--tls NAME` for saved profiles, or `--server ORIGIN` to change the destination. For a [native file run](CLI-COLLECTIONS.md#run-a-native-rill-file) without Keychain, preview with `rill run ./workspace.json --format native --collection Smoke --dry-run`.

## Terminal run experience

**Request visits** counts the final result of each visit. **Checks (all attempts)** includes retries. A recovered retry can leave a failed check in the totals even when the run passes.

Runs normally stop at the first failure. Use `--continue-on-failure` to continue, `--detail` for individual checks, `--progress never` to hide live progress or `--json` for automation. See [progress, retries and reports](CLI-REFERENCE.md#terminal-run-experience).

To find out which check failed and whether a later request used an older binding, add [`--evidence`](RUN-INVESTIGATION.md#inspect-run-evidence) to the run. It replaces progress on stderr with a redacted diagnostic. The run still sends the selected requests.

Run `echo $?` immediately after a command to see its exit code.

| Code | Meaning for `request` and test runs |
| --- | --- |
| 0 | Success |
| 2 | Invalid input or configuration |
| 3 | Connection, TLS or runtime failure, or a non-2xx response to `request` |
| 4 | A test run failed a check. Without explicit checks, expect HTTP 2xx. |
| 130 | Cancelled with Control-C |

## Troubleshooting

| Symptom | Check |
| --- | --- |
| Command missing or option unknown | Run `type -a rill` and `rill --version`. Look for an old alias or another installation earlier on PATH. |
| File missing | Run `pwd` to see your current folder and `ls` to list its files. Quote paths containing spaces. |
| Local connection failed | Check that Tab 1 is running and compare its address with `echo "$api"` in Tab 2. |
| Missing variable | Check spelling, capitalization and whether the variable was exported in this tab. |
| Script blocked | Run `rill preflight ./collection.json --script-inventory --detail`. [Translation](CLI-COLLECTIONS.md#offline-collection-preflight) covers a limited subset. |
| HTTP 401 or 403 | Check the token, permissions, scope and target environment. |
| TLS failure | Check the hostname, Mac clock and certificate dates. Read the [TLS diagnostic](CLI-TLS-DIAGNOSTICS.md) before changing trust settings. |

Still stuck? [Report a CLI issue](https://github.com/alby-raju/Rill/blob/main/SUPPORT.md#if-a-terminal-command-failed). Keep credentials, workspace files and private hostnames out of public posts.

## HTTPie-style terminal commands

### Building requests

`rill http --offline :8080/items name=Notebook quantity:=2` previews a POST with a JSON body. These commands can print raw credentials and bodies. See [field syntax](CLI-REQUESTS.md#building-requests), [exit codes](CLI-REQUESTS.md#output-and-automation) and [choosing a sender](TERMINAL-INTEGRATION.md#choosing-a-sender).
