# Roadmap: CLI-first API testing

Rill 1.0.0 targets macOS 15 and later on Apple silicon. Checked items describe implemented behavior with evidence for the stated scope. Release sign-off stays separate. For each revision, inspect the [Swift CI matrix](https://github.com/alby-raju/Rill/actions/workflows/swift.yml) and [Security](https://github.com/alby-raju/Rill/actions/workflows/security.yml) results before using hosted evidence. See [features and limits](docs/FEATURES.md) and the [CLI guide](docs/CLI.md) for current behavior, and the [capability audit](docs/1.0-CAPABILITY-AUDIT.md) for implementation history.

## 1.0 scope and release-critical sequence

Prioritize local API development and CI on macOS. The [distribution plan](docs/RELEASE.md) covers an app disk image and standalone CLI ZIP for Apple silicon, plus a verification kit. Hosted team collaboration and Linux/Windows desktop apps are outside the 1.0 scope.

| Gate | Evidence and remaining acceptance |
| --- | --- |
| G0 — Daily-workbench reliability | Compact and wide native selector, resize, tab-menu and response checks run alongside [installed upgrade and recovery checks](docs/TESTING.md#installed-application-checks). Still verify owner keyboard flow, focus, VoiceOver, live appearance and a physical upgrade. |
| G1 — File-based execution | The [installed suite](scripts/installed_workflows.py) tests native and Postman selection, precedence, no-traffic rejection, deadlines, cancellation, input hashes and reports against Apache. Closed-desktop CI also checks workspace metadata. Verify independent owner inputs and Keychain isolation on a clean account. |
| G2 — Reproducible headless inputs | Two rows of JSON and CSV, empty and disabled variables, four overrides, paths with spaces, real Apache mTLS, a custom CA and simultaneous redacted terminal/JSON reports are exercised locally. The [600-request archive check](scripts/verify-installed-cli-tls.py) adds two client identities. Owner-service results remain external. |
| G3 — Workflow compatibility | Sixteen [stock Newman comparisons](scripts/script-conformance/README.md) check order, mutation, headers, assertions and exits. Repeat on independently supplied owner workflows before claiming broader compatibility. |
| G4 — Session and investigation | Apache verifies cookie rotation, expiry and path and process isolation. Seeded JSON and CSV runs must agree before controlled drift. Private HTML escapes hostile content. Check deployment-specific sessions and independent CI baselines. |
| G5 — Acceptance and distribution | The [122 criteria](docs/CAPABILITIES.csv) retain their individual acceptance states. See [evidence and follow-up by ID](docs/ACCEPTANCE.md). The [independent broker checks](docs/TESTING.md#independent-local-brokers) cover local RabbitMQ, Mosquitto and Kafka. Both Xcode versions check mounted disk images, archives and performance on Apple silicon. Verify the exact revision, release attestations, physical installs, external protocol services and remaining manual criteria before release. |

## 1. CLI file runner and migration diagnostics

Start with [one local request and a collection](docs/CLI.md). The [team workflow checks](scripts/verify-cli-team.py) cover [Postman selection](docs/CLI-SELECTION.md), server overrides, secret bindings and progress while requests are in flight. Separately verify [OAuth](docs/CLI-OAUTH.md), [private CA trust and mTLS](docs/CLI-TLS-DIAGNOSTICS.md) and [report reproduction](docs/RUN-INVESTIGATION.md) against an authorized service. Keep synthetic and independent results separate.

- [ ] **CLI-04 — CLI installation.** The [standalone check](scripts/installed_shells.py) verifies completion behavior and resource discovery across symlink upgrades. The [Homebrew evaluation](docs/adr/0002-distribution-and-clients.md) recommends retaining the ZIP for now. Verify a clean Apple silicon installation for the same candidate before closing.

## 2. Workflow compatibility and trustworthy reports

- [x] **COMPAT-01 — Construct diagnostics.** Independent parser coordinates for 74 statements across 16 collections match recognition and translation. Eleven negative cases check rejected calls and syntax with CRLF and multibyte prefixes. See [diagnostics](docs/COMPATIBILITY.md).
- [x] **COMPAT-04 — Differential conformance.** Sixteen recorded Newman 6.2.3 cases cover order, headers, assertions, exports and exit status. Two additional Rill cases block unknown or remote source before traffic. See the [reference corpus](scripts/script-conformance/README.md).
- [x] **REPORT-01 — Failure investigation.** HTML reports preserve structural or saved selections, execution options and required input placeholders for file, saved, desktop and contract runs. Bash and Zsh checks exercise the [reproduction commands](docs/RUN-INVESTIGATION.md#reproduce-a-run-from-offline-html) and missing-input refusal.
- [x] **REPORT-02 — Offline comparisons.** Explicit private HTML from raw snapshots includes bounded escaped JSON paths and abbreviated values. Ordinary reports omit response contents.

## 3. First-class mock workbench

- [x] **MOCK-04 — Sanitized replay.** Import complete HAR 1.2 entries as synthetic mock routes with batch and entry provenance. The tests verify redaction, validation, project export and loopback replay.
- [x] **Independent mock acceptance.** The relocated app opens Local Mocks through the shared tool registry, closes the sheet, checks listener lifetime, port conflicts, reset and shutdown. An [independent client](scripts/installed_mock.py) checks oversized input and replays the exported project on the CLI. Manual discovery remains part of G0.

## 4. Performance and features that earn repeat use

- [ ] **PERF-01 — Baselines.** The [measurements](docs/PERFORMANCE.md) cover 600 scripts, 600/5,000/10,000 requests, system curl and repeated installed interactions. Compare both Xcode versions on Apple silicon and retain independent workload results.
- [x] **PERF-02 — Responsive desktop.** Installed cold and warm runs measure editor, search and 100-tab interactions. Lazy tab rendering retains the active tab and menu behavior. See [native results](docs/PERFORMANCE.md) for p95 CPU and memory, including slower opening samples.
- [x] **PERF-03 — Efficient runner.** Measured serial and four-process isolated workloads separately from stateful runs. The CLI now streams Allure files individually. [Published measurements](docs/PERFORMANCE.md) include throughput and peak memory at each size. Script, cookie and variable chains remain serial.
- [x] **FLOW-01 — API change workflow.** Generate impacted examples and mocks from a review. [The workflow check](scripts/verify-review-workflow.py) replays two candidates, verifies linked contract reports and finds a changed JSON value.
- [x] **FLOW-02 — Migration and reproducibility.** Extended [read-only diagnostics](docs/PROJECT-REVIEW.md) to HTTPie, Insomnia v4, HAR and Postman variable files. Seven migration scenarios include SDK-generated Postman data checked against Newman traffic, nine replays and rejection of unsupported HTTPie settings.

Use 200 ms for p95 warm listing at 600 requests and 100 ms of main-thread CPU for search and Close All. Investigate stable regressions above 20% using matched workloads, throughput, latency and memory. Keep machine-specific results separate.

## 5–6. Linux and Windows: CLI first, desktop separately

- [ ] **PORT-01 — Portability spike.** [The architecture notes](docs/ARCHITECTURE.md) identify Apple dependencies. A shared read-only project target builds separately on macOS. Prove native build, filesystem, HTTP, TLS and loopback behavior on Ubuntu and Windows.
- [ ] **PORT-02 — Portable HTTP/runner foundation.** Separate portable models, importers, runner, reporting and CLI from Apple adapters and optional protocols. Choose portable networking, crypto, credential, filesystem and signal adapters.
- [ ] **PORT-03 — Linux CLI preview.** Deliver Ubuntu HTTP collection runs, supported scripts, reports, mTLS and local mocks, then an OCI image. Add conformance tests, provenance and install guidance.
- [ ] **PORT-04 — Native Windows CLI preview.** Deliver Windows builds with PowerShell quoting, UTF-8 and path handling, cancellation, proxy/CA/mTLS support and CI verification.
- [ ] **PORT-05 — Desktop portability decision.** After CLI evidence, compare a shared web UI, a cross-platform toolkit and native shells. Prototype editor performance, accessibility, packaging, updates and secure IPC.

## HTTPie comparison plan

Use HTTPie Terminal 3.2.4 and documented desktop workflows as the references. [HTTPie Terminal](https://httpie.io/docs/cli/usage) · [HTTPie Web and Desktop](https://httpie.io/docs/desktop)

| Area | Implementation and evidence | Remaining comparison |
| --- | --- | --- |
| 1. Terminal requests | Eight offline cases, four live workflows, seven body comparisons and an eight-request Apache mTLS cookie chain compare HTTPie 3.2.4. `request` blocks cross-origin redirects. The separate `http --follow` sender strips origin state before an eligible cross-origin GET or HEAD. | Verify an external system-trusted proxy and deployment-specific workflows. |
| 2. Desktop workflows | Masked live preview, selective import and export, GraphQL variables, environment navigation, tab shortcuts, responsive controls and searchable formatted responses. | [Eight schema validations and rejection cases](docs/PROJECT-REVIEW.md) cover file exchange. Repeat the tasks in both installed apps and check VoiceOver. |
| 3. Repeatable API testing | Create a status test from a response or inline CLI request. Run the review, mock and baseline workflow against isolated fixtures. | Full CI adds Apache login and drift diagnostics. Repeat on independent owner API suites. |
| 4. Distribution and ecosystem | Separate dependency-free project tools, [Rill Web](docs/WEB.md), [account sync](docs/ACCOUNT-SYNC.md) and [client, browser, sync and extension evaluation](docs/adr/0002-distribution-and-clients.md). | Linux and Windows builds and upgrades remain in the separate portability track. |

## HTTPie capability backlog

Compare behavior against [HTTPie Terminal 3.2.4](https://httpie.io/docs/cli) and [Web and Desktop](https://httpie.io/docs/desktop). The earlier workflow samples do not establish parity. A box closes only when every listed behavior is available and has evidence. Keep deliberate safety differences, partial coverage, optional integrations and hosted dependencies visible. Local scope excludes operating a hosted service and Windows/Linux clients.

The [item-by-item evidence and limits](docs/HTTPIE-COVERAGE.md) distinguish native behavior, integration paths and external acceptance. Reopened the 19 items reviewed after #133. The [regression register](docs/HTTPIE-COVERAGE.md#reopened-after-the-implementation-audit) maps every finding to a change and its checks. Browser startup and network boundaries are in the [web guide](docs/WEB.md). Keep each open until the feature and regression checks cover the complete listed behavior. Release and independent interoperability checks remain separate below. Use the [terminal guide](docs/CLI.md#httpie-style-terminal-commands), [workbench guide](docs/WORKBENCH-TOOLS.md) and [desktop exchange guide](docs/DESKTOP-EXCHANGE.md) for Rill 1.0.0.

### Requests and transport

- [ ] **HTTP-01** Custom methods in desktop, CLI, saved requests, command import and export. Distinguish GET/HEAD bodies from empty and omitted payloads.
- [x] **HTTP-02** Repeated fields as individual terminal headers and ordered merged desktop values, header file input, empty values, default removal and adjustable response header limits. Reject ambiguous framing and credential fields.
- [ ] **HTTP-03** Bare hosts, default schemes, localhost shortcuts, literal paths, repeated query parameters, synchronized editable path variables and HTTPie request-item syntax with escaping and file-backed values.
- [x] **HTTP-04** Typed nested JSON, root arrays, sparse indices, numeric object keys, escaped delimiters, raw JSON, raw text, automatic piped input and binary stdin streaming.
- [x] **HTTP-05** Forms, manual multipart boundaries, per-part types, MIME inference, filenames, file uploads, raw files, compressed request bodies and chunked transfer.
- [ ] **HTTP-06** Digest, Basic, Bearer, interactive password entry, .netrc selection and opt-out, external authentication plugins and collection authentication defaults.
- [ ] **HTTP-07** TLS version and cipher selection, custom CA and system trust, combined or split PEM files, encrypted keys, interactive key passphrases and non-interactive equivalents. Keep verified TLS as the default.
- [ ] **HTTP-08** HTTP, HTTPS and SOCKS proxies, per-scheme routing, environment settings, bypass and authentication.
- [ ] **HTTP-09** Named, path and read-only sessions, cookie scope, custom header and auth reuse, session import, editing and upgrades. Keep credentials scoped and private.
- [x] **HTTP-10** Redirect preferences, hop limits, history output, method changes, safe cross-origin handling and configurable timeout. Never forward origin credentials or unreviewed custom headers to a different origin.

### Terminal and tooling

- [ ] **TERM-01** Full offline HTTP transcript with multipart and binary handling, selectable request, response, intermediate headers, bodies and metadata, verbose levels, quiet levels, redirected and interactive defaults.
- [ ] **TERM-02** Styles, terminal colors, MIME and charset overrides, sorted and unsorted output, indentation and formatting controls, binary detection and formatted streaming including SSE.
- [x] **TERM-03** Output files, safe automatic download names, progress while piping, validated continuation, atomic completion and cancellation.
- [ ] **TERM-04** HTTP class exit statuses, short and long aliases, defaults, per-option resets, help, manual, version, debug, tracebacks, parser export and update checks.
- [x] **TERM-05** Explicitly trusted HTTPie plugin environment with authentication, formatting, conversion and transport hooks, listing, installation, upgrade and removal. Never execute a plugin from imported data.

### Desktop editing, inspection and portability

- [ ] **DESK-01** Multi-body editing, inactive-body retention, GraphQL formatting, automatic and offline schema loading, type-aware completion and query validation.
- [ ] **DESK-02** Live raw request and client command previews, explicit sensitive-data handling, whole-message and part copying, export and interactive links with relative URL resolution, opening, duplication and draft actions.
- [ ] **DESK-03** Isolated rendered HTML and source toggle, regular expression search and replace, JSONPath and XPath panel filters for JSON, XML and HTML.
- [ ] **DESK-04** Shared variable definitions, default and inherited environments, local-only and no-environment modes, masked tokens, recursive resolution, escaped templates, inline values, rename across references and definition navigation.
- [ ] **DESK-05** Independent spaces with switching, tab and draft recovery, duplicate requests, collections and environments, inherited collection auth and per-request overrides.
- [ ] **DESK-06** Selective HTTPie file and clipboard exchange preserving paths, alternate bodies, environments, metadata, icons, drafts, credentials and file references within trust constraints. Document any lossy conversions, unsupported native settings and nonportable secrets.
- [ ] **DESK-07** cURL paste and input mode, ANSI-C quoting and Postman/Insomnia dump ZIP selection, preview and import.

### Separate services and distribution

- [ ] **SERVICE-01** Account onboarding, offline storage, optional sync, local-only exclusions, conflict recovery, manual synchronization and status. Include an offline browser workbench, mobile browser support, encrypted cross-device sync and live updates.
- [ ] **SERVICE-02** Optional natural-language requests, editable suggestions, regenerate and save workflows with an explicitly configured provider, including URL prompts that update the current tab.
- [ ] **SERVICE-03** Desktop version discovery, check for updates, trusted downloads, automatic upgrades and recovery. Include sync-required updates, version copying and production packaging. Keep publication and signing approval separate.

### External acceptance still required

- [ ] Verify the owner's independent workspace suite, private CA and mTLS service, and system-trusted deployment proxy. Repeat plugin flows with approved third-party packages.
- [ ] Exchange the supported files and clipboard data with installed HTTPie Desktop. Verify focus, accessibility, credential recovery, application restart and switching on independent Macs.
- [ ] Exercise the [account service](docs/ACCOUNT-SYNC.md) over a deployed HTTPS origin on two Macs, including real Keychain recovery. Evaluate generated drafts with installed models.
- [ ] Verify publisher-signed and notarized upgrades and rollback on Apple silicon. Record the hosted build, security and release evidence on the exact candidate revision.

## Delivery and acceptance policy

Use focused PRs with fixtures, relevant performance evidence, and help and documentation updates. Preserve the [122 original capability criteria](docs/CAPABILITIES.csv) and their independent acceptance states. Require PR validation, the dependency audit and both [Python and Swift security scans](docs/TESTING.md#security-scans) on every PR to `main`. Review coverage gaps when changing scanners or rules.

Follow the [release checks](docs/RELEASE.md#prepare-the-revision) for the exact main revision, including the full compatibility matrix. Verify the Apple silicon package, relocated app launch, standalone CLI resources, signatures, notarization and provenance before publication. Keep the owner's workspace and credentials out of published fixtures.
