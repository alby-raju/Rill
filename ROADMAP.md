# Rill roadmap

## Priority 1 · Rill 1.3.0 conversation continuity

Rill 1.2.0 (build 17) includes an [optional English chat preview](docs/ASK-RILL.md#enable-the-chat-preview), off by default. The priority for 1.3.0 is to help Ask Rill follow the same task through a conversation, especially when a user corrects a detail, changes the subject or returns to an earlier result.

- [ ] Test more ways of answering an offer, from “yes please” to “can we open that?” Check that Rill identifies the intended action, asks when the reference is ambiguous and keeps approval separate.
- [ ] Follow a request, collection or mock across edits, tab changes and interruptions. Check corrections, refusals and changes of subject with saved history paused and with optional sharing of recent turns turned off.
- [ ] Evaluate complete conversations on Apple Intelligence, OpenAI, Google Gemini and IBM Bob. Record incorrect proposals and lost context even when a review prevents the wrong action. Report live provider results separately from simulated replies.

**Help shape 1.3.0.** [Report a missed follow-up](https://github.com/alby-raju/Rill/issues/new?template=bug_report.yml) or [suggest an improvement](https://github.com/alby-raju/Rill/discussions/categories/ideas). Include the provider, Rill version, a few messages and the result you expected. These posts are public. Use sample data and omit keys, real addresses and private transcripts.

<a id="priority-1--rill-120-ai-first-workbench"></a>

## Rill 1.2.0 workbench and evaluation record

[Implementation roadmap](docs/ROADMAP-1.2.0.md) · [Development results](docs/QUALIFICATION-1.2.0.md) · [Conversation findings and tool design](docs/ROADMAP-1.2.0.md#why-the-conversation-design-changed) · [Initial observations](docs/BASELINE-1.2.0.md)

- [x] **First action · [M0.1](docs/ROADMAP-1.2.0.md#m0-establish-the-baseline)** Build the synthetic conversation and execution harness. Capture where the current app loses the user's intent, target or evidence.

The [conversation cases](docs/CONVERSATION-CASES-1.2.0.csv) define what to verify at each gate. The preview leaves independent provider qualification open. Preserve existing files, CLI behavior, manual workflows and the acceptance requirements below. Safety fixes and release checks still apply throughout.

<a id="first-after-110--local-jenkins-builds"></a>

## Next infrastructure priority · Local Jenkins builds

A move to Jenkins is planned for a future release. GitHub no longer runs scheduled native builds or a Swift release matrix. For now, run the [native checks locally](docs/TESTING.md#local-native-and-compatibility-checks) and record any gaps. GitHub continues to run [Validation](.github/workflows/validation.yml), [Security](.github/workflows/security.yml), [development prereleases](.github/workflows/release.yml) and [signed draft verification](.github/workflows/verify-stable.yml).

Before relying on Jenkins for release evidence, we plan to complete the following steps.

1. Start a Jenkins controller in Podman with no build executors. Connect a dedicated Apple silicon Mac with Xcode and a GUI session for the app tests. Use disposable Linux agents for portable checks. Keep signing identities and release credentials away from pull request jobs.
2. Exercise native fixtures, packaging, supported toolchains and generated clients on the same reviewed commit as a local run. Archive the toolchain versions, layout results, benchmarks, package digests and standalone CLI evidence.
3. Have a GitHub App report each result for the exact commit. Test failed builds, stale commits and offline agents. Verify that none can satisfy a required check.
4. Compare the results with the local checks and test rollback. Review any proposed changes to branch requirements and the [release validator](scripts/validate-release.py) before trusting a new reporter.

## Next Mac release

Check upgrades from [Rill 1.1.0](https://github.com/alby-raju/Rill/releases/tag/v1.1.0) and [Rill 1.0.0](https://github.com/alby-raju/Rill/releases/tag/v1.0.0) on Apple silicon. Use a disposable workspace with saved requests and collections. Keep [release checks](docs/RELEASE.md#prepare-the-revision) tied to the final commit on `main`.

- [ ] Check a clean install and an upgrade. Reopen the workspace, verify saved requests, collection membership and credential access, then test recovery and rollback.
- [ ] Verify [Ask Rill](docs/ASK-RILL.md#run-a-saved-collection) with two local destinations. Cancelling a review or changing a target must send nothing. Approving a fresh review must send only the listed requests, once each.
- [ ] **CLI-04 — CLI installation.** Install the [standalone ZIP](docs/CLI.md#installation-and-discovery) on a clean Apple silicon Mac. Verify [shell completion and resource discovery](scripts/installed_shells.py) before and after switching the symlink to the candidate.
- [ ] Verify the [signed downloads](docs/RELEASE.md#prepare-the-draft), including the license and notices in the app, offline About window and extracted CLI.

## Remaining acceptance work

Keep independent results separate from fixture results. See [features and limits](docs/FEATURES.md), the [capability audit](docs/1.0-CAPABILITY-AUDIT.md) and [acceptance evidence by ID](docs/ACCEPTANCE.md).

| Area | What to verify |
| --- | --- |
| G0 — Daily workbench | Check keyboard navigation, focus, VoiceOver, appearance changes and discovery of Local Mocks. Drag sidebar selections and resize the Headers pane in both layouts on a physical Mac. |
| G1 — File execution | Run [file and saved workflows](scripts/installed_workflows.py) with independent inputs on a clean account. Verify Keychain isolation and [OAuth](docs/CLI-OAUTH.md). |
| G2 — Headless inputs | Reproduce JSON and CSV runs with an authorized [private CA and mTLS service](docs/CLI-TLS-DIAGNOSTICS.md). Check overrides, identity selection and redaction in both terminal and JSON reports. |
| G3 — Workflow compatibility | Compare [diagnostics](docs/COMPATIBILITY.md) and [Newman results](scripts/script-conformance/README.md) on independently supplied collections for COMPAT-01, COMPAT-03 and COMPAT-04. Record unsupported constructs and differences in step order, assertions and exits. |
| G4 — Sessions and investigation | Check cookie scope, expiry and isolation on deployed services. [Reproduce failures](docs/RUN-INVESTIGATION.md) and compare runs against an independent CI baseline. |
| G5 — Distribution and services | Record physical installs, release attestations, [independent broker checks](docs/TESTING.md#independent-local-brokers) and outstanding manual results against the [122 criteria](docs/CAPABILITIES.csv). |

- [ ] **PERF-01 — Baselines.** Compare [matched workloads](docs/PERFORMANCE.md) on both supported Xcode versions on Apple silicon. Keep independent results by machine. Target 200 ms for p95 warm listing at 600 requests and 100 ms of main-thread CPU for search and Close All. Investigate sustained regressions above 20% in throughput, latency or memory.

## Linux and Windows

- [ ] **PORT-01 — Portability spike.** [The architecture notes](docs/ARCHITECTURE.md) identify Apple dependencies. A shared read-only project target builds separately on macOS. Prove native build, filesystem, HTTP, TLS and loopback behavior on Ubuntu and Windows.
- [ ] **PORT-02 — Portable HTTP/runner foundation.** Separate portable models, importers, runner, reporting and CLI from Apple adapters and optional protocols. Choose portable networking, crypto, credential, filesystem and signal adapters.
- [ ] **PORT-03 — Linux CLI preview.** Deliver Ubuntu HTTP collection runs, supported scripts, reports, mTLS and local mocks, then an OCI image. Add conformance tests, provenance and install guidance.
- [ ] **PORT-04 — Native Windows CLI preview.** Deliver Windows builds with PowerShell quoting, UTF-8 and path handling, cancellation, proxy/CA/mTLS support and CI verification.
- [ ] **PORT-05 — Desktop portability decision.** After CLI evidence, compare a shared web UI, a cross-platform toolkit and native shells. Prototype editor performance, accessibility, packaging, updates and secure IPC.

## HTTPie comparison plan

Use [HTTPie Terminal 3.2.4](https://httpie.io/docs/cli/usage) and [Web and Desktop](https://httpie.io/docs/desktop) as references. Record the client version, input, observed result and any deliberate differences. Track platform builds and upgrades under [Linux and Windows](#linux-and-windows).

1. Compare terminal requests through a system-trusted deployment proxy. Separately test private CA trust, mTLS and approved third-party plugins.
2. Repeat [file and clipboard exchange](docs/DESKTOP-EXCHANGE.md) in both installed apps. Test focus, VoiceOver, credential recovery, restart and space switching on independent Macs.
3. Run the review, mock and baseline workflow on independent API suites. Compare login, assertion failures and drift diagnostics.

## HTTPie capability backlog

The [coverage inventory](docs/HTTPIE-COVERAGE.md) documents implementation and limits for all 25 groups. For each of the 19 reopened groups, verify the full behavior and its [regression cases](docs/HTTPIE-COVERAGE.md#reopened-after-the-implementation-audit) before closing it. Record independent acceptance separately.

### Requests and transport

- [ ] **HTTP-01** Compare custom methods across saved requests, command exchange and offline previews. Check empty, omitted and nonempty GET and HEAD bodies.
- [ ] **HTTP-03** Check shorthand hosts, explicit ports, path edits and trailing whitespace in file-backed query values.
- [ ] **HTTP-06** Verify that explicitly requested authentication with missing credentials stops before sending.
- [ ] **HTTP-07** Verify that invalid TLS settings fail before preview or connection.
- [ ] **HTTP-08** Compare proxy environment settings, per-scheme overrides and bypass behavior.
- [ ] **HTTP-09** Check first use of read-only sessions, subsequent file preservation and cookie isolation.

### Terminal and tooling

Run the [terminal suite](scripts/test-http-terminal.py) against both executables.

- [ ] **TERM-01** Check explicit output selections with verbosity, redirects and intermediate responses.
- [ ] **TERM-02** Compare color, Unicode, JSON key order and XML formatting.
- [ ] **TERM-04** Check exit codes, option resets, zero timeouts and redirect limits.

### Desktop editing, inspection and portability

- [ ] **DESK-01** Check that switching body types preserves file parts and changing the endpoint or authentication invalidates stale schemas.
- [ ] **DESK-02** Verify relative links, private captures and exports against the reviewed request bytes.
- [ ] **DESK-03** Check that captured HTML stays offline and search or replacement preserves the original response.
- [ ] **DESK-04** Verify inherited masks, definition navigation and references after renaming a variable.
- [ ] **DESK-05** Restore tabs and drafts after switching spaces. Check that removed parent credentials stay removed.
- [ ] **DESK-06** Check metadata-only selections, draft rollback and file and clipboard exchange in HTTPie Desktop.
- [ ] **DESK-07** Replay Postman and Insomnia path values from plain files and selected archive entries.

### Separate services and distribution

- [ ] **SERVICE-01.** Test [account sync](docs/ACCOUNT-SYNC.md) over deployed HTTPS with two Macs and a mobile browser. Check Keychain recovery, conflicts, offline restart and live updates.
- [ ] **SERVICE-02.** Generate, edit and regenerate drafts with an installed model. Verify that replacing the current request carries over no credentials and sends nothing.
- [ ] **SERVICE-03.** Verify update discovery, minimum-build handling and version copying against the signed candidate. Record upgrade and rollback results with the Mac release checks.

## Swift and Python security coverage

Keep the [Rill Source-Available License](LICENSE) and all four required PR checks. Extend the [current scans](docs/TESTING.md#security-scans) without paid tools or runners. Measure coverage with synthetic examples that should trigger a finding and matching safe examples that should pass.

### SEC-01 — Close known gaps

- [ ] Classify coverage for each of the 65 security queries in the last CodeQL reports (24 Swift, 41 Python) as covered, partial, missing or inapplicable. Record evidence and review the mapping when rules change.
- [ ] Add missing rules and regression tests, starting with file paths, outbound destinations, regular expressions and XML parsing.
- [ ] Run TLS, redirect, credential isolation and redaction tests on relevant PRs. Publish redacted SARIF results to GitHub Code Scanning and verify that a synthetic finding appears and clears after a fix.

### SEC-02 — Trace data across functions and files

- [ ] Evaluate Joern for both languages, Swift IndexStoreDB for resolving overloaded calls and Pysa for Python. Compare missed findings, false positives and runtime against the current scans on the same multi-file examples.
- [ ] Run the checks that demonstrate additional coverage on relevant changes and on the exact release candidate. Document remaining limits on call depth and type resolution.

### SEC-03 — Protect credentials and user approvals in Rill

- [ ] Trace synthetic credentials from Keychain through request preparation. Verify they stay out of Ask Rill prompts, chat history, logs, shared collections and redacted exports, and never follow redirects to another origin.
- [ ] Verify that disabling TLS verification requires an explicit choice, Ask Rill cannot bypass required approvals, and imported workspaces cannot read files outside the user's authorized scope.

## Delivery and acceptance policy

Use focused PRs with fixtures, relevant performance evidence, and help and documentation updates. Preserve the [122 original capability criteria](docs/CAPABILITIES.csv) and their independent acceptance states. Require PR validation, the dependency audit and both [Python and Swift security scans](docs/TESTING.md#security-scans) on every PR to `main`. Review coverage gaps when changing scanners or rules.

Follow the [release checks](docs/RELEASE.md#prepare-the-revision) for the exact `main` revision. Record local test coverage by Mac and toolchain, including any untested configurations. Verify the Apple silicon package, relocated app launch, standalone CLI resources, signatures, notarization and provenance before publication. Keep the owner's workspace and credentials out of published fixtures.
