# Command reference

[Start here](CLI.md) · [HTTP requests](CLI-REQUESTS.md) · [Collection files](CLI-COLLECTIONS.md) · [TLS errors](CLI-TLS-DIAGNOSTICS.md) · [OAuth](CLI-OAUTH.md)

Use `rill --help` for syntax and `rill help run` for file options. Run `rill http --manual` for the separate HTTPie-style syntax.

| Goal | Commands |
|---|---|
| [Set up the CLI](#installation-and-discovery) | `install`, `doctor`, `completion`, `help`, `version` |
| [Connect a local MCP client](CLI-AGENTS.md#connect-a-local-mcp-client) | `mcp` |
| [Send an HTTP request](CLI-REQUESTS.md) | `request`, `http`, `https`, `httpie` |
| [Run a JSON file](CLI-COLLECTIONS.md) or [compare workspaces](#compare-two-workspaces-offline) | `preflight`, `run` |
| [Manage a workspace](#workspace-commands) | `init`, `list`, `search`, `collection-import`, `backup`, `restore`, `diagnostics`, `history-diff` |
| [Run saved requests and monitor progress](#terminal-run-experience) | `run-request`, `run-collection`, `run-folder`, `perf` |
| [Acquire a workspace token](CLI-OAUTH.md#save-a-token-for-a-workspace) | `oauth-client` |
| [Try another protocol](#protocols) | `graphql`, `grpc`, `sse`, `ws` |
| [Review before importing](#read-only-project-review) | `project-inspect`, `project-diff` |
| [Manage OpenAPI definitions](#offline-openapi-change-review) | `openapi-list`, `openapi-import`, `openapi-refresh`, `openapi-review` |
| [Check API contracts](#run-a-saved-contract-batch) | `contract-check`, `contract-run` |
| [Create and run local services](#saved-mock-projects) | `mock-generate`, `mock-serve` |
| [Compare two runs](#reproducible-runs-and-comparison) | `report-diff` |
| [Share or version a workspace](#workspace-commands) | `share-serve`, `share-pull`, `git-init`, `git-status`, `git-commit` |
| [Use local extensions](#workspace-commands) | `plugins`, `plugin-enable`, `plugin-disable`, `plugin-template` |

## Installation and discovery

Use [the Mac setup instructions](CLI.md#installation-and-discovery) for the app and standalone ZIP. For a source checkout, use full Xcode with the project's Swift toolchain.

```sh
swift build --product RillCLI
products="$(swift build --show-bin-path)"
"$products/RillCLI" --help
```

The product name avoids conflicts with the app on case-insensitive filesystems. `bash scripts/release-artifacts.sh` produces a local Apple silicon app build and an arm64 CLI archive. After packaging the app, `python3 scripts/package-cli.py` can package the CLI separately. Packaging verifies relocation to a path containing spaces, signatures, a protobuf import and a local request. Keep `Frameworks`, `Resources` and `bin` together. See the [distribution design](https://github.com/alby-raju/Rill/blob/main/docs/adr/0002-distribution-and-clients.md) for the Homebrew evaluation.

```sh
rill doctor --json
rill doctor --workspace ./workspace.json --json
rill help run
rill run --help
```

`doctor` makes no network requests, changes no files and does not read Keychain or process secrets. It reports the bundled compiler's presence and optionally validates one explicit workspace read-only. Missing optional `protoc` is a warning for HTTP-only installations. An invalid explicit workspace exits 2. It does not attest signatures, test credentials, validate every protocol or prove endpoint connectivity. Output omits workspace paths/content.

Choose the matching command to generate static completions for your shell. Create the destination directory first.

```sh
rill completion zsh > ~/.zfunc/_rill
rill completion bash > ~/.local/share/rill.bash
rill completion fish > ~/.config/fish/completions/rill.fish
```

For zsh, add `~/.zfunc` to `fpath` before `compinit`. For bash, source the generated file from your shell configuration. Fish loads its completions directory automatically. The standalone archive includes the same files in `completions`. Completions list commands/options and local files without invoking Rill during tab completion or accessing credentials. Option lists come from the parser. Value suggestions are intentionally generic file suggestions. Bash completion supports macOS's bundled Bash 3.2.

For terminal review of Postman dependencies, an operator-selected file or an Insomnia or HTTPie export, see [review local files](CLI-AGENTS.md#review-local-files). To share an expected result without a private snapshot, use [a run recipe](RUN-INVESTIGATION.md#share-a-reproduction-recipe).

See [coding agent workflows](CLI-AGENTS.md) for the development command `rill mcp --project FILE [--native-approval]`, target discovery and redacted results. CLI workflows using `--expect-plan` require fresh confirmation on an interactive terminal for every run.

## Workspace commands

Create a new workspace and preview a Postman import. Review the counts before adding `--apply`. A saved import can use Keychain. An ordinary `run` needs no import.

```sh
rill init --workspace ./workspace.json
rill collection-import ./collection.json --format postman --workspace ./workspace.json
rill collection-import ./collection.json --format postman --workspace ./workspace.json --apply
rill list --workspace ./workspace.json
rill search Health --workspace ./workspace.json
rill backup --workspace ./workspace.json --output ./backup.json
rill restore ./backup.json --workspace ./workspace.json
rill diagnostics --workspace ./workspace.json --output ./support.json
```

`restore` previews the backup. Add `--apply` to replace the workspace after review. Backups omit credentials. To compare saved history entries use `rill history-diff ID ID` and add `--show-messages` only in a private terminal.

Substitute real IDs, service locations and directories below. Run the sharing commands in separate terminals using the URL printed by the sender.

```
rill run-request REQUEST_ID --workspace ./workspace.json --report ./report.json
rill run-collection COLLECTION_ID --workspace ./workspace.json --iterations 2
rill graphql --endpoint https://example.test/graphql --query 'query { version }'
rill git-init --repo ./portable-workspace
rill share-serve --workspace ./workspace.json --token-file ./share.token
rill share-pull http://127.0.0.1:PORT/workspace --token-file ./share.token --destination ./received.json
```

For command syntax, use `rill --help`. Saved commands default to the desktop’s **Default workspace**, even if you selected a different one in the app. Use `--workspace FILE` to select a separate workspace file. Ad-hoc `request` only reads an explicitly supplied workspace. Use a copy for automation. Selection by name must be unambiguous. IDs avoid duplicate names. Environment inheritance, named secrets, authentication, TLS and runners use RillCore. Insecure TLS profiles additionally require `--allow-insecure` on each invocation. Read-only metadata commands do not need Keychain. Execution and credential-bearing imports may prompt through macOS.

The terminal commands `http` and `https` print raw messages and use [their own exit codes](CLI-REQUESTS.md#output-and-automation). Run commands return 0 on success, 2 for usage or configuration errors, 3 for runtime or transport errors, 4 for failed checks and 130 for cancellation. Ctrl+C cancels owned work. Report flush uses a separate bounded task. Reports support JSON, NDJSON, Markdown, HTML, JUnit and Allure directories. Retry attempts are retained, while recovered retries do not make the final run fail. `--quiet` suppresses normal output. Payloads stay out of ordinary summaries. `--show-messages` explicitly displays stream content and `--output` explicitly saves raw output. Output files are exclusive unless `--overwrite` is supplied. The active workspace cannot be replaced by an output flag.

Imports and API refresh preview by default. `--apply` persists reviewed results. Restore retains a pre-restore copy. Sharing strips bodies, field values, auth/TLS profiles, schemas, hooks and history, but names/hosts/paths remain visible. LAN sharing is explicit plaintext HTTP. Use only a trusted network or a TLS reverse proxy. Tokens are required and are not printed. Review bodies, fields and environment values before committing a Git export. Keychain values and history are omitted. No remote Git commands run.

Extensions use versioned JSON manifests and contain no executable code. Discovery lists stable IDs and services. Enable approves an exact manifest/content hash. Changes invalidate approval. Templates import with fresh IDs, detached profiles and disabled hooks. Mock-route services export validated JSON for the existing mock server. A manifest contains `apiVersion: 1`, `id`, `name`, `version`, and `services` with `id`, `kind` (`requestTemplate` or `mockRoutes`) and a JSON basename in `file`. The service files use Rill's RequestDraft or MockRouteFile encoding. Do not put secrets in extension files.

The CLI leaves Git pushes to the operator. It can renew [inline client credentials](CLI-OAUTH.md) and translate a [finite script subset](https://github.com/alby-raju/Rill/blob/main/docs/SCRIPT-SUBSET.md). It never executes foreign script source. gRPC sends one supplied message then half-closes. The desktop supports interactive streaming. MQTT/AMQP/Kafka remain desktop workbenches. See [features and limits](https://github.com/alby-raju/Rill/blob/main/docs/FEATURES.md) and [release acceptance](https://github.com/alby-raju/Rill/blob/main/docs/RELEASE.md).

## Protocols

Substitute your own service addresses. These commands send traffic and can read the default workspace. Use `--workspace FILE` to select a different workspace.

```sh
rill graphql --endpoint https://api.example.test/graphql --query 'query { version }'
rill ws --endpoint wss://api.example.test/events --send hello --wait 2
rill sse --endpoint https://api.example.test/events --timeout 10
rill grpc --endpoint grpcs://api.example.test:443 --proto ./echo.proto --method example.Echo/Unary --data '{"text":"Hello"}'
```

GraphQL, WebSocket and SSE accept repeated `--header 'Name: value'`, plus `--environment`, `--auth-profile` and `--tls`. GraphQL accepts `--query-file FILE` instead of inline text and `--variables JSON`. For gRPC, use `--metadata 'name:value'`, an optional `--data-file FILE`, and either `--proto FILE` with repeatable `--proto-include DIR` or `--descriptor FILE`. Without a schema, Rill attempts server reflection. gRPC uses system trust. Stream summaries show counts. `--show-messages` exposes transient content.

## Read-only project review

```sh
rill project-inspect './API tests.json' --json
rill project-diff ./before.json ./after.json
```

Inspect native v1, Postman collections and variables, HTTPie Desktop 1.0.0, Insomnia v4 and HAR 1.2 JSON up to 8 MiB per file. See the [migration guide](https://github.com/alby-raju/Rill/blob/main/docs/PROJECT-REVIEW.md) for matching rules and conversion limits. Locations include structural JSON pointers, one-based lines and UTF-8 byte columns. Compare like formats. Native requests match by ID and report moves. Postman items match by position, so reordering can change several entries. Whitespace, object order and equivalent decimal spellings are ignored. Output contains change categories without input values. Exit 4 signals drift and exit 2 signals invalid input. This structural check opens no session and sends no requests. Use preflight for executable compatibility.

## Compare two workspaces offline

Before sending requests after an edit, compare two native Rill workspace files. Rill matches requests by ID and checks for changes to the destination origin, authentication, TLS profiles and variable bindings. It reads the two named files without resolving credentials or sending requests.

```sh
rill preflight ./before.json --compare-workspace ./after.json --json
```

The JSON result includes `inspected`, `partial`, `omitted` and `items`. Findings use zero-based request positions in each file and omit values. For example, `originChanged` means the scheme, host or port changed. Verify the actual destination in Workbench before sending.

Exit `0` means the static comparison completed, even if it found changes. Exit `2` means invalid input or incomplete coverage. Added or removed requests, unresolved inputs, runtime dependencies and the 10,000-request comparison limit can leave gaps. Check `partial` and `omitted` before relying on the results.

Omit `--json` to see the first 20 rows in Terminal or use `--detail` to see all available rows. For structural differences across supported file formats, see [read-only project review](#read-only-project-review).

## Terminal run experience

Use `run-collection --all-saved --workspace ./workspace.json` to include unfiled requests in workspace order. This form requires an explicit workspace and no collection operand. Saved `run-request`, `run-collection`, `run-folder` and `contract-check` accept `--cookies` for an isolated jar and `--execution-limit N` for 1–10,000 attempts.

`run-request`, `run-collection` / `run-folder`, and `contract-check` default to a human summary. Add **`--json`** for automated consumers. Other metadata commands retain JSON. `perf` also defaults to a readable summary. Add `--json` for its complete structured samples.

```sh
rill run-collection Smoke --workspace ./workspace.json
rill run-collection Smoke --workspace ./workspace.json --detail --continue-on-failure
rill run-request Health --workspace ./workspace.json --json
rill perf Health --workspace ./workspace.json --count 100 --concurrency 4 --detail
```

**Saved request checks.** When a saved request has no checks, the CLI requires HTTP 2xx. A 401, 403 or 503 fails the run with exit 4. Set an explicit expected status or assertion when another response is intentional. Saved commands reject unsupported inputs like `--endpoint` and `--header` before sending. Use `--server` to retarget a saved run, or `request` to compose a call with custom headers.

**Live progress.** Each iteration shows the active method and request name, a progress bar, then a permanent line with status, timing and checks for each attempt. Branching flows count visits because their final length can change. Pass, fail and skip have text labels as well as color.

```text
  01  ✓ PASS  GET  Health          HTTP 200    4.6 ms  1/1 checks
  02  ✗ FAIL  GET  Current user    HTTP 401    1.3 ms  0/1 checks

  RILL / RUN   FAILED
                              Total    Passed    Failed
  Request visits                  2         1         1
  Checks (all attempts)           2         1         1
```

The summary shows final request visits, checks across all attempts, retries, recovered visits, skipped/cancelled work, received body bytes and response latency (mean/min/max/nearest-rank p95). A branch may revisit a request. Visits are not unique requests. Branching can change the number of visits from the original plan. A recovered retry passes the visit while its failed checks remain counted in the all-attempt check totals. Request results show up to 30 visits and failure diagnostics show up to 200 terminal failures.

`--detail` shows attempt/iteration, method, saved request name, HTTP status, elapsed time, body size and individual numbered checks, including failed attempts later recovered by retries. Up to 200 attempt records and 50 retained checks per record are displayed. Omissions are explicit. Use `--report FILE` with `--report-format json|ndjson|markdown|html|junit` or `--allure DIRECTORY` for complete results within retention limits. Check labels and runtime values remain omitted because they can contain secrets. Request names are visible metadata. URLs, headers, payloads and raw error strings are never printed by these views. Terminal controls and bidirectional overrides in names are stripped.

Performance reports show throughput, p50/p95/p99 and min/max latency, plus optional per-sample detail. Performance latency includes failed executed samples. Unexecuted/cancelled samples are excluded. Collection response latency includes only attempts that received an HTTP response. Neither report invents timing or success values for missing responses.

Live progress goes to stderr and the final summary goes to stdout. `--progress auto` requires both streams to be terminals and skips `TERM=dumb`. Use `--progress always` in a CI log or `--progress never` for a final report only. `--json` and `--quiet` always suppress live output. `--color auto` respects `NO_COLOR` and `TERM=dumb`. Use `--color always` or `--color never` to override it. Machine JSON stays free of ANSI styling.

**Run evidence.** Add [`--evidence`](RUN-INVESTIGATION.md#inspect-run-evidence) to `run FILE`, `run-request`, `run-collection`, `run-folder` or `contract-check` to write one versioned JSON diagnostic to stderr in place of live progress. Use `--json` separately for the usual summary on stdout. This flag is incompatible with `--quiet`, `--dry-run`, `--github-annotations` and `--progress always`. The offline `report-diff --evidence` variant requires two inputs identified by native request IDs.

### Run a saved contract batch

Use `rill contract-check REQUEST --workspace ./workspace.json` for one linked request with contract validation enabled. For a batch, use the definition ID from `openapi-list` and optional exact request IDs from a review or `list`.

```sh
rill contract-run SOURCE_ID --workspace ./workspace.json \
  --request-id REQUEST_UUID --request-id ANOTHER_UUID \
  --continue-on-failure --report ./contracts.json --json
```

The command sends requests in saved workspace order. Use `--server ORIGIN` to replace the destination for every selected request. Omit `--request-id` to select every saved request linked to the source. The entire selection requires current operation links and enabled contract checks before traffic. Linear hooks and extractions use the shared workflow engine. Hooks containing `next` or `stop` reject before traffic. The default stops after the first failed visit. `--continue-on-failure` runs the remaining visits.

Use `--report-format json|ndjson|markdown|junit|html` with `--report FILE`. The report uses request IDs and redacted outcomes. Existing report files require `--overwrite`. The batch reads saved workspace data and resolves credentials for selected requests as needed. It uses the same assertion, configuration, runtime and cancellation exit codes as other run commands.

## Offline OpenAPI change review

Preview a definition with `rill openapi-import ./schema.yaml --workspace ./workspace.json`. Add `--apply` to import. Get the saved definition ID from `rill openapi-list --workspace ./workspace.json`. After reviewing the candidate, use `rill openapi-refresh SOURCE_ID --workspace ./workspace.json --source ./candidate.yaml` to preview the refresh and add `--apply` to commit it.

```sh
rill openapi-review SOURCE_ID --workspace ./workspace.json --source ./candidate.yaml --json
```

The command reads a local JSON/YAML definition and uses the same plan as refresh. It reports the definition change separately from the planned workspace change, so a changed operation can show `locallyEdited` for its saved request. A removed operation with a locally edited request would keep the request and unlink it. A removed operation without a linked request has no workspace action. Rows identify the HTTP method, linked request ID where present, and one-based operation positions in the baseline and candidate. An empty list means the planner found no operations to review.

Review leaves the original workspace unchanged. With an explicit new output path, generate only added, changed or locally edited operations from the candidate. Removed and configuration-only operations have no generated request. Review endpoints before sending. Start a mock explicitly and point the candidate server URL at its loopback address before generating examples for local replay.

```sh
rill openapi-review SOURCE_ID --workspace ./workspace.json --source ./candidate.yaml --format mock --output ./routes.json
rill mock-serve --project ./routes.json --port 0 --json
# In another shell, after updating the candidate server URL
rill openapi-review SOURCE_ID --workspace ./workspace.json --source ./candidate.yaml --format examples --output ./examples.json
rill contract-run SOURCE_ID --workspace ./examples.json --report ./run.html --report-format html --comparison-output ./baseline.json
```

The examples file contains the candidate definition snapshot and generated requests. It can contain sensitive sample data. Protect the comparison snapshot because it includes raw response data.

Review is offline. Use `--show-messages` to include operation paths in the version 1 JSON report. A successful review exits 0 even if there are changes. `configurationOnly` means the definition snapshot changed while the existing operation fingerprint stayed the same. The classifications describe refresh behavior and can include shared or descriptive changes.

## Saved mock projects

`rill mock-generate ./session.har --from-har --output ./routes.json` converts a bounded HAR 1.2 recording with complete text or base64 responses into a mock project. Use **From HAR** in Local Mocks for the same conversion. Review generated paths such as `/recordings/1` before starting a server. Each entry keeps the method, status, batch ID and source index. Headers and addresses are dropped, JSON keys and values are replaced and other content becomes a placeholder. Review structure and status codes before sharing. Keep the original HAR private.

`mock-generate FILE --output PROJECT [--seed UINT64]` creates a portable mock project from a local OpenAPI or Swagger JSON/YAML file. A seed makes supported schema-derived responses reproducible while retaining explicit examples, defaults and constants. The command does not open a workspace, fetch definitions or start a listener. Existing projects require `--overwrite`. Review generated payloads before sharing them.

`mock-serve --project FILE [--port N] --json` reads the desktop's version 1 project format without opening a personal workspace. `--routes FILE` retains legacy route-array support. Choose exactly one input. Readiness is compact one-line JSON, including the ephemeral loopback port. `--control-stdin` accepts bounded newline-terminated `status`, `reset` and `stop`. EOF stops normally. Ctrl+C/SIGTERM stops and exits 130. See [Local mocks](https://github.com/alby-raju/Rill/blob/main/docs/LOCAL-MOCKS.md) for matching, scenario, file and resource limits. No listener starts implicitly and no LAN bind is available.

## Reproducible runs and comparison

`rill report-diff ./baseline.json ./current.json --raw-html-diff ./private.html` writes a separate offline comparison from raw snapshots. It can expose sensitive paths and abbreviated values. The display is limited to 1,000 changed entries and 1,000 JSON differences. Use a fresh file and keep it private. The flag cannot be combined with `--metadata-only`. A change still exits 4.

Versioned `run --config FILE` defaults, scoped `--seed`/`--seed-time`, `--deadline`, redacted GitHub annotations, NDJSON events and explicit raw `--comparison-output` snapshots are documented in [Run investigation](https://github.com/alby-raju/Rill/blob/main/docs/RUN-INVESTIGATION.md). `report-diff BEFORE AFTER` compares normalized JSON/header/shape, status/check/retry and latency drift. Ordinary redacted reports require `--metadata-only`. Unknown data cannot prove equality. Raw snapshots can contain credentials. They are separate from safe ordinary JSON/HTML exports.
