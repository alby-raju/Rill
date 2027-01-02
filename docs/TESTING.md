# Testing and validation

**Source version** · Rill 1.5.0 (build 23)

To compare offline request preparation with a separately installed HTTPie 3.2.4, run
`python3 scripts/compare-httpie.py --rill "$(swift build --show-bin-path)/RillCLI" --httpie /path/to/http`.
The initial synthetic cases compare method, target, explicit headers and body bytes.
The harness isolates HTTPie config and uses offline modes with disposable inputs.

For live comparisons, install HTTPie 3.2.4 in a disposable Python 3.13 environment. Pass the path to its `http` executable to the fixture suite while leaving the Mac’s default Python available for the loopback servers. HTTPie’s accepted TLS names depend on Python’s SSL constants. Rill tests `--ssl=tls1.2` directly, including an actual handshake.

```sh
RILL_TEST_HTTPIE_PATH=/path/to/http bash scripts/test.sh
```

The live harness checks early stdout delivery and exact bytes, range resume and full-response
restart, session header and auth replay, temporary overrides, and cross-origin redirects.
On the changed-ETag fixture Rill leaves the original partial file in place, while HTTPie
3.2.4 appends the returned range. In the two-origin redirect fixture, HTTPie strips
Authorization but forwards the synthetic custom API-key header. Rill stops the redirect
in `rill request` and prints the hop number and decision without printing the destination or header values.

The [read payload tests](../Tests/RillCoreTests/HTTP/PayloadReadTests.swift) exercise GET and HEAD through the shared engine, including length and digest observations, transfer limits, redirects, custom trust, client identity and safe download resume. [Account sync tests](../Tests/RillCoreTests/Integrations/AccountSyncTests.swift) launch the Python service on a random loopback port with a disposable database. The provider fixtures use synthetic prompt and model responses.

The [MCP controls](../scripts/verify-mcp.py) count requests independently of reported attempts. They cover an early disconnect on GET and HEAD, cancellation during a pending reply, edits during confirmation and reuse of a consumed review. Run the [five-minute expiry check and live client trials](CLI-AGENTS.md#test-review-cancellation-changes-expiry-and-reuse) separately.

The [authentication controls](../scripts/verify-mcp-auth.py) compare the same HTTP 401 with different credential inputs and a GET received without a reply. [Live diagnostic trials](CLI-AGENTS.md#check-diagnostic-accuracy) compare the agents’ answers with those counts. The [two-minute form deadline and interactive Mac checks](CLI-AGENTS.md#check-form-refusal-and-the-mac-dialog) run separately from the default suite. Record which dialogs the operator saw, the server’s decision and the independent traffic count.

The separate [terminal suite](../scripts/test-http-terminal.py) drives `rill http` against
two loopback origins and the local TLS fixtures. It checks request bytes, Digest negotiation,
sessions, redirect isolation, output selection, streaming, download names, resume checks and
cancellation. In this sender, `--follow` can restart a bodyless cross-origin GET or HEAD
without inherited headers, cookies, client identity or .netrc. HTTPS downgrades are blocked.
With `RILL_TEST_HTTPIE_PATH`, the harness compares all 57 argument groups and aliases against the sibling `httpie` executable and sends twelve additional requests using both Rill and HTTPie 3.2.4.
The [runtime check](TERMINAL-INTEGRATION.md#local-verification) tests executable plugins
and older HTTPie session upgrades in a separate trusted Python environment. See the
[capability matrix](HTTPIE-COVERAGE.md) for boundaries and verification still needed.

The wrapper verifies all three TLS listeners using the temporary CA and checks the client identity on both mTLS ports. The terminal suite tests automatic protocol negotiation once with an encrypted RSA key, including TLS 1.3 when the fixture supports it. Separate key-format and password cases use explicit TLS 1.2. On Python 3.15+ the fixture advertises the client signature schemes for its RSA and P-256 test keys. In local TLS 1.3 tests, Apple's LibreSSL 3.3.6 rejected the default 33-entry OpenSSL 4.1.1 client signature list with a decode alert, but accepted three different 32-entry lists. External servers that advertise long lists can still expose this system library limitation. The test changes no system trust or client protocol defaults.

The cookie test issues Secure cookies over HTTPS and checks replay over HTTPS and exclusion over HTTP on the same host. For streaming, resume and cancellation, the HTTP fixture holds each response under a unique request ID until the test observes the expected state and releases it. Timeouts bound failed checks.

The transport checks also exercise an authenticated TLS-wrapped CONNECT proxy using a
disposable CA scoped to the proxy. They verify success with the matching hostname and
rejection without the CA or with a mismatched hostname. The fixture leaves the user trust
store untouched. System-trusted enterprise proxies need separate deployment evidence.

## Browser workbench

Use Node 20 or newer. The pinned development tools install in `web/node_modules`. Run from the repository root with full Xcode selected.

```sh
npm ci --prefix web --ignore-scripts
web/node_modules/.bin/playwright install chromium webkit firefox
node --test scripts/web-*.test.mjs
swift build --product RillCLI
node scripts/verify-web.mjs "$(swift build --show-bin-path)/RillCLI"
RILL_BROWSER=webkit node scripts/verify-web.mjs "$(swift build --show-bin-path)/RillCLI"
RILL_BROWSER=firefox node scripts/verify-web.mjs
python3 -m unittest discover -s scripts/tests -v
```

The [browser fixture](../scripts/verify-web.mjs) uses disposable browser contexts, a private SQLite database and two loopback servers. Passing the converter path enables [workbench](../scripts/web-workbench.mjs) and [exchange](../scripts/web-exchange.mjs) checks. The Swift fixture suite runs a [Web Crypto round trip](../scripts/web-interop.mjs) when Node 20 or later is available. Browser emulation covers a narrow viewport. Real phone interaction, trusted HTTPS deployment and interoperability with independently installed clients need separate acceptance.

For X09 and B30, check the direct sender with an observed HTTP 403 followed by an offline attempt. The previous response must remain identifiable as earlier evidence. The new attempt has an unknown outcome, no assigned CORS diagnosis and no automatic relay request. A relay allowlist denial has no target response. An allowed server send with a target 403 must retain that status. In the URL field, check that ordinary spaces stay in URL mode while **AI** and a deliberate `? ` prefix open the draft flow.

## Native fixture suite

Use full Xcode for XCTest and packaging.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
bash scripts/test.sh
```

The wrapper builds the native CLI and selected protobuf compiler, starts loopback HTTP/TLS/live/MQTT/AMQP fixtures, waits for readiness, runs tests and stops its fixtures. It uses ports 18749–18757. Stop optional manual TLS fixtures first if they conflict. Check the local test log for skipped endpoint cases before recording a pass. A bare `swift test` without fixture variables is only a partial run.

The wrapper also runs `python3 scripts/verify-cli-team.py --cli "$(swift build --show-bin-path)/RillCLI"`. A local server holds the second response open until the CLI displays the first result. The exercise checks installation conflicts, process secrets, selection and routing, saved HTTP failures, retries, machine output and report privacy. The TLS fixture covers token acquisition and renewal. After packaging, run `bash scripts/demo-cli.sh` to inspect the terminal presentation.

The fixture-backed suite covers persistence/recovery, request fidelity, credentials/TLS, imports/bounds, assertions/hooks/runners, schemas, native protocol sessions, CLI behavior, privacy and bulk-tab safety. Core tests are grouped under `Tests/RillCoreTests` by behavior domain. `Tests/RillIntelligenceTests` covers task behavior and `Tests/RillProvidersTests` covers concrete adapters. The native Kafka mock bridge is test-only and is not independent production-broker acceptance.

The Mac-only [RillTests target](../Tests/RillTests/WorkbenchNavigationTests.swift) injects temporary preferences, storage and a credential substitute into the real store. It checks stale commits after switches, duplicate names and identifiers, selection and filtered lookup after edits. Keep the native view and checkpoint probes for actual responder and save behavior. The [source inventory](CHECKLIST-1.5.0.md#local-source-inventory) reports possible references in tests separately from production references.

## Focus a regression

```sh
swift test --filter 'WorkbenchNavigationTests|APIParameterRecoveryTests|SharedExecutionTests'
bash scripts/test.sh --sanitize=thread --filter 'SharedExecutionTests|TransportTests.testCancellationInterruptsTransport|TransportTests.testTimeoutDiffersFromCancellationAndChunkedBodyCancels'
bash scripts/test.sh --filter BulkTabTests
bash scripts/test.sh --filter CLITests
```

Keep existing failure/cancellation/resource cases. Write tests for observable behavior, not private implementation details. Use temporary workspaces and synthetic values; never point test helpers at personal workspaces or production endpoints.

## Review and replay checks

```sh
swift build --product RillCLI
cli="$(swift build --show-bin-path)/RillCLI"
python3 scripts/verify-project-tools.py --cli "$cli"
python3 scripts/verify-review-workflow.py --cli "$cli"
python3 scripts/verify-migrations.py --cli "$cli"
python3 scripts/installed_workflows.py --cli "$cli"
python3 scripts/script-conformance/run.py --cli "$cli"
```

The first check needs only Python and the read-only project tools. It exercises Unicode and spaces in paths, source coordinates, redaction and exit codes. The second needs the full macOS CLI. It creates a disposable workspace, generates mocks and test files from two reviews, runs linked contracts against ephemeral loopback servers, checks HTML and raw drift, and replays a sanitized recording. The [migration verifier](PROJECT-REVIEW.md) exercises seven file migrations and negative imports. The Apache service check runs the cases below without requiring a ZIP. Add `--httpie /path/to/http` to either script to compare with HTTPie Terminal 3.2.4. The final command compares sixteen recorded Newman cases, 74 statement positions, eleven invalid constructs and two pre-traffic rejections.

After packaging, run `python3 scripts/verify-tab-resizing.py` at the default size and again with `--width 1050 --height 700`. Each size covers 252 combinations per orientation with the Preview tab, selectable formatted JSON and response restoration. The CLI benchmark also times inventory and translation of 600 separate status scripts. Compare only like workloads.

## Home and About

### First-use and accessibility checks

Use a separate DEBUG app with the bundle identifier `app.rill.workbench.preview.welcome`. It opens empty with temporary preferences and a sample workspace. Quit and relaunch between participants. Use only the built-in example. Do not enter credentials, contact a provider or import personal data. Run automated captures separately so they cannot take keyboard focus.

1. Invite a first-time user to find out whether the built-in example works. Let them choose their own route. Record their first action, how they interpreted the result, any hesitation and where they stopped. Keep the control names and expected codes out of the prompt.
2. Ask a VoiceOver user to do the same with the keyboard. Record the heading, action and result they heard, any missing or duplicate labels and where focus moved after the action. Check whether they can tell an HTTP response from a failed expectation and find the way back.
3. In a separate recovery exercise, change the expected status, send once and restore the passing check. Verify that changing the expectation alone sends nothing. Check Tab and Shift-Tab around the editor, arrows in pickers, Return to confirm and Escape to back out. Repeat with Reduce Motion and check focus after closing a nested sheet.

Record the build, window size and appearance for each session in the [workbench review](QUALIFICATION-1.3.0.md#workbench-review-checklist). Separate participant observations from fixture results. A screenshot cannot establish spoken output or keyboard reachability.

### Native regression checks

Run the DEBUG preview states `welcome-demo` (1050 × 700, light) and `welcome-failure` (1440 × 920, dark) with a WindowServer. Both check the Home rail's accessibility order, click **Send sample request** and verify the formatted JSON in **Body**. The request editor shows the expected status. Open **Checks** in the response pane to compare it with the actual status. **Try 201** alone must send nothing. After **Send**, the response must open on **Body** again with HTTP 200 and a failed check. The first fixture also restores the passing check and returns to the same reply after switching tabs. Look for `RILL_HOME_RAIL_AX_OK`, `RILL_SAMPLE_BODY_OK` and `RILL_WELCOME_OK HTTP=200`.

Run `response-spacing` and `response-spacing-request` in both split layouts. Each sends three GETs to its own disposable loopback server so the response includes the live attempt details. Check the gap between the tab strip and the zoom row in **Body**, **Headers**, **Request**, **Timeline** and **Checks** with passing, failing and absent checks. With no checks configured, run evidence and the prompt to add checks must occupy separate rows. Look for `RILL_RESPONSE_SPACING_OK sections=5 outcomes=3`.

The `request-autosave` state tests a missing workspace, cancellation, repeat clicks, saving, shutdown and restart using disposable storage. Look for `RILL_DEFERRED_RECOVERY_OK` after a window handoff, a blocked restore and successful draft recovery with simulated credentials.

Run `welcome-returning` at both sizes with two saved requests. It checks that the sample action is visible, opens **Ask Rill** with an empty prompt, visits the Library and returns to Home with the same saved requests. Look for `RILL_RETURNING_HOME_OK`.

Use `request-autosave` to exercise two stores sharing a disposable workspace. Look for `RILL_WELCOME_WINDOWS_OK` after a second store rebinds the sample, closes and leaves a renamed request pointing to a stopped address. Check `rail-actions` for `RILL_HOME_TABS_OK` when moving from Home to the first and last retained tabs. The `agent-app-actions` fixture verifies duplicate workspace names, case-only renames and distinguishable menu entries for imported duplicates.

Run `header-hint` and `header-choice` to check Tab completion and its accessibility hint with fitting and clipped suggestions. Use `payload-zoom` to check a focused request body during a simulated import. It must reject edits, display the incoming model and resume editing afterward.

At both window sizes, `verify-tab-resizing.py` runs `search-shortcuts`. Starting with the request URL focused, open Search with ⌘K, the rail, the toolbar, the footer and ⌘K again. Dispatch two characters through the application as soon as the field appears. Check that both reach Search, the results expand, Clear allows continued typing, and Escape or ⌘W closes only Search. The request and open tabs must stay unchanged. Expect `RILL_SEARCH_INPUT_OK` for each entry point and `RILL_SEARCH_SHORTCUTS_OK`. Waiting for the animation to finish or inserting text directly into a field would hide early focus failures.

At the default size, `verify-tab-resizing.py` runs `library-actions`. It opens a collection, a request from the padding of its row and an Unfiled request. Each click must change selection promptly. A temporary control at the same position must receive neither event of a second click, then receive both events of a fresh click. Check for `RILL_LIBRARY_OK`. The test also checks separate menus, both the visible highlight and native table selection, draft preservation, filtered membership, moving a request and the existing assistant shortcuts with synthetic data.

Pass `--library-scale` to add 50, 600, 5,000 and 10,000 requests in 1, 6, 20 and 30 expanded collections. The first group appears last in storage. Each run opens the group and its first request, checks the URL, inserts one character and verifies the same request and unchanged body. Look for `RILL_LIBRARY_SCALE_OK` at each size.

`RILL_OPEN` measures from posting mouse events to the first selection publication. The 200 ms guard catches a return of the old gesture delay at normal double-click speed. `RILL_CONTROL_READY` measures from the same start to finding the collection filter or Send control in the view tree. The probe dispatches ⌘L as soon as it finds Send. `RILL_URL_READY` measures from the request click to the native field editor holding the expected URL. `RILL_FIRST_EDIT` separately times insertion through the field editor until the model has the first character. The test checks the saved array, indexed group, sidebar and body. It also searches for the changed URL and reverts the edit to check filter invalidation.

`RILL_EDITOR_READY` times the composer probe from the same click, including the immediate edit. `RILL_SWITCH_LAYOUT` measures four successive tab changes through forced layout with the same native divider. Each switch validates identity, the visible URL and the earlier draft. An early Send result alone cannot qualify the whole editor.

`RILL_SIDEBAR_ROW_BUILDS` counts row constructions between the Library click and settling the first edit. Hundreds of builds on this fixed viewport flag a regression even on a fast machine. These debug timings include event scheduling and probe overhead. They do not measure displayed frames, hardware keyboard latency or durable save time. Use the [release budgets](CHECKLIST-1.5.0.md#release-budgets) for acceptance.

In light and dark mode, hover over a collection and a request. The tint and fine outline should follow the rounded edge of the whole row. Check the gap between rows, then move over **Settings**, **Test with AI** and the ellipsis. Each control should respond independently. With keyboard navigation enabled, tab to the main action and check for a stronger outline.

Check the four illustrations in light and dark appearances. Home shows a boat, the Library an open book, the collection a lighthouse and the chat a paper plane. Use `collection-home`, `collection-empty`, `collection-chat` and `collection-review` to check the controls at minimum size. The last opens a review without approval and prints `RILL_COLLECTION_REVIEW_OK`.

Run `collection-actions-ai` with the DEBUG app. It opens a collection with a duplicate name and a legacy tab alias, filters down to one row and preserves an existing chat draft. It verifies both shortcuts, rejects a stale approval, cancels a review and checks that only the approved run reaches the loopback server. Look for `RILL_COLLECTION_ACTIONS_OK` with `approved=2` and the history check.

The `about` state opens the real menu command and compares both read-only documents with the bundled text. Look for `RILL_ABOUT_OK`. The [preview script](../scripts/render-ui-previews.sh) includes both appearances. Production builds ignore these preview arguments.

### Help and chat walkthroughs

Run the following offline tests from the repository root with full Xcode selected.

```sh
python3 -m unittest discover -s scripts/tests -p test_conversation_replay.py -v
swift test --filter 'TaskAgentTests|HelpGuideTests|AgentConversationTests|AgentMessageInputTests|AgentPlannerTests|AgentDeviceModelTests|HostedModelTests'
```

The [replay baseline](BASELINE-1.2.0.md) covers 179 synthetic cases in 163 sessions. The Python tests inject recording faults and verify the expected effects. The [Swift tests](../Tests/RillIntelligenceTests/TaskAgentTests.swift) pass 260 free-text inputs through a recording adapter, then exercise eight supplied application proposals. They check disabled features, one-use grants, default omission and explicit inclusion of prior text, diagnostics, invalid handles, two read rounds, late replies, cancellation and scope isolation. The compound cases require two to four ordered actions, reject a disabled or malformed later step before presenting the first and clear pending work on Stop.

The [hosted model tests](../Tests/RillProvidersTests/HostedModelTests.swift) intercept requests to exercise the fixed destinations, credential separation, response validation, error categories, cancellation and deadlines. They require no live provider account. A supplied reply gives no evidence of model quality. Keep raw messages and identifying data out of logs.

Test the ordinary build separately from synthetic provider previews. Use disposable workspaces and a loopback target with a request counter.

1. With **Local tools · Inference off**, open **Help → Rill Offline Help**. Search for workspace, follow a related topic and go Back. In chat, type `workspace` and press **Return**. The draft must stay in place. Only **Search Help** should search for the draft. Inspect each tab in **AI settings** without enabling a provider. Check that the selected provider stays checked, inference stays off and no request fires.
2. With two similarly named requests, click **Test with AI** on the intended one. Confirm method, origin, credentials and count. Cancel, change the request and reopen. Attempting to reuse a stale approval must send nothing. Approve a fresh review once and verify exactly one matching call. Repeat with an unfinished chat draft and verify that it survives.
3. Type `sample.json` and verify there is no file access. Attach a synthetic two-operation file, choose **Review file**, select one operation and enter a server locally. Remove the file and attach a replacement with the same name but different contents. Require a new selection, destination and review. Reject a server field containing user information, a path, query or fragment.
4. Send a Workbench request with an expected status of 201 against a mock returning 200. Check **Run evidence** and **Recent results** for the failed expectation. Reading either must leave the request counter unchanged. Start a new chat and confirm old results cannot authorize or target a new operation.
5. Follow [Verify a check…](WORKBENCH-TOOLS.md#verify-a-check-before-applying-it). Require a passing and a failing example. Two passing examples must block application. Confirm **Cancel** leaves the draft unchanged, **Apply to draft** adds only the reviewed rule and any displayed status, and neither sends a request. Check that switching environment or editing a reviewed target invalidates the review.
6. Follow the [offline provider checks](../verification/README.md#settings-and-provider-choice) with a dummy key. With a pending review in another window, toggle the recent-turn preference or turn off the preview. Reopen the hidden panel and check that the review cannot be approved. Confirm the transcript stays visible, the request counter is unchanged and the preview is off after relaunch.

Use `--ui-state help-actions` with the synthetic DEBUG app to exercise search, related topics, Back, contact destinations and an unsent Ask Rill draft. Look for `RILL_HELP_OK` and `RILL_MCP_HELP_OK`. The latter opens the MCP chapter, follows both client links and scrolls each configuration into view. The fixture opens no external links. The `agent-guide` state opens a workspace topic directly. In `agent-app-actions`, `RILL_AGENT_GUIDE_OK` covers explicit Help links, supplied follow-up proposals, a pending name and a single-use creation. `RILL_AGENT_SPACE_OK` covers creation, cancellation, stale approval, storage failure and workspace switching. These cases use disposable preferences and files. [Live DEBUG checks](#ask-rill) require separate evidence.

## Repository checks

```sh
bash scripts/format.sh --check
python3 scripts/check-docs.py
python3 scripts/collect-dependency-notices.py --check
python3 -m unittest discover -s scripts/tests -v
python3 scripts/stable-release.py plan v1.5.0
```

Formatting tools and setup are in [CONTRIBUTING.md](../CONTRIBUTING.md). The docs check validates local links/screenshots, the Rill license and preserved MIT notice and the preserved capability checklist. Dependency notices are generated from exact pinned clean checkouts; do not hand-edit the collected license text.

The offline release tests use synthetic inputs to check version and build consistency, arm64 CLI packaging, signing order and draft checksums. The plan reads the source version and names the expected arm64 disk image without submitting anything to Apple or GitHub.

### Security scans

Run both scans from the repository root. Use the pinned Ruff from [the development environment](../CONTRIBUTING.md) and a Swift toolchain with the SwiftParser and SwiftSyntax host libraries. On a Mac, select full Xcode before running the Swift scan.

```sh
export PATH="$PWD/.venv/bin:$PATH"
ruff --version
swiftc --version
python3 scripts/security-scan.py python
python3 scripts/security-scan.py swift
```

The runner downloads the pinned Opengrep executable for the host. To use a copy you’ve already downloaded, set `RILL_OPENGREP` to its executable path. The runner checks the SHA-256 digest in either case.

Both scans exercise positive and negative examples and check all Git-tracked files for their language, including tests. Stage new files so Git includes them. Inspect the job logs for the rule, file and line when a scan reports a finding. The [Python control](../scripts/security-rules/python/sources.txt) passes a synthetic input through four functions before the sink in a second file. Opengrep runs without its default three-call cutoff. A timeout, incomplete analysis or warning still fails the check.

| Required check | What it checks |
| --- | --- |
| **Security scan / python** | Ruff security rules (the `S` family), Python syntax-tree checks and Opengrep rules, including taint analysis that follows selected inputs to sensitive operations. |
| **Security scan / swift** | The toolchain’s SwiftParser and SwiftSyntax parse every file and check syntax trees, local assignments and direct returns from uniquely named functions across files. Opengrep also checks the original source text, including inactive build branches. |

The [Python checker](../scripts/python_security.py) records reviewed exceptions for test assertions, synthetic values and specific calls. A changed subprocess call can invalidate the recorded fingerprint for that file. Review the executable, arguments, environment and input sources before accepting a new exception.

We chose the native parser because Opengrep 2.2.0’s Swift mode misparsed 26 of the 423 Swift files in the migration trial. The scans cover selected patterns and data flows. The Swift analysis follows one call across files. Overloads, longer call chains, runtime configuration and full type resolution require separate review. The CLI’s two opt-out settings match only the reviewed explicit flag branch with verification enabled by default. The [dependency audit](../SECURITY.md#automated-checks-and-maintenance) checks known advisories independently.

## Manual verification

```sh
python3 verification/server.py
```

Follow [the kit guide](../verification/README.md) and record results in a copy of [CHECKLIST.csv](../verification/CHECKLIST.csv). Stop the server before running its self-check, which owns the same ports:

```sh
python3 verification/verify.py --cli /absolute/path/to/rill
```

Optional Python gRPC and generated TLS/mTLS need explicit setup. The core kit installs nothing, changes no global trust and uses public dummy credentials. Run the default self-check locally against the newly built CLI on each Mac configuration you test.

### Installed CLI TLS acceptance

Build the development artifacts from a clean checkout, then quit Rill and pass the trusted CLI ZIP to the verifier. Keep its checksum and provenance sidecars in the same directory.

```sh
bash scripts/release-artifacts.sh
python3 scripts/verify-installed-cli-tls.py --source-commit "$(git rev-parse HEAD)" \
  ".build/development/RillCLI-1.5.0-arm64-development.zip"
```

The verifier extracts the signed CLI into a temporary path with spaces. It generates a 600-request Postman collection, environment file and disposable certificates. Two loopback HTTPS servers require different client identities and check request order, four variable overrides and the client certificate on every request. The verifier checks terminal and JSON reports for success and credential redaction, compares input hashes, and checks the default workspace metadata before and after. It prints a JSON evidence record with the source commit, archive hash, OS, architecture and TLS provider.

The verifier also runs the packaged Bash and Zsh completions and tests a staged versioned install with a replaceable symlink. Supply `--fish /path/to/fish` for actual Fish completion candidates. Record the Fish version if you use it. The verifier leaves shell profiles untouched.

The second service is the system Apache executable running without privileges, on an ephemeral IPv4 loopback port with a private document root, configuration, trust anchors and access log. No system daemon configuration changes. An ordinary response must fail without a client identity or the custom CA. The access log independently checks the verified peer, variable precedence, request order, Secure cookie rotation, path exclusions, expiry and isolation. Two iteration rows intentionally share one jar. Fresh invocations start empty. Identical seeded JSON and CSV inputs must compare equal before the fixture changes one body. Tests locate that drift, distinguish ordinary and explicit private output, check hostile HTML, enforce deadlines and interrupt native and Postman runs. Process credentials and inputs are synthetic. This exercises a real local web server. It cannot verify an owner's service, Keychain behavior on upgrade or an external proxy.

Keep the JSON evidence with each local build. [Development release](../.github/workflows/release.yml) runs this check on the candidate ZIP before attestation and staging. The [signed release check](#verify-the-standalone-release) tests the ZIP downloaded from the stable draft. In both cases, `--source-commit` binds the archive provenance to the reviewed revision.

### Verify the standalone release

Run [Verify signed Mac app and CLI](../.github/workflows/verify-stable.yml) from `main` on the signed source revision. Use these inputs from the signing records and the [stable draft](RELEASE.md#prepare-the-draft).

| Input | Value |
|---|---|
| `source_commit` | Leave blank for the current `main` commit. For a verification repair, supply the full 40-character signed source SHA as described below. |
| `team` | Apple Developer ID team ID, 10 uppercase letters or digits |
| `dmg_asset` | Numeric GitHub asset ID of the Apple silicon disk image |
| `dmg_sha256` | SHA-256 of the locally signed DMG, in lowercase hexadecimal |
| `arm64_assets` | Three space-separated numeric GitHub asset IDs in order — the CLI ZIP, its checksum and its provenance JSON |
| `arm64_sha256` | SHA-256 of the locally signed CLI ZIP, in lowercase hexadecimal |

If the draft predates a workflow repair, the signed revision must be the dispatched commit’s first parent. Only `.github/workflows/verify-stable.yml`, `docs/TESTING.md` and `docs/RELEASE.md` may differ. The workflow checks out the original revision and checks both downloads against that SHA. Any other change requires a new build and verification.

GitHub restricts [access to draft releases](https://docs.github.com/en/rest/releases/releases#list-releases) to writers. Only this manual job on the upstream repository’s `main` branch requests `contents: write`. It uses anonymous Git checkout and supplies the token only to the shell step that downloads the four assets by numeric ID. Keep repository scripts, downloaded programs and third-party actions out of that step.

The workflow checks both digests before use. On a fresh Apple silicon runner it verifies the DMG and app signatures, notarization, Gatekeeper assessments and source commit. It launches a relocated copy and exercises the signed CLI with mutual TLS. Compare the reported revision and archive digest with the signing records. A failed download or skipped job leaves the release unverified.

To test a draft locally on Apple silicon, quit Rill and place the trusted ZIP, `.zip.sha256` and `.provenance.json` files in `dist/stable/$TAG/`. The example below uses the filenames from the published 1.4.1 release. For a new draft, substitute its version and tag throughout. From the release checkout, use the reviewed commit and Apple team ID to repeat the 600-request mTLS check on the final archive.

```sh
archive="RillCLI-1.4.1-arm64"
python3 scripts/verify-installed-cli-tls.py --source-commit "$COMMIT" --team "$TEAM" \
  "dist/stable/v1.4.1/$archive.zip"
```

The verifier checks the version tag, archive digest and provenance, and requires the CLI, compiler and libraries to carry Developer ID signatures from the expected team. With `--team` it rejects development archives. To check the bundled demo after a successful run, use the same Terminal tab.

```sh
cd dist/stable/v1.4.1 &&
  shasum -a 256 -c "$archive.zip.sha256" &&
  folder="$(mktemp -d)" &&
  ditto -x -k "$archive.zip" "$folder" &&
  cd "$folder/$archive" &&
  ./bin/rill --version &&
  ./bin/rill doctor --json &&
  RILL_BIN="$PWD/bin/rill" bash demo-cli.sh
```

Expect version `1.4.1`, successful diagnostics, four passing requests and an intentional HTTP 401 with one retry. Record the exact ZIP digest, revision, architecture and OS with the results. Keep the development mTLS evidence separate from the signed download results.

## Installed application checks

The existing `--verify-installation` path opens only a disposable workspace. It verifies the real window, packaged help and both offline legal documents, reopens a synthetic 0.4.5 workspace through fresh session actors, exercises draft recovery, conflicts, failed checksums and retained backups, and uses in-memory credential stores for recovery. It locates Local Mocks through the tool registry, presents the sheet and starts the workbench listener. Closing the sheet leaves the listener available. The check verifies a port conflict, response sequence and reset, then flushes pending changes and checks shutdown. The external Python driver replays the exported project through the CLI, including an oversized request. The final in-memory benchmark runs on production views. No owner workspace is opened. This is automated installed behavior. Keyboard, visual appearance, VoiceOver and an actual machine upgrade remain separate.

## Visual and performance diagnostics

```sh
bash scripts/render-ui-previews.sh
```

The layout tests rename a request and verify that selecting Stacked, Side by side and
Automatic keeps the name and leaves focus outside the title. The Checks and preview
test verifies that all three fields and three masked-summary header rows fit without
scrolling, edits a multiline match and expands a 43-header request. The response copy
test uses a private pasteboard to check raw bytes, one value, repeated headers and
visible confirmation.

The rail test grows and shrinks the window in both pane layouts. It checks that the
response stays aligned with the right edge and footer, then visits Home, the tools
browser, history, runner, cookies, help and settings while preserving open tabs.

The default run exercises the padding on both sides of request tabs, chooses a content
type by keyboard and by clicking the edge of a row, and checks that a long format list
scrolls to the selected item when reopened. It also switches Light, Dark and System
in the Settings overlay with General open. It checks that SwiftUI and AppKit agree
in Settings, the workbench and both split panes, using isolated app preferences.
The API schema preview shows both editor gutters for visual inspection.

The dropdown checks compare the parent button and child panel in screen coordinates.
They cover method changes, body and content types, preview formats, TLS profiles,
collection actions and choosing a destination from a sheet. At the bottom of the
display a synthetic nested menu checks that a sheet descends when a row no longer
fits. The collection check secondary-clicks unused row space while a request is
selected, uses keyboard actions to reorder and rename, exercises the drop handler
and creates a JSON request in a different collection. Additional tool captures
use disposable data and do not start connections or send requests.

After packaging, run `bash scripts/render-ui-previews.sh --selectors` to check keyboard focus and dismissal. The selector and tab checks launch a disposable Debug app through Launch Services. Each case has 90 seconds to produce a new snapshot and the expected interaction log. A previous capture cannot satisfy a new check.

Run `bash scripts/render-ui-previews.sh --services` to refresh the chat, settings, account, suggestion and environment screenshots using only the synthetic app window. A local WindowServer is required. The actual app renders isolated synthetic light/dark, compact/wide, welcome/loading/body/auth/workflow/response states into ignored `.build/ui-review`. The 100-tab diagnostics check bulk-close stability and one native menu build while 30 store updates occur during active menu tracking. Debug arguments are excluded from release builds. The expanded/collapsed collection captures also check the sidebar disclosure presentation. Layout/environment selector captures use compact and wide windows at minimum requested height, assert the panel stays inside the window with bounded height, and verify native Escape and click-away dismissal. The layout test selects each persisted value. The environment test checks initial search focus, ambiguous Return and unique-match Return. Additional DEBUG-only opaque/reduced-motion selector states exercise the accessibility fallback without changing system preferences; animated dismissal waits are bounded until the panel is removed. View-only bitmap captures cannot reproduce WindowServer glass/material compositing and may contain transparent regions or omit composited content. Use the opaque accessibility states for raster contrast/layout inspection and the live native states for interaction/containment checks; inspect glass appearance in the running app. These captures are not a substitute for VoiceOver, input/focus or owner acceptance. Run `bash scripts/render-ui-previews.sh --screenshots` to refresh the Workbench and light Home images. See [the documentation screenshots](#documentation-screenshots) for the other views.

The Close All interaction fix was retested successfully by the owner in installed 0.3.3. Its live sample traced the stall to repeated active context-menu rebuilding, not the ~1–2 ms tab-state operation. Raw process samples remain private and are not release assets. Detailed historical evidence is linked from the performance PR and capability checklist.

### Documentation screenshots

Refresh documentation as part of [release preparation](RELEASE.md#prepare-the-revision) for both stable and development builds. On the maintainer’s Mac, Codex reviews the changes in a separate checkout and prepares a pull request before the release commit is selected. No timer or background polling is needed.

| To update | Source of truth |
| --- | --- |
| Mac Help, Ask Rill and the handbook | [Help topics](../Sources/Rill/Resources/Help.json) and [chapter layout and captions](../scripts/handbook.py) |
| Source build numbers and test commands | [RillVersion.swift](../Sources/RillCore/Support/RillVersion.swift) |
| CLI reference | Compare the [goal table](CLI-REFERENCE.md) with [command discovery](../Sources/RillCLI/DiscoveryCommands.swift). The refresh lists missing and obsolete commands. |
| Mac and browser screenshots | [Preview states, themes and sizes](../scripts/docs_capture.py) and [view selection](../scripts/refresh_docs.py) |
| README downloads | The latest published stable tag and its uploaded files, checked with GitHub CLI when you pass `--published` |

For a text-only edit, run `python3 scripts/refresh_docs.py` offline. To reproduce the release refresh, start from the candidate source with any new files tracked by Git.

```sh
python3 scripts/refresh_docs.py --prepare-release --plan
python3 scripts/refresh_docs.py --prepare-release
python3 scripts/refresh_docs.py --check-release
python3 scripts/check-docs.py
git diff --check
```

The plan lists outdated documents and proposed captures without writing or building. The refresh compares the source for each view with [the last recorded inputs](preview-inputs.json). It captures affected or missing images, handles the import sheet separately and records the new inputs on success. Include the updated record in the same PR. It tracks source changes, so review the wording and images for accuracy.

Shared desktop changes select all Mac views. Add `--screenshot graphql.png` for an extra view, for example when shared code changes the visible result. Repeat the flag for more views or use `--all-screenshots` for a complete pass. Use `--since` with a full commit ID to inspect a specific range.

The local [stable build](RELEASE.md#sign-the-disk-image) and [Development release](../.github/workflows/release.yml) run `--check-release` offline during release preparation. It reports outdated generated text, changed inputs and missing images without opening the app. Routine pull requests and pushes run `scripts/check-docs.py` and skip the release-only screenshot check.

Mac previews require full Xcode, an active desktop and permission to capture the Debug app’s window. Browser previews use the [web test setup](../web/package.json) with Chromium. Install dependencies with `npm ci --prefix web --ignore-scripts` and run `web/node_modules/.bin/playwright install chromium` if needed. Both use disposable sample data. Never capture a real workspace.

The refresh stages and checks the entire batch before replacing files. If capture fails, restore desktop access or fix the reported problem and rerun the same command. Review images at reading size against the instructions and alternative text. Leave out differences caused only by timing, temporary ports or window focus.

### Independent local brokers

Use disposable distributions and a full Xcode installation. All ports bind to loopback. These optional checks never install a daemon or configure system trust. Do not point them at an existing data directory. Run them one at a time from the source checkout.

```sh
# Put the matching Erlang runtime (including epmd) on PATH.
python3 verification/verify_brokers.py --mosquitto /path/to/mosquitto \
  --passwd /path/to/mosquitto_passwd --rabbit /path/to/rabbitmq/sbin
python3 verification/verify_kafka.py --archive /path/to/kafka_2.13-4.4.0.tgz \
  --java-home /path/to/jdk
```

The 26 December local checks used Mosquitto 2.1.4, RabbitMQ 4.4.2 with Erlang 29.2.1 ([runtime compatibility](https://www.rabbitmq.com/docs/which-erlang)), and Apache Kafka 4.4.0 with OpenJDK 27. The MQTT client checks both protocol versions, denied and accepted credentials, wildcard delivery, three QoS levels and retained replay after reconnect. The AMQP client checks a 200,000-byte message, an empty message, rejected credentials and missing queues. RabbitMQ reports one empty queue with no consumers at the start and end.

The Kafka harness checks the [upstream archive digest](https://downloads.apache.org/kafka/4.4.0/kafka_2.13-4.4.0.tgz.sha512), creates a single-node cluster and seeds the topic before Rill starts. The Apache CLI verifies every write independently. A separate control group stores offsets so an empty result cannot masquerade as proof of no Rill commits. Publishing may start before assignment. Only the ordered live tail must be delivered to Rill. No JVM ships with the app.

These tests exercise the native libraries on plaintext loopback. Broker TLS and SASL, multi-node recovery and installed desktop interactions still need separate evidence. The [gRPC verifier](../verification/verify_grpc.py) additionally exercises an installed CLI with the [Python server](../verification/README.md#optional-grpc--real-http2-server).

## CI and distribution

Pull requests to `main` and pushes to `main` run two GitHub Actions workflows. The same four checks must succeed on the [exact release commit](RELEASE.md#prepare-the-revision) for a stable release or a development prerelease.

| Workflow | Required checks | What runs |
| --- | --- | --- |
| [Validation](../.github/workflows/validation.yml) | **PR validation** | Documentation checks, Python tests and Ruff. For code changes and all pushes to `main`, Swift syntax parsing, web formatting, JavaScript tests and the Firefox walkthrough. |
| [Security](../.github/workflows/security.yml) | **Dependency vulnerability scan**, **Security scan / python**, **Security scan / swift** | Workflow lint, dependency audit and both [source scans](#security-scans). Security also runs weekly and on manual dispatch. |

The [planner](../scripts/ci-plan.py) skips the browser job and Swift syntax step only on pull requests limited to its allowlist of documentation, repository forms and validation scripts. It includes both sides of renames. Mixed changes, unknown paths and empty lists get the full checks. The **PR validation** result requires the expected jobs to pass.

GitHub no longer schedules native Swift builds or runs a release compatibility matrix. A green pull request does not establish that the app compiles or its fixtures pass. [Jenkins is planned for a future release](../ROADMAP.md#next-infrastructure-priority--local-jenkins-builds). Until then, record native results from the Mac you tested.

### Local native and compatibility checks

Use a clean checkout of the reviewed revision on Apple silicon with full Xcode. Record the commit, macOS and Xcode versions, hardware, commands, skips and results. A pass on one configuration covers only that configuration. For a comparison across toolchains, repeat the checks in separate clean checkouts with the appropriate `DEVELOPER_DIR` and keep the results separate.

1. Run the [native fixture suite](#native-fixture-suite), `swift build --product Rill`, [repository checks](#repository-checks) and [verification kit](#manual-verification) against the newly built CLI. For HTTPie comparisons, supply the reference client described above.
2. Exercise [project review, migrations and script conformance](#review-and-replay-checks). Run the [browser walkthroughs](#browser-workbench) with the CLI to check native interoperability.
3. Build [development artifacts](#installed-cli-tls-acceptance) and verify the ZIP. To check the mounted image, run `python3 scripts/verify-development-image.py --source-commit "$(git rev-parse HEAD)" .build/development/Rill-*-arm64-development.dmg` with just the candidate DMG in `.build/development/`.
4. In a logged-in desktop session, run [both split-pane sizes](#split-pane-regression), `bash scripts/render-ui-previews.sh --selectors` and the [desktop and CLI benchmarks](PERFORMANCE.md#run-the-harness). Keep the package hashes and results with the revision.

For generated clients, run the following with the SDKs for the selected targets installed. The [validator](../scripts/validate-clients.py) compiles or runs synthetic examples against a loopback server. Use a fresh temporary directory and only trusted generated code.

```sh
fixtures="$(mktemp -d)"
RILL_SNIPPET_FIXTURES="$fixtures" bash scripts/test.sh --filter ClientSnippetTests
python3 scripts/validate-clients.py "$fixtures" --targets fetch
```

The example needs Node. To cover all nine targets, pass `--targets requests,httpx,fetch,axios,java,okhttp,go,rust,csharp`. Configure the Python packages, Node modules, JDK, [OkHttp classpath](../scripts/client-validation-pom.xml), Go, Cargo and .NET 10 SDK first. See the validator’s `RILL_CLIENT_*` settings. Record which targets ran.

### Release verification

[Stable signing](RELEASE.md#sign-the-disk-image) runs `stable-release.py build` on the signing Mac. It runs local fixtures, audits and package checks before signing and notarization. Record the broader compatibility checks separately. The build does not automatically repeat every toolchain, browser, benchmark or generated-client test.

Two separate Mac workflows remain available on manual dispatch. [Verify signed Mac app and CLI](#verify-the-standalone-release) checks the downloaded stable draft. [Development release](RELEASE.md#github-development-prereleases) builds and verifies ad hoc prerelease packages. Keep [fresh-machine acceptance](RELEASE.md#before-a-public-release-claim) separate from both.

### Split-pane regression

The relocated installation check sends ⌘K as the first action on Home with no open tabs. It must type the complete query and dismiss Search with Escape without navigating. Expect `RILL_SEARCH_STARTUP_OK home shortcut typing escape`. Do not open the Workspace menu or force it to update before dispatching the shortcut.

After loading 600 synthetic requests, the check selects a request without focusing the URL, opens Search with ⌘K and waits for the transition to settle before typing through AppKit. On the next opening it returns focus to the window just before typing. Both attempts must produce the complete query and leave the request unchanged. The verifier requires `RILL_SEARCH_INPUT_OK shortcut overlay typing escape`.

The debug check below moves an active unfiled request into the first collection and verifies that its highlight survives. It also checks disclosure, keyboard navigation, rename, row alignment, bulk selection and drops. The test may reactivate an inactive window. Rill must select the name itself. The first key after a double-click replaces the selected request name and Escape must restore it. Look for `RILL_COLLECTION_ACTIONS_OK` before the tab results.

Both launch checks reject reentrant table measurement, reentrant hosting layout and publishing during view updates when reported on standard error, even if the app produced every success marker. For a warning seen only in the debugger, run the debug app with `--ui-state collection-actions --ui-button-audit yes` and a temporary `--ui-snapshot` path. Check the debugger console during startup and row changes as well.

After `zsh scripts/package.sh`, run `python3 scripts/verify-tab-resizing.py`. It builds an isolated debug app using synthetic data and preferences, exercises all 42 request/response tab combinations at two divider positions in each orientation and with empty, failed and passed checks, and rejects layout jumps or constrained resize positions. Look for `RILL_RESPONSE_RESET_OK` in each orientation. The check selects Headers, replaces a response, switches requests and returns. It expects Body and pretty formatting again. The interaction check verifies retained selection on pin changes and invalidation after a credential change. It uses a disposable workspace. Release builds ignore debug controls.

Use `python3 scripts/verify-tab-resizing.py --width 1050 --height 700` to exercise a compact window. Divider targets are derived from the actual pane size, since WindowServer can clamp the requested window to its display. All tab-switch stability checks remain enabled. Request/response panes use native hosting views with automatic content sizing disabled; their explicit pane minima remain enforced by AppKit.

In `response-find`, look for `RILL_RESPONSE_FIND_OK`. Check that typing `userId` in the focused field selects the first key and shows **1 of 3**. Test Return, ⌘G, ⇧⌘G, the arrows, **Aa**, missing matches, clearing, closing and reopening. The native system bar must stay hidden and the original response bytes must stay unchanged. In `graphql-zoom`, ⌘F searches only the focused editor and Escape returns to Query.

In both appearances, compare the method in the sidebar, tab, picker, Send button and preview with the selected request section, Wrap checkbox and changed zoom percentage. Expect GET green, POST orange, PUT blue, PATCH violet, DELETE red, HEAD cyan and OPTIONS gold. Custom methods start gray. Pass `--ui-method PATCH` or another method to the `body` preview.

The `method-colors` preview creates a pink PROPFIND, verifies the saved preference, cancels a color change, applies blue, then removes the custom method and checks that only the method changed to GET. It returns to DELETE for the snapshot. Look for `RILL_METHOD_COLORS_OK` and `RILL_DROPDOWN_PLACEMENT_OK`.

In the isolated `response-copy` state, the zoom check clicks **+**, **−**, **−** and the percentage, verifies the native response text size at each step and checks the source bytes before testing Copy. In the workbench, check that zoom carries over to Response History and a new response. Check text wrapping, Find, an image, offline HTML and the 70% and 200% limits. The request editor and divider should stay put.

In `control-clicks`, look for `RILL_PAYLOAD_ZOOM_OK`. The test edits a synthetic request with over 1,000 lines of JSON, selects Unicode text in the middle and checks the text size, selection, reading position, draft bytes and Undo through zoom and reset. The response percentage and base font size must stay unchanged. Check **Body**, **GraphQL**, Find, command import, mock bodies and protocol editors at both limits.

In `graphql-zoom`, look for `RILL_GRAPHQL_ZOOM_OK`. With GraphQL off and both editors visible, click **+** twice above Query, then **−** and the percentage. Both Query and Variables must respond at each step and keep their default text. The GET request must stay unchanged and idle. The preview timeout catches a freeze on the first click.

In `payload-zoom`, look for `RILL_GUTTER_OK`. The check enters three lines of JSON, clicks through the zoom range from 100% to 200% to 70%, resets and finishes at 120%. At each step, the text must stay the same distance from the line numbers. Repeat with `-editorWrap NO` and check that a long line can scroll horizontally behind the gutter.

### Request and illustration motion

Run `python3 scripts/verify-tab-resizing.py --motion-idle` with the display awake and leave the test app in front. The isolated `motion-hidden` state measures an ordered-out editor first. The `motion-idle` state waits eight seconds per screen, then records process CPU for five seconds as a percentage of one core. Keep the `RILL_IDLE` lines, power mode, `RILL_POWER` process counters and the `RILL_ACTIVE` 20-switch sample together. Process energy counters exclude display and other system costs. Discard interrupted runs. This is a quick smoke test. Use Instruments on battery and mains for the [energy checks](CHECKLIST-1.5.0.md#motion-and-battery).

In Low Power Mode, check that timed artwork is still and status, controls and feedback remain visible. Switch power mode during a pending operation. Check inactive and minimized windows for ongoing redraws.

In an isolated debug window, use the `request-flight` state with the snapshot command below. It clicks **Send** on a delayed loopback route, captures the pending response, clicks **Cancel** and checks a new fast request. Look for `RILL_REQUEST_FLIGHT_OK`. Check that the URL has a thin stationary edge before sending. The method picker, Send and Cancel should have no rainbow border. The address edge moves while the plane banks in the response pane and stops when the request ends. Look for a brief highlight on completion. The flight indicates a pending request. Check **Reduce Motion** with the same actions. The status and Cancel button should remain visible.

Move the pointer over the illustrations in Home, Library, a collection, Ask Rill and Help. Look for a slight change in saturation on entry and exit. The illustration should complete a single cycle and settle. Hover should change the color without restarting the clock. Buttons and cards should stay in place. With **Reduce Motion** enabled, the illustrations, URL border and Ask Rill outlines should stay still.

### Ask Rill

In `agent-thinking`, check that the three colored waves flow into each other beside the status. The text and **Stop** button should stay still. With **Reduce Motion** enabled the waves should also stay still. This preview simulates a pending turn locally.

Close a collection review and reopen Ask Rill from the toolbar or ⇧⌘J. Check that Home offers **New chat** and **Resume review** and shows no approval button. Resume the same review without sending anything. After a completed turn, reopen Home and choose **New chat**. The history entry should remain. Look for the marker \`RILL_CHAT_HOME_OK\` in \`collection-actions-ai\`.

Check both appearances. On a collection page, **Test collection with Ask Rill** should be the primary action and **Test with AI** should sit inline on each row. Check for one gray assistant button with an animated edge on the Library and collection pages. The toolbar’s **Ask Rill** button should be gray with no animated edge, including on hover. Open chat and check that the workbench outlines stop. The chat outline should brighten during a turn while the message field keeps a single, stationary focus ring when focused.

Check **Enable Apple Intelligence** in the Ask Rill welcome panel and **Settings → AI agents**. The available action should have a gray fill and a soft moving rainbow edge. With Reduce Motion the edge stays still. Check the gap from the provider card and privacy text. The `agent-providers` state checks that the status and button centers align and the outer margins match for each provider.

Run the debug app on a Mac with an active display. These states use a synthetic workspace, isolated preferences and simulated model replies. The results check sends approved GET requests only to its own temporary loopback server.

```sh
swift build --product Rill
app="$(swift build --show-bin-path)/Rill"
out="$(mktemp -d)"
for state in agent-navigation agent-chat agent-thinking agent-expanded agent-choice agent-select agent-collection agent-named agent-home agent-explain agent-review agent-edit agent-results agent-application agent-app-actions agent-guide agent-history agent-history-expanded agent-history-check settings-agents settings-usage settings-bob settings-openai settings-gemini agent-providers; do
    "$app" --ui-state "$state" --ui-snapshot "$out/$state.png" --ui-window-preview yes || exit 1
done
```

Inspect `settings-usage` for a synthetic Apple token count with the full setup visible. Inspect `settings-openai` and `settings-gemini` for the correct service, empty API key, read-only model name and disabled activation until setup. Verify that hovering over the model reveals its identifier. Look for `RILL_SETTINGS_FIT` in the provider check for all four tabs, including the Apple token meter and the external provider diagnostics button. The synthetic Settings states ignore the user’s keys and preferences. In `agent-chat` check the empty state, **Local tools** and composer. Compare **You** and **Rill** labels and avatars in the live conversation and the read-only `agent-history-expanded` transcript.

In `agent-providers`, look for `RILL_PROVIDER_OK` once per provider (`openai.responses`, `google.gemini`, `ibm.bob`), then `RILL_PROVIDERS_OK`. The [fixture](../Sources/Rill/App/ChatProviderPreview.swift) exercises activation, send, **Keep local**, **Share once**, **Share for this chat** and **Stop sharing** through the app controls. It checks that cancelled and reused grants produce no extra calls, follow-ups prompt again after one-time sharing or revocation, the opted-in turn includes earlier text, the private destination is absent and diagnostics record each reply. OpenAI and Gemini use intercepted HTTPS requests. Bob uses a temporary executable and home directory. For each provider, verify one reviewed loopback GET, a follow-up that returns its receipt without a second send, and no contact with a live service. Look for `RILL_PROVIDER_INTERRUPTION_OK` on the two intercepted HTTPS adapters. Changing settings while the adapter is waiting must restore the draft and revoke the grant.

Inspect `agent-select` for the Home picker with a collection and two requests. In `agent-collection`, look for `RILL_WORKSPACE_CHAT_OK` with `live=false`. The fixture selects a request, looks up closed requests by name, checks that a preview has no results, reviews a saved collection with two servers and rejects a stale approval. These checks supply the model’s proposed action. Use the live check below to assess how the model interprets the messages.

Check for `RILL_HOME_REQUEST_OK` with no open tabs. The check covers an empty URL, a missing server, a server reply and a new named command while a URL prompt is pending. No approval is granted.

Check for `RILL_NAMED_REQUEST_OK` after choosing between two similarly named requests without open tabs, rejecting a changed target, switching requests in one conversation and reviewing a named load test. Check for `RILL_AGENT_NAVIGATION_OK` after Return, expansion, collapse, opening AI settings over a pending review, checking the Bob path controls, reopening General with ⌘, and returning to the same chat. `RILL_AGENT_EDIT_OK` confirms that the model proposal left the draft unchanged until review and that an intervening edit invalidated approval. Look for `RILL_AGENT_OK` for single-use approval and controlled traffic, and `RILL_RESULT_FOLLOWUP_OK` for retrieving a named run receipt without sending another request. The fixture-backed Swift tests exercise Bob Shell with a temporary executable and synthetic credentials.

Look for `RILL_CHAT_HISTORY_OK` after cancelling a question, opening a saved conversation, deleting it, returning to an unsent draft, pausing recording and clearing the archive. The preview uses memory only. `ChatHistoryArchiveTests` exercises encrypted files in temporary directories with a test credential store.

In `agent-results`, check `RILL_INTERRUPTED_RUN_OK`. The test invalidates the context during a delayed loopback response. The original chat must report an uncertain outcome without retrying. A result on a different server must never be attributed to the selected request.

For `agent-application`, look for `RILL_AGENT_CONTEXT_OK live=false` and `RILL_NATIVE_RECEIPT_OK`. The latter requires an exact native receipt and rejects the wrong request, an earlier workspace revision, a new chat and a different server. It checks scope, named edits with closed tabs, stale references, TLS profiles, preferences, local inventory and collection creation. For `agent-app-actions`, look for `RILL_AGENT_APP_ACTIONS_OK` after environment and request changes, attachment conflicts, settings, cancellation, and stale or repeated approvals. Both use synthetic provider replies, disposable workspace data and isolated preferences.

In `agent-app-actions`, also require `RILL_BOUND_STEPS_OK`. A three-step proposal duplicates a GET request, changes only the copy’s timeout from 9 to 12 seconds and prepares a single run of that copy. The check reviews each change separately, confirms the source still has a 9-second timeout, cancels the traffic review and rejects stale or mismatched references. No request should run.

The `agent-discussion` DEBUG state exercises the reported five-turn regression on the live Apple adapter from Home with saving paused. Check `RILL_DISCUSSION_OK`, two visible inventory replies, a native deletion handoff and unchanged workspace. The `agent-providers` walkthrough also checks two local tool results within one external sharing decision, follow-up references, withdrawal and one approved loopback request per adapter.

Use the [separate English evaluation](../Tests/ConversationEvaluation/README.md) to measure unprompted tool choice through the live controller. Freeze the build and cases before testing, and preserve the first result with its denominators. The runner feeds only synthetic input and never presses approval. It cannot grade the helpfulness of free-form answers.

For a separate live external test, use the regular app without `--ui-state`. Follow [Test a live provider on your Mac](ASK-RILL.md#test-a-live-provider-on-your-mac) with authorized credentials and disposable data. For each provider and model, record consent behavior, answer quality and [diagnostics](ASK-RILL.md#read-last-turn-diagnostics) before changing settings. Keep failed, unavailable and untested configurations distinct. Live calls may incur charges. A passing fixture cannot establish live access or production qualification.

For optional live integration checks, use the same debug executable on a Mac with Apple Intelligence enabled. These specific synthetic DEBUG states enable device inference for evaluation only. A passing preview leaves production qualification unchanged. The on-device model interprets synthetic messages. The checks can apply changes inside the disposable workspace. Only the receipt checks approve traffic, and all traffic goes to isolated loopback servers.

```sh
"$app" --ui-state agent-device --ui-snapshot "$out/agent-device.png" --ui-window-preview yes
"$app" --ui-state agent-typing --ui-snapshot "$out/agent-typing.png" --ui-window-preview yes
"$app" --ui-state agent-language --ui-snapshot "$out/agent-language.png" --ui-window-preview yes
"$app" --ui-state agent-context --ui-snapshot "$out/agent-context.png" --ui-window-preview yes
"$app" --ui-state agent-receipt --ui-snapshot "$out/agent-receipt.png" --ui-window-preview yes
"$app" --ui-state agent-all-receipt --ui-snapshot "$out/agent-all-receipt.png" --ui-window-preview yes
```

For `agent-context`, look for `RILL_AGENT_CONTEXT_OK live=true`. Check that “lets run the collection” reviews the three Store API requests. From Home, a named collection must resolve with no tabs open, an ambiguous collection must offer only collections and the combined review must include four requests. The check also covers changing a closed request, selecting a TLS profile, opening the review for Local Mocks and creating a collection by name.

For `agent-language`, look for `RILL_WORKSPACE_CHAT_OK` with `live=true`. Check that “Send” offers a choice, both “Hit Ahaa request” and “can we execute Ahaa API” resolve the right request and “What happened with Ahaa?” reports no completed run. Inspect the step destinations for “Execute Boobo” and “Execute Boobo collection”.

For `agent-receipt`, look for `RILL_DEVICE_RECEIPT_OK`. Select the named request in the local picker. After one approved request, both a named question and a pronoun follow-up must retrieve the same HTTP 200 receipt without further traffic.

For `agent-all-receipt`, look for `RILL_ALL_RECEIPT_OK`. From Home, the model must prepare all four GETs across two collections. The server must receive no calls before approval and exactly four afterward. An unfiled request stays out of the plan.

Look for `RILL_DEVICE_CHAT_OK` and `RILL_CHAT_TYPING_OK`. The typing check preserves a draft with an unavailable provider, exercises explicit offline Help, verifies that switching to Apple does not submit the draft, starts a new chat and sends three on-device turns via Return and the arrow button. On macOS 27 with its SDK it also checks streamed and final token counts. Add `--ui-chat usage` to capture the usage panel in Settings. The exact words and example JSON may vary by model version. Provider availability, on-topic reasoning and the quality of generated payloads still need review.

In a signed debug bundle, capture the `fullscreen` state with `--ui-window-preview yes` in both themes, with and without `--ui-chat expanded`. The check compares pixels above the sidebar and detail columns and prints `RILL_FULLSCREEN_CHROME_OK`. Run one at a time so the display can finish changing spaces.

### Desktop editing and confirmations

On a Mac with an active display, run the debug app with a disposable workspace.
Run one window at a time so keyboard focus stays with the sheet under test.

```sh
swift build --product Rill
app="$(swift build --show-bin-path)/Rill"
out="$(mktemp -d)"
for state in request-autosave preview-save save-notice save-retry close-drafts delete-request delete-selection delete-collection delete-saved delete-long dialog-actions import-destination import-review environment-first tls-first mock-first; do
    "$app" --ui-state "$state" --ui-snapshot "$out/$state.png" --ui-button-audit yes || exit 1
done
```

The deletion checks verify that long titles wrap at the standard width and that the buttons sit 20 points below the message. The `dialog-actions` state tests Cancel and confirmation with a long message, choosing a backup option and reviewing a synthetic ZIP selection. These actions run in an isolated test window without changing files.

The import states check the destination selector and both review columns with 36 synthetic Postman requests. They exercise Cancel and Apply without writing the import. For visual inspection, use a signed debug bundle with `--ui-window-preview yes`. Capture `request-rename` to inspect the inline sidebar editor. The `collection-actions` state checks that typing replaces the name immediately after a context menu action, double-click or Return. It also checks Escape, rejecting a blank name and saving to the original row when you click another request. Look for `RILL_REQUEST_RENAME_OK`.

The `library-actions` state checks that the sidebar selection moves from the opened collection to its request. In both appearances, select a collection and hover over a request, then reverse the roles. Check that the selected row stays distinct when the pointer crosses it. Hover should leave the active tab, selected items and inline rename field alone.

Capture `bulk-requests` to inspect selected rows and check for `RILL_BULK_SELECTION_OK` with the active tab and open tabs unchanged. In `collection-actions`, look for `RILL_BULK_ACTIONS_OK`. It exercises Command-click across collections, the selection’s context menu, copying to a new collection and handling single and multiple drop providers. It checks that stale drags and incomplete transfers are rejected. For a manual check, drag from the second selected row onto **Unfiled**, then onto a collection. Verify both requests move together. Check that **Delete requests…** shows the correct count and Cancel keeps both rows.

The autosave check uses temporary files and a simulated credential store. It verifies
rapid edits, a reversal during an active write, immediate close, Close All, reopen,
a failed credential write and retry from a different tab, redaction, quit, relaunch
and a competing workspace revision. Look for `RILL_AUTOSAVE_OK`. The window checks
also verify that closing edited tabs opens no sheet, a failed save offers a retry,
and deletion still needs confirmation. They cover nested workspace tools too. The
button audit measures visible control heights and adjacent alignment. Add
`--ui-appearance light` for light mode. Debug samples reset on quit.
