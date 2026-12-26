# Roadmap: CLI-first API testing

Updated 26 December 2026. Checked items describe implemented behavior with local evidence. Release acceptance and independent interoperability are tracked separately. See [features and limits](docs/FEATURES.md) and the [CLI guide](docs/CLI.md) for current behavior, and the [capability audit](docs/1.0-CAPABILITY-AUDIT.md) for implementation history.

## 1.0 scope and release-critical sequence

Prioritize local API development and CI on macOS. Hosted team collaboration and Linux/Windows desktop apps are outside the 1.0 scope.

| Gate | Remaining acceptance |
| --- | --- |
| G0 — Daily-workbench reliability | Verify selectors, keyboard and dismissal behavior, layouts in light/dark and compact/wide windows, persisted choices, draft recovery, upgrades and owner accessibility. |
| G1 — File-based execution | Run the independent installed suite for Postman and native files. Verify selection, precedence, fail-closed preflight, cancellation and reports without mutating inputs, the desktop workspace or Keychain. |
| G2 — Reproducible headless inputs | Verify the owner-suite workflow from paths with spaces using JSON/CSV data, empty and disabled variables, four temporary overrides, real-service mTLS/custom CA, redaction and simultaneous terminal/JSON reporting. |
| G3 — Workflow compatibility | Independently verify the expanded Newman corpus and owner workflows for script order, variable mutation, request order and exit status. |
| G4 — Session and investigation | Independently verify realistic login chains, cookie isolation and expiry, hostile-content report escaping, baseline drift diagnosis and reproducible CI runs with scoped inputs and deadlines. |
| G5 — Acceptance and distribution | Close the original acceptance criteria with behavior evidence or approved deviations. Verify fresh installs, upgrades, recovery, real services, performance baselines, architecture-specific packaging and provenance, and exact-source security gates. |

## 1. CLI file runner and migration diagnostics

- [ ] **CLI-04 — CLI installation.** Verify standalone installation and shell integration on both macOS architectures and evaluate Homebrew distribution.

## 2. Workflow compatibility and trustworthy reports

- [ ] **COMPAT-01 — Construct diagnostics.** The finite parser emits recognized and translated statements and the first unsupported syntax with line and byte position. Independently verify the classifications on a broader collection corpus.
- [x] **COMPAT-04 — Differential conformance.** Ten recorded Newman 6.2.3 cases cover order, headers, assertions, exports and exit status. Two additional Rill cases block unknown or remote source before traffic. See the [reference corpus](scripts/script-conformance/README.md).
- [ ] **REPORT-01 — Failure investigation.** Numeric status expectations and actual status appear where available. HTML shows the source pointer and a copyable run or contract command with placeholder paths. Add selection and safe input options for more exact reproduction.
- [x] **REPORT-02 — Offline comparisons.** Explicit private HTML from raw snapshots includes bounded escaped JSON paths and abbreviated values. Ordinary reports omit response contents.

## 3. First-class mock workbench

- [x] **MOCK-04 — Sanitized replay.** Import complete HAR 1.2 entries as synthetic mock routes with batch and entry provenance. The tests verify redaction, validation, project export and loopback replay.
- [ ] **Independent mock acceptance.** Verify installed-app discovery, editor-independent lifecycle, port conflicts, oversized requests, scenario reset, and equivalent replay from an exported project in the CLI.

## 4. Performance and features that earn repeat use

- [ ] **PERF-01 — Baselines.** The harness covers 600 scripts and 600, 5,000 and 10,000 requests. Repeat native interactions on both architectures and compare against independently measured workloads.
- [ ] **PERF-02 — Responsive desktop.** Sidebar grouping is cached, history trimming counts bytes once, bulk closure batches removals and JSON coloring follows the visible range. Profile repeated cold and warm editor, search and 100-tab interactions in installed builds.
- [ ] **PERF-03 — Efficient runner.** Reuse is bounded to four eligible HTTP origins. Single-file reports stream in bounded chunks. Keep stateful scripts, cookies and variable chains serial to preserve order. Measure an isolated concurrency design and multi-file Allure memory separately.
- [x] **FLOW-01 — API change workflow.** Generate impacted examples and mocks from a review. [The workflow check](scripts/verify-review-workflow.py) replays two candidates, verifies linked contract reports and finds a changed JSON value.
- [ ] **FLOW-02 — Migration and reproducibility.** Native and Postman JSON have read-only discovery, field-level semantic comparisons and structural line and byte locations. Extend diagnostics to more input formats and verify independent migrations.

Calibrate the initial performance targets against the remaining baselines. Measure p95 warm metadata listing at 600 requests against 200 ms, p95 search and Close All Tabs interaction against 100 ms of main-thread work, and stable benchmark regressions against 20%. Publish workload, throughput, latency and memory together.

## 5–6. Linux and Windows: CLI first, desktop separately

- [ ] **PORT-01 — Portability spike.** [The architecture notes](docs/ARCHITECTURE.md) identify Apple dependencies. A shared read-only project target builds separately on macOS. Prove native build, filesystem, HTTP, TLS and loopback behavior on Ubuntu and Windows x86_64.
- [ ] **PORT-02 — Portable HTTP/runner foundation.** Separate portable models, importers, runner, reporting and CLI from Apple adapters and optional protocols. Choose portable networking, crypto, credential, filesystem and signal adapters.
- [ ] **PORT-03 — Linux CLI preview.** Deliver Ubuntu x86_64 HTTP collection runs, supported scripts, reports, mTLS and local mocks, then arm64 and an OCI image. Add conformance tests, provenance and install guidance.
- [ ] **PORT-04 — Native Windows CLI preview.** Deliver Windows x86_64 builds with PowerShell quoting, UTF-8 and path handling, cancellation, proxy/CA/mTLS support and CI verification.
- [ ] **PORT-05 — Desktop portability decision.** After CLI evidence, compare a shared web UI, a cross-platform toolkit and native shells. Prototype editor performance, accessibility, packaging, updates and secure IPC.

## HTTPie comparison plan

Use HTTPie Terminal 3.2.4 and documented desktop workflows as the references. [HTTPie Terminal](https://httpie.io/docs/cli/usage) · [HTTPie Web and Desktop](https://httpie.io/docs/desktop)

| Area | Implemented in development source | Remaining comparison |
| --- | --- | --- |
| 1. Terminal requests | Five offline fixtures and four live workflows compare HTTPie 3.2.4. Keep cross-origin redirects blocked after the custom-header test demonstrated credential forwarding. | Verify external system-trusted proxies and longer installed workflows. |
| 2. Desktop workflows | Masked live preview, selective import and export, GraphQL variables, environment navigation, tab shortcuts, responsive controls and searchable formatted responses. | Compare tasks in both installed apps. Check VoiceOver and broader file round-trips including unsupported profiles and body types. |
| 3. Repeatable API testing | Create a status test from a response or inline CLI request. Run the review, mock and baseline workflow against isolated fixtures. | Repeat on independent API suites in CI and diagnose failures from reports. |
| 4. Distribution and ecosystem | Separate dependency-free project inspection and comparison commands. | Verify Linux and Windows builds and upgrades. Evaluate other desktop platforms, browser, optional sync and extensions independently. |

## Delivery and acceptance policy

Use focused PRs with fixtures, relevant performance evidence, and help and documentation updates. Preserve the [122 original capability criteria](docs/CAPABILITIES.csv) and their independent acceptance states. Verify both macOS architectures, relocated app launch and provenance at release. Keep the owner's workspace and credentials out of published fixtures.
