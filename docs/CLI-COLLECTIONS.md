# Collection files

[Start here](CLI.md) · [HTTP requests](CLI-REQUESTS.md) · [Saved runs and reports](CLI-REFERENCE.md#terminal-run-experience)

| Task | Instructions |
|---|---|
| Check a Postman export without sending | [Preflight](#offline-collection-preflight) or [preview the exact run](#preview-a-file-run-offline) |
| Choose what runs | [One request](CLI-SELECTION.md), [one folder](#run-one-postman-folder) or [a Postman file](#direct-postman-v2-file-runs) |
| Compare two Rill workspaces before sending | [Check changes to destinations, profiles and variables](CLI-REFERENCE.md#compare-two-workspaces-offline) |
| Run an exported Rill workspace | [Native files](#run-a-native-rill-file) |
| Set a service address and protect credentials | [Server overrides and process secrets](#server-overrides-and-process-secrets), [OAuth](CLI-OAUTH.md), [TLS](CLI-COLLECTIONS.md#ca-trust-and-mutual-tls-from-files) |
| Send different values each time | [Globals](#explicit-postman-globals) and [JSON or CSV data](#jsoncsv-iteration-data) |
| Send files or reuse a login | [Attachments](#bind-postman-file-attachments) and [cookie chains](#cookie-login-chains) |
| Review or reuse results | [Run evidence](RUN-INVESTIGATION.md#inspect-run-evidence), [HTML reports](#offline-html-reports) and [environment export](#final-environment-export) |

## Direct Postman v2 file runs

```sh
rill run ./collection.json --environment-file ./environment.json \
  --env-var baseUrl=http://127.0.0.1:8080 --env-var optionalValue= \
  --report ./results.json --report-format json --json
```

The file runner executes the supported Postman v2/v2.1 JSON subset through RillCore, in depth-first source order, without creating a desktop workspace or importing credentials into Keychain. Enabled globals provide fallback values. Collection variables override them, followed by enabled environment-file values, iteration-data rows and repeatable `--env-var` options. The last occurrence wins and empty values are valid. Secret-typed input values stay in a transient in-memory credential provider. Ambient process-secret fallback and personal Keychain credentials are not read by this file-run path.

Before any request, the selected collection, folder or request and supplied environment are checked for static blockers and every supported request is prepared to validate expanded URLs, headers, credentials and resource limits. By default, nonempty foreign scripts, missing or cyclic variables, unsupported transport/import representations and unbound file attachments block the run. Rill ignores file paths stored in the export. Use [deterministic seeds](https://github.com/alby-raju/Rill/blob/main/docs/RUN-INVESTIGATION.md#deterministic-templates-and-execution-deadlines) for reproducible dynamic values during execution.

**Default success policy.** Each executed request receives an HTTP 2xx check and nonempty scripts block the run. With [bounded translation](https://github.com/alby-raju/Rill/blob/main/docs/SCRIPT-SUBSET.md), explicit translated tests take precedence on responses that have them. A passed run does not establish Newman or full Postman compatibility. Status-check failures exit **4**, transport/runtime failures **3**, invalid/blocked inputs **2**, and cancellation **130**. Successful runs exit **0**.

Options reuse `--iterations`, `--delay`/`--retry-delay` (milliseconds), `--retries`, `--continue-on-failure`, `--timeout` (1–300 seconds), `--report`/`--report-format json|ndjson|markdown|junit|html|recipe`, `--allure`, `--detail`, `--quiet` and `--json`. Limits remain 10,000 planned/executed steps with bounded retries, variables and response retention. JSON summaries have `schemaVersion: 1`, `passed`, `cancelled`, `exhausted`, executed `attempts`, `folderSelected`, `requestSelected`, `collectionSelected`, `inputFormat` and optional `iterationDataRows`. Static blockers return versioned redacted preflight checks with `sendsRequests: false`. Argument, file and preparation errors use stderr and exit 2. Ctrl+C flushes an explicitly requested unsuccessful report before exit when possible.

Ordinary reports omit payloads/credentials. `--output FILE` explicitly exports the last received response if retained. If the last response was discarded, Rill reports an export error. Outputs are exclusive unless `--overwrite` is supplied and cannot replace collection/environment/globals/iteration-data/TLS inputs or the desktop workspace. Inputs remain unchanged. Postman multipart and file bodies require [explicit bindings](#bind-postman-file-attachments). Saved-workspace commands remain available separately.

### Server overrides and process secrets

For a Postman collection with a `{{token}}` variable, have your secret store set `API_TOKEN`. Preview one request, send it, then run the whole file. The preview works before the token is available.

```sh
api=https://staging.example.test
rill run collection.json --request '/Accounts/Me' --server "$api" \
  --secret-env token=API_TOKEN --dry-run --show-origins
rill run collection.json --request '/Accounts/Me' --server "$api" \
  --secret-env token=API_TOKEN
rill run collection.json --server "$api" --secret-env token=API_TOKEN \
  --continue-on-failure --report results.xml --report-format junit
```

- **Selection.** Use [an exact request path or JSON pointer](CLI-SELECTION.md), or run a subtree with `--folder /Accounts`. The same selection works with `preflight`. The request inherits its ancestors' authentication. Earlier login steps outside the selection will not run.
- **Destination.** Use `--env-var baseUrl=https://staging.example.test` for an unresolved `{{baseUrl}}`. Use `--server` to replace the scheme, host and port of **every selected HTTP request** after expansion, including hard-coded addresses. Original templates must still resolve. Paths and queries are retained. Supply only an HTTP(S) origin. Explicit Host headers and HTTPS downgrades are rejected. Review multi-service selections carefully because their credentials and payloads will go to the chosen server. File and saved runs accept this option. The OAuth endpoint stays separate.
- **Origin review.** Add `--show-origins` to `run --dry-run` to include the target scheme, host and port for each step, across data rows. Paths, queries and credentials stay hidden. Treat hostnames as private. Dynamic or masked destinations may show `deferred`. Omit this option to keep addresses out of the plan.
- **Process secrets.** Repeat `--secret-env KEY=ENV_NAME` for Postman input variables. Use the name of an environment variable, never its value. Bind each key once and keep it separate from `--env-var`. A value can be up to 1 MiB, with a 4 MiB limit across all bindings. A missing, empty or oversized credential stops execution. Preflight and dry runs only check the declaration. Keep secret values out of names and raw exports. Specify the bindings, `--server` and inline OAuth settings directly on the command line.
- **Authentication and trust.** Use [OAuth client credentials](CLI-OAUTH.md) to acquire and renew tokens automatically during `request` and file `run` commands. Use `--ca-cert company-ca.pem` for private roots and [scoped client identities](CLI-COLLECTIONS.md#ca-trust-and-mutual-tls-from-files) for mutual TLS. See [certificate diagnostics](CLI-TLS-DIAGNOSTICS.md) when a connection fails.

See [terminal progress and summaries](CLI-REFERENCE.md#terminal-run-experience) for output controls, failures and CI usage.

### Offline HTML reports

`--report ./run.html --report-format html` writes a self-contained report with state/request-ID filters, per-attempt checks, retries, HTTP status and relative timing bars. The desktop runner offers **Offline HTML** in its existing export menu. Open the file locally. It requires no server, CDN, network assets or telemetry. A content security policy permits only the report's fixed, hash-pinned local filter script. Without JavaScript, all rows remain visible and printable. Payloads, URLs, request labels and runtime messages remain omitted under the same allowlist as JSON/JUnit reports. Use the source pointer and expected HTTP status when available to locate failures. Use **Copy command** for the selected run, including source selection and safe execution options. Set the required file and override variables locally. See [HTML replay](https://github.com/alby-raju/Rill/blob/main/docs/RUN-INVESTIGATION.md#reproduce-a-run-from-offline-html) for input placeholders and TLS review.

### Cookie login chains

```sh
rill run ./collection.json --cookies
rill run ./workspace.json --format native --cookies
```

`--cookies` opts a file run into a private in-memory cookie jar. Responses capture `Set-Cookie`. Later matching requests and redirects send cookies using native domain, path, Secure and expiry rules. The jar starts empty for every invocation, is shared across requests/retries/iterations in that run, and is discarded at the end. Cookie changes survive failed assertions. Runs without the flag retain cookie-free behavior. The jar is separate from Workbench, system/browser storage, environment exports and ordinary reports. No cookie files are read or written. Explicit raw response exports may reveal echoed cookies. Individual `request` commands use the separate [encrypted cookie session](CLI-REQUESTS.md#persist-cookies-across-requests) option. Offline preflight rejects `--cookies`. The desktop Collection and Environment matrix tabs offer the same opt-in as **Use run-local cookies**, with a separate empty jar per environment. Load tests retain isolated cookie-free requests.

### Final environment export

With `--translate-scripts` and `--export-environment FILE`, add `--export-scope environment` to export only the Postman environment layer. The default export combines effective variables. Both files may contain secrets.

```sh
rill run ./collection.json --export-environment ./final-environment.json
rill run ./workspace.json --format native --environment Staging --export-environment ./final-environment.json
```

`--export-environment FILE` explicitly writes effective run variables as sorted Postman environment JSON. It includes enabled merged inputs and committed native hook/extraction updates. Failed-attempt updates roll back. With iteration data, it captures only the last started row. Without iteration data, variables keep flowing across iterations. Failed or stopped runs export their last committed state. Cancelled runs and input-preparation failures do not export. Export happens before normal reports and exit-status evaluation, so a nonzero exit can still leave a useful environment artifact.

The plaintext export can include tokens extracted from responses or entered through CLI overrides. Selecting the option authorizes that export. Templates and named-secret references stay unexpanded. Keychain/process/transient credential values are never resolved for export. An exported secret reference needs its original credential source supplied separately when reused. Reuse with Postman-format `--environment-file`. The Postman environment combines scopes into a single snapshot. The destination must differ from reports, raw responses, run inputs and the desktop workspace. Existing files require `--overwrite`. Ordinary reports/stdout do not contain the exported variable map.

### Explicit Postman globals

```sh
rill preflight ./collection.json --globals ./globals.json --environment-file ./environment.json --json
rill run ./collection.json --globals ./globals.json --environment-file ./environment.json \
  --iteration-data ./cases.csv --env-var region=local --report ./results.json --json
```

`--globals FILE` reads one explicit Postman globals JSON export for `run` (Postman format) or offline `preflight`. Native file runs and other commands reject it. The file must be a UTF-8 JSON object (optional BOM), with `_postman_variable_scope: "globals"` and a `values` array. Each row requires a unique nonempty string `key` and string `value`. Empty values are valid. `enabled: false` or `disabled: true` skips the row, including contradictory flags. A disabled value leaves a lower scope available. Duplicate names and malformed rows block even when disabled or overridden. An empty `values` array is allowed. The file is limited to 32 MiB and 10,000 rows, with the shared JSON depth bound. Runs also enforce merged variable limits of 1,024 entries, 128-byte names, 1 MiB per value and 4 MiB total decoded key/value text before traffic. Use a regular file. Selected input symlinks are rejected by the shared bounded reader.

Precedence is globals < collection < environment < iteration row < explicit CLI override. Recursive templates resolve against the combined values. Secret-typed globals use the same transient credential provider as other Postman inputs. Overriding the variable selects the higher-scope value. This supports template inputs and does not execute `pm.globals`, JavaScript mutation or Postman Vault. The broader-to-narrower input scope order follows [Postman's variable scope documentation](https://learning.postman.com/docs/use/send-requests/variables/variables/). CLI overrides remain Rill's explicit final input layer.

Globals participate in exact folder selection and whole-run preparation, including every iteration-data row. Missing/cyclic references and invalid merged inputs block before requests. JSON run summaries and preflight checks include `globalsSupplied`. Names and values are omitted from normal diagnostics. Raw response export can contain resolved values returned by the server. Globals files are read-only and protected from report/raw/Allure overwrite, including destination symlink aliases. No personal workspace or Keychain is read or changed. Offline preflight still does not accept iteration data or establish full runtime compatibility.

### Run one Postman folder

For an unchanged file, use `--folder-pointer /item/1/item/0` with `preflight` or `run` to select the first child folder of the second top-level item. The zero-based path accepts 1–32 levels. Choose one of `--folder-pointer` and `--folder`. Check the plan with `--dry-run` after edits, since moving or inserting items can change the selected subtree.

```sh
rill preflight ./collection.json --folder '/Payments/Refunds' --json
rill run ./collection.json --folder '/Payments/Refunds' \
  --environment-file ./environment.json --report ./refund-results.json --json
```

`--folder` is an absolute path of case-sensitive folder names relative to the collection root. Omit the collection name. It selects that folder's full subtree in depth-first source order, including nested folders. Escape a literal `~` as `~0` and a literal `/` in a name as `~1`. For example, folder `Payments/Legacy` is `/Payments~1Legacy`. No globbing, trimming, fuzzy matching or filesystem lookup occurs. Each segment must match exactly one sibling folder. Missing paths, duplicate matches, request leaves and malformed escapes exit 2 before traffic. Paths are bounded to 32 folder levels and 4,096 UTF-8 bytes. An empty selected subtree is blocked.

Collection variables, supplied environment values and overrides keep their existing precedence. Collection/ancestor authentication and settings remain attached, so inherited scripts, unsupported folder variables or unapplied transport settings still block. All selected requests are prepared before traffic. Excluded requests/folders are neither inspected nor executed. A passed folder run says nothing about the rest of the collection. Both preflight checks and run JSON summaries include `folderSelected`, terminal output labels the selected scope, and diagnostic item indices point to the original input JSON. Omit all selectors to check or run the entire collection. Source JSON is never rewritten.

### Bind Postman file attachments

Rill supports raw binary bodies and multipart forms in Postman file runs. Text-only multipart forms need no attachment manifest. A dry run lists the slots required for file parts.

```sh
rill run ./collection.json --folder /Upload --dry-run --json
```

The plan lists each slot and whether a file was declared for it. A plan with missing bindings exits 2 while still listing the slots. Copy those exact slots into a version 1 JSON manifest like this one.

```json
{
  "schemaVersion": 1,
  "attachments": [
    {"slot": "/item/1/item/0/attachments/0", "file": "./photo.jpg"},
    {"slot": "/item/1/item/0/attachments/1", "file": "./notes.pdf"}
  ]
}
```

```sh
rill run ./collection.json --folder /Upload --attachments ./attachments.json --dry-run --json
rill run ./collection.json --folder /Upload --attachments ./attachments.json --report ./upload-results.json
```

The request prefix uses original collection positions, including when a folder is selected. The final number counts enabled file parts from zero in their wire order. A multipart field with multiple exported files gets one slot for each file. A binary body uses slot zero. Regenerate the plan after reordering requests or file parts. Duplicate, missing or unused slots block execution. Relative file paths resolve from the manifest's directory. The manifest supports up to 256 bindings and 64 KiB of JSON.

Exported paths are ignored, including paths that contain unresolved variables. Only the manifest can select local files. Dry-run checks the mapping without inspecting attachment files. A real run checks regular-file metadata and the 256 MiB body limit before sending any requests, then reads and rechecks each file when its request is prepared. The manifest, attachments and aliases are protected from report and output overwrite. Native file runs still reject streaming bodies.

### Run a native Rill file

```sh
rill run ./workspace.json --format native --collection Smoke --environment CI \
  --env-var baseUrl=http://127.0.0.1:8080 --report ./native-results.json --json
```

Native input is opt-in with `--format native`. The default remains Postman v2 (`--format postman`). The native v1 file is decoded and validated in memory with the shared workspace reader, without opening a workspace session, draft store or Keychain. The source is not rewritten, including any legacy timeout normalization. `--collection NAME_OR_ID` selects one exact, unique flat native collection. Omit it to run all requests in file order, including unfiled requests. Use the literal breadcrumb name, including any separators. The request and folder selectors, `--secret-env`, `--globals` and `--environment-file` apply only to Postman files.

`--environment NAME_OR_ID` resolves a unique native environment and its enabled parent values. Otherwise the file's selected environment is used, or no environment when none is selected. Repeatable `--env-var` overrides those values. The last occurrence wins and empty values are allowed. Native file runs bind named-secret descriptors to explicitly supplied `RILL_SECRET_` process values by uppercasing names and replacing dots and hyphens with underscores. Undeclared secret references can use that same process provider. No personal Keychain value, saved request credential companion or identity is read, and no secret is saved. Plaintext credentials/values already present in the supplied file remain sensitive plaintext. Saved OAuth profiles use the supplied token until you replace it. To obtain and renew tokens during a run, use [inline client credentials](CLI-OAUTH.md) on requests without competing authentication.

Selected native assertions, extraction, GraphQL/contracts and enabled finite `json-operations-v1` hooks use the shared workflow engine. Foreign script source blocks the selected run. JavaScript is not executed. Configured checks retain their meaning, including an explicitly expected non-2xx status. If an executed response has no native checks, the runner adds an explicit HTTP 2xx check. The terminal labels this policy. It does not claim Postman assertion compatibility.

Before traffic, the complete native file schema and selected hook/profile/contract/TLS configuration are validated. Multipart/binary bodies and file references block without opening referenced files. Saved Keychain client-identity references require an explicit file identity instead of a lookup. System trust and embedded custom anchors are supported. An insecure selected profile requires `--allow-insecure` on this invocation unless explicit file trust replaces it. Unlike static Postman preparation, native request expansion occurs per step so response-derived variables, extraction and hook mutations can drive later requests. Later expansion/configuration errors can therefore occur after earlier requests have run. Reports retain partial outcomes. The same execution budgets, retries, cancellation, redaction, protected output paths and exit codes apply. Offline `preflight` remains Postman-only.

### Preview a file run offline

```sh
rill run ./collection.json --config ./run.json --translate-scripts --dry-run --json
rill run ./workspace.json --format native --collection Smoke --environment CI --dry-run --detail
```

Rill supports `--dry-run` for Postman and native files. It uses the run's selected request, folder or collection, config, environment, globals, overrides and iteration data. The terminal summary or version 1 JSON plan shows the selection and environment source, iteration count, retry limit and base step count. JSON and terminal `--detail` list each selected request once in input order using its HTTP method and structural location in the source. By default they omit request and environment names, addresses, local paths, headers, bodies, variable values and script source. Source locations are JSON pointers such as `/item/1/item/0` and `/requests/0`.

A successful plan describes offline preparation. It does not run scripts or hooks, resolve named-secret values, open key/certificate/passphrase files, send requests or write run outputs. TLS declarations and the identity map shape are checked. TLS file contents are deferred. The plan marks requests whose validation depends on secrets, script mutations or native workflow state, and indicates when scripts or hooks can change the request order. The base count excludes retries, skips and branches. Concrete preparation failures still exit 2. Use the explicit command-line flag when reusing a run config. `dry-run` is unavailable as a persisted config default.

### CA trust and mutual TLS from files

Both file formats accept TLS files on macOS 15 and later. These examples use a client identity from disk without importing it into Keychain.

```sh
rill run ./collection.json --ca-cert ./ca.pem \
  --ssl-client-cert ./client.pem --ssl-client-key ./client.key \
  --ssl-client-origin https://api.example.test --report ./results.json --json

rill run ./workspace.json --format native --ssl-client-p12 ./client.p12 \
  --ssl-passphrase-file ./passphrase.txt --ssl-client-origin https://api.example.test
```

`--ca-cert FILE` accepts DER or a pure PEM certificate bundle. These anchors replace system roots. Add `--include-system-roots` to include both. `--insecure` explicitly disables server certificate/hostname verification and cannot be combined with `--ca-cert`. The terminal marks it, and JSON includes `tlsPolicy`. Without an explicit trust override, Postman runs use system trust and native requests retain their selected trust profiles. Supplying only a client identity does not change native trust or waive `--allow-insecure` for an embedded insecure profile. Client certificate chains never become server trust anchors automatically.

Choose a PEM certificate/key pair or one PKCS#12 identity. RSA and EC PEM identities are fixture-tested. In a PEM certificate bundle, put the leaf first and intermediates after it. Encrypted PEM uses the PKCS#8 `ENCRYPTED PRIVATE KEY` format with PBES2, PBKDF2 and AES-128/192/256-CBC. PBKDF2 accepts HMAC-SHA-1/224/256/384/512, an 8–64 byte salt and 1–1,000,000 iterations. Encrypted EC keys use the named P-256, P-384 or P-521 curves. Legacy PEM encryption, scrypt and other encryption schemes are unsupported.

Use `--ssl-passphrase-file FILE` for encrypted PEM or password-protected PKCS#12. A password file is UTF-8 single-line text. Rill preserves spaces and removes at most one trailing LF or CRLF. Omit the file for an unencrypted PEM key. PKCS#12 defaults to an empty password when the file is omitted. CA/certificate/key files are each limited to 1 MiB, certificate bundles to 16 certificates, PKCS#12 to 4 MiB and one identity, and password files to 4 KiB. Invalid or mismatched keys, invalid certificate dates and wrong passwords fail setup before traffic with redacted diagnostics.

```sh
rill run ./collection.json --ssl-client-cert ./client.pem \
  --ssl-client-key ./encrypted-key.pem --ssl-passphrase-file ./passphrase.txt \
  --ssl-client-origin https://api.example.test --ca-cert ./ca.pem
```

Use `--ssl-client-origin` with the single-identity flags. For several mTLS services, save a version 1 file like this one and add `--ssl-client-map ./identities.json`.

```json
{
  "schemaVersion": 1,
  "identities": [
    {"origin": "https://api.example.test", "certificate": "api.pem", "key": "api.key"},
    {"origin": "https://jobs.example.test:8443", "pkcs12": "jobs.p12", "passphraseFile": "jobs.txt"}
  ]
}
```

The map accepts 1–16 identities and is limited to 64 KiB. Relative identity paths are resolved from the map's directory. `passphraseFile` is required for an encrypted PEM key and optional for PKCS#12. Choose either the map or the single-identity flags. Trust options apply to the entire run. The map and all referenced files are protected from output overwrite.

Each origin is an exact HTTPS host and port, with no credentials, query, fragment or path beyond `/`. Host case and default port 443 are normalized, and duplicate origins fail setup before any requests are sent. Rill selects the identity after resolving the request URL and offers it only to matching TLS challenges, including in `--insecure` mode. Unmapped requests use no file identity. Same-origin redirects remain allowed. Rill leaves cross-origin redirects unfollowed even when both origins are mapped. A native request that requires an identity fails configuration before sending if its resolved origin has no matching file identity. Earlier workflow steps may already have run.

Identity material stays in process memory and URL credentials are not persisted. The optional JSON field `clientIdentityConfigured` records whether you configured an identity. It cannot confirm whether the server requested or received it. `tlsPolicy` summarizes explicit trust overrides or system trust for configured Postman runs. Native request profiles can vary. Normal output omits key/password contents and certificate subjects. Explicit raw response export can still contain sensitive server content. TLS inputs are read-only and protected from report/raw-output overwrite. Setup errors exit 2, TLS transport failures exit 3, and cancellation exits 130. File execution options apply to `run`. Offline `preflight` retains its existing PEM pair inspection and does not negotiate TLS or inspect PKCS#12.

### JSON/CSV iteration data

```sh
rill run ./collection.json --iteration-data ./cases.json --env-var region=local --json
rill run ./workspace.json --format native --collection Smoke \
  --iteration-data ./cases.csv --report ./results.json --json
```

`--iteration-data FILE` accepts UTF-8 JSON or CSV, including an optional UTF-8 BOM. The `.json`/`.csv` extension selects the parser. `--iteration-data-format json|csv` overrides it. Every data row is one iteration in file order. Data files determine the count and cannot be combined with `--iterations`. A format override requires a data file. Empty datasets block rather than passing an empty suite.

JSON must be a nonempty array of objects. Rill converts the values to text for templates. Strings keep their contents, numbers keep their exact spelling and precision, booleans become `true`/`false`, null becomes the text `null`, and objects/arrays become compact JSON with sorted object keys. For example, use `{{userId}}` to read the ID for each row below. JavaScript and the Postman iteration-data API are unavailable.

```json
[
  {"userId": 123, "tag": "first", "optional": ""},
  {"userId": 456, "tag": "second"}
]
```

CSV requires one header record with unique nonempty variable names and the same number of cells in every subsequent record. LF/CRLF record endings, quoted commas, doubled quotes and quoted multiline text are supported. Values and spaces are preserved. Headers are not trimmed. A trailing record ending does not add an extra row. In single-column files, blank records represent an empty value. Otherwise they fail column-count validation. Unterminated quotes, unexpected text after a closing quote, bare CR endings, duplicate headers and malformed JSON block without echoing data content.

Data keys/headers use 1–128 ASCII letters, digits, underscores, dots or hyphens. Limits are 4 MiB of input and total decoded key/value text across rows, 10,000 rows, 1,024 variables per row/effective snapshot, 1 MiB per value, and 10,000 planned/executed request steps across the run. CSV parsing also caps all cells (including headers) at 100,000. JSON retains the existing bounded parser's depth/node/number limits. Merged variable size/count limits for every row are checked before traffic.

Initial precedence is globals (Postman only), collection/inherited environment values, then the current row, then explicit `--env-var` overrides (last override wins). Empty data values override environment values. A missing JSON key falls back to the environment. Each row starts from the same base snapshot, so extraction/hook changes from another row cannot leak in. Native workflow changes still flow between requests within the row, and failed-attempt updates remain rolled back. Retries and branches stay on the current row and share the run's execution/retention budgets. Runs without a data file keep their existing iteration-state behavior.

Postman runs prepare every selected request for every row before sending, so even a later row with an invalid expanded URL blocks the whole run. Native runs retain per-step expansion for response-derived variables/hooks. Later errors can follow earlier traffic and are recorded in partial reports. Reports use the existing one-based `iteration` number, and JSON summaries include `iterationDataRows` when data is supplied. Normal output omits row values. Explicit raw response export may contain them. Data files are read-only and protected from report/raw-output overwrite. Offline `preflight` does not yet accept iteration-data options.

In macOS CI, build and run the CLI after checking out the repository and setting up Xcode.

```sh
swift build --product RillCLI
products="$(swift build --show-bin-path)"
"$products/RillCLI" run ./fixtures/collection.json \
  --environment-file ./fixtures/environment.json --report ./results.json --json
```

Use sanitized fixtures and explicitly supplied protected environment files for CI credentials. This example requires macOS. It does not establish Linux/Windows support.

## Offline collection preflight

Inspect a local Postman v2 collection without importing or sending it.

```sh
rill preflight ./collection.json \
  --environment-file ./environment.json \
  --env-var runCleanup=true \
  --ssl-client-cert ./client.crt \
  --ssl-client-key ./client.key \
  --json
```

Repeat `--env-var` for multiple values. Preflight applies globals, collection variables, enabled environment values and then explicit overrides. The last override wins. Empty overrides are valid. Use `run FILE --dry-run` to preview a Postman v2 or native v1 file run with JSON/CSV iteration data and the same selection options as execution.

Preflight blocks nonempty foreign scripts at collection/folder/request scope, unsupported importer representations, omitted transport settings, unresolved/cyclic/over-budget template references, invalid environments and empty collections. Script-produced variables are not inferred. Diagnostics identify JSON locations using indices, without echoing request names, arbitrary keys, URLs, variable values or script text. Terminal output shows the first 20 diagnostics by default. `--detail` expands it. At most 1,000 diagnostic records are retained. The total blocker count remains visible. Static variable analysis is bounded and conservative. It recognizes the supported `$uuid`, `$timestamp`, `$email` and `$randomInt a b` syntax without generating values. Unsupported dynamic names and malformed arguments remain blockers. It does not evaluate JavaScript or arbitrary body-file contents.

Use `--translate-scripts` for the explicit [bounded native script subset](https://github.com/alby-raju/Rill/blob/main/docs/SCRIPT-SUBSET.md), in Postman `run` or offline `preflight`. This enables no JavaScript runtime. Every selected inherited block and branch target must compile before traffic. Normal mode still blocks foreign source. See the subset guide for exact grammar, scoped mutations, row isolation, skip/branch outcomes, raw export behavior and conformance limits.

Use `--script-inventory` with `--json` or `--detail` for an opt-in [script compatibility inventory](https://github.com/alby-raju/Rill/blob/main/docs/COMPATIBILITY.md). It lists original collection/folder/request event locations, selected-descendant counts, declared-disabled flags and redacted lexical API hints with source coordinates. The inventory alone never enables JavaScript or translation. Combine it with `--translate-scripts` to validate the finite subset. Opaque syntax, inspection budgets and omitted source records are explicit. Known hints do not establish executable support. Existing script blockers and exit codes remain unchanged. The optional JSON field is `checks.scriptInventory`. It is absent by default.

Optional PEM certificate/key inspection uses the fixed system `/usr/bin/openssl` with bounded input/output and deadlines. It checks PEM parsing, public-key pairing and certificate notAfter expiry only. It does not verify notBefore validity, certificate chains, hostname, revocation, server trust or actual mTLS negotiation. Offline inspection supports unencrypted PEM keys. File runs also support encrypted PKCS#8 PEM keys, PKCS#12 and custom CAs. No private key or password is printed or imported into Keychain.

Exit 0 confirms that the static checks passed. Preflight cannot establish runtime results or Newman compatibility. Blocked/invalid input exits 2. Cancellation exits 130. JSON output has `passed`, `sendsRequests: false`, and a versioned `checks` object containing counts and `{code, location}` diagnostics. Malformed/unreadable input can instead produce a redacted stderr configuration error with exit 2. No request, workspace import, credential hydration or file export occurs.
