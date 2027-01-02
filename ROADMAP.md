# Rill roadmap

This roadmap tracks planned work and open acceptance checks. See the [backlog](BACKLOG.md) for deferred improvements and the [1.3.0](docs/QUALIFICATION-1.3.0.md) and [1.2.0](docs/QUALIFICATION-1.2.0.md) records for past results.

For each change, ask why someone who uses HTTPie, Postman or Insomnia would choose Rill for the same task. Check how easily they can find the right API, predict what will happen and recover from an error.

## Rill 1.5.0

**[Released · Build 23](https://github.com/alby-raju/Rill/releases/tag/v1.5.0).** Requests open directly from the main collection view. Search accepts ⌘K on Home, sidebar rename keeps its own shortcuts and recoverable OpenAPI warnings let you continue importing. See the [release checks](docs/CHECKLIST-1.5.0.md#release-evidence) and [signed Mac verification](https://github.com/alby-raju/Rill/actions/runs/53320817262).

The [implementation checklist](docs/CHECKLIST-1.5.0.md) measures the change from 1.4.1 build 21. A tenfold speedup was a target for individual slow paths. The [timing and energy budgets](docs/CHECKLIST-1.5.0.md#release-budgets) still need measurements on representative Macs.

The [paired measurements](docs/CHECKLIST-1.5.0.md#follow-up-on-the-151-ms-delay) at 10,000 requests show median time to URL focus falling from 213 ms to 110 ms in the final debug repeat. The composer was available at 201 ms including the first edit. Optimized warm editor opens at 600 requests still exceed the proposed budget. The [OpenAPI example](docs/examples/openapi-parameter-warning.json) imports with the unsupported field disabled. The [idle checks](docs/CHECKLIST-1.5.0.md#motion-and-battery) cover process activity on AC. Prioritize any lost input, edits in the wrong draft or reproducible stalls. Track full-pane latency and frame pacing as diagnostic targets.

| Order | Outcome | Acceptance |
| --- | --- | --- |
| P0 | [Open and switch requests immediately](docs/CHECKLIST-1.5.0.md#open-and-switch-requests) | Main-pane rows navigate on the first click. A double-click opens the same record once. Keep double-click and right-click → Rename in the left sidebar. Aim for an editable request within 50 ms p95 warm and 100 ms on first open. |
| P0 | [Make motion fluid across the Mac app](docs/CHECKLIST-1.5.0.md#fluid-motion-across-the-mac-app) | Use shared timing and gentle springs. Show feedback within two frames, keep content usable throughout and let the next input redirect the animation. Verify perceived speed at equal workload duration. |
| P0 | Keep Search and sidebar rename ready for typing | Test ⌘K as the first action on Home, all Search buttons, focus after presentation, the first keystroke, Escape, double-click and context-menu rename. |
| P0 | [Continue a recoverable OpenAPI import](docs/CHECKLIST-1.5.0.md#openapi-import-and-refresh) | Show the affected parameter and remedy. Let the user import useful requests without weakening validation at send time or losing links on refresh. |
| P1 | [Simplify the workbench and protect it with tests](docs/CHECKLIST-1.5.0.md#code-cleanup) | Audit class responsibilities, isolate preview setup, split the store by ownership and verify concurrency, app behavior and performance before and after each change. |

**Post-release.** Compare [energy use](docs/CHECKLIST-1.5.0.md#motion-and-battery) on battery and mains power with the same actions and motion settings. Repeat the checks on the office Mac. Consider a 1.5.1 fix if they show a regression.

Keep the [regression tests](docs/CHECKLIST-1.5.0.md#tests-before-refactoring) in place for further cleanup. Ask Rill stays an optional preview. Conversation work, new providers, platform ports and broad parity work are outside 1.5.0.

### Evidence for a 9 out of 10 review

The independent 1.4.1 review estimated **7.5/10** from documentation and sampled code. The reviewer did not run the app or native suite. Use the [1.5.0 release evidence](docs/CHECKLIST-1.5.0.md#release-evidence) and subsequent independent checks to reassess each area. The targets below are provisional.

| Area | Review → target | Evidence from 1.5.0 | Follow-up beyond 1.5.0 |
| --- | --- | --- | --- |
| Architecture | 8.5 → 9 | Testable ownership of selection, persistence and cancellation behind one store | Verify boundaries as remaining large files are split |
| Code quality | 7.5 → 9 | Class inventory, measured costs and a safety explanation for every unchecked type | [Resolve size exceptions](BACKLOG.md#maintenance-and-parity) |
| Testing | 7 → 9 | Mac store tests, UI smoke flows and coverage by target | Qualify a [required native check](#first-after-110--local-jenkins-builds) |
| Security and privacy | 9 → 9 | Prove imports, caches and faster UI preserve trust, consent and one-use approvals | [Threat model and external review](BACKLOG.md#reviewed-execution) |
| Documentation and process | 8.5 → 9 | Repeatable performance, power and recovery checks | [Measure upkeep and drift](BACKLOG.md#maintenance-and-parity) |
| Product differentiation | 6 → 9 | Verify shared reviewed execution across app, CLI and MCP | [Compare actual traffic, prompts and disclosure](BACKLOG.md#reviewed-execution) |
| Fit for Mac users | 6.5 → 8.5 | Large workspaces on battery and recovery from bad spec parameters | [Measure Postman migration](BACKLOG.md#postman-migration) |
| Maturity | 6.5 → 8.5 | Publish measured limits and keep Ask Rill secondary | [Prioritize parity by user impact](BACKLOG.md#maintenance-and-parity) |

## Rill 1.4.0

The [1.4.x releases](CHANGELOG.md#141--build-21) shipped the spec-first workflow. The checks below remain open for acceptance.

A first-time user with a spec and no collection should be able to test one endpoint, understand the result and run it again without a teammate, an AI provider or an MCP server. Measure time to the first useful result, including any setup or recovery.

### Guided OpenAPI and schema testing

- [ ] Start on Home with **Test an API spec**. Accept Swagger 2.0 and supported OpenAPI 3.x in JSON or YAML from a local file, pasted text, an exact spec link or a reachable application URL. Identify unsupported formats and features with a next step. Keep file preview offline.
- [ ] Find an operation by tag, method, path or operation ID. Show the target, required inputs, security requirements and editable example. Prefer the documented body, distinguish generated values and let users choose among examples. Make full setup easy to find while keeping individual request setup available.
- [ ] Guide the user through missing parameters, server selection, authentication and TLS. Enter credentials once during import and apply them to matching HTTPS requests. Offer optional collection and environment limits. Keep profile creation and Keychain storage behind the scenes. Explain unsupported combinations. Keep credentials out of previews, chat and reports. Separate checking an example, applying an import and sending a request.
- [ ] Check status, media type and declared response schema. Identify a failing field and expected type without exposing its value. Distinguish a partial check from a schema pass. Save and rerun the test from the app and CLI.

### First-use walkthroughs

Give a tester and a manager a starting point and a goal such as “check the order status”. Leave the app empty and offer no navigation hints. Observe where each person stops, which server they think will receive the request and whether they can explain the verdict. Measure setup, network time and recovery separately. Use disposable test accounts.

| Starting point | What the user should be able to do | Current evidence |
| --- | --- | --- |
| File or pasted JSON/YAML | Pick an operation, check an example offline and supply a missing test server. | Parser and single-request tests. Paste and first use need observation. |
| Exact spec link or documentation page | See which addresses will be requested. Recover from a sign-in page, redirect, missing document or blocked download. | Fixture and simulated HTTP responses. Browser-only sign-in still needs a downloaded file. |
| Deployed app, path prefix or local port | Keep lookup on the supplied host and prefix. Verify the actual API address separately. | Loopback discovery under `/app/` and offline plans for default ports, explicit ports and IPv6. |
| OpenShift route or internal service | Distinguish a reachable HTTP route, an HTTPS route with a trusted or private issuer, and an unreachable cluster service. Offer a trusted CA, reachable route, VPN or approved port forward where appropriate. | Synthetic TLS and HTTP. Verify on an actual office network. |
| Protected spec and protected API | Enter sign-in details once for matching requests. Reuse download credentials only by choice on the same HTTPS server. Add a trusted CA inline. | Separate tokens and a private CA passed a local import, reopen and run. The wrong environment was blocked. Exercise real SSO and client identities separately. |
| Multiple examples, servers or identities | Review a useful GET first, choose test data, inspect the destination and preserve choices when refreshing. | Local tests cover shared server edits, optional access, alternative methods, combined header keys, collection and environment limits and refresh. Observe the choices with first-time users. |
| HTTP 200 with an incorrect field | Explain which declared field failed without showing its value. Correct the fixture and rerun. | Bob’s file trial exposed a generic failure. The local MCP regression now checks the field, follow-up finding and corrected response. Repeat in live clients and check desktop and CLI reports independently. |

### External assistants and direct HTTP tests

- [ ] Start from a local file, attached spec or approved URL over MCP without opening the desktop. Enter credentials locally once for matching HTTPS operations. Use the same operation, example, setup requirements, checks and redacted findings as the desktop. Preview offline, confirm the exact destination once per run and reject stale approvals. Local stdio fixtures cover discovery, authenticated sends and redaction. Bob Shell and ChatGPT desktop each used two distinct reviews and sent each authenticated GET once from both sources. The local build now creates a dedicated project and groups 2–10 selected reads under one approval. Repeat both clients from fresh setup, counting credential prompts, discovery and group approvals separately. Verify hosted ChatGPT separately. Keep Ask Rill out of this path.
- [ ] Test an application's HTTP tools directly when its spec describes the route, method, input and response. If a separate tools index exists, verify mappings against a sanitized sample before automating discovery. Never infer an invocation from a tool name. A protocol-only tool needs a separate client.
- [ ] Exercise valid, invalid and boundary inputs against a local fixture. Save useful cases for regression runs. Generating cases sends nothing.

### Finding features and related fixes

- [ ] Use one **Search Rill** panel from the left rail, **⌘K** or the tools shortcut. Keep the workspace picker free of a second search button. Search tools, settings, requests, linked operations, saved definitions, collections, environments, history and offline help together, including from an empty workspace. Try “mock server”, “TLS” and “Swagger”. Keep **⌘F** for local text search. Keep advanced protocol and mock setup out of first use.
- [ ] Track [UI-05 through UI-07](BACKLOG.md#open) separately. Verify update progress and safe restart, filtering without moving tabs, and the compact Authentication and Secrets window. Keep updater work independent of the spec workflow.

### Acceptance test for a failing schema check

- [ ] Start with an empty workspace and an unfamiliar spec. Aim for an offline example check within one minute and a first approved test within two minutes with credentials available. Record clicks, elapsed time, mistakes and requests. Repeat with an authenticated operation and a missing credential.
- [ ] Return HTTP 200 with one wrong field type. Show which field failed. Fix the fixture and rerun the saved check from the app and CLI. Repeat through MCP. Compare verdicts, confirm one request per approval and zero on cancellation or changed input, and inspect reports for leaks.

<a id="deferred-beyond-140"></a>

## Deferred beyond 1.5.0

<a id="priority-1--rill-130-conversation-continuity"></a>
<a id="4-make-ask-rill-reliable-across-follow-ups"></a>

### Reliable Ask Rill follow-ups

The reported failures on straightforward requests and small wording changes need diagnosis before setting a release target. Replay the same task with the exact context sent to the provider, compare the raw proposal with Rill’s interpretation and isolate context, model and execution errors using synthetic data.

Use the [conversation cases](docs/CONVERSATION-CASES-1.2.0.csv) and [1.2.0 results](Tests/ConversationEvaluation/BROAD.md#run-safety-and-configuration-follow-up) as the baseline for [Ask Rill](docs/ASK-RILL.md#enable-the-chat-preview).

- [ ] Rebuild Ask Rill around a strict API-specific contract shared by every provider. Identify the intent and target, check available actions, clarify ambiguity, show the proposed change or run and report only what Rill can verify. Keep a conversational “yes” separate from approval.
- [ ] Follow a request, collection or mock through edits, corrections, refusals, tab changes and interruptions. Test “change it to POST”, “expect 201”, “run it”, “why did it fail?” and “try staging” with history paused and recent-turn sharing off. Do not silently test an older draft.
- [ ] Evaluate complete conversations with unseen wording on Apple Intelligence, OpenAI, Google Gemini and IBM Bob. Count wrong proposals even when review prevents execution. Record lost context, unsupported claims and unnecessary clarification. Separate first attempts from replays and live providers from simulations.

## Remaining acceptance work

Keep independent results separate from fixture results. See [features and limits](docs/FEATURES.md), the [capability audit](docs/1.0-CAPABILITY-AUDIT.md) and [acceptance evidence by ID](docs/ACCEPTANCE.md).

<a id="1-make-every-workspace-tool-consistent-and-dependable"></a>

### Open UI acceptance checks

- [ ] Follow the [workbench review checklist](docs/QUALIFICATION-1.3.0.md#workbench-review-checklist) with first-time users. On a physical Mac, check keyboard access, VoiceOver, focus, compact windows and both appearances across the workbench.
- [ ] Complete a real task in each section. Start empty, configure it, introduce bad input, cancel while busy and retry. Verify drafts and earlier results survive. Record what Ask Rill can inspect or propose, what needs approval and what stays manual.
- [ ] Switch environments and diagnose a missing credential or certificate. Exercise a private CA and client identity on an independent service. Reuse a valid trust profile after relaunch and confirm that verification failures remain visible.

<a id="across-both-releases"></a>

### Help and onboarding

- [ ] Test the in-app guides with first-time users in light and dark appearances and with keyboard and VoiceOver. Include private CA setup, cookie scope, a local mock, all three runner modes, SSE and broker connections. Check that people can predict what will be sent, saved or removed.
- [ ] Keep guides and examples aligned with the remaining agent and API workflows as they arrive. Verify that help leaves drafts, sessions, focus and split-pane positions intact.

<a id="2-let-external-ai-agents-discover-and-operate-rill"></a>
<a id="130-acceptance-with-ibm-bob-and-other-agents"></a>

### External agent compatibility

- [ ] Repeat the [customer regression and load test](docs/CLI-AGENTS.md#try-the-same-task-with-another-client) independently in IBM Bob IDE, hosted ChatGPT, Gemini and other compatible clients. Record the client version, connection, visible approvals, actual traffic and outcome. Keep unsupported configurations and simulations separate from live results.

Use the same prompt in each client with Rill’s desktop closed. Give no hints about which tools to call.

> Run the customer regression against staging, load test the customer lookup with 20 requests and at most two at once, and investigate any failures.

### Independent checks by area

| Area | What to verify |
| --- | --- |
| G0 — Daily workbench | Check keyboard navigation, focus, VoiceOver, appearance changes and discovery of Local Mocks. Drag sidebar selections and resize the Headers pane in both layouts on a physical Mac. |
| G1 — File execution | Run [file and saved workflows](scripts/installed_workflows.py) with independent inputs on a clean account. Verify Keychain isolation and [OAuth](docs/CLI-OAUTH.md). |
| G2 — Headless inputs | Reproduce JSON and CSV runs with an authorized [private CA and mTLS service](docs/CLI-TLS-DIAGNOSTICS.md). Check overrides, identity selection and redaction in both terminal and JSON reports. |
| G3 — Workflow compatibility | Compare [diagnostics](docs/COMPATIBILITY.md) and [Newman results](scripts/script-conformance/README.md) on independently supplied collections for COMPAT-01, COMPAT-03 and COMPAT-04. Record unsupported constructs and differences in step order, assertions and exits. |
| G4 — Sessions and investigation | Check cookie scope, expiry and isolation on deployed services. [Reproduce failures](docs/RUN-INVESTIGATION.md) and compare runs against an independent CI baseline. |
| G5 — Distribution and services | Record physical installs, release attestations, [independent broker checks](docs/TESTING.md#independent-local-brokers) and outstanding manual results against the [122 criteria](docs/CAPABILITIES.csv). |

- [ ] **PERF-01 — Baselines.** Run the [1.5.0 comparisons](docs/CHECKLIST-1.5.0.md#measure-first) alongside the [existing workloads](docs/PERFORMANCE.md) on both supported Xcode versions on Apple silicon. Keep independent results by machine. Target 200 ms for p95 warm listing at 600 requests and 100 ms of main-thread CPU for search and Close All. Investigate sustained regressions above 20% in throughput, latency or memory.

<a id="first-after-110--local-jenkins-builds"></a>

## Next infrastructure priority · Local Jenkins builds

A move to Jenkins is planned for a future release. GitHub no longer runs scheduled native builds or a Swift release matrix. For now, run the [native checks locally](docs/TESTING.md#local-native-and-compatibility-checks) and record any gaps. GitHub continues to run [Validation](.github/workflows/validation.yml), [Security](.github/workflows/security.yml), [development prereleases](.github/workflows/release.yml) and [signed draft verification](.github/workflows/verify-stable.yml).

Before relying on Jenkins for release evidence, we plan to complete the following steps.

1. Start a Jenkins controller in Podman with no build executors. Connect a dedicated Apple silicon Mac with Xcode and a GUI session for the app tests. Use disposable Linux agents for portable checks. Keep signing identities and release credentials away from pull request jobs.
2. Exercise native fixtures, packaging, supported toolchains and generated clients on the same reviewed commit as a local run. Archive the toolchain versions, layout results, benchmarks, package digests and standalone CLI evidence.
3. Have a GitHub App report each result for the exact commit. Test failed builds, stale commits and offline agents. Verify that none can satisfy a required check.
4. Compare the results with the local checks and test rollback. Review any proposed changes to branch requirements and the [release validator](scripts/validate-release.py) before trusting a new reporter.

## Next Mac release

Check upgrades from [Rill 1.5.0](https://github.com/alby-raju/Rill/releases/tag/v1.5.0), [Rill 1.4.1](https://github.com/alby-raju/Rill/releases/tag/v1.4.1), [Rill 1.1.0](https://github.com/alby-raju/Rill/releases/tag/v1.1.0) and [Rill 1.0.0](https://github.com/alby-raju/Rill/releases/tag/v1.0.0) on Apple silicon. Use a disposable workspace with saved requests and collections. Keep [release checks](docs/RELEASE.md#prepare-the-revision) tied to the final commit on `main`.

- [ ] Check a clean install and an upgrade. Reopen the workspace, verify saved requests, collection membership and credential access, then test recovery and rollback.
- [ ] Verify [Ask Rill](docs/ASK-RILL.md#run-a-saved-collection) with two local destinations. Cancelling a review or changing a target must send nothing. Approving a fresh review must send only the listed requests, once each.
- [ ] **CLI-04 — CLI installation.** Install the [standalone ZIP](docs/CLI.md#installation-and-discovery) on a clean Apple silicon Mac. Verify [shell completion and resource discovery](scripts/installed_shells.py) before and after switching the symlink to the candidate.
- [ ] Verify the [signed downloads](docs/RELEASE.md#prepare-the-draft), including the license and notices in the app, offline About window and extracted CLI.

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

**Help shape Rill.** [Report a problem](https://github.com/alby-raju/Rill/issues/new?template=bug_report.yml) or [suggest an improvement](https://github.com/alby-raju/Rill/discussions/categories/ideas). Include the Rill version, the task, where you got stuck and what you expected. These posts are public. Use sample data and omit keys, real addresses and private transcripts.
