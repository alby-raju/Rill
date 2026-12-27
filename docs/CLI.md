# Native CLI

Requires macOS 15+. Build with `swift build --product RillCLI`; discover the executable directory with `swift build --show-bin-path`, then run its `RillCLI --help`. The packaged app includes `Rill.app/Contents/Helpers/rill`. Use that path directly or create a personal shell alias. The build product uses a distinct name because macOS filesystems commonly ignore filename case.

## Installation and discovery

The examples below use the development CLI. The published 0.4.6 preview predates `install`, request selection, server overrides, process bindings, inline OAuth and the new live display. Check the executable you are using with `rill help run`.

Keep the app or extracted archive in its permanent location. Choose the matching command to create a personal `~/.local/bin/rill` symlink.

```sh
# From the app
/Applications/Rill.app/Contents/Helpers/rill install --dry-run
/Applications/Rill.app/Contents/Helpers/rill install

# Or from the extracted development CLI directory
bin/rill install
```

If needed, copy the printed `export PATH=…` command into the current shell and your shell profile. Use `--bin-dir DIRECTORY` to choose another location. Rill leaves existing files and shell profiles alone. `rill doctor` checks which executable wins on PATH. If a previous alias takes precedence, check `type -a rill` in your shell.

Download a standalone macOS CLI archive from the [0.4.6 preview](https://github.com/alby-raju/Rill/releases/tag/v0.4.6-dev.1). Source builds produce the same CLI-only `RillCLI-VERSION-ARCH-development.zip` through `bash scripts/release-artifacts.sh` (or `python3 scripts/package-cli.py` after packaging the app). This is a macOS archive, not Linux/Windows support. Extract it to a permanent directory and add its `bin` directory to `PATH`. Keep `Resources` and `Frameworks` beside `bin`; copying only the executable loses optional compiler/runtime resources. Packaging checks the signature, relocates the tree to a path with spaces, compiles a well-known protobuf import and performs a loopback HTTP request. The [Homebrew evaluation](adr/0002-distribution-and-clients.md) covers a versioned CLI layout and shell checks. No formula has been published.

```sh
rill doctor --json
rill doctor --workspace ./workspace.json --json
rill help run
rill run --help
```

`doctor` makes no network requests, changes no files and does not read Keychain or process secrets. It reports the bundled compiler's presence and optionally validates one explicit workspace read-only. Missing optional `protoc` is a warning for HTTP-only installations; an invalid explicit workspace exits 2. It does not attest signatures, test credentials, validate every protocol or prove endpoint connectivity. Output omits workspace paths/content.

Generate static completions for your shell:

```sh
rill completion zsh > ~/.zfunc/_rill
rill completion bash > ~/.local/share/rill.bash
rill completion fish > ~/.config/fish/completions/rill.fish
```

Create destination directories first. For zsh, add `~/.zfunc` to `fpath` before `compinit`; for bash, source the generated file from your shell configuration. Fish loads its completions directory automatically. The standalone archive includes the same files in `completions`. Completions list commands/options and local files without invoking Rill during tab completion or accessing credentials. Option lists come from the parser; value suggestions are intentionally generic file suggestions. Bash completion supports macOS's bundled Bash 3.2.

```
rill init --workspace ./workspace.json
rill list --workspace ./workspace.json
rill run-request REQUEST_ID --workspace ./workspace.json --report ./report.json
rill run-collection COLLECTION_ID --workspace ./workspace.json --iterations 2
rill graphql --endpoint https://example.test/graphql --query 'query { version }'
rill git-init --repo ./portable-workspace
rill share-serve --workspace ./workspace.json --token-file ./share.token
rill share-pull http://127.0.0.1:PORT/workspace --token-file ./share.token --destination ./received.json
```

`--help` is the authoritative complete command/option list. `--workspace` defaults to the desktop workspace for saved-workspace commands; ad-hoc `request` only reads an explicitly supplied workspace. Use a copy for automation. Selection by name must be unambiguous; IDs avoid duplicate names. Environment inheritance, named secrets, authentication, TLS and runners use RillCore. Insecure TLS profiles additionally require `--allow-insecure` on each invocation. Read-only metadata commands do not need Keychain; execution and credential-bearing imports may prompt through macOS.

The terminal commands `http` and `https` print raw messages and use [their own exit codes](#output-and-automation). Other commands return 0 on success, 2 for usage or configuration errors, 3 for runtime or transport errors, 4 for failed checks and 130 for cancellation. Ctrl+C cancels owned work; report flush uses a separate bounded task. Reports support JSON, Markdown, JUnit and Allure directories. Retry attempts are retained, while recovered retries do not make the final run fail. `--quiet` suppresses normal output. Payloads stay out of ordinary summaries; `--show-messages` explicitly displays stream content and `--output` explicitly saves raw output. Output files are exclusive unless `--overwrite` is supplied; the active workspace cannot be replaced by an output flag.

Imports and API refresh preview by default; `--apply` persists reviewed results. Restore retains a pre-restore copy. Sharing strips bodies, field values, auth/TLS profiles, schemas, hooks and history, but names/hosts/paths remain visible. LAN sharing is explicit plaintext HTTP; use only a trusted network or a TLS reverse proxy. Tokens are required and are not printed. Git exports omit Keychain values and history but retain entered bodies, fields and environment values: review before committing. No remote Git commands run.

Extensions are versioned JSON manifests, not executable code. Discovery lists stable IDs and services; enable approves an exact manifest/content hash. Changes invalidate approval. Templates import with fresh IDs, detached profiles and disabled hooks. Mock-route services export validated JSON for the existing mock server. A manifest contains `apiVersion: 1`, `id`, `name`, `version`, and `services` with `id`, `kind` (`requestTemplate` or `mockRoutes`) and a JSON basename in `file`. The service files use Rill's RequestDraft or MockRouteFile encoding. Do not put secrets in extension files.

The CLI leaves Git pushes to the operator. It can renew [inline client credentials](CLI-OAUTH.md) and translate a [finite script subset](SCRIPT-SUBSET.md). It never executes foreign script source. gRPC sends one supplied message then half-closes. The desktop supports interactive streaming. MQTT/AMQP/Kafka remain desktop workbenches. See [features and limits](FEATURES.md) and [release acceptance](RELEASE.md).

## Run your first collection

**Try it locally.** Run `bash demo-cli.sh` inside the extracted development CLI archive, or `bash scripts/demo-cli.sh` after packaging from source. It starts a temporary loopback server, runs four requests, then deliberately retries a 401 so you can see a failure. It requires no account, workspace or credentials.

For your own service, start with a single request. The second example reads a bearer token from `RILL_SECRET_API_TOKEN` supplied by your shell or CI secret store.

```sh
rill request GET https://staging.example.test/health
rill request GET https://staging.example.test/me \
  -H 'Authorization: Bearer {{secret:api-token}}'
```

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
- **Process secrets.** Repeat `--secret-env KEY=ENV_NAME` for Postman input variables. Use the name of an environment variable, never its value. Each key may be bound once and cannot also use `--env-var`. A missing, empty or oversized credential stops execution. Preflight and dry runs only check the declaration. Keep secret values out of names and raw exports. Specify the bindings, `--server` and inline OAuth settings directly on the command line.
- **Authentication and trust.** Use [OAuth client credentials](CLI-OAUTH.md) to acquire and renew tokens automatically during `request` and file `run` commands. Use `--ca-cert company-ca.pem` for private roots and [scoped client identities](#ca-trust-and-mutual-tls-from-files) for mutual TLS. See [certificate diagnostics](CLI-TLS-DIAGNOSTICS.md) when a connection fails.

See [terminal progress and summaries](#terminal-run-experience) for output controls, failures and CI usage.

## Read-only project review

```sh
rill project-inspect './API tests.json' --json
rill project-diff ./before.json ./after.json
```

Inspect native v1, Postman collections and variables, HTTPie Desktop 1.0.0, Insomnia v4 and HAR 1.2 JSON up to 8 MiB per file. See the [migration guide](PROJECT-REVIEW.md) for matching rules and conversion limits. Locations include structural JSON pointers, one-based lines and UTF-8 byte columns. Compare like formats. Native requests match by ID and report moves. Postman items match by position, so reordering can change several entries. Whitespace, object order and equivalent decimal spellings are ignored. Output contains change categories without input values. Exit 4 signals drift and exit 2 signals invalid input. This structural check opens no session and sends no requests. Use preflight for executable compatibility.

## Direct Postman v2 file runs (since 0.4.5)

```sh
rill run ./collection.json --environment-file ./environment.json \
  --env-var baseUrl=http://127.0.0.1:8080 --env-var optionalValue= \
  --report ./results.json --report-format json --json
```

The file runner executes the supported Postman v2/v2.1 JSON subset through RillCore, in depth-first source order, without creating a desktop workspace or importing credentials into Keychain. Enabled globals provide fallback values; collection variables override them, followed by enabled environment-file values, iteration-data rows and repeatable `--env-var` options (last occurrence wins; empty values are valid). Secret-typed input values stay in a transient in-memory credential provider. Ambient process-secret fallback and personal Keychain credentials are not read by this file-run path.

Before any request, the selected collection, folder or request and supplied environment are checked for static blockers and every supported request is prepared to validate expanded URLs, headers, credentials and resource limits. By default, nonempty foreign scripts, missing or cyclic variables, unsupported transport/import representations and unbound file attachments block the run. Rill ignores file paths stored in the export. Use [deterministic seeds](RUN-INVESTIGATION.md#deterministic-templates-and-execution-deadlines) for reproducible dynamic values during execution.

**Default success policy.** Each executed request receives an HTTP 2xx check and nonempty scripts block the run. With [bounded translation](SCRIPT-SUBSET.md), explicit translated tests take precedence on responses that have them. A passed run does not establish Newman or full Postman compatibility. Status-check failures exit **4**, transport/runtime failures **3**, invalid/blocked inputs **2**, and cancellation **130**; successful runs exit **0**.

Options reuse `--iterations`, `--delay`/`--retry-delay` (milliseconds), `--retries`, `--continue-on-failure`, `--timeout` (1–300 seconds), `--report`/`--report-format json|ndjson|markdown|junit|html`, `--allure`, `--detail`, `--quiet` and `--json`. Limits remain 10,000 planned/executed steps with bounded retries, variables and response retention. JSON summaries have `schemaVersion: 1`, `passed`, `cancelled`, `exhausted`, executed `attempts`, `folderSelected`, `collectionSelected`, `inputFormat` and optional `iterationDataRows`; static blockers return versioned redacted preflight checks with `sendsRequests: false`. Argument, file and preparation errors use stderr and exit 2. Ctrl+C flushes an explicitly requested unsuccessful report before exit when possible.

Ordinary reports omit payloads/credentials. `--output FILE` explicitly exports the last received response if retained; unavailable retention is an error, not a silently omitted artifact. Outputs are exclusive unless `--overwrite` is supplied and cannot replace collection/environment/globals/iteration-data/TLS inputs or the desktop workspace. Inputs remain unchanged. Postman multipart and file bodies require [explicit bindings](#bind-postman-file-attachments). Saved-workspace commands remain available separately.

### Offline HTML reports

`--report ./run.html --report-format html` writes a self-contained report with state/request-ID filters, per-attempt checks, retries, HTTP status and relative timing bars. The desktop runner offers **Offline HTML** in its existing export menu. Open the file locally; it requires no server, CDN, network assets or telemetry. A content security policy permits only the report's fixed, hash-pinned local filter script. Without JavaScript, all rows remain visible and printable. Payloads, URLs, request labels and runtime messages remain omitted under the same allowlist as JSON/JUnit reports. Use the source pointer and expected HTTP status when available to locate failures. Use **Copy command** for the selected run, including source selection and safe execution options. Set the required file and override variables locally. See [HTML replay](RUN-INVESTIGATION.md#reproduce-a-run-from-offline-html) for input placeholders and TLS review.

### Cookie login chains

```sh
rill run ./collection.json --cookies
rill run ./workspace.json --format native --cookies
```

`--cookies` opts a file run into a private in-memory cookie jar. Responses capture `Set-Cookie`; later matching requests and redirects send cookies using native domain, path, Secure and expiry rules. The jar starts empty for every invocation, is shared across requests/retries/iterations in that run, and is discarded at the end. Cookies are transport session state: failed assertions do not roll back server cookie changes. Runs without the flag retain cookie-free behavior. The jar is separate from Workbench, system/browser storage, environment exports and ordinary reports. No cookie files are read or written. Explicit raw response exports may reveal echoed cookies. Individual `request` commands use the separate [encrypted cookie session](#persist-cookies-across-requests) option. Offline preflight rejects `--cookies`. The desktop Collection and Environment matrix tabs offer the same opt-in as **Use run-local cookies**, with a separate empty jar per environment. Load tests retain isolated cookie-free requests.

### Final environment export

With `--translate-scripts` and `--export-environment FILE`, add `--export-scope environment` to export only the Postman environment layer. The default export combines effective variables. Both files may contain secrets.

```sh
rill run ./collection.json --export-environment ./final-environment.json
rill run ./workspace.json --format native --environment Staging --export-environment ./final-environment.json
```

`--export-environment FILE` explicitly writes effective run variables as sorted Postman environment JSON. It includes enabled merged inputs and committed native hook/extraction updates; failed-attempt updates roll back. With iteration data, it captures the last started row, not an aggregate of all rows. Without iteration data, variables keep flowing across iterations. Failed or stopped runs export their last committed state; cancelled runs and input-preparation failures do not export. Export happens before normal reports and exit-status evaluation, so a nonzero exit can still leave a useful environment artifact.

This is a raw plaintext export: values can include tokens extracted from responses or entered through CLI overrides. Selecting the option authorizes that export. Templates and named-secret references stay unexpanded; Keychain/process/transient credential values are never resolved for export. An exported secret reference needs its original credential source supplied separately when reused. Reuse with Postman-format `--environment-file`; this is a flattened snapshot, not a native workspace or an export of separate variable scopes. The destination must differ from reports, raw responses, run inputs and the desktop workspace. Existing files require `--overwrite`. Ordinary reports/stdout do not contain the exported variable map.

### Explicit Postman globals

```sh
rill preflight ./collection.json --globals ./globals.json --environment-file ./environment.json --json
rill run ./collection.json --globals ./globals.json --environment-file ./environment.json \
  --iteration-data ./cases.csv --env-var region=local --report ./results.json --json
```

`--globals FILE` reads one explicit Postman globals JSON export for `run` (Postman format) or offline `preflight`. Native file runs and other commands reject it. The file must be a UTF-8 JSON object (optional BOM), with `_postman_variable_scope: "globals"` and a `values` array. Each row requires a unique nonempty string `key` and string `value`; empty values are valid. `enabled: false` or `disabled: true` skips the row, including contradictory flags; a disabled value leaves a lower scope available. Duplicate names and malformed rows block even when disabled or overridden. An empty `values` array is allowed. The file is limited to 32 MiB and 10,000 rows, with the shared JSON depth bound. Runs also enforce merged variable limits of 1,024 entries, 128-byte names, 1 MiB per value and 4 MiB total decoded key/value text before traffic. Use a regular file; selected input symlinks are rejected by the shared bounded reader.

Precedence is globals < collection < environment < iteration row < explicit CLI override. Recursive templates resolve against the effective merged values, not a separate per-scope scripting API. Secret-typed globals use the same transient credential provider as other Postman inputs; overriding the variable selects the higher-scope value. This supports template inputs and does not execute `pm.globals`, JavaScript mutation or Postman Vault. The broader-to-narrower input scope order follows [Postman's variable scope documentation](https://learning.postman.com/docs/use/send-requests/variables/variables/); CLI overrides remain Rill's explicit final input layer.

Globals participate in exact folder selection and whole-run preparation, including every iteration-data row. Missing/cyclic references and invalid merged inputs block before requests. JSON run summaries and preflight checks include `globalsSupplied`; names and values are omitted from normal diagnostics. Raw response export can contain resolved values returned by the server. Globals files are read-only and protected from report/raw/Allure overwrite, including destination symlink aliases. No personal workspace or Keychain is read or changed. Offline preflight still does not accept iteration data or establish full runtime compatibility.

### Run one Postman folder

For an unchanged file, use `--folder-pointer /item/1/item/0` with `preflight` or `run` to select the first child folder of the second top-level item. The zero-based path accepts 1–32 levels. Choose one of `--folder-pointer` and `--folder`. Check the plan with `--dry-run` after edits, since moving or inserting items can change the selected subtree.

```sh
rill preflight ./collection.json --folder '/Payments/Refunds' --json
rill run ./collection.json --folder '/Payments/Refunds' \
  --environment-file ./environment.json --report ./refund-results.json --json
```

`--folder` is an absolute path of case-sensitive folder names relative to the collection root; omit the collection name. It selects that folder's full subtree in depth-first source order, including nested folders. Escape a literal `~` as `~0` and a literal `/` in a name as `~1`; for example, folder `Payments/Legacy` is `/Payments~1Legacy`. No globbing, trimming, fuzzy matching or filesystem lookup occurs. Each segment must match exactly one sibling folder; missing paths, duplicate matches, request leaves and malformed escapes exit 2 before traffic. Paths are bounded to 32 folder levels and 4,096 UTF-8 bytes; an empty selected subtree is blocked.

Collection variables, supplied environment values and overrides keep their existing precedence. Collection/ancestor authentication and settings remain attached, so inherited scripts, unsupported folder variables or unapplied transport settings still block. All selected requests are prepared before traffic. Excluded requests/folders are neither inspected nor executed; a passed folder run says nothing about the rest of the collection. Both preflight checks and run JSON summaries include `folderSelected`, terminal output labels the selected scope, and diagnostic item indices point to the original input JSON. Omitting `--folder` continues to check/run the entire collection. Source JSON is never rewritten.

### Bind Postman file attachments

Development source supports raw binary bodies and multipart forms in Postman file runs. Text-only multipart forms need no attachment manifest. For file parts, use the dry-run plan to discover the required slots:

```sh
rill run ./collection.json --folder /Upload --dry-run --json
```

The plan lists each slot and whether a file was declared for it. A plan with missing bindings exits 2 while still listing the slots. Create a version 1 JSON manifest using the exact slots printed by the plan:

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

Native input is opt-in with `--format native`; the default remains Postman v2 (`--format postman`). The native v1 file is decoded and validated in memory with the shared workspace reader, without opening a workspace session, draft store or Keychain. The source is not rewritten, including any legacy timeout normalization. `--collection NAME_OR_ID` selects one exact, unique flat native collection; omit it to run all requests in file order, including unfiled requests. Native breadcrumb names are literal names, not hierarchical paths. `--folder`, `--globals` and `--environment-file` are Postman-only options.

`--environment NAME_OR_ID` resolves a unique native environment and its enabled parent values; otherwise the file's selected environment is used, or no environment when none is selected. Repeatable `--env-var` overrides those values, with last occurrence winning and empty values allowed. Native file runs bind named-secret descriptors to explicitly supplied `RILL_SECRET_` process values using the existing name normalization (uppercase; dots/hyphens become underscores). Undeclared secret references can use that same process provider. No personal Keychain value, saved request credential companion or identity is read, and no secret is saved. Plaintext credentials/values already present in the supplied file remain sensitive plaintext. Saved OAuth profiles use the supplied token until you replace it. To obtain and renew tokens during a run, use [inline client credentials](CLI-OAUTH.md) on requests without competing authentication.

Selected native assertions, extraction, GraphQL/contracts and enabled finite `json-operations-v1` hooks use the shared workflow engine. Foreign script source blocks the selected run; JavaScript is not executed. Configured checks retain their meaning, including an explicitly expected non-2xx status. If an executed response has no native checks, the runner adds an explicit HTTP 2xx check. The terminal labels this policy; it does not claim Postman assertion compatibility.

Before traffic, the complete native file schema and selected hook/profile/contract/TLS configuration are validated. Multipart/binary bodies and file references block without opening referenced files. Saved Keychain client-identity references require an explicit file identity instead of a lookup. System trust and embedded custom anchors are supported; an insecure selected profile requires `--allow-insecure` on this invocation unless explicit file trust replaces it. Unlike static Postman preparation, native request expansion occurs per step so response-derived variables, extraction and hook mutations can drive later requests. Later expansion/configuration errors can therefore occur after earlier requests have run; reports retain partial outcomes. The same execution budgets, retries, cancellation, redaction, protected output paths and exit codes apply. Offline `preflight` remains Postman-only.

### Preview a file run offline

```sh
rill run ./collection.json --config ./run.json --translate-scripts --dry-run --json
rill run ./workspace.json --format native --collection Smoke --environment CI --dry-run --detail
```

Development source supports `--dry-run` for Postman and native files. It uses the run's selected folder or collection, config, environment, globals, overrides and iteration data. The terminal summary or version 1 JSON plan shows the selection and environment source, iteration count, retry limit and base step count. JSON and terminal `--detail` list each selected request once in input order using its HTTP method and structural location in the source. By default they omit request and environment names, addresses, local paths, headers, bodies, variable values and script source. Source locations are JSON pointers such as `/item/1/item/0` and `/requests/0`.

A successful plan describes offline preparation. It does not run scripts or hooks, resolve named-secret values, open key/certificate/passphrase files, send requests or write run outputs. TLS declarations and the identity map shape are checked; TLS file contents are deferred. The plan marks requests whose validation depends on secrets, script mutations or native workflow state, and indicates when scripts or hooks can change the request order. The base count excludes retries, skips and branches. Concrete preparation failures still exit 2. Use the explicit command-line flag when reusing a run config; `dry-run` is unavailable as a persisted config default.

### CA trust and mutual TLS from files

Both file formats support explicit TLS inputs on macOS 15+, without importing or looking up a client identity in the personal Keychain:

```sh
rill run ./collection.json --ca-cert ./ca.pem \
  --ssl-client-cert ./client.pem --ssl-client-key ./client.key \
  --ssl-client-origin https://api.example.test --report ./results.json --json

rill run ./workspace.json --format native --ssl-client-p12 ./client.p12 \
  --ssl-passphrase-file ./passphrase.txt --ssl-client-origin https://api.example.test
```

`--ca-cert FILE` accepts DER or a pure PEM certificate bundle. These anchors replace system roots; add `--include-system-roots` to include both. `--insecure` explicitly disables server certificate/hostname verification and cannot be combined with `--ca-cert`. The terminal marks it, and JSON includes `tlsPolicy`. Without an explicit trust override, Postman runs use system trust and native requests retain their selected trust profiles. Supplying only a client identity does not change native trust or waive `--allow-insecure` for an embedded insecure profile. Client certificate chains never become server trust anchors automatically.

Choose a PEM certificate/key pair or one PKCS#12 identity. RSA and EC PEM identities are fixture-tested. In a PEM certificate bundle, put the leaf first and intermediates after it. Encrypted PEM uses the PKCS#8 `ENCRYPTED PRIVATE KEY` format with PBES2, PBKDF2 and AES-128/192/256-CBC. PBKDF2 accepts HMAC-SHA-1/224/256/384/512, an 8–64 byte salt and 1–1,000,000 iterations. Encrypted EC keys use the named P-256, P-384 or P-521 curves. Legacy PEM encryption, scrypt and other encryption schemes are unsupported.

Use `--ssl-passphrase-file FILE` for encrypted PEM or password-protected PKCS#12. A password file is UTF-8 single-line text. Rill preserves spaces and removes at most one trailing LF or CRLF. Omit the file for an unencrypted PEM key. PKCS#12 defaults to an empty password when the file is omitted. CA/certificate/key files are each limited to 1 MiB, certificate bundles to 16 certificates, PKCS#12 to 4 MiB and one identity, and password files to 4 KiB. Invalid or mismatched keys, invalid certificate dates and wrong passwords fail setup before traffic with redacted diagnostics.

```sh
rill run ./collection.json --ssl-client-cert ./client.pem \
  --ssl-client-key ./encrypted-key.pem --ssl-passphrase-file ./passphrase.txt \
  --ssl-client-origin https://api.example.test --ca-cert ./ca.pem
```

Use `--ssl-client-origin` with the single-identity flags. For a run that contacts several mTLS services, use `--ssl-client-map ./identities.json` with this version 1 format:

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

Identity material stays in process memory and URL credentials are not persisted. JSON's optional `clientIdentityConfigured` describes configuration, not proof that a server requested or received it; `tlsPolicy` describes explicit trust overrides (or system trust for configured Postman runs), not every native request profile. Normal output omits key/password contents and certificate subjects. Explicit raw response export can still contain sensitive server content. TLS inputs are read-only and protected from report/raw-output overwrite. Setup errors exit 2, TLS transport failures exit 3, and cancellation exits 130. File execution options apply to `run`; offline `preflight` retains its existing PEM pair inspection and does not negotiate TLS or inspect PKCS#12.

### JSON/CSV iteration data

```sh
rill run ./collection.json --iteration-data ./cases.json --env-var region=local --json
rill run ./workspace.json --format native --collection Smoke \
  --iteration-data ./cases.csv --report ./results.json --json
```

`--iteration-data FILE` accepts UTF-8 JSON or CSV, including an optional UTF-8 BOM. The `.json`/`.csv` extension selects the parser; `--iteration-data-format json|csv` overrides it. Every data row is one iteration in file order. Data files determine the count and cannot be combined with `--iterations`; a format override requires a data file. Empty datasets block rather than passing an empty suite.

JSON must be a nonempty array of objects. Values become string variables: strings retain their text, numbers retain their exact spelling/precision, booleans become `true`/`false`, null becomes the text `null`, and objects/arrays become compact JSON with sorted object keys. These are template values, not a JavaScript or Postman iteration-data API. For example:

```json
[
  {"userId": 123, "tag": "first", "optional": ""},
  {"userId": 456, "tag": "second"}
]
```

CSV requires one header record with unique nonempty variable names and the same number of cells in every subsequent record. LF/CRLF record endings, quoted commas, doubled quotes and quoted multiline text are supported. Values and spaces are preserved; headers are not trimmed. A trailing record ending does not add an extra row. Blank records are not skipped: for one column they represent an empty value; otherwise they fail column-count validation. Unterminated quotes, unexpected text after a closing quote, bare CR endings, duplicate headers and malformed JSON block without echoing data content.

Data keys/headers use 1–128 ASCII letters, digits, underscores, dots or hyphens. Limits are 4 MiB of input and total decoded key/value text across rows, 10,000 rows, 1,024 variables per row/effective snapshot, 1 MiB per value, and 10,000 planned/executed request steps across the run. CSV parsing also caps all cells (including headers) at 100,000; JSON retains the existing bounded parser's depth/node/number limits. Merged variable size/count limits for every row are checked before traffic.

Initial precedence is globals (Postman only), collection/inherited environment values, then the current row, then explicit `--env-var` overrides (last override wins). Empty data values override environment values; a missing JSON key falls back to the environment. Each row starts from the same base snapshot, so extraction/hook changes from another row cannot leak in. Native workflow changes still flow between requests within the row, and failed-attempt updates remain rolled back. Retries and branches stay on the current row and share the run's execution/retention budgets. Runs without a data file keep their existing iteration-state behavior.

Postman runs prepare every selected request for every row before sending, so even a later row with an invalid expanded URL blocks the whole run. Native runs retain per-step expansion for response-derived variables/hooks; later errors can follow earlier traffic and are recorded in partial reports. Reports use the existing one-based `iteration` number, and JSON summaries include `iterationDataRows` when data is supplied. Normal output omits row values; explicit raw response export may contain them. Data files are read-only and protected from report/raw-output overwrite. Offline `preflight` does not yet accept iteration-data options.

For macOS CI after checkout and Xcode setup:

```sh
swift build --product RillCLI
products="$(swift build --show-bin-path)"
"$products/RillCLI" run ./fixtures/collection.json \
  --environment-file ./fixtures/environment.json --report ./results.json --json
```

Use sanitized fixtures and explicitly supplied protected environment files for CI credentials. This example requires macOS; it does not establish Linux/Windows support.

## HTTPie-style terminal commands

These commands are in development source. Build the current checkout first. The previously published 0.4.6 archive predates them.

```sh
rill http --offline PROPFIND :8080/files X-Tag:one X-Tag:two
rill http --offline -pB :8080/people '[0][name]=Ada' '[2][active]:=true'
rill http --offline --multipart --boundary Demo :8080/upload title=Example 'part@./example.txt;filename=example.txt;type=text/plain'
rill https --check-status -F --all -vv example.test/items tag==one tag==two
rill http --manual
rill httpie cli export-args
```

**Treat terminal output as private.** These commands can print URLs, cookies, credentials and complete messages, including in offline mode. Use `rill request` for a masked summary and an explicit workspace, saved auth profile or test creation. Flags depend on the command. For example, `-d` means download under `http` and data under `request`. Run [the loopback exercises](../scripts/test-http-terminal.py) against a built CLI to check behavior. The [runtime guide](TERMINAL-INTEGRATION.md) covers external HTTPie plugins, session upgrades and update checks.

### Building requests

- `http` and `https` choose the default scheme for a bare host or localhost shortcut. Set `--default-scheme` to override it. Use `://example.test/path` with the default scheme, or `:8080/path` for localhost. An explicit scheme wins. Use `--path-as-is` to retain literal dot segments. Otherwise both the preview and sender resolve `.` and `..` while preserving repeated slashes and encoded separators. Only HTTP and HTTPS targets are accepted.
- The default method is GET, or POST with a body. Supply a custom method such as `propfind` before the URL. The sender uppercases the method. Use a full HTTP(S) URL to distinguish the destination from request items. For a single-label host followed by field assignments, write `http://intranet q==test` or `GET intranet q==test`. Rill rejects an ambiguous `intranet q==test` and accepts the explicit `localhost` shortcut. The terminal sender supports GET and HEAD bodies.
- Use `Header:value`, `Header;` for empty, `Header:` to suppress, and `Header:@file` for UTF-8 file contents. Quote shell punctuation. Repeated ordinary headers are separate lines. Duplicate framing, credential and singleton fields are refused. Use `--max-headers` for the response count, 1–10,000, with a separate 1 MiB header byte limit.
- Use `q==text`, `name=text` and `count:=42` for query, JSON string and typed JSON. The file forms are `==@`, `=@` and `:=@`. Quote an item such as `'text=\@literal'` to send a leading at sign without opening a file. Backslashes before `:`, `=`, `;` and `@` quote those characters. Header files lose surrounding whitespace and query files lose trailing LF bytes. Body text files keep newline bytes. File contents are not unescaped. Query items group repeated names in first-seen order and encode a space as `+`. Use `[]` to append, `[3]` to index, `[\3]` for a numeric object key, and backslash escapes for brackets or separators in keys. Gaps become nulls. Conflicting assignments fail. The field builder limits paths to 32 levels, indices to 9,999 and the encoded body to 1 MiB.
- Use `--raw TEXT`, `@file`, `-f` for forms, `--multipart` or `name@path` for file parts. Rill infers the file type from its extension. Override with `;type=` or `;filename=`. Use `\;` for a literal semicolon inside a path or filename. Input files must be regular files. A custom boundary may contain at most 70 token characters and must not occur in any part.
- Input pipes and redirected files supply bytes automatically unless `-I` is set. Buffered input files and stdin have a 32 MiB limit. Use `--chunked` with a live pipe for streaming uploads up to 256 MiB. Streaming stdin cannot be replayed across redirects. Asking to print the request body retains uploaded bytes in memory for the transcript. Use `-x` for deflate when smaller, or `-xx` to force compression. Compression buffers the input.

### Transport, authentication and sessions

```sh
rill https -A digest -a alice example.test/private
rill https --verify ./ca.pem --cert ./client.pem --cert-key ./client.key --cert-key-pass - example.test/me
rill https --session demo example.test/login
rill https --session-read-only demo example.test/me
```

Use `-a USER` to prompt on a controlling terminal or supply `USER:PASSWORD` for Basic or Digest. A trailing colon represents an empty password. With `-A bearer`, pass the token alone. An explicit `-A` or `--auth-type` requires `--auth`. To reuse session authentication, omit both flags. Values on the command line can appear in shell history or process listings. Automatic .netrc lookup is limited to verified HTTPS. Use `--ignore-netrc` or an explicit `--netrc-file`.

Server verification is on. `--verify CA_FILE` sets custom roots. `--verify no` explicitly disables verification. TLS defaults to 1.2 or newer. Invalid protocol choices fail in both offline and live mode. Offline validation does not read the certificate or test the backend cipher list. `--ssl tls1.2`, `--ssl tls1.3` and `--ciphers LIST` depend on system libcurl and its TLS backend. Private keys may be in a combined PEM or separate file. An encrypted PEM prompts on a controlling terminal. For supported encrypted PKCS#8 keys the terminal uses the shared in-memory key loader and passes the result directly to libcurl. Other encodings depend on the selected system TLS backend. No clear private-key file is created. Use `--cert-key-pass -` to request the prompt explicitly or `--cert-key-pass VALUE` to provide the passphrase directly. Previously saved Keychain profiles are available through `request`.

Repeat `--proxy http:http://localhost:8080` and `--proxy https:socks5://localhost:1080` to route by destination scheme. An unqualified proxy covers both schemes. Proxy URLs can use HTTP, HTTPS, SOCKS4, SOCKS4a, SOCKS5 or SOCKS5h. Use `socks5h` for proxy-side name resolution. A URL with `user:password@` supplies proxy credentials and can be visible in shell history. An explicit proxy overrides environment proxy and bypass settings. Use `--proxy-bypass` for explicit exclusions. Otherwise the sender reads `HTTP_PROXY` or `HTTPS_PROXY`, then `ALL_PROXY`, with exclusions from `NO_PROXY`. Lowercase environment names take precedence. If `REQUEST_METHOD` is set, the sender ignores uppercase `HTTP_PROXY` because CGI can derive it from an incoming header. Use `--proxy-ca-cert FILE` to provide private trust roots for an HTTPS proxy independently of server verification. The installed libcurl backend must support HTTPS proxies.

Use `--session NAME` for an origin-specific file or `--session ./path` for an explicit one. On a live request, `--session-read-only` initializes a missing session. Subsequent read-only requests leave the file unchanged. The session store encrypts cookies and eligible HTTPS request headers, including explicit Accept, User-Agent and Authorization values. HTTPS sessions can also retain Digest credentials for future challenge responses. Repeated eligible headers keep their value order. Digest and repeated-header files require a terminal sender that understands these records. A read-only send can override or suppress a stored field without changing it. `--offline` reads either session mode without writing a session, key or lock file. A missing session gives an empty preview in either mode. A CLI `Cookie:name=value` supplies origin-bound cookies with a root path. Use unique names, separated with semicolons. Overrides join the private cookie jar so server-issued replacements can take effect on redirects. Writable sessions save those cookies encrypted. The default key is a private file under the configuration directory. Use `--session-key-file` to select a separate protected key. Protect both files. These sessions stay bound to one origin. Use `rill httpie cli sessions --help` for [native masked inspection, edits and HTTPie JSON import](TERMINAL-INTEGRATION.md). Older HTTPie formats need an explicit runtime upgrade first.

Redirects stop by default. Use `--follow` and `--max-redirects` (default 30, maximum 100). An eligible cross-origin GET or HEAD starts with a fresh header set, without auth, cookies, .netrc or a body. TLS downgrades, client identities, session state and nondefault trust prevent cross-origin forwarding. The request timeout spans the redirect chain and accepts positive values up to 300 seconds. `--timeout=0` disables the deadline. `--max-redirects=0` removes the default 30-hop limit. The independent 100-hop ceiling, byte limits and cancellation still apply.

### Output and automation

- Interactive output includes response headers and body. A pipe receives body bytes by default. Choose message sections using `--print HBhbm` for request headers, request body, response headers, response body and metadata. Use `--history-print` with `--all` or verbose mode for intermediate responses. The last explicit `--body`, `--headers`, `--meta` or `--print` selector overrides verbose output regardless of flag order. Resetting any of those aliases clears the shared selector for the entire argument list. With `H` selected, live sends use captured request lines and headers, excluding proxy credentials and automatic .netrc authentication. Offline output shows prepared fields and cannot include a negotiated Digest response. Other controls include `--all`, `-v`, `-vv`, `-q`, `-qq`, `-h`, `-b`, `-m`, `--debug` and `--traceback`.
- Use `--pretty all|colors|format|none`, `--response-mime`, `--response-charset` and `--style NAME`. The sender accepts all HTTPie 3.2.4 style names. Run `--manual` for the list. Rill maps names, strings and literals to terminal ANSI colors for JSON, XML, HTML, JavaScript, CSS and URL-encoded forms. JSON formatting decodes Unicode escapes with either key-order setting. Sorting preserves repeated object keys in their original relative order. It detects JSON objects and arrays under text media types unless you explicitly override the response MIME type. XML formatting keeps the original declaration when present and uses the selected indent width. Use `bw` or `NO_COLOR` to disable colors. `--format-options` accepts comma-separated `json.indent:4,json.sort_keys:true,headers.sort:true,xml.indent:2,json.format:true,xml.format:true`. Use `--sorted` or `--unsorted` to control ordering. `--stream` supports raw output or line-by-line formatting. Event streams also select streaming. Formatted JSON `data:` records retain the SSE field prefix and event boundaries. For formatted text the response charset override takes precedence over the Content-Type charset. Redirected unformatted output preserves raw bytes unless a charset override requests decoding.
- `--output FILE` writes a response atomically, up to 16 MiB. `--download` allows 256 MiB, reports progress on stderr and selects a nonconflicting name from Content-Disposition or the URL on a terminal. Redirected downloads without an output path stream to stdout. Existing files are protected unless `--overwrite` or an explicit resume is requested.
- `--download --output FILE --continue` checks the existing prefix against the server and requires a strong ETag before requesting the suffix. Supply `--resume-etag '"tag"'` when you already know the original validator. Missing or invalid range evidence fails safely. Download continuation requires GET with redirects disabled.
- `--check-status` and download mode return 3, 4 and 5 for HTTP 3xx, 4xx and 5xx. With `--follow`, a final 3xx without a redirect returns 0. Reaching the redirect limit returns 6. Invalid TLS versions, missing explicit authentication, transport and other runtime failures return 1. Usage errors and timeouts return 2. Cancellation returns 130. `-q` hides ordinary output and `-qq` additionally suppresses runtime diagnostics.
- Set `default_options` to a JSON string array in `~/.config/rill/http/config.json`. `RILL_HTTP_CONFIG_DIR` selects another directory. For example, `{"default_options":["--pretty=none","--ignore-netrc"]}`. Use `--no-OPTION` to reset a setting and `--no-config` to disregard defaults. Keep the directory private and trusted. Defaults can affect the destination proxy and credential handling.

## Ad-hoc HTTP requests (development source)

```sh
rill request :8080/health --save-test ./health.json
rill run ./health.json --format native
```

The first command sends a request and creates a new plaintext native file with the received status as the expectation. Check that status before keeping it. Use self-contained inline requests. File bodies, sessions, authentication options, environment dependencies and credential-like field names are rejected. Raw bodies and ordinary fields may still contain private data.

These workflows are available in the 0.4.6 preview. See the [release guide](RELEASE.md) for install and verification details.

```sh
rill request GET https://example.test/health --json
rill request :8080/health --json
rill request POST 'https://example.test/items' -H 'Content-Type: application/json' \
  -d '{"name":"{{name}}"}' --env-var name=fixture --output ./response.json
rill request GET '{{base}}/health' --workspace ./workspace.json \
  --environment Local --auth-profile Service --tls Corporate
```

`request [METHOD] URL` uses the shared HTTP engine without creating a request or reading the desktop workspace. It accepts the standard methods and custom HTTP tokens up to 64 ASCII bytes. Explicit methods are uppercased. Omit the method for GET, or POST when a body option is supplied, including an empty body. `:`, `:/health` and `:8080/health` expand to HTTP URLs on `localhost`. For a bare host, supply `--default-scheme https` or `--default-scheme http`, for example `rill request example.test/health --default-scheme https`. The option also selects the scheme for localhost shorthand and preserves explicitly written schemes. Scheme completion runs before variable expansion. If a variable supplies the entire URL, omit the option and include its scheme in the variable. Saved environments/authentication/TLS profiles require an explicit `--workspace`; only metadata is loaded, with named credentials resolved by the existing credential provider when needed. Nothing is saved back.

Add `--offline` to preview preparation for a buffered request without sending it. The JSON summary shows the method, body size when known, and whether named credentials defer validation. Add `--raw-preview` to include the prepared URL, headers and base64 body. Raw preview can expose inline secrets and rejects requests that need named credentials. It represents the prepared request before transport adds its own headers. Offline mode supports inline, text-file and URL-encoded form bodies. Streaming uploads, sessions, explicit TLS options and response destinations require a live request.

Repeat `--query-param NAME=VALUE` to append query fields to a live request or offline preview. Split each field at the first equals sign. Empty values and repeated names are allowed. The engine expands variables and percent-encodes the new fields while preserving the existing URL query.

Repeat `--header-file NAME=FILE` to read individual header values from local files in live requests and offline previews. Each file must be a regular UTF-8 file of at most 8 KiB. Trailing CR and LF bytes are stripped. Embedded line breaks and template markers (`{{`) are rejected. Response destinations and cookie session paths must be distinct from these inputs. If you use `--raw-preview`, the preview includes the file-backed header values.

Repeat `--json-field PATH=TEXT` or `--json-field PATH:=JSON` to compose a JSON object. For example, use `--json-field 'user[name]=Ada'` and `--json-field 'user[active]:=true'`. In array paths, `[]` appends and `[0]` addresses an index. Indices start at zero and can leave null gaps. Top-level array paths and escaped object keys are supported. Quote bracket paths for your shell. Duplicate assignments and conflicting paths fail before sending. Values are literal, and typed values keep their JSON types. Use this option as the sole body source for a request, including offline previews.

Use `--body-stdout` to pipe the raw response body into another command. Stdout contains only the buffered body bytes, including for HTTP error responses. Diagnostics stay on stderr, and the HTTP exit status is unchanged. This explicit raw output can contain sensitive data. Choose it as the sole response output mode.

Use `--stream` to send raw response chunks to stdout as transport receives them. This mode does not buffer the full body and is exclusive with formatted output, headers-only output, file destinations, `--quiet`, and `--json`. Bytes already delivered to a pipe remain there if the request later fails or is canceled. Diagnostics and redirect traces use stderr. The normal HTTP failure status and cancellation exit codes apply.

Use `--pretty-json` to print only the UTF-8 JSON response body with two-space indentation. It preserves key order, duplicate keys, number spellings, and string escapes. It formats valid JSON regardless of the response media type. Empty bodies produce no output. Malformed, non-UTF-8, or oversized JSON exits 3 with a diagnostic on stderr and no body on stdout. The formatter accepts up to 8 MiB of input and applies the shared JSON depth and output limits. Valid JSON from non-2xx responses is still printed with exit 3. Choose this as the sole response output mode.

`--color auto|always|never` controls status, header and formatted body colors. Automatic color requires a terminal, honors `NO_COLOR` and skips `TERM=dumb`. Use `--color always` to force colors through a pipe. Styled body output escapes non-layout control characters and skips syntax colors above 1 MiB of formatted text. Raw `--body-stdout`, file output and machine `--json` never add ANSI styles.

Use `--pretty-xml` to print a UTF-8 XML response with four-space indentation. Documents with mixed element and text content or `xml:space="preserve"` retain their source layout. XML formatting accepts up to 512 KiB of input and 64 element levels. It rejects malformed XML and the literal `<!DOCTYPE` marker, even inside comments or CDATA, and disables external entity loading. Like JSON formatting, it requires exclusive stdout output, leaves empty bodies empty, and prints valid error bodies with exit 3.

Use `--no-follow` to return the first response for a live request or download. By default, Rill follows same-origin redirects. A stopped redirect retains its HTTP status and uses the existing non-2xx exit code. Downloads install a file only after a successful response.

Use `--max-redirects N` to follow at most 0–20 same-origin hops and `--show-redirects` to print each observed status, hop number, and decision reason on stderr. The trace omits URLs and headers. A stopped redirect exits 3. Cross-origin redirects stay stopped, including requests using explicit proxies, file TLS identities or encrypted sessions.

Use `--proxy URL` to choose an HTTP CONNECT (`http://`), TLS-wrapped HTTP CONNECT (`https://`), or SOCKS5 (`socks5://`) proxy for the ad-hoc request. The explicit configuration takes precedence over regular platform proxy selection and disables failover to a direct connection when that proxy fails. Repeat `--proxy-bypass DOMAIN` to exclude a domain through the platform proxy matcher. For proxy authentication, pair `--proxy-user USER` with `--proxy-password-file FILE`. Proxy credentials are configured on the proxy connection only. Rill rejects proxy URL userinfo and uses the platform configuration when `--proxy` is omitted. For an HTTPS proxy with a private issuer, use `--proxy-ca-cert FILE` to trust a bounded PEM or DER bundle for the proxy connection only. The proxy hostname still has to match its certificate. This option leaves origin TLS trust independent.

Use `--stdin` to read a UTF-8 body from a pipe or redirected file. It is an explicit alternative to `--data`, `--data-file`, `--binary-file` and `--form`. Input is capped at 1 MiB, read until EOF and subject to the request's `--timeout` as a separate input deadline. The body uses the same template expansion as inline text and works with offline preview.

Use repeatable `-H`/`--header name:value`, `-d`/`--data TEXT` or `--data-file FILE` (UTF-8, at most 1 MiB). Development source also supports explicit binary and form uploads:

```sh
rill request PUT https://example.test/blob --binary-file ./image.bin
rill request POST https://example.test/upload --form 'title=Example' --form 'file@./image.bin'
rill request POST https://example.test/search --form 'q=Rill API' --form 'tag=swift' --form 'tag=cli'
```

A form with only text fields is URL-encoded. Adding a `NAME@PATH` field or `--multipart` selects multipart. Repeated names and field order are preserved. Paths are literal and files must be regular files. The complete binary or multipart upload is limited to 256 MiB. Body modes are mutually exclusive. Explicit GET and HEAD bodies use a dedicated HTTP/1.1 connection in the shared engine. An empty text body sends a length of zero. Omitted bodies have no payload length. Some intermediaries reject or ignore these requests. Repeated ordinary header values are combined in order. Sensitive, framing, singleton and file-backed headers must be unique.

Temporary `--env-var key=value` overrides saved environment values. The last occurrence wins, including empty values. `--timeout` accepts 1–300 seconds. A saved insecure profile requires `--allow-insecure`. For headless mTLS, use [explicit file TLS options](#ca-trust-and-mutual-tls-from-files), including a single exact `--ssl-client-origin`. Choose either explicit file TLS or a saved `--tls` profile. Certificate maps are for collection file runs.

```sh
rill request GET https://example.test/archive --download ./archive.zip --json
```

`--download FILE` streams a successful GET into a private temporary file in the destination directory, then installs it atomically. The directory must exist. The limit is 256 MiB. Failed HTTP responses, incomplete transfers, size-limit failures and cancellation leave any existing destination intact. Use `--overwrite` to replace an existing file after a successful transfer.

Add `--resume-etag '"strong-tag"'` to resume an existing partial file. Supply the strong ETag from the representation that produced that prefix, including its quotes. Rill sends `Range` and `If-Range` with identity encoding. A 206 response must provide the same ETag, an exact range through the end of the representation, and the complete suffix. A 200 response restarts the transfer into a temporary file. The 256 MiB total limit still applies. Failed validation, cancellation, or a detected change to the original file preserves the existing destination.

Ordinary output is a redacted status, timing and byte summary. `--json` emits `schemaVersion: 1`, `status`, `duration` in seconds and `bodyBytes`. `--quiet` suppresses the summary. Use `--output FILE` for explicit raw response export, including on non-2xx responses, with the usual 16 MiB limit. Choose either `--output` or `--download`. Both protect workspace, body and TLS inputs from overwrite. Non-2xx and transport failures exit 3, invalid configuration exits 2, and cancellation exits 130. The command runs a single request with no saved hooks or assertions. Cookies are disabled unless an encrypted session is selected.

Use `--headers-stdout` for the HTTP status and all response headers, or repeat `--response-header NAME` to select headers by case-insensitive name. Add `--json` for a versioned object with `status` and a `headers` array of name/value pairs. Rill closes the response after receiving its headers. With redirects enabled it shows the final response. Use `--no-follow` to inspect the first redirect. Non-2xx responses still print their headers and exit 3. Header output can contain secrets such as cookies. Text output escapes control characters. This mode requires a live request and cannot be combined with a body destination or `--quiet`.

### Persist cookies across requests

```sh
(umask 077; openssl rand -hex 32 > ./session-key.txt)
rill request POST https://api.example.test/login --data-file ./login.json \
  --session ./cookies.rill --session-key-file ./session-key.txt
rill request GET https://api.example.test/me \
  --session ./cookies.rill --session-key-file ./session-key.txt --json
```

Development source supports opt-in cookie sessions for `request`, including streaming downloads. Use a dedicated random 32-byte key written as 64 hexadecimal digits. The key and any existing session must be regular, owner-only files. Rill creates the encrypted session and its lock with private permissions in an existing directory. Store the key separately from the session when sharing or backing up files.

The first completed request binds the session to its resolved scheme, host and port. Reusing it for a different origin exits 2 before sending. The native jar applies cookie path, Secure and expiry rules. A session retains ordinary server cookies across invocations, including cookies without an expiry. Request bodies and TLS credentials stay invocation-local. Header overrides and auth also stay invocation-local unless explicitly saved. Explicit Cookie headers and insecure TLS settings are rejected with a session. Non-Secure cookies on an explicitly selected HTTP origin travel over HTTP.

On verified HTTPS origins, repeat `--session-save-header NAME` to persist selected prepared header values. Use `--session-save-auth` for the prepared Authorization header. Header-based API keys can be selected by name. Query authentication and client TLS material stay invocation-local. Explicit headers or authentication on subsequent requests override saved values for that invocation unless selected for saving again. Saved values are encrypted with the cookies. Cookie-only files remain readable, and files containing persisted headers use the new session format.

The session is authenticated with AES-GCM and limited to 128 cookies and 256 KiB on disk. The key is supplied from its explicit file, with no Keychain lookup for session encryption. A concurrent invocation using the same file exits 2 before sending. Updates replace the prior encrypted file atomically. A completed HTTP error response can still set or expire cookies. Cancellation, transport failure and an unsuccessful session write preserve the previous session. The session is separate from Workbench and run-local cookie jars.

## Terminal run experience

Use `run-collection --all-saved --workspace ./workspace.json` to include unfiled requests in workspace order. This form requires an explicit workspace and no collection operand. Saved `run-request`, `run-collection`, `run-folder` and `contract-check` accept `--cookies` for an isolated jar and `--execution-limit N` for 1–10,000 attempts.

`run-request`, `run-collection` / `run-folder`, and `contract-check` now default to a human summary. This replaces the previous three-boolean stdout object; automation consuming it must add **`--json`**. Other metadata commands retain JSON. `perf` also defaults to a readable summary; add `--json` for its complete structured samples.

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

The summary shows final request visits, checks across all attempts, retries, recovered visits, skipped/cancelled work, received body bytes and response latency (mean/min/max/nearest-rank p95). A branch may revisit a request; visits are not unique requests. Planned steps describe the original collection/iteration plan, not a completion denominator for branching flows. A recovered retry passes the visit while its failed checks remain counted in the all-attempt check totals. Request results show up to 30 visits and failure diagnostics show up to 200 terminal failures.

`--detail` shows attempt/iteration, method, saved request name, HTTP status, elapsed time, body size and individual numbered checks, including failed attempts later recovered by retries. Up to 200 attempt records and 50 retained checks per record are displayed; omissions are explicit. `--report FILE` retains the existing full bounded JSON/Markdown/JUnit artifact; `--allure DIRECTORY` remains supported. Check labels and runtime values remain omitted because they can contain secrets. Request names are visible metadata; URLs, headers, payloads and raw error strings are never printed by these views. Terminal controls and bidirectional overrides in names are stripped.

Performance reports show throughput, p50/p95/p99 and min/max latency, plus optional per-sample detail. Performance latency includes failed executed samples; unexecuted/cancelled samples are excluded. Collection response latency includes only attempts that received an HTTP response. Neither report invents timing or success values for missing responses.

Live progress goes to stderr and the final summary goes to stdout. `--progress auto` requires both streams to be terminals and skips `TERM=dumb`. Use `--progress always` in a CI log or `--progress never` for a final report only. `--json` and `--quiet` always suppress live output. `--color auto` respects `NO_COLOR` and `TERM=dumb`. Use `--color always` or `--color never` to override it. Machine JSON stays free of ANSI styling.

### Run a saved contract batch

Use `contract-run` with the definition ID from `openapi-list` and optional exact request IDs from a review or `list`:

```sh
rill contract-run SOURCE_ID --workspace ./workspace.json \
  --request-id REQUEST_UUID --request-id ANOTHER_UUID \
  --continue-on-failure --report ./contracts.json --json
```

The command sends requests to their configured endpoints in saved workspace order. Omit `--request-id` to select every saved request linked to the source. The entire selection requires current operation links and enabled contract checks before traffic. Linear hooks and extractions use the shared workflow engine. Hooks containing `next` or `stop` reject before traffic. The default stops after the first failed visit. `--continue-on-failure` runs the remaining visits.

Use `--report-format json|ndjson|markdown|junit|html|ndjson` with `--report FILE`. The report uses request IDs and redacted outcomes. Existing report files require `--overwrite`. The batch reads saved workspace data and resolves credentials for selected requests as needed. It uses the same assertion, configuration, runtime and cancellation exit codes as other run commands.

## Offline collection preflight (since 0.4.4)

Included since 0.4.4. Build `RillCLI` from source or use the packaged CLI to inspect a local Postman v2 collection without importing or sending it:

```sh
swift run RillCLI preflight ./collection.json \
  --environment-file ./environment.json \
  --env-var runCleanup=true \
  --ssl-client-cert ./client.crt \
  --ssl-client-key ./client.key \
  --json
```

`--env-var` is repeatable; precedence is collection variables, then enabled environment values, then overrides (last override wins). Empty override values are valid. Other run commands reject these new file options rather than silently ignoring them. Explicit Postman globals are supported as described above. Use `run FILE --dry-run` to preview a Postman v2 or native v1 file run with JSON/CSV iteration data and the same selection options as execution.

Preflight blocks nonempty foreign scripts at collection/folder/request scope, unsupported importer representations, omitted transport settings, unresolved/cyclic/over-budget template references, invalid environments and empty collections. Script-produced variables are not inferred. Diagnostics identify JSON locations using indices, without echoing request names, arbitrary keys, URLs, variable values or script text. Terminal output shows the first 20 diagnostics by default; `--detail` expands it. At most 1,000 diagnostic records are retained; the total blocker count remains visible. Static variable analysis is bounded and conservative; it recognizes the supported `$uuid`, `$timestamp`, `$email` and `$randomInt a b` syntax without generating values. Unsupported dynamic names and malformed arguments remain blockers. It does not evaluate JavaScript or arbitrary body-file contents.

Use `--translate-scripts` for the explicit [bounded native script subset](SCRIPT-SUBSET.md), in Postman `run` or offline `preflight`. This enables no JavaScript runtime; every selected inherited block and branch target must compile before traffic. Normal mode still blocks foreign source. See the subset guide for exact grammar, scoped mutations, row isolation, skip/branch outcomes, raw export behavior and conformance limits.

Use `--script-inventory` with `--json` or `--detail` for an opt-in [script compatibility inventory](COMPATIBILITY.md): original collection/folder/request event locations, selected-descendant counts, declared-disabled flags and redacted lexical API hints with source coordinates. The inventory alone never enables JavaScript or translation; combine it with `--translate-scripts` to validate the finite subset. Opaque syntax, inspection budgets and omitted source records are explicit; known hints do not establish executable support. Existing script blockers and exit codes remain unchanged. The optional JSON field is `checks.scriptInventory`; it is absent by default.

Optional PEM certificate/key inspection uses the fixed system `/usr/bin/openssl` with bounded input/output and deadlines. It checks PEM parsing, public-key pairing and certificate notAfter expiry only. It does not verify notBefore validity, certificate chains, hostname, revocation, server trust or actual mTLS negotiation. Offline inspection supports unencrypted PEM keys. File runs also support encrypted PKCS#8 PEM keys, PKCS#12 and custom CAs. No private key or password is printed or imported into Keychain.

Exit 0 means these static checks passed, **not** that the suite executed or matched Newman semantics. Blocked/invalid input exits 2; cancellation exits 130. JSON output has `passed`, `sendsRequests: false`, and a versioned `checks` object containing counts and `{code, location}` diagnostics. Malformed/unreadable input can instead produce a redacted stderr configuration error with exit 2. No request, workspace import, credential hydration or file export occurs.

## Offline OpenAPI change review (development source)

Get the saved definition ID with `openapi-list`, then review a candidate before refreshing:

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

## Saved mock projects (development source)

`rill mock-generate ./session.har --from-har --output ./routes.json` converts a bounded HAR 1.2 recording with complete text or base64 responses into a mock project. Use **From HAR** in Local Mocks for the same conversion. Review generated paths such as `/recordings/1` before starting a server. Each entry keeps the method, status, batch ID and source index. Headers and addresses are dropped, JSON keys and values are replaced and other content becomes a placeholder. Review structure and status codes before sharing. Keep the original HAR private.

`mock-generate FILE --output PROJECT [--seed UINT64]` creates a portable mock project from a local OpenAPI or Swagger JSON/YAML file. A seed makes supported schema-derived responses reproducible while retaining explicit examples, defaults and constants. The command does not open a workspace, fetch definitions or start a listener. Existing projects require `--overwrite`. Review generated payloads before sharing them.

`mock-serve --project FILE [--port N] --json` reads the desktop's version 1 project format without opening a personal workspace. `--routes FILE` retains legacy route-array support; choose exactly one input. Readiness is compact one-line JSON, including the ephemeral loopback port. `--control-stdin` accepts bounded newline-terminated `status`, `reset` and `stop`; EOF stops normally. Ctrl+C/SIGTERM stops and exits 130. See [Local mocks](wiki/Local-Mocks.md) for matching, scenario, file and resource limits. No listener starts implicitly and no LAN bind is available.

## Reproducible runs and comparison (development source)

`rill report-diff ./baseline.json ./current.json --raw-html-diff ./private.html` writes a separate offline comparison from raw snapshots. It can expose sensitive paths and abbreviated values. The display is limited to 1,000 changed entries and 1,000 JSON differences. Use a fresh file and keep it private. The flag cannot be combined with `--metadata-only`. A change still exits 4.

Versioned `run --config FILE` defaults, scoped `--seed`/`--seed-time`, `--deadline`, redacted GitHub annotations, NDJSON events and explicit raw `--comparison-output` snapshots are documented in [Run investigation](RUN-INVESTIGATION.md). `report-diff BEFORE AFTER` compares normalized JSON/header/shape, status/check/retry and latency drift; ordinary redacted reports require `--metadata-only`. Unknown data cannot prove equality. Raw snapshots can contain credentials; they are separate from safe ordinary JSON/HTML exports.
