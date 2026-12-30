# Rill roadmap

For each change, ask why someone who already uses HTTPie, Postman or Insomnia would choose Rill for the same task. Check how easily they can find the right API, predict what will happen and recover from an error. When closing work, record any deferred improvements in the [backlog](BACKLOG.md). Keep acceptance checks open here until there is evidence.

## Rill 1.3.0

**Feature scope frozen · 30 December 2026.** Finish acceptance of the workbench overhaul and the P0–P2 agent workflows below. Limit changes to verification, fixes for release blockers, documentation and release preparation. Record other improvements in the [backlog](BACKLOG.md). Guided schema testing and the Ask Rill redesign stay in 1.4.0.

Run the same API test from a consistent workbench or a coding agent such as IBM Bob. A developer should be able to stay in Bob, approve the run and understand the result without opening Rill or knowing its CLI syntax.

### 1. Make every workspace tool consistent and dependable

- [x] **UI overhaul complete in the native preview.** The 17 workspace tools share navigation, typography, controls and dialog conventions. The environment editor shows which environment is active even while editing a different one. All 1,008 request and response layout checks passed across both split orientations.
- [x] The preview distinguishes a one-time certificate retry from reusable trust. The **Send with insecure TLS?** check covered the actual Send button, cancellation, Escape, close, focus recovery and one approved HTTPS send. Plain HTTP skipped the warning.

- [x] **Sample response and zoom layout.** New sample replies open on Body with JSON and the check summary. Verified repeat sends, tab changes, Request details and zoom spacing in both split layouts. The empty Checks prompt follows run evidence without overlap. See the [sample walkthrough](docs/QUALIFICATION-1.3.0.md#sample-walkthrough).

- [x] **Sidebar layout (UI-05).** The [installation and interaction checks](docs/TESTING.md#split-pane-regression) now cover the first collection, active row highlight and a library of 600 requests. Both completed without the reentrant layout warnings.

#### Open UI acceptance checks

- [ ] Follow the [workbench review checklist](docs/QUALIFICATION-1.3.0.md#workbench-review-checklist) with first-time users. The sample has initial first-use and VoiceOver feedback. Complete keyboard access, VoiceOver, focus, compact windows and both appearances across the workbench on a physical Mac.
- [ ] Complete a real task in each section. Start empty, configure it, introduce bad input, cancel while busy and retry. Verify drafts and earlier results survive. Record what Ask Rill can inspect or propose, what needs approval and what stays manual.
- [ ] Switch environments and diagnose a missing credential or certificate. Exercise a private CA and client identity on an independent service. Reuse a valid trust profile after relaunch and confirm that verification failures remain visible.

### 2. Let external AI agents discover and operate Rill

IBM Bob is the first client we intend to qualify. Use the same instructions, CLI and MCP operations for ChatGPT, Gemini, Codex, Claude Code and other compatible agents. Keep client-specific setup separate.

- [x] The development CLI generates Markdown guidance with `rill help --agent` and versioned command templates with `rill help --json`, `rill help run --json` and `rill help perf --json`. Saved runs support an offline preview.
- [x] The development CLI offers [five project workflows](docs/CLI-AGENTS.md) for native requests, collections and load tests, and Postman requests and folders. Local target discovery is opt-in. The reviewed templates check the project and options against the preview and return redacted outcomes.
- [x] **Shared catalog.** The development build uses RillCore for discovery, workflow definitions, limits and Ask Rill inspection capabilities. Generated `AGENTS.md` guidance includes examples and recovery instructions. Existing project instructions stay intact.
- [x] **Single-use approval.** Each reviewed run requires a fresh decision. The CLI checks `--expect-plan` against the file and options, then asks the person at the terminal. A plan ID alone grants no permission.
- [x] **Local MCP.** The [development server](docs/CLI-AGENTS.md#connect-a-local-mcp-client) exposes one chosen project over stdio. Agents can discover targets, preview, cancel or request a run. A trusted client form or an explicitly enabled Mac dialog collects approval.
- [x] **Client guidance.** The MCP handshake explains which approval method is available. Tool errors include a code and a recovery action. The server requires exact selectors and rejects extra arguments.
- [x] **Ambiguous names and unsupported inputs.** [Both clients](docs/QUALIFICATION-1.3.0.md#approval-decisions-and-diagnostic-accuracy) asked which collection to use before previewing duplicate request names. After the guidance fix each explained an unsupported override using discovery alone. No requests were sent. [Core tests](Tests/RillCoreTests/Execution/ReviewedIdentityTests.swift) also verify that a preview leaves the identity provider untouched.
- [x] **Reviewed collection validation.** The [original audit](docs/QUALIFICATION-1.3.0.md#reviewed-collection-audit) led to preflight checks for empty credentials, missing required query fields and unresolved path inputs before a login or write. The [fixture](scripts/verify-mcp-auth.py) checks the response to an invented input, repairs declared fields for one run and counts requests.

#### 1.3.0 release requirements for headless workflows

P0, P1 and P2 are all in scope. The checks below distinguish implemented behavior in the development build from live client acceptance. Keep 1.3.0 open until the supported tasks work through MCP with Rill closed. Guided schema testing and the Ask Rill redesign remain in 1.4.0.

- [x] **P0 · Shared execution.** CLI and MCP use the same [typed review and execution path](docs/ARCHITECTURE.md#reviewed-agent-runs). The terminal and stdio tests compare the two login workflows, approvals, traffic and redacted outcomes.
- [x] **P0 · Safe recovery.** Automated checks cover empty credentials, missing inputs on later steps, project edits, declined and reused approvals, untrusted TLS and failures that skip dependent requests. The server reports safe field names for editable inputs and keeps protected values local.
- [x] **P1 · Authenticated collections in IBM Bob.** In a [fresh Bob Shell trial](docs/QUALIFICATION-1.3.0.md#authenticated-collections-in-ibm-bob), Bob verified the fixed customer ID, selected Staging, obtained separate approvals and passed all six steps through MCP. Local tests also cover failed or incomplete login, cookie expiry, cross-origin restrictions and fresh credentials per run.
- [x] **P1 · One-run inputs.** The stdio tests repair path, query and variable bindings, run a different customer once and verify the original project bytes and next run.
- [x] **P2 · Temporary requests.** The [draft fixture](scripts/verify-mcp-draft.py) builds and executes a request with parameters, headers, body and checks. Saving requires separate approval. Stale and refused changes leave the file intact.
- [x] **P2 · TLS implementation.** Bob used a private CA with verification enabled. [Core tests](Tests/RillCoreTests/Execution/ReviewedIdentityTests.swift) exercised mutual TLS with a disposable in-memory identity. The MCP fixture covers client identity review without accessing a personal Keychain.
- [x] **P2 · Local mocks.** The [mock fixture](scripts/verify-mcp-mocks.py) covers creation, route editing, execution, inspection, reset, restart, stop, delete, port conflicts, stale edits, session isolation and cleanup on disconnect.
- [x] **P0 and P1 · Live failure recovery.** In [six uncoached trials](docs/QUALIFICATION-1.3.0.md#uncoached-failure-recovery--30-december-2026), IBM Bob and ChatGPT desktop each stopped after the rejected and incomplete logins, identified four skipped steps per case and filled all four blank customer path fields from the prompt. Each client sent exactly ten requests, with separate reviews, no retries and no project edits.
- [x] **P2 · Live requests and mocks.** In [six uncoached chats](docs/QUALIFICATION-1.3.0.md#temporary-requests-and-mock-lifecycle), IBM Bob and ChatGPT desktop each sent a new request once, checked it and saved it separately. Each diagnosed the failing orders check against a local mock, edited the routes, passed the second run and verified cleanup. After fixing an overlap found in Bob, both clients repeated all 13 mock operations successfully. No mock trial contacted the original service.
- [x] **P2 · Independent HTTPS and mTLS.** IBM Bob and ChatGPT desktop [used real disposable Keychain identities](docs/QUALIFICATION-1.3.0.md#independent-https-and-keychain-mtls) through local MCP. Apache verified each gateway certificate. Both clients distinguished a wrong host, an invalid server certificate date, a rejected client certificate and an unavailable identity. Each sent only the two expected GETs, with verification enabled and no retries.
- [x] **Refusal without traffic.** Bob received Rill’s `denied` result. ChatGPT desktop’s automatic review blocked the tool call and the user then declined in chat. Neither client retried or claimed readiness. Both refusal targets recorded zero connections.
- [x] **P0 · Cancellation during execution.** In the [repeat trials](docs/QUALIFICATION-1.3.0.md#approval-lifetime-and-cancellation), Esc in Bob and ChatGPT desktop interrupted a waiting GET. Each service counted one lookup and no orders. An automated regression checks for hidden GET and HEAD retries when the server closes before replying.
- [x] **P0 and P1 · Diagnostic accuracy.** In [paired failure trials](docs/QUALIFICATION-1.3.0.md#approval-decisions-and-diagnostic-accuracy), both agents distinguished template reads from proof of credential origin. Each reported two rejected login steps, four skipped requests and one status check with uncertain receipt. Neither retried or claimed a server cause.
- [x] **P2 · In-client refusal.** The operator declined **Send this request once** in both clients. The [observer](scripts/agent_review_observer.py) saw one form and one refusal per client. Neither agent offered a retry. Each service counted zero connections. The separate mTLS host block remains documented.

#### Remaining headless acceptance checks

- [x] **Development architecture and security review.** The [review record](docs/QUALIFICATION-1.3.0.md#architecture-and-security-review) covers shared preflight, approval lifetime, credential isolation, stale edits, recovery and diagnostic accuracy. [MCP Help](docs/guide/mcp.md) includes both client setups and example workflows.
- [ ] **Post-publication client checks.** The maintainer will repeat the execution, permission and diagnostic checks on the published 1.3.0 build. Give Bob and then ChatGPT desktop the unsupported override as a follow-up after a pending preview. Check that each stops before a path lookup or send. Record the host, visible prompts and traffic separately.

#### 1.3.0 acceptance with IBM Bob and other agents

> Run the customer regression against staging, load test the customer lookup with 20 requests and at most two at once, and investigate any failures.

- [x] **Uncoached discovery.** In the [disposable Bob trial](docs/CLI-AGENTS.md#try-a-customer-regression-in-bob-shell), Bob Shell 2.2.0 found the project’s Rill MCP server without a tool name in the prompt, used Staging while Development was active, and previewed both operations with Rill’s desktop closed.
- [x] **Refusal.** The user declined the regression. Bob stopped, cancelled the load preview and reported that it had no execution evidence. The service counted zero requests.
- [x] **Approved execution.** The user approved both runs inside Bob CLI. The fixture counted exactly two regression requests and 20 load requests, with at most two in flight and no unexpected traffic. Bob identified the orders check that expected 200 and received 202.
- [x] **Pending reviews and reuse.** [Both clients](docs/QUALIFICATION-1.3.0.md#approval-lifetime-and-cancellation) sent nothing after preview cancellation, a changed destination or expiry. Each ran one approved lookup and explained why it could not reuse the approval. Separate stdio tests submitted used reviews again and verified rejection without extra traffic.
- [x] **Form decisions.** Dismissal, invalid replies and [the two-minute deadline](scripts/verify-mcp-confirmation.py) blocked execution. Late acceptance and replay sent nothing.
- [x] **Mac fallback.** The [interactive trial](docs/QUALIFICATION-1.3.0.md#approval-decisions-and-diagnostic-accuracy) covered path dismissal, one approved GET, an unchecked save and an unanswered mock deletion. The project stayed unchanged.
- [x] Exercise all five workflows through terminal and stdio fixtures. Check the installed Codex MCP client with a simulated form and a local API. See [test evidence](docs/QUALIFICATION-1.3.0.md#rill-130-external-agents--30-december-2026).
- [x] **ChatGPT desktop.** A [fresh local Codex chat](docs/CLI-AGENTS.md#try-the-same-task-in-chatgpt-desktop) used Bob’s exact prompt. It discovered Rill, selected Staging, used separate reviews and completed both runs. It identified the deliberate mismatch without claiming a server-side cause. The service counted 22 requests with a peak of two.
- [ ] Repeat the task independently with hosted ChatGPT, Gemini and other agents in compatible configurations. Record the client, version, connection, permissions and outcome for each run. Keep unsupported configurations and simulations separate from live results.

## Rill 1.4.0

Turn an API definition into a saved test and ask follow-up questions about the exact request, checks and response. Build the guided testing workflow first so Ask Rill can use the same operations and evidence.

### 3. Make OpenAPI and schema testing a guided workflow

- [ ] Build an API Explorer for local JSON or YAML and explicitly chosen URLs. Browse operations by tag, method, path or operation ID. Show required parameters, authentication, examples, response contracts and unsupported features.
- [ ] Turn an operation into an editable test. Validate examples offline, review the destination before sending, check the actual response against the schema and point to the failing field. Let users save the check and rerun it in the app or CLI.
- [ ] Test operations exposed as agent tools against their declared inputs and outputs. Cover valid, invalid and boundary inputs, local mocks and regression suites. Generating cases must never send requests automatically.

<a id="priority-1--rill-130-conversation-continuity"></a>

### 4. Make Ask Rill reliable across follow-ups

Rill 1.2.0 (build 17) includes an [optional English chat preview](docs/ASK-RILL.md#enable-the-chat-preview), off by default. Use the [1.2.0 conversation results](Tests/ConversationEvaluation/BROAD.md#run-safety-and-configuration-follow-up) as the baseline.

- [ ] Rebuild Ask Rill around a strict API-specific contract shared by every provider. Identify the intent and target, check available actions, clarify ambiguity, show the proposed change or run and report only what Rill can verify. Keep a conversational “yes” separate from approval.
- [ ] Follow a request, collection or mock through edits, corrections, refusals, tab changes and interruptions. Test “change it to POST”, “expect 201”, “run it”, “why did it fail?” and “try staging” with history paused and recent-turn sharing off. Do not silently test an older draft.
- [ ] Evaluate complete conversations with unseen wording on Apple Intelligence, OpenAI, Google Gemini and IBM Bob. Count wrong proposals even when review prevents execution. Record lost context, unsupported claims and unnecessary clarification. Separate first attempts from replays and live providers from simulations.

#### 1.4.0 acceptance with a failing schema check

- [ ] Give a coding agent an unfamiliar OpenAPI file and a local service that returns HTTP 200 with a field of the wrong type. Have it prepare one test, show the target and run only after approval.
- [ ] Open the same failed check in Rill. Ask which field failed and why. Fix the fixture and rerun the saved check from the app and CLI. Compare verdicts, count requests and check the report for leaked credentials.

## Across both releases

### 5. Help people complete an unfamiliar task in place

- [x] Add short offline guides to the native preview. Explain what each task does, give a practical first step and let the user read the relevant Help chapter without closing their work.
- [x] Offer inline suggestions for known names and values. Explain headers in a list people can open deliberately. Accept with Tab and preserve custom text on dismissal.
- [x] Add searchable offline term explanations to each quick guide. Let people Option-click a supported label for its meaning and an example without toggling the setting or adding icons beside each field.
- [ ] Check the workflow with first-time users in light and dark appearances and with keyboard and VoiceOver. Include private CA setup, cookie scope, a local mock, all three runner modes, SSE and broker connections. Check that people can predict what will be sent, saved or removed.
- [ ] Keep guides and examples aligned with the remaining agent and API workflows as they arrive. Verify that help leaves drafts, sessions, focus and split-pane positions intact.

**Help shape Rill.** [Report a problem](https://github.com/alby-raju/Rill/issues/new?template=bug_report.yml) or [suggest an improvement](https://github.com/alby-raju/Rill/discussions/categories/ideas). Include the Rill version, the task, where you got stuck and what you expected. These posts are public. Use sample data and omit keys, real addresses and private transcripts.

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
