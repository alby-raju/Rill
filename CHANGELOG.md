# Changelog

## 1.5.0 · Build 23

- Open a request directly from a collection. Double-click its name in the sidebar to rename it.
- Keep the editor divider in place across tabs and avoid rebuilding unrelated sidebar rows while typing.
- Use ⌘K immediately on Home, even before opening a collection. Recover the first keystroke if the window takes focus during presentation. Keep sidebar rename ready for typing after menus and double-clicks.
- Keep selection and dropdown transitions brief. Stop idle illustration clocks and schedule recovery checkpoints only when needed.
- Review recoverable OpenAPI parameter warnings before import. Keep unsupported fields disabled and preserve linked requests during a partial refresh.

## 1.4.1 · Build 21

- Keep the sidebar at full height during multi-selection. Right-click highlighted requests or collections for group actions. Press Escape to clear the selection.
- Fix the dark corners around Search Rill and use one rounded glass surface on supported Macs. Reduce the size of the first two Home cards.
- Keep project actions inside Local Mocks and fit the API spec source options and update controls in their windows. Show progress while checking for and downloading updates.
- Discard stale replies after credentials change across windows. Preserve recoverable drafts during saves and workspace switches. Clear cached MCP sign-ins when a spec changes or disappears and you sign out.
- Improve cancellation for background processes, Kafka and WebSocket sessions. Allow a failed local mock listener to restart. Clear stale update results before retrying.
- Pause browser sync when access is denied, retry temporary failures and support longer lists of shared spaces.

## 1.4.0 · Build 20

- Open a Swagger 2.0 or OpenAPI 3.x file, paste text or look up a spec by URL from **Test an API spec**. Check examples offline, then set up all requests together or choose one operation.
- Review generated inputs and sign-in requirements by request. Choose which new requests can share credentials on the reviewed HTTPS server. Review the destination before sending.
- Find tools, requests and saved specs with **Search Rill** (⌘K). Open Cookie Manager and Collection Runner from the sidebar. Response History stays available in Workspace tools and search.
- Select multiple collections with Command-click or Shift-click. Right-click the selection to review deletion. Imports from separate sources now distinguish collections with the same name.
- In Local Mocks, switch directly between Automatic and Custom. Enter a custom port below the selector and choose Apply. Restart a running mock to use the new port.
- Set up compatible assistants from Home or the CLI. Review API examples and prepare requests from a spec using the local MCP connection.

## 1.3.1 · Build 19 · 1 January 2027

- Mark unexpected HTTP errors as failures in native runs. Keep explicit negative status tests and run report exports available. Encoding and writing now run off the UI thread.
- Reuse Secure cookies issued over HTTP on the issuing localhost port. Keep HTTPS-issued Secure sessions off HTTP.
- Apply collection authentication changes consistently, including None. Confirm an insecure profile when assigning it and remember the decision locally for that request and HTTPS origin.
- Restore syntax highlighting for large JSON responses served as plain text. Keep request and collection tabs aligned and show full action labels in the workbench and Cookie Manager.
- Use **Settings** beside a collection in the Library to manage it. Review short environment changes in a compact dialog. Authentication and Secrets expands from the empty Profiles tab to the full editor when you create a profile.
- Show missing broker fields and import repairs. Add a read-only MCP setup preview, scoped discovery, same-file reload and paged findings. See [the agent guide](docs/CLI-AGENTS.md#preview-local-setup).
- Bind environment files, iteration data and an optional private CA to a Postman review. Select one upload at the terminal. Review a single Insomnia or HTTPie request without saving an imported workspace.
- Review up to eight ordered edits to one mock, compare active and saved routes, and identify earlier reviews after an unsupported input change.
- Find the first changed request visit and inspect readers after a skipped capture. Share a [redacted run recipe](docs/RUN-INVESTIGATION.md#share-a-reproduction-recipe) for local or CI reproduction.

## 1.3.0 · Build 18 · 31 December 2026

### Run API checks from a coding agent

- Connect [IBM Bob Shell](docs/guide/mcp.md#set-up-mcp-in-ibm-bob-shell) or [ChatGPT desktop in a local Codex project](docs/guide/mcp.md#set-up-mcp-in-chatgpt-desktop) to one project with `rill mcp --project FILE`. The Mac app can stay closed. Hosted chats need a separate connection.
- Ask for an offline preview, then review the environment, destinations, methods and attempt limits before sending. Each review expires after five minutes and works once. Saving a temporary request needs separate approval.
- In a native workspace, [run a collection with a cookie or JWT login](docs/CLI-AGENTS.md#mcp-use-cases), change an editable input for one run, preview a load test or run checks against a local mock. Postman v2 collections support saved requests and folders.
- Choose a trusted client. Project names and destinations can be shared with it. Sending requires a client confirmation form or the optional Mac dialog. If you interrupt a run, check what reached the service before repeating it.

### Workbench and offline help

- See which environment is active while editing another. Review the impact before switching. Choose whether an environment follows the default, stays linked to a specific parent or stands alone.
- Open **Run and compare** to follow a collection, environment matrix or load test. Select a result to inspect redacted evidence without sending another request.
- Press **Tab** to accept an inline suggestion or **Escape** to keep what you typed. Option-click a supported label for a definition and example. The **?** button opens a short guide for the current task, including links to the offline handbook.
- The [sample request](docs/guide/start-here.md#send-your-first-request) opens each reply on **Body** with formatted JSON and the check summary. Zoom controls now sit clear of the tabs, and the empty **Checks** prompt no longer overlaps run evidence.
- Fixed a sidebar layout warning when grouping requests or opening large libraries. Closing a window after choosing **Decide Later** now preserves the recovery copy across windows.

## 1.2.0 · Build 17 · 29 December 2026

### Ask Rill

- **AI chat is an optional English preview in this stable release.** It is off by default each time you launch Rill. Press **⇧⌘J** and open [AI settings](docs/ASK-RILL.md#enable-the-chat-preview) to enable Apple Intelligence on a compatible Mac, OpenAI, Google Gemini or IBM Bob. The power button turns off the preview across windows.
- **Change from 1.1.0** · Creating a workspace or collection by typing in chat now requires a model. To do it offline, use **New workspace…** in the workspace menu or **File → New Collection**. Choose **Local tools** for request reviews, recent results and Offline Help.
- Find **History** and **AI settings** below the message box. Reopen Ask Rill to resume a conversation or pending review, or start fresh. Pausing saved history keeps the current conversation open.
- For an external provider, choose **Keep local**, **Share once** or **Share for this chat**. Choose **Stop sharing** to restore prompts. Starting a new chat, changing attachments or changing provider settings resets permission. [Sharing up to four recent turns](docs/ASK-RILL.md#privacy-and-limits) is a separate choice.
- Ask Rill to create a local mock, then ask “Can we set it to port 4000?” Check the project and port in the review. Use **Start** or **Restart** in Local Mocks to use the saved port.
- Review a proposed request’s method, collection and inherited authentication before creating the draft. Ask about a recent Workbench response or review a multi-step suggestion one step at a time. Sharing a message or typing “yes” never approves a change or API run.
- Open [Last turn diagnostics](docs/ASK-RILL.md#read-last-turn-diagnostics) to inspect timing and local lookups. Gemini now distinguishes key, quota and service errors and keeps the draft for you to retry.

Models can still misunderstand corrections or lose track of a follow-up. See the [current plan for conversation continuity](ROADMAP.md#4-make-ask-rill-reliable-across-follow-ups). [Send feedback](README.md#feedback-and-support) with a short example using made-up data.

### Workbench and Terminal

- Inspect [Run evidence](docs/WORKBENCH-TOOLS.md#read-the-run-evidence) to see which checks ran, whether a capture succeeded and where a later step got its input. [Verify a check](docs/WORKBENCH-TOOLS.md#verify-a-check-before-applying-it) against passing and failing examples offline before applying it.
- Check **Local impact** when editing an environment or moving requests. Compare two native workspace files offline with `rill preflight before.json --compare-workspace after.json`. Add [`--evidence`](docs/RUN-INVESTIGATION.md#inspect-run-evidence) to supported runs for redacted diagnostics on stderr.
- Follow each HTTP method’s color from the picker to **Send**, and choose your own colors for custom methods. Use **⌥⌘F** to search a response.
- Zoom payloads and responses independently from 70% to 200%. Fixed a GraphQL editor freeze and a line-number overlap when zooming.
- Choose **Draft from Description…** or type `?` followed by a space in the URL field. Ordinary spaces no longer trigger generation.

## 1.2.0-dev.1 · Build 16 · 29 December 2026

This development build is for local evaluation. The public download remains 1.1.0.

- [Enable the Ask Rill preview](docs/ASK-RILL.md#enable-the-chat-preview) for English conversation across windows until you quit. Choose Apple Intelligence on your Mac, Google Gemini, OpenAI or IBM Bob. Check the active provider in the footer and turn off the preview with the power icon.
- [Connect OpenAI or Google Gemini](docs/ASK-RILL.md#connect-google-gemini-or-openai) with an API key. Rill selects the model automatically and shows its name in **AI agents**. Open **Last turn diagnostics** for details without scrolling past setup.
- The URL field has a thin animated border that moves faster during a request. In Library and collections, the main Ask Rill button has a gray background with a fine colored edge. The Enable button in Ask Rill and AI agents has a soft rainbow outline. A small, softly glowing waveform moves while Ask Rill thinks or generates a request. Illustrations keep moving at their own pace and brighten slightly on hover. Use macOS **Reduce Motion** for a quieter view.
- Each built-in HTTP method has a distinct color across the picker, Send button, request controls and preview. Choose **Custom method…** to pick a color for a custom method. Use **Edit custom method…** to recolor it or switch the request back to GET.
- Use ⌥⌘F in a response to find text as you type, see the match count and jump between results. Search fields across Rill share the same look and clear button.
- Adjust payload and response zoom independently from 70% to 200%. Use **−** and **+** above a request body, GraphQL editor or response. Click the percentage to reset to 100%. Line numbers stay clear of the text as you zoom. Fixed a freeze when zooming with Query and Variables open together.
- Review what each external turn can share. Choose **Keep local** or **Share once**. Sharing up to four recent turns is optional and independent of saved chat history. Inspect the latest [turn diagnostics](docs/ASK-RILL.md#read-last-turn-diagnostics) in **AI settings**.
- Follow **You** and **Rill** in live and saved conversations. Check the request or collection above the message field. With inference off, use **Local tools** to review a request, choose an attached operation, revisit recent results or search Offline Help.
- Ask about saved collections and requests. Check local inventory replies in the current conversation and inspect the local read count in diagnostics. Collection deletion opens a separate Workbench confirmation.
- Ask about a recorded Workbench response in the same conversation. The host checks the request, destination and workspace revision before showing available evidence.
- Review multi-step suggestions one step at a time. Sharing a message grants no approval to change the workspace or send API requests.
- Keep separate working conversations in different windows. A review is specific to its workspace, selection, draft and provider. A changed permission or stale proposal requires another review.
- Inspect request and check observations in [run investigation](docs/RUN-INVESTIGATION.md). Opt in with `--evidence` for supported CLI reports. Treat a stopped write as uncertain until you check the service.
- Compare workspaces without resolving credentials, inspect the impact of environment and collection changes and verify a candidate check against positive and negative examples before applying it.
- Start request drafting explicitly with **Draft from Description** or `? ` in the URL field. Ordinary text containing spaces no longer starts a model.
- Check the [measured language limitations](docs/QUALIFICATION-1.2.0.md#results-on-the-revised-controller). Suggestions can still target the wrong action or leave a review open after a cancellation. Use the visible **Cancel** control to discard it.

## 1.1.0 · Build 15

- Search the illustrated [Rill handbook](docs/README.md) in **Help → Rill Offline Help**. Follow numbered steps, open related topics and choose a contact form. The import guide now explains which Postman scripts and tests are omitted.
- Ask “How do I create a workspace?” for steps and a source link. Ask “Create a workspace called Sandbox” to review the action instead. Simple workspace and collection creation works offline, even without an AI provider.
- Keep the divider in place when switching editor tabs in a compact window. Large request lists load rows as needed.
- Rename a request in the sidebar, select several requests and move or copy them together. Pick a destination or create a collection during the move.
- Check Swift and Python security on every pull request and require both scans for release. Use Opengrep with local rules, SwiftSyntax and Ruff. The license for Rill stays independent of these CI tools.
- Ask Rill to work across the workspace from any tab. Review all saved collections together, change a closed request, assign a saved TLS profile, create or switch environments, adjust preferences and open workspace tools.
- Open a new Mac workspace on Home and send a local sample request in one click. Change the expected status in **Checks** and compare it with the reply.
- Keep the illustrated Home screen after saving your first request. Open the Library or use the smaller **Ask Rill** shortcut beside the request actions.
- Use **Ask Rill** in the Library to start a conversation or prepare a load test while keeping your saved requests in view.
- Review every request in an open collection with **Test collection with Ask Rill**. Check each destination before approving the run. Home, Library, collection tabs and chat each have their own illustration.
- Open **About Rill** for the version, build and searchable offline license and third-party notices.
- Share unchanged Rill packages under the Rill name with the original branding, license and notices. The [Rill Source-Available License 1.1](LICENSE) requires prior written permission to present covered material as another product, even if only the listing changes. Private changes are allowed. Earlier MIT material, including Rill 1.0.0, keeps its MIT terms.

## 1.0.0

These notes describe Rill 1.0.0 for macOS 15 and later. Check [GitHub Releases](https://github.com/alby-raju/Rill/releases) for published downloads and their checksums.

### Terminal and team workflows

- [Get started on Mac](docs/CLI.md) using the app's bundled CLI or the standalone ZIP for Apple silicon. Try one request, a JSON collection or a saved workspace against a local practice server.
- Watch [collection progress](docs/CLI.md#terminal-run-experience) and retry results live in the terminal. Review failures, check counts and response times in the final summary. Try the local demo included with the standalone CLI.
- [Run one Postman request](docs/CLI-SELECTION.md), bind process secrets, preview destination origins and retarget file or saved runs. Unchecked saved responses now require HTTP 2xx. Unsupported saved-run options fail before traffic.
- Install a personal CLI link, [acquire and renew OAuth client credentials](docs/CLI-OAUTH.md) in memory and investigate [TLS failures](docs/CLI-TLS-DIAGNOSTICS.md) with redacted guidance.
- Correct HTTPie request targeting, session and proxy behavior, output selection, formatting, option validation and process exit codes.

### Workbench and web

- Start from a full-height home screen with shortcuts to the Library, history and environments. Distinguish URL components while editing and identify the request and response by the same shades in both layouts.
- Open each new or revisited response on **Body**. Keep history comparisons, runner reports and protocol sessions tied to their original context. Review suggested assertions and captures in **Workflow**.
- Search, pause or delete encrypted [local chat history](docs/ASK-RILL.md#find-a-previous-answer). Saving starts enabled per workspace. Completed conversations stay out of workspace exports and sync.
- Require HTTP 2xx for unchecked load samples, protect request credentials when saving fails, retain masked-variable warnings in native file plans, and scope TLS exceptions to the intended HTTPS origin. Limit incoming web sync data during download and hide sensitive URL paths in new response snapshots.
- Save Mac request edits automatically in the local workspace. Closing tabs and quitting finish pending saves without prompting. A failed save keeps the edits available for recovery and retry.
- Open [Ask Rill](docs/ASK-RILL.md) over Workbench with **⇧⌘J** or **Test with AI**. Expand the chat for more room and collapse it back to a floating panel. Ask about an API, review a proposed change or discuss test results. Apple Intelligence is the default on-device provider. Open AI settings to see the current or most recent Apple model call on supported versions. IBM Bob stays inactive until you choose **Use IBM Bob** with a configured key and executable.
- Review and approve tests of a URL, the current request or a JSON collection. Load tests support GET and HEAD with up to 500 requests in total and 10 running at once.
- Keep the request name unselected when switching layouts. Use neutral surfaces and mint highlights for selections and primary actions. Return Home with the wave logo or open tools from the grid, even when Collections is hidden.
- Fit Checks and the live request summary to their panes. Open a larger editor for multiline checks or expand the preview to inspect long requests.
- Show confirmation when copying from the workbench. Copy one response header value or choose **Copy all** for every header in order.
- Add [Rill Web](docs/WEB.md) with an offline workspace, browser requests, an optional allowlisted sender and shared Mac conversion tools. Encrypt account snapshots and notify listening clients after writes.
- Preserve alternate forms, GraphQL connection state, shared masks, collection and space tabs, draft imports and path parameters. Review interactive pages separately from offline response snapshots.
- Update a request from a description using a custom local endpoint or Apple Intelligence on Mac. Signal required sync upgrades.
- Choose a blank request or template and a destination from **New request**. Rename and edit collections from the sidebar, or drag to reorder them.
- Open dropdowns below their controls and show each HTTP method in its own color. Refine Liquid Glass controls, spacing and scrolling across the workbench and tools.
- Select a unique environment search result with Return. Preserve the compact editor height while scrolling many open tabs.

### Compatibility, reports and distribution

- Prepare [Developer ID signed and notarized releases](docs/RELEASE.md) with an Apple silicon disk image and a standalone CLI ZIP. The release process checks provenance and upload digests before publication.
- Preserve supported repeated list headers in generated clients, fix generated HTTPie option order and resolve absolute temporary paths when compiling protobuf sources.
- Add optional independent tests for the installed gRPC CLI and native MQTT, AMQP and Kafka clients.
- [Reproduce file, saved, desktop and contract runs](docs/RUN-INVESTIGATION.md) from offline HTML. Commands preserve selection and safe settings while keeping paths, overrides and credentials local.
- Inspect and compare HTTPie, HAR, Insomnia and Postman variable files. Import literal component URLs from the Postman SDK and preserve text multipart bodies and collection grouping in HTTPie exchange.
- Correct unsupported-call coordinates and preserve complete calls before a lexer failure. Check 74 statement positions and compare 16 recorded Newman workflows.
- Resolve the bundled Protobuf compiler through installation symlinks, render visible request tabs lazily and write CLI Allure files one at a time.
- Verify installed recovery, mock replay, CLI shells, Apache mTLS sessions, mounted development images and repeatable desktop and runner performance on the macOS CI matrix.

## 0.4.6 development preview — 2026-11-16

Tag `v0.4.6-dev.1`

- Compose ad-hoc requests with inferred methods, localhost shortcuts, file-backed headers, stdin and nested JSON. Inspect prepared requests offline.
- Select response headers, format JSON or XML, color terminal output and stream response bytes to stdout.
- Add explicit CONNECT and SOCKS5 proxies, scoped HTTPS proxy trust, same-origin redirect limits and hop traces, and strong-ETag download resume.
- Persist selected headers and authorization in encrypted, exact-origin HTTPS sessions. Verify streaming, resume and session workflows against HTTPie 3.2.4.

- Development source: reproducible run configs, SplitMix64-v1 template seeds, monotonic execution deadlines, versioned JSON/NDJSON and source-aware offline reports. Explicit raw snapshots feed redacted baseline comparisons for status/check/retry, normalized JSON/header/type-shape and latency drift; omitted data remains unknown.

- Development source: first-class saved mock workbench, route forms and persistent unapplied JSON, shared versioned CLI projects, query/header/body matching, deterministic scenarios/reset, delay/disconnect faults and bounded transient call journals. Listeners survive editor closure and stop explicitly or at quit. Sanitized response templates replace all scalar values; original payload/header/URL values are not copied.

- Add explicit bounded Postman script translation into native operations: scoped string variables, inherited pre/post ordering, grouped status assertions, string extraction and conditional skip/branch/stop. Reject unsupported selected source before traffic; preserve default blocking and report redaction. Validate seven synthetic workflows against pinned stock Newman, with the reference kept outside app/build/package dependencies.

- Add opt-in offline Postman `preflight --script-inventory` with original inherited source locations, affected request counts, safe lexical migration hints and explicit inspection limits. Preserve script blocking, redacted diagnostics and unchanged default preflight output.

- Add read-only `doctor`, primary-command help and parser-derived Bash/zsh/fish completions. Package a standalone macOS CLI ZIP with required resources, relocation checks and provenance; keep architecture-specific checksums separate from the published verification kit.

- Add self-contained offline HTML run reports in desktop and CLI exports, with local request/state filtering, checks and timing bars. Preserve report redaction and constrain the fixed filter script with a content security policy.

- Add explicit `--cookies` for Postman/native file runs and optional shared-runner cookie sessions. Preserve native cookie matching, expiry and redirects; isolate each CLI invocation from Workbench and other runs.

- Add explicit `--export-environment FILE` to Postman/native file runs, with committed workflow state, deterministic Postman environment JSON, protected inputs and unexpanded secret references. Failed/stopped runs export their committed state; cancelled runs do not. Ordinary reports remain redacted.

## 0.4.5 development preview — 2026-11-05

Tag `v0.4.5-dev.1`

- Add a searchable Workspace tools browser and organize the macOS Workspace, Request, and File menus by task. Standardize control sizing and use a continuous title-bar surface.
- Select multiple sidebar requests and duplicate, copy, move, or delete them together. Moves retain identities, pinned tabs, and unsaved edits. Delete confirms the selection and affected drafts.
- Capture and replay matching HTTP cookies for Workbench sends. Cookie Manager filters, reveals, and removes cookies from the private in-memory jar, which clears on quit.
- Split Authentication and Secrets into tabs, align TLS controls, and consolidate Collection actions. Fix the environment deletion crash by binding editable records by ID.

- Add explicit Postman `--globals` inputs to file runs and offline preflight, below collection/environment/data/CLI overrides. Reuse transient secret handling, validate all selected rows before traffic and protect globals from output overwrite. Align importer/preflight disabling flags and correct stale preflight execution guidance.

- Add bounded CA/PEM/PKCS#12 TLS inputs and password files to Postman/native file runs without Keychain imports or lookups. Scope one identity to an exact HTTPS origin, preserve native trust unless explicitly overridden, protect TLS inputs from overwrite, and classify rejected TLS handshakes as transport failures.
- Explicitly compare certificate and private-key public material before accepting a file identity; reject mismatched pairs consistently across supported macOS versions.

- Add bounded JSON/CSV iteration data to Postman/native file runs with explicit precedence, row isolation, preserved numeric spelling, data-aware step limits and input overwrite protection. Validate every Postman row before traffic; preserve native chaining, retries, cancellation and partial-run reporting.

- Add explicit native v1 file runs with collection/environment selection, process-only named secrets, shared assertions/extraction/finite hooks, selected TLS safety checks and protected reports. Preserve configured native check semantics; unchecked responses require HTTP 2xx. Uploads, foreign scripts and saved Keychain identity lookups block; explicit scoped TLS files can fulfill client-identity requirements.

- Add exact nested Postman `--folder` selection to file runs and offline preflight. Preserve source order, inherited auth/script/transport checks and original diagnostic indices; reject missing/ambiguous paths before traffic and label selected scope.

- Unify workbench navigation, toolbars, tabs, selectors and secondary controls with shared glass/material styling, rounded contours and motion-aware hover/selection transitions. Keep data editors on solid surfaces and provide opaque accessibility fallbacks.

- Remove whole-panel selector focus rings, focus the selected option/search control, and add native glass/material surfaces with readable backing and soft open/close transitions. Respect reduced motion, reduced transparency and increased contrast.

- Add conservative `run COLLECTION.json` execution through the shared runner: Postman v2 environment/override inputs, transient secret values, offline blockers, whole-input preparation, explicit HTTP 2xx checks, reports/retries/cancellation and protected raw response export. Foreign scripts and unsupported inputs block before traffic; this is not Newman compatibility.
- Report known execution failures without classifying the CLI's runtime failure sentinel as an unknown error.

- Bound runtime variable-template scanning without overlapping whitespace quantifiers or eagerly collecting all matches. Preserve whitespace semantics, stop on cancellation, and enforce the substitution budget during scanning.
- Set the ad-hoc CLI no-body mode explicitly rather than assigning an optional nil.
- Keep layout/environment selectors inside the workbench window, size them to content, and support close/Escape/click-away dismissal. Add compact-window containment and native Escape regressions.

- Add ad-hoc `request METHOD URL` with headers/text body inputs, temporary variable overrides, explicit saved environment/auth/TLS selection, redacted summaries and opt-in raw response files.
- Identify recognizable Insomnia/native workspace preflight inputs with actionable redacted format guidance.
- Isolate request/response pane hosting constraints from tab content so delayed native sizing updates cannot reset the divider to its minimum.

- Show one collection disclosure control, preserving saved collapse state and search expansion.
- Recognize supported native dynamic templates in offline preflight without generating values; reject unsupported names and malformed arguments.
- Remove force casts from collection adapters and runner failures, report the current version in the default User-Agent, and clarify invalid OpenAPI input diagnostics.

- Keep request/response tab content inside bounded viewports so switching tabs does not impose new split-view constraints. Reduce the stacked response minimum and add a 420-case native resize regression.
- Replace the large validation banner and empty Checks presentation with compact status and guidance; keep failures visible with a review action.
- Omit grouping-only parent containers when importing flattened collections, while preserving intentional empty leaves and mixed parents.

## 0.4.4

- Import explicitly empty GET/HEAD raw bodies as no body, with a warning, in Postman and HTTPie Desktop collections. Nonempty/structured payloads remain rejected with a collection-specific explanation.
- Restore collapsible collection headers with saved expansion state and temporary search expansion.
- Keep CLI preflight template scanning bounded on unterminated whitespace-heavy input.

- Add offline CLI `preflight` for Postman collection/environment inputs, temporary variable overrides, redacted script/variable/import blockers and optional bounded unencrypted PEM certificate/key pairing/expiry checks. This does not execute requests or provide Newman script compatibility.


## 0.4.3 — Installed app launch

- Resolve icon and offline-help resources relative to the installed app without SwiftPM build-machine fallback paths or fatal resource lookup.
- Verify the relocated optimized app actually opens a window and reads its packaged resources, with build-tree bundles temporarily unavailable and a missing-help negative case. Use an isolated temporary workspace for these checks.

## 0.4.2 — Portable Git hardening

- Reject nonportable filter names before Git configuration overrides are constructed.
- Disable effective Git clean, smudge and process filters for portable workspace operations, including drivers defined through included configuration. Preserve exported bytes without launching configured helpers.
- Keep hooks, signing, fsmonitor, external diff/text conversion and automatic maintenance disabled for those operations.

## 0.4.1 — Import and collection experience

- Preserve unselected Postman binary/multipart upload placeholders and multiple selected files, with explicit local reselection warnings.
- Add Copy/Move collection selection and cross-collection drag placement while retaining identities and unsaved edits when moving.
- Replace nested environment/layout choices with direct controls and give the environment editor a full-height, actionable empty state.

## 0.4.0 — MVP development

- Organize app/core/test source by feature area and apply consistent first-party code formatting.
- Replace initial-development logs and duplicated archive inventory with current architecture, feature/limit, testing, dependency and release guides. Preserve all 122 capability records and historical evidence.
- Add app screenshots, an onboarding-focused contributor guide, MIT license, security/support guidance and issue/PR templates.
- Include Rill's license in app and verification-kit packaging. Developer ID signing and notarization were outside this preview’s scope.

## 0.3.3 — Tab interaction reliability

Fix active tab context-menu rebuilding that stalled bulk close; use a stable native menu and defer commands until menu tracking ends. The owner confirmed the installed build is responsive. [PR #29](https://github.com/alby-raju/Rill/pull/29).

## 0.3.2 — Manual verification and response UX

Add the standalone local verification kit, visible failed/passed/unconfigured response checks, top-aligned response text, and Close All/Left/Right tab commands with unsaved-draft protection. [PR #28](https://github.com/alby-raju/Rill/pull/28).

## 0.3.1 — CLI reports

Add human summaries, detailed attempts/checks, retry recovery and performance percentiles. Existing automation uses `--json` to retain the previous output shape. [PR #27](https://github.com/alby-raju/Rill/pull/27).

## 0.3.0 — Workbench experience

Add branded startup, full-height welcome, shared native controls and grouped request/auth/workflow editing. [PR #26](https://github.com/alby-raju/Rill/pull/26).

Earlier implementation history remains in Git and the capability checklist's immutable evidence links.
