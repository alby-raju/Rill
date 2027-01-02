# Reproducible runs and investigation

[← Handbook](README.md) · [Run a collection](CLI-COLLECTIONS.md) · [Reports and CI](#reports-and-ci) · [Reproduce a run](#reproduce-a-run-from-offline-html) · [Compare reports](#baseline-versus-current)

**Source version** · Rill 1.5.0 (build 23)

Rill runs API tests and compares reports locally on macOS. Start with the [CLI practice collection](CLI.md#run-your-first-collection) if you need a test server. Use [offline HTML](#reproduce-a-run-from-offline-html) to repeat a failed run or [compare two runs](#baseline-versus-current) to see which results changed. The native runner does not execute imported JavaScript or upload reports to a hosted service.

## Share a reproduction recipe

Use the 1.3.1 CLI with `--report-format recipe` for a small JSON handoff. This command sends requests. Review the destination and selection with a dry run first.

```sh
rill run collection.json --request-pointer /item/0 \
  --secret-env token=MY_TEST_TOKEN --report recipe.json --report-format recipe
```

The recipe contains the Rill version, a command template with input placeholders, notes, the expected pass or fail verdict and attempt states in order. It omits actual file paths, endpoints, secret bindings, response payloads and header values. Inspect identifiers and seed settings before sharing. A Postman position can refer to a different request after reordering.

On the second machine, use the same project revision. Review the template as text. Supply fresh local bindings and check the selection and destination offline before sending. Compare the result with `expectedPassed` and `expectedStates`. Do not evaluate a received template as a script. The recipe requires no private comparison snapshot.

### Find the first change

In `report-diff --json`, `firstObservedDifference` identifies the first changed visit in current execution order. If only visits disappeared, it shows the first removal in baseline order. The full list remains sorted by ID. A difference alone cannot establish the cause.

Use `--evidence` on the live run to inspect `firstSkippedCapture`. Match `observedReaderIDs` to later attempts and check `incomplete` before drawing conclusions. A later read after a skipped capture can explain a failure. To test that explanation, fix the producing check and repeat the same selection. Ordinary saved reports cannot recover that trace.

## One reviewed configuration

`run COLLECTION --config run-config.json` reads a version 1 file containing option defaults. The collection operand remains explicit. Options are strings or, for repeatable `env-var`, arrays of strings; flags are booleans. Unknown keys/options, recursive configs, invalid types, unsupported versions, files over 64 KiB and excessive nesting fail before traffic.

```json
{
  "kind": "rill.run-config",
  "schemaVersion": 1,
  "options": {
    "environment-file": "./environment.json",
    "seed": "42",
    "seed-time": "1735689600",
    "deadline": "120",
    "retries": "1",
    "report": "./results/run.json",
    "report-format": "json"
  },
  "flags": {
    "cookies": true,
    "github-annotations": true
  }
}
```

Save the example as `run-config.json` beside your Postman collection (`collection.json`) and environment export (`environment.json`). Run these commands from that folder. The first run checks the plan offline. Review every origin before the second run sends requests.

```sh
mkdir -p results
rill run ./collection.json --config ./run-config.json --dry-run --show-origins
rill run ./collection.json --config ./run-config.json --progress always
```

For a smaller reproduction, add `--request '/Accounts/Me'` to both commands, substituting your own [exact request path](CLI-SELECTION.md). You can store one selector (`request`, `request-pointer`, `folder` or `folder-pointer`) in the config's `options`. A selector on the command line replaces it. Keep `--dry-run`, `--show-origins`, `--server`, `--secret-env` and inline [OAuth](CLI-OAUTH.md) options on the command line. Use matching destination and authentication settings when previewing and sending. A preview cannot prove that a credential or certificate will work. A deferred step needs data available only at execution.

CLI options override defaults. Repeatable config variables precede CLI variables, so the last explicit value wins. File destinations and environment/data/TLS inputs supplied by a config resolve relative to that config. Paths supplied on the CLI and the collection operand resolve relative to the working directory. No shell expansion, environment interpolation or config discovery occurs. Native inputs use `format: "native"` plus native collection/environment selection; format-specific restrictions remain enforced.

`--fail-fast` explicitly overrides a config's continue-on-failure choice, and `--continue-on-failure` overrides a config's fail-fast choice. Contradictory explicit policies reject. A true CLI flag takes precedence over a false config default; there is no generic `--no-FLAG` inversion. Configs are plain text and can specify entered values, insecure TLS or overwrite behavior: review them before use. Prefer process secrets/passphrase files to storing credentials inline. Output validation protects the config itself along with collection, environment, data and TLS inputs.

## Deterministic templates and execution deadlines

`--seed UINT64` scopes the versioned **SplitMix64-v1** generator to this run's task tree. `$uuid`, `$email` and `$randomInt lower upper` consume a reproducible sequence; UUIDs retain their version/variant bits. `$timestamp` uses `--seed-time EPOCH`, defaulting to zero. Seed time requires a seed and ranges from epoch 0 through 253402300799. Integer bounds include the complete signed 64-bit range with rejection sampling. The unseeded behavior remains unchanged; no process RNG or system clock is modified.

Generation order follows execution and substitution order, including retries and branches. Offline preparation does not consume the execution generator. To reproduce values, keep the same inputs, traversal, options, engine version and generator version. Independent concurrent runs have separate generators; arbitrary concurrently scheduled work inside one seeded scope is not promised a fixed consumption order. These are synthetic fixture values, not cryptographic secrets or a promise to match Newman's random generator.

`--deadline SECONDS` sets a monotonic execution deadline from 0.01 through 86400 seconds, including request work and pacing/retry delays. Request `--timeout` remains separate. On expiry the runner cancels active work, stops retries/traversal, marks unvisited steps, and reports `timedOut: true`; it cannot pass. Deadline failures exit 3. User cancellation remains cancellation (exit 130). Preparation and report/export I/O sit outside this execution deadline. Cancellation is cooperative; finite native scripts retain their own operation/time budgets and may finish their bounded work before unwinding.

## Reports and CI

`--progress always` prints each completed attempt to stderr while a run is in progress. The final summary goes to stdout. Use `--progress never` for a summary alone. `--quiet` and `--json` suppress live progress. Treat request names in terminal output and origins shown by `--show-origins` as private. See [terminal output](CLI-REFERENCE.md#terminal-run-experience).

JSON exports identify `kind: "rill.run-report"`, `schemaVersion: 1`. Existing outcome fields and computed `passed` remain. Optional failure kinds distinguish assertions, configuration, authentication/TLS/contracts, transport, request timeout, execution deadline, cancellation and resource limits. Runtime strings, arbitrary expected/actual values, labels, URLs, bodies, headers and fingerprints remain excluded from ordinary exports. Safe actual status/check counts and timing remain available. For TLS failures, use the [certificate diagnostics](CLI-TLS-DIAGNOSTICS.md) to distinguish trust, hostname and client-identity problems.

`--report events.ndjson --report-format ndjson` writes version 1 `rill.run-event` records: `started`, ordered `attempt` records (including retries/unvisited steps), then `finished`. Sequence numbers, final flags, request IDs and structural source pointers support machine processing. This is an **atomic end-of-run export**, not a live stream. The CLI encodes redacted events in bounded chunks and publishes the report after the final event. Existing reports require `--overwrite`. An interrupted run can still export its complete unsuccessful report. The JSON allowlist and 32 MiB export budget also apply to NDJSON. JSON/JUnit/Markdown/Allure/HTML remain supported.

Offline HTML adds source-group navigation, failure kinds, state/request filters, per-attempt timings and a reproduction command. It remains self-contained with a hash-pinned script and no remote assets. Structural JSON pointers replace private folder labels and file paths.

`--github-annotations` emits at most 100 safe final-failure annotations on stderr. Recovered retry attempts do not produce error annotations. An unsuccessful empty/cancelled/exhausted run still has a summary annotation. Identifiers, fixed failure kinds, status and iteration/attempt counts are allowed; response content, labels and raw errors are not. `--quiet` suppresses annotations.

## Inspect run evidence

Add `--evidence` **before running** to keep a redacted account of the decisions Rill observes. The example sends the selected requests. Verify the destination first. Use a private directory and fresh filenames because the shell opens the redirected file before Rill starts.

```sh
rill run ./workspace.json --format native --evidence --json \
  --report ./results.json 2> ./run.stderr
```

The usual summary stays on stdout. At report time Rill writes one JSON line to stderr in place of progress. It has `kind` set to `rill.run-evidence` and `schemaVersion` set to `1`. Errors can also write text to stderr, and a run blocked before execution can have no diagnostic. Check the exit status and validate the record type before reading it. See [supported commands and flags](CLI-REFERENCE.md#terminal-run-experience).

- Match a finding to an attempt by `id`. Use `sequence`, `iteration`, `attempt` and `requestID` to distinguish retries and repeated visits. `dispatched` records a local handoff. If a POST received no reply, verify server state before retrying to avoid a duplicate.
- For example, an Orders POST that expected 201 and received 202 can fail a status check and skip its capture. If execution continued, a GET read with the same binding slot and a matching `skippedCaptureAttemptID` shows which earlier value source it used. A subsequent 404 alone cannot explain the server's reason. Slots are meaningful only within that run.
- Native assertions can include rule IDs. Translated tests have separate rule kinds. Hooks and translated writes can make the source unknown. Check `incomplete` on each attempt and `omittedAttempts` on the run. Recording stops at 2,000 attempts or 16,384 combined attempt, rule, read and capture records. A single diagnostic is limited to 8 MiB.
- Treat diagnostics as private metadata. They can reveal UUIDs, check types, HTTP statuses, relationships among steps and the use of secret references. Variable names and values, credentials, URLs, payloads, headers, selectors and raw errors stay out of the diagnostic.

To inspect **existing reports offline**, run `rill report-diff ./before.json ./after.json --metadata-only --evidence --json`. It emits two diagnostic lines on stderr in input order. Both inputs must declare `native-id-v1`, as native file reports do. Confirm that both files represent the intended requests. Postman positions and inputs without a declared identity format are rejected in this mode. A saved workspace run can produce a live diagnostic even if its report lacks that declaration.

Ordinary reports and raw comparison snapshots omit the decision trace. Offline diagnostics have an empty `attempts` array and summarize only the recorded outcomes in `findings`. Keep the original reports for [comparison](#baseline-versus-current). `report-diff` cannot read the diagnostic itself.

## Reproduce a run from offline HTML

Choose **Copy command** in an HTML report, or copy the visible text when clipboard access is unavailable. The report keeps the original selection and effective execution settings, including retries, pacing, deadlines, deterministic seeds, translation and cookie use. It omits output and overwrite options. Rill builds the command from typed fields captured at execution time. A report exported without those fields says that replay instructions are unavailable.

For example, a report from a nested Postman folder might show the following command.

```sh
rill run "${RILL_COLLECTION:?}" --format postman --folder-pointer /item/1/item/0 --environment-file "${RILL_ENVIRONMENT_FILE:?}" --cookies --iteration-data "${RILL_ITERATION_DATA:?}" --iteration-data-format csv --seed 42 --deadline 60.0
```

Use Bash or Zsh. Review the command and set the required shell variables locally. The quoted expansions preserve spaces and stop if any required input is empty or missing. Supply the same files, credentials and Rill version. Append `--dry-run --show-origins` to file runs to check the plan before sending real requests. Service state, unseeded dynamic templates and clock-dependent checks can still change the outcome.

- **Postman** uses original, zero-based item indices. `--folder-pointer /item/1/item/0` selects the first child folder of the second top-level item. The option accepts 1–32 levels of canonical unsigned decimal indices and requires a folder at every step. Both `preflight` and `run` preserve ancestor settings and scripts. For one request, `--request-pointer /item/1/item/0` requires the last item to be a request and all its ancestors to be folders. Use only one selector. A command-line selection supersedes the config selection. Moving or reordering items can change which requests run.
- **Native files and saved workspaces** use UUIDs for selected collections, requests, environments and profile overrides. Contract batches preserve every explicitly selected request in workspace order, including requests skipped after a failure. A complete source selection omits `--request-id`. File runs use the original process secrets. Saved commands can use Keychain.
- **Desktop exports** preserve the settings at run start, with a separate command per matrix environment. `run-collection --all-saved --workspace FILE` includes unfiled requests in workspace order and requires an explicit workspace. Saved `run-request`, `run-collection`, `run-folder` and `contract-check` support `--cookies` and `--execution-limit N` (1–10,000 attempts). Each replay uses its own empty cookie jar when enabled. Matrix commands reproduce each environment independently.
- **Temporary overrides** use numbered `RILL_OVERRIDE_1`, `RILL_OVERRIDE_2` and subsequent variables. Each holds one complete `KEY=value` argument in order, including `KEY=` for an empty value. CLI arguments may be visible to other processes. For config-supplied overrides, set `RILL_OVERRIDES_CONFIG` to a new version 1 file containing only the original `options.env-var` array. This keeps those values out of process arguments and avoids repeating previous file writes. If expansion would exceed 512 arguments, the report requests the combined override list in config order followed by CLI order.
- **Server and process secrets** use `RILL_SERVER` for the original server override and `RILL_BINDING_1`, `RILL_BINDING_2` and so on for Postman mappings. For example, set `RILL_BINDING_1='token=API_TOKEN'` and supply `API_TOKEN` separately through the process environment. A [server override](CLI-COLLECTIONS.md#server-overrides-and-process-secrets) changes the destination for every selected request. Check the new recipient before sending credentials.
- **OAuth** requests the original endpoint, API origin, client ID and secret name through `RILL_OAUTH_ENDPOINT`, `RILL_OAUTH_ORIGIN`, `RILL_OAUTH_CLIENT_ID` and `RILL_OAUTH_CLIENT_SECRET_NAME`. For a name such as `orders-ci`, supply the secret separately in `RILL_OAUTH_SECRET_ORDERS_CI`. Restore `RILL_OAUTH_SCOPE`, `RILL_OAUTH_CLIENT_AUTH` and `RILL_OAUTH_CA_CERT` when the command asks for them. Review the HTTPS token endpoint independently of the API origin.
- **TLS and attachments** use placeholders for files, manifests and client origins. Use the exact original HTTPS origin for `RILL_SSL_CLIENT_ORIGIN`. The command omits permission to disable TLS verification. A warning identifies runs that allowed insecure TLS. Review trust settings again before proceeding.

## Baseline versus current

For status, check counts, retries and timing, keep ordinary JSON reports and compare them offline. Use a fresh output name for each run. Run the second `rill run` command after the change you want to investigate.

```sh
mkdir -p results
rill run ./collection.json --config ./run-config.json --report ./results/baseline-report.json
rill run ./collection.json --config ./run-config.json --report ./results/current-report.json
rill report-diff ./results/baseline-report.json ./results/current-report.json --metadata-only --json
```

For body and header comparison, plan ahead. **Raw snapshots can contain credentials and private data.** Save them only in a protected folder outside source control. The commands below send two new runs and keep their ordinary reports separate.

```sh
mkdir -p results
rill run ./collection.json --config ./run-config.json \
  --report ./results/first.json --comparison-output ./results/baseline.raw
rill run ./collection.json --config ./run-config.json \
  --report ./results/second.json --comparison-output ./results/current.raw
rill report-diff ./results/baseline.raw ./results/current.raw --json
```

For local inspection, `rill report-diff ./results/baseline.raw ./results/current.raw --raw-html-diff ./results/private-diff.html` writes a private HTML comparison. It includes JSON paths and abbreviated values. Keep this file with the raw snapshots. The option requires snapshots and cannot be combined with `--metadata-only`.

Use distinct report destinations or the explicit `--overwrite` policy when repeating the run. Snapshot format is `kind: "rill.run-snapshot"`, `schemaVersion: 1`. Raw snapshots omit variable maps and credential providers. Outside explicit snapshot runs, header capture is off by default. Snapshot capture budgets response bodies to 8 MiB total, headers to 4 MiB total/64 KiB per attempt/100 fields, with explicit omission metadata. Portable snapshot/report inputs are capped at 32 MiB. No listener or traffic starts when comparing files.

`report-diff` compares final attempts per request/iteration/visit, preserving repeated branch visits and retry-count changes. It reports before/after state, status, safe check counts, timing, missing visits, normalized body/header changes and structural JSON drift. Snapshot values and response-key names are not echoed in the comparison output. Ordinary version 1 reports can be compared with `--metadata-only`; payload/header equality is then explicitly outside scope. Older unversioned exports must be regenerated for this command.

Native file runs match persisted request IDs. Postman file runs now derive IDs from original structural item pointers, preserving identity under exact request or folder selection and repeated loading. These positional IDs are deliberately independent of labels, URLs and credentials. Compare the **same logical file**: inserting/reordering/moving Postman items changes positional identities, and unrelated collections can have identical item pointers. Reports do not prove that two supplied inputs are the same collection.

Rules:

- JSON object order and numeric spelling are normalized; string values and property names retain exact UTF-8 identity. Array order matters for value comparison. Structural drift compares object keys/types and sets of array element shapes, not cardinality or full JSON Schema conformance.
- Repeat `--ignore-json /escaped/pointer` to omit selected subtrees from both value and shape comparison. Use `~1` for `/` and `~0` for `~`; invalid escapes reject. An empty pointer explicitly ignores the whole JSON document. Ignore rules can hide real changes, so keep them reviewed with the config/workflow.
- Header names normalize to lowercase; values remain exact, duplicates/order normalize as a sorted multiset. Date, Server and Content-Length are ignored by default. Add `--ignore-header NAME`, or use `--strict-headers` to remove those defaults.
- A latency regression exceeds **both** the percentage threshold (`--latency-percent`, default 20) and absolute increase (`--latency-floor` milliseconds, default 10). These are per-visit samples, not statistically significant performance conclusions.
- Complete non-JSON bodies compare by bytes; schema drift is unavailable for them. Missing/truncated/omitted data is unknown. JSON comparison is bounded to 8 MiB/body, 128 levels, 100,000 values and 1,000 retained differences; structural variants are bounded to 100 per array and shape work to 200,000 nodes per pair.

Exit 4 means observed drift; exit 2 means invalid/incompatible input or an incomplete comparison without observed drift; exit 0 means complete equality **under the selected rules and scope**. `changed` and `complete` are separate machine fields. Output also records metadata-only scope, ignore-rule counts and latency thresholds; raw pointer/header rule text is omitted and should stay with the reviewed invocation/config. Full comparison requires captured bodies/headers and available check sets; metadata-only mode does not turn omitted checks into evidence of equality. Arbitrary assertion values and detailed payload-value diffs remain outside redacted file comparison; the native response inspector supports explicit local value inspection.

A [GitHub Actions example](examples/run-api-checks.yml) builds the exact checkout, passes native named secrets through environment variables, applies a deadline and uploads only the redacted report. Supply its referenced workspace/config and review destinations before copying it into a workflow. File-based mTLS remains supported through the [CLI TLS inputs](CLI-COLLECTIONS.md#ca-trust-and-mutual-tls-from-files); provision certificates/passphrases as bounded CI files, not command text. No credentials require an interactive Keychain prompt for file runs.

The [roadmap](../ROADMAP.md) retains independent/installed acceptance and broader performance work. Synthetic fixture tests do not establish general service interoperability or release readiness.
