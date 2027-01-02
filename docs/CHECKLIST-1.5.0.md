# Rill 1.5.0 implementation checklist

**Released · Build 23 · Mac performance, fluid motion and code cleanup** · [Roadmap](../ROADMAP.md#rill-150) · [Release checks](RELEASE.md#prepare-the-revision)

Start with **an open collection → click a request in the main pane → type**. The reported pause occurs on that request click. Opening the same request from the left sidebar feels immediate. The selected row should respond under the pointer, the tab highlight should glide into place and the first keystroke must land in the right draft while the highlight settles.

Measure first and add tests before changing behavior. Address the P0 user flows, finish the P1 cleanup and repeat the measurements on the release candidate. Check each item only with a linked test, trace or observation.

**Build 22 decision · 2 January.** Stop tuning pane completion for 1.5.0. Treat the reported 291 ms for the complete view separately from time to first input. Block on missed input, edits in the wrong draft, lost work or a reproducible stall that prevents interaction. Check Search and sidebar rename at both window sizes. Repeat on the office Mac if possible. Review energy use on battery after release and consider 1.5.1 if a regression is confirmed.

## Measure first

The archived 1.4.1 build 21 [desktop benchmark](../Sources/Rill/App/WorkbenchBenchmark.swift) used 600 ungrouped requests on one M5 Pro, 24 GiB, macOS 27.3.1, 1440 × 738 pt. The release record at `68676e6` (binary SHA-256 prefix `c346e4c22769`) has five cold and fifteen warm samples after warmup.

| Interaction | Median elapsed | p95 elapsed | p95 main-thread CPU |
| --- | ---: | ---: | ---: |
| First editor open | 137.4 ms | 153.8 ms | 150.2 ms |
| Warm editor open | 94.6 ms | 114.1 ms | 113.4 ms |
| Cycle between 100 tabs, warm | 118.3 ms | 132.0 ms | 131.7 ms |
| Close all 100 tabs, warm | 88.9 ms | 106.5 ms | 106.0 ms |

The harness sets `store.selection` directly and stops at forced layout. It skips gesture recognition, display presentation and normal draft checkpoints. The median warm selection action alone took 0.135 ms. Profile the work between selection and presentation before attributing the delay to lookup. These numbers cannot establish office Mac latency or battery cost.

- [ ] **Keep the control.** Re-run the [existing desktop and CLI workloads](PERFORMANCE.md#run-the-harness) on 1.4.1 and the candidate. Add a separate installed-app test using real input, disposable files and normal saving. Give the two tests distinct result names.
- [ ] **Measure both clicks.** Time Library → collection and collection → request separately from mouse-up. Compare expanded sidebar, Space, tab switch and ⌘K. Record event dispatch, selection, editor creation, layout, first presented highlight and first presented editor accepting input. Verify the ID, URL, body and first typed character. Correlate signposts with a frame trace. Keep payloads, names and credentials out of traces.
- [ ] **Vary scale.** Test 50 requests in 1 collection, 600 in 6, 5,000 in 20 and 10,000 in 30. Include one very large collection, collapsed and expanded groups, first/middle/last rows, 1 and 100 open tabs, saved and dirty drafts, large bodies and prior responses. At the tab limit switch existing tabs and check rejection of tab 101 separately.
- [ ] **Match conditions.** Compare optimized builds on the same Mac, OS, Xcode, display, power mode and fixture. Repeat on a second Apple silicon Mac representative of office hardware. Keep machines and power modes separate. For each primary path and size collect ≥20 first opens in fresh processes and ≥100 warm actions across launches. Report sample counts, median, p95, warm p99, peak RSS and main-thread CPU. Repeat noisy runs.

### Local navigation measurements · 2 January 2027

The [debug probe](../Sources/Rill/App/LibraryPreview.swift) posts a mouse-down and mouse-up together, then times selection and the first matching control in the view tree. Each time starts at the click. The original main-pane request gesture took 361–363 ms to publish selection in two runs with the small fixture and a 500 ms system double-click interval. The updated row took 15 ms in the final small-fixture run. The separate [sidebar checks](../Sources/Rill/App/CollectionPreview.swift) still exercise rename.

Before the sidebar and split-pane changes, one run per size on the local M5 Pro used expanded groups and `python3 scripts/verify-tab-resizing.py --library-scale`. The click on a collection starts in the Library. The click on a request starts in the open collection.

| Requests / collections | Collection selected | Filter found | Request selected | Send found |
| --- | ---: | ---: | ---: | ---: |
| 50 / 1 | 15 ms | 113 ms | 14 ms | 126 ms |
| 600 / 6 | 20 ms | 125 ms | 17 ms | 139 ms |
| 5,000 / 20 | 19 ms | 183 ms | 17 ms | 223 ms |
| 10,000 / 30 | 18 ms | 292 ms | 19 ms | 360 ms |

The first version checked the edited character after a fixed wait. The new probe dispatches ⌘L as soon as Send appears, measures time from the click until the field editor has the expected URL, then times the first character separately. All four sizes checked the request ID, saved value, indexed group, URL and unchanged body. Editing a URL and reverting it with search active also checked filter invalidation.

The initial trace counted 20,060 sidebar row constructions during one request open. The [sidebar](../Sources/Rill/Workspace/WorkbenchView.swift) now passes stable rows to a native list that observes selection separately. The [store](../Sources/Rill/App/WorkbenchStore.swift) builds drag payloads at lift and updates one saved record by index. The [split view](../Sources/Rill/Components/RequestSplitView.swift) replaces only the host whose inputs changed.

**Alternating comparison at 10,000 requests.** The test alternated the two development executables in fresh processes on the same M5 Pro with 30 expanded groups, 1440 × 920 pt and dark appearance. It excluded one warmup per executable. These are medians with the full range of five measured runs each. The earlier executable already opened main-pane rows on the first click.

| Measurement | Before | After |
| --- | ---: | ---: |
| Library click to collection filter | 293 ms (287–304) | 123 ms (113–129) |
| Request click to selection | 22 ms (6–23) | 9 ms (6–22) |
| Request click to Send control | 405 ms (348–417) | 151 ms (144–190) |
| Request click to URL focus via ⌘L | Unmeasured | 180 ms (169–232) |
| Character insertion to updated model | Unmeasured | 2.0 ms (1.7–2.2) |
| Sidebar row constructions during both opens and first edit | Unmeasured in this binary | 0 in all five runs |

The median wait to find Send fell by 63%. The extra time between selection and a focused field remains visible. Profile that interval separately from typing and from the next frame presented on screen.

The following correctness pass overlapped the Swift fixture suite. It illustrates variation under load. Use the alternating comparison for latency. Row builds cover both clicks and the first edit.

| Requests / collections | Send found | URL focused | First edit | Sidebar row builds |
| --- | ---: | ---: | ---: | ---: |
| 50 / 1 | 156 ms | 180 ms | 1.0 ms | 0 |
| 600 / 6 | 160 ms | 182 ms | 1.1 ms | 0 |
| 5,000 / 20 | 178 ms | 214 ms | 1.4 ms | 0 |
| 10,000 / 30 | 260 ms | 311 ms | 2.3 ms | 0 |

These debug measurements include event scheduling and probe overhead. They cannot establish frame presentation, physical keystroke latency, durable save time or release p95.

### Local packaged comparison · 2 January 2027

The latest comparison used the [desktop benchmark](../scripts/benchmark-desktop.py) measurement function with relocated, signature-verified copies of installed 1.4.1 build 21 (executable digest prefix `112d31752c15`) and the optimized development build (`16e8638fb481`). The test alternated launch order and disabled window restoration for both (`-ApplePersistenceIgnoreState YES`). All twelve launches used the same M5 Pro, macOS 27.3.1, 1440 × 889 pt viewport and 600 ungrouped requests. Excluding one warmup process per build left five first opens and fifteen warm samples per action for each build. The comparison excludes earlier runs at different window sizes.

| Action | 1.4.1 p95 | Development p95 | Development p95 main-thread CPU |
| --- | ---: | ---: | ---: |
| First editor open | 140.3 ms | 122.5 ms | 121.5 ms |
| Warm editor open | 107.1 ms | 80.0 ms | 79.8 ms |
| Search, warm | 51.8 ms | 49.2 ms | 49.0 ms |
| Clear search, warm | 74.1 ms | 61.2 ms | 61.1 ms |
| Open 100 tabs, warm | 351.6 ms | 145.8 ms | 145.5 ms |
| Cycle with 100 tabs, warm | 121.2 ms | 99.0 ms | 99.0 ms |
| Close 100 tabs, warm | 92.3 ms | 75.4 ms | 75.2 ms |

Peak process memory reached 212.3 MiB on 1.4.1 and 205.7 MiB in development. The native tab menu passed 30 live updates with a single menu build and Close All in separate benchmark runs. These optimized measurements start with direct store selection and end at forced layout. Both first and warm editor layout remain above the proposed budgets. Measure presentation and typing with real input before release.

### Follow-up on the 151 ms delay

On 2 January the same M5 Pro on AC ran two development builds of the local branch based on `58b5e13`. Each comparison used one warmup per build and five more pairs in alternating order. No sanitizer was enabled. These small samples are for diagnosis. The measurements predate the final CLI warning change.

**Main pane, 10,000 requests in 30 expanded collections.** DEBUG, dark, 1440 × 920 pt. The earlier 151 ms control measured 192 ms in this session. Compare the simultaneous controls, since absolute times vary between sessions. Executable SHA-256 prefixes were `b0cea671d163` and `4ca11fd13546`.

| Step | Previous median (range), ms | New median (range), ms |
| --- | ---: | ---: |
| Click to Send in the view tree | 192.4 (162.3–193.8) | 92.3 (81.9–92.8) |
| Click to URL focus via ⌘L | 216.6 (210.2–223.9) | 101.9 (91.6–102.7) |
| Insert a character to updated model | 2.0 (1.9–2.1) | 1.8 (1.7–1.8) |
| Click to composer probe including the edit | Unmeasured | 215.0 (206.2–215.8) |
| Switch to a different tab through forced layout, 20 samples | Unmeasured | 76.3 (63.0–97.3) |

The first field responds about twice as fast. The lower panes still require work after the field becomes editable. The probe does not time display presentation. The 100 ms cold and 50 ms warm content budgets remain open.

**Final debug repeat.** A single run after compilation took 128 ms to Send, 167 ms to URL focus and 253 ms through the edit and composer. Five new alternating pairs with the final debug binary `b2f0d9dd2b85` and the same control produced the following medians. Send improved from 170.1 to 83.1 ms, focus from 212.5 to 110.2 ms, and insertion from 2.0 to 1.8 ms. Focus ranged from 96.1 to 164.8 ms. The composer took 200.9 ms (147.6–218.3) and 20 tab changes took 67.7 ms each at the median. In two trials the composer mounted before focus was observed. Investigate ordering between main-queue pane creation and the next input event.

**Build 22 spot check.** In one 10,000-request debug run, Send appeared in the view tree at 78.8 ms and the URL accepted focus at 88.2 ms. Updating the draft took 2.3 ms. The composer probe finished at 193.7 ms including the edit. No sidebar rows were rebuilt. This single run checks behavior and does not estimate a percentile.

**Relocated optimized apps, 600 requests.** App digests `5d3289b787db` and `c2f45c196417`. The [installed-app workload](../scripts/benchmark-desktop.py) reported the same 1440 × 890 pt viewport for both. Each build contributes five first opens and 15 warm samples per action. The updated workload includes another main-queue turn and forced layout for the first mount of both hosts.

| Action | Previous median, ms | New median, ms | New sample p95, ms |
| --- | ---: | ---: | ---: |
| First editor open | 125.3 | 109.6 | 109.8 |
| Warm editor open | 78.9 | 70.2 | 77.4 |
| Search | 48.6 | 47.9 | 51.0 |
| Clear search | 57.0 | 56.0 | 58.7 |
| Open 100 tabs | 114.6 | 73.3 | 76.3 |
| Cycle with 100 tabs | 102.1 | 62.9 | 64.9 |
| Close 100 tabs | 76.2 | 66.5 | 69.6 |

## Release budgets

Use these targets for diagnosis and future comparisons. A missed timing or energy target alone does not block 1.5.0. Use p95 per path, size and machine so a fast small workspace cannot hide a slow large one.

| User action | Proposed pass condition |
| --- | --- |
| Select a row or tab | Visible feedback within two display frames. No wait for the system double-click interval. |
| Open a collection, open a request or change tabs | Correct usable content within 50 ms warm and 100 ms on first open after workspace readiness. Warm p95 at 10,000 requests grows by ≤15 ms over the matched 50-request case. |
| Type, search or clear a filter | Keystroke visible within two frames. Results for the latest query within 100 ms. |
| Scroll, resize, switch panes or present a sheet | ≥99% of interactive frames meet the display interval (16.7 ms at 60 Hz, 8.3 ms at 120 Hz). No main-thread stall ≥100 ms. |
| Send, cancel, receive a response or start an import | Pending, cancelled or actionable state visible within 50 ms of local input or completion. Time network, parsing, full rendering and saving separately. |
| Leave Rill idle | After settling, mean CPU below 1% of one core in an idle editor and 0.5% when hidden. No recurring hidden animation work. No unexplained increase in wakeups or energy for matched tasks. |
| Repeat open/edit/close 500 times | After warmup and cache settling, live allocations grow ≤10% between cycles 100 and 500 with fixed history. No retained closed windows or orphan tasks. |

**10× goal.** List every over-budget flow before changing it. Divide 1.4.1 p95 by candidate p95 for the same end-to-end action and separately for its slowest stages. Aim for ≥10× on each slow path. Report misses and the remaining cost even when an absolute budget passes. A faster internal step cannot substantiate a whole-app claim. Keep [PERF-01](../ROADMAP.md#remaining-acceptance-work) and the [regression comparison](PERFORMANCE.md#compare-runs) in force.

## Tests before refactoring

- [x] Add an isolated [Mac app test target](../Tests/RillTests/WorkbenchNavigationTests.swift). Exercise late commits after a switch, URL search invalidation, multiselection, replacement and duplicate IDs. The [autosave preview](../Sources/Rill/App/AutosavePreview.swift) verifies rollback, shared writers, recovery and a real checkpoint that stops scheduling after the save.
- [ ] Extend store tests with controllable task completions. Cover draft rollback, autosave failure/retry, checkpoint recovery, two-window conflicts, tab limits, stale responses and cancellation followed by a new send. Keep reusable model rules in RillCore.
- [ ] Add XCUITest smoke flows for the [sample pass → Try 201 → failure → Use 200 → pass](../README.md#send-your-first-request), main-pane navigation, sidebar rename/cancel, rapid tab switching, import warning/apply/reopen and cancel during a slow request. Assert the resulting draft, checks and traffic counts.
- [ ] Record coverage by target and uncovered critical branches in [Testing](TESTING.md). Run the [fixture suite](TESTING.md#native-fixture-suite) and installed-app flows on the exact revision. Pilot the same jobs on an isolated Mac runner. Keep the [required-check rollout](../ROADMAP.md#first-after-110--local-jenkins-builds) separate until the reporter is verified.

## Open and switch requests

**P0 · Main-pane rows are for navigation only.** Use the same rule for collections in the Library, unfiled requests and requests in an open collection.

| Location | Single click | Double-click | Rename |
| --- | --- | --- | --- |
| Main pane | Open the selected record immediately | Open once, with no second action | No inline rename or request-row Rename command |
| Left sidebar | Select and open the item | Rename the item | Also available by right-click → **Rename request** or **Rename and edit…** for a collection |

**Code review of 1.4.1.** [CollectionOverview](../Sources/Rill/Workspace/WorkspaceOverview.swift) renders each request through `OverviewRequestRow` and `LibraryRow`. The shared row gives double-click Rename priority over Open. The old Library check also expected inline rename and allowed the double-click interval. The [sidebar](../Sources/Rill/Workspace/WorkbenchView.swift) handles selection and double-click rename separately.

Compare three ways of opening the same request from the same starting state. Click the main-pane row, press Space on that focused row, then click the sidebar row, resetting between trials. Measure input to selection separately from selection to editable content. If only the main-pane click varies with double-click speed, the gesture accounts for that difference. Investigate any remaining rendering cost separately.

- [x] Replace the main-pane rename gestures, field, hint and custom action with an [Open button](../Sources/Rill/Workspace/WorkspaceOverview.swift). Keep the neighboring actions separate. Update [Help](../Sources/Rill/Resources/Help.json) and the [rename instructions](guide/organize-work.md#rename-move-or-copy-requests). The [Library check](../Sources/Rill/App/LibraryPreview.swift) clicks the label and row padding.
- [ ] Verify Return, Space and VoiceOver activation on each main-pane row. Check the entire keyboard focus order with Full Keyboard Access enabled.
- [x] Replace the rename expectation in [`library-actions`](../Sources/Rill/App/LibraryPreview.swift) with a first-click timing check. Catch click-through using an exposed control. Verify that a fresh click still works and the selected tab, drafts and saved records are intact.
- [ ] Repeat the second-click check at different system double-click speeds. Verify zero traffic with an instrumented local server and confirm keyboard focus on a real Mac.
- [ ] Preserve [sidebar tests](../Sources/Rill/App/CollectionPreview.swift) for double-click and right-click rename, Return, Escape, focus, drag and Command/Shift ranges. Verify that right-click Rename targets the clicked item, even when another row was active.
- [x] Share [group membership and ID lookup](../Sources/Rill/App/RequestLibraryIndex.swift) between the Library, collection, tabs and sidebar. Supply the [list](../Sources/Rill/Workspace/WorkbenchView.swift) with ordered row IDs. Verify isolation of sidebar filters and moves in [`library-actions`](../Sources/Rill/App/LibraryPreview.swift) and draft precedence in [EditorRecoveryTests](../Tests/RillCoreTests/Workspace/EditorRecoveryTests.swift).
- [x] Keep row identities stable during main-pane selection and typing. The [scale test](../Sources/Rill/App/LibraryPreview.swift) counts row constructions, checks the first field edit against the saved and indexed requests, then verifies that reverting it invalidates a filtered result. The [sidebar test](../Sources/Rill/App/CollectionPreview.swift) checks that a drag preserves selection order and expires on a workspace change.
- [x] Update the [native split hosts](../Sources/Rill/Components/RequestSplitView.swift) independently. A change of URL focus should leave both roots intact. Changing a request section should leave the response root in place.
- [ ] Exercise index invalidation on import, deletion and space switch. Check duplicate names, legacy ID collisions and retained memory while filtering. Profile [search](../Sources/Rill/Workspace/GlobalSearch.swift) and the cost of rebuilding the index during sustained typing.
- [x] Give [request navigation](../Sources/Rill/Workspace/RequestEditor.swift) a stable split view, request-specific text and composer state, and a native ⌘L target. Check the first edit and four alternating requests without replacing the divider or reusing the wrong URL. Avoid scanning for key suggestions while a parameter table has no rows.
- [ ] Profile [pane creation](../Sources/Rill/Components/RequestSplitView.swift) and native text setup through the first displayed frame. Limit redraws to changed views. Defer expensive hidden panes, formatting and highlighting. Cancel superseded work and reject late results by request and revision. Preserve undo, focus, scroll, selection, response ownership and divider positions.
- [ ] Profile launch/restore, typing through autosave, history, search, bulk tab actions, runner updates and large responses. Keep heavy parsing and I/O off the main actor. Bound caches and clear them on space or access changes. Never prefetch secrets or send traffic to make opening faster.

## Fluid motion across the Mac app

**P0 · Perceived performance.** Give each interaction a quick response, a continuous movement and a soft stop. Let the selection and control surfaces flex slightly while text, hit targets and the caret stay steady. The user should be able to change direction mid-animation without a jump or a queue of unfinished effects.

### Shared timing

These are starting values for tuning. Feedback starts within two display frames. The durations below describe how long the visual effect takes to settle. They add no delay to navigation, editing, cancellation or results.

| Interaction | Target duration | What the user sees |
| --- | --- | --- |
| Press, hover and release | 60–90 ms down, 100–140 ms back | A button gives slightly under the pointer and springs back once. Hover changes the surface without moving adjacent controls. |
| Tabs, segmented controls and selection | 120–180 ms | A single highlight stretches gently toward the destination and settles around its label. On rapid changes it continues from its current position and velocity. |
| Collection → request, search → result | 100–150 ms | The destination is clear immediately. Keep the editor frame stable and bring in the correct content as soon as it is available. Never blend two requests' values. |
| Menus, panels, sheets and disclosure | 150–220 ms in, 100–150 ms out | Open from the control that triggered the change. Reverse smoothly on dismissal. Keep the focused field and its focus ring together. |
| Send, cancel, import, save and validation | Immediate state, 100–160 ms accent | Show actual pending state and available actions. Replace pending feedback as soon as the outcome is known. Leave errors, warnings and approvals steady and readable. |
| Drag, scroll, resize and type | Track input directly | Follow the pointer or keystroke. Use native scrolling and apply any settling motion only after release. |

### Implementation and review

- [x] Extend [RillMotion](../Sources/Rill/Components/DesignSystem.swift) with shared timings and curves for these interactions in SwiftUI and AppKit. Retune [the existing moving highlight](../Sources/Rill/Components/GlassNavigation.swift) before adding new effects. Use a 170 ms selection spring and stretch and a [200 ms spec transition](../Sources/Rill/Tools/APISpecSource.swift). Keep longer illustration sequences independent of working controls.
- [x] Use short, local feedback for [sidebar selection, multi-selection and drop targets](../Sources/Rill/Workspace/SidebarRequests.swift), [picker choices and segmented controls](../Sources/Rill/Components/ChoiceControls.swift), [tab overflow](../Sources/Rill/Components/DesignSystem.swift) and [settings navigation](../Sources/Rill/Workspace/ResponseSettingsView.swift). Keep the native pointer, focus and drag operations immediate. Check motion quality separately from the functional tests.
- [x] Give [Search](../Sources/Rill/Workspace/GlobalSearch.swift) keyboard focus as its field attaches to the window. The [shortcut test](../Sources/Rill/App/ControlPreview.swift) reproduced a missing first responder on ⌘K before the change. Test the first characters during the opening animation from the shortcut, rail, toolbar and footer. Include clearing, closing and reopening while preserving the request.
- [x] Check focus again after presentation. The [packaged check](../Sources/Rill/App/SearchInstallationCheck.swift) types without first focusing the URL or Search. It also makes the window reclaim focus just before typing. The earlier implementation lost those keys. The [shared native field](../Sources/Rill/Components/InitialFocusField.swift) reclaims the editor for the first keystroke and respects pointer and Tab navigation. The [sidebar check](../Sources/Rill/App/CollectionPreview.swift) types over the selected name through the window and cancels.
- [ ] Apply the same rules to Home, rail, Library, sidebar, tabs, editors, results, search, settings, imports, mocks, runners and the remaining [workbench tools](QUALIFICATION-1.3.0.md#workbench-review-checklist). Record the shared behavior or a reason for native or static behavior for each. Keep chat feature work deferred.
- [ ] Enforce the rules in review. Flag new custom durations, delayed actions, repeating clocks and view-wide animations outside shared components in PR validation. Require a reason and a motion, accessibility and energy check for exceptions. Keep animation state local so a highlight never redraws an entire workspace.
- [ ] During slow work, show the selected destination immediately and reserve space for pending content. Expose only verified data for that selection. Cancel stale work. Never show invented percentages, optimistic success, old credentials or a previous response under a new title. An immediate result bypasses the pending animation.
- [ ] Verify repeated A → B → C → A selection, closing a sheet while it opens, pressing Escape during search and cancelling then sending again. Confirm the latest intent wins, focus remains correct and no action waits for an animation callback. With Reduce Motion, use an immediate static selection, focus and status change with the same input timing.
- [ ] Compare two builds with identical simulated delays and alternating trial order. Ask Mac users which feels more responsive and when they believe the action completed. Record perceived speed, wrong clicks and repeated inputs alongside time to first feedback, usable content, actual completion and visual settling. A smoother effect cannot excuse a missed [latency budget](#release-budgets).

## Motion and battery

The [canvas](../Sources/Rill/Components/Motion.swift) now plays one cycle for decorative artwork and keeps a clock only for ongoing activity. The [address field](../Sources/Rill/Components/RequestMotion.swift) is still between requests. Low Power Mode, inactive windows and Reduce Motion disable canvas animation. The [idle probe](TESTING.md#request-and-illustration-motion) measures short samples separately from release qualification.

**Checkpoint and motion checks.** Clean workspaces no longer poll every two seconds. The first pending edit schedules a checkpoint, and a save or a change in peer eligibility can rearm it. The debug check verifies the active ID on disk and no pending task after a successful checkpoint. The [power probe](../Sources/Rill/App/LibraryPreview.swift) reports process CPU, interrupt wakeups, package idle wakeups and energy counters for settled windows and a fixed tab workload. Motion timings, pending request feedback and Reduce Motion remain enabled as before.

**Follow-up on AC with Low Power Mode off.** After eight seconds to settle, a five-second DEBUG process sample showed 0.046% CPU for the active editor, 0.014% for the collection and 0.030% in a separate hidden-window run. Each reported zero package idle wakeups and respectively 11, 3 and 7 interrupt wakeups. The 20-switch workload used 3.13 CPU seconds in 7.29 seconds with 739 interrupt wakeups and three package idle wakeups. Discarded foreground runs lost key-window status. The completed foreground run overlapped a separate build. A second five-second hidden sample after compilation used 0.393% with six interrupt wakeups and zero package idle wakeups. Neither foreground repeat stayed active long enough to qualify. These short process samples cannot establish overall battery drain, GPU cost or energy per action relative to the previous build.

**Early observations.** In the synthetic foreground fixture with Low Power Mode off, two five-second samples before the clock changes averaged 9.28% of one core in the editor and 15.58% in the collection. After the motion changes the corresponding samples were 0.06% and 0.02%. These were short, separate samples with focus checked at each endpoint. The latest run rejected interrupted samples and required continuous foreground focus throughout eight seconds of settling and five seconds of sampling per screen. The editor averaged 0.062% of one core and the collection 0.013%. The fixture skips normal persistence. Physical battery drain, GPU work and wakeups remain unverified.

**Post-release follow-up.** macOS listed Rill under “Using Significant Energy” on battery. That observation warrants investigation. It does not identify a cause or quantify consumption.

- [ ] Use Instruments to compare CPU time, GPU activity, wakeups, writes and Energy Impact across matched five-minute runs. Separate Home, collection, idle editor, background, minimized, active editing and a local send/cancel loop. Settle for a minute first. Repeat on mains, battery and Low Power Mode. Record live mocks, sync and runner activity separately.
- [ ] Profile the [30 Hz illustration clock](../Sources/Rill/Components/Motion.swift), [idle address animation](../Sources/Rill/Components/RequestMotion.swift), runner timeline and two-second [checkpoint loop](../Sources/Rill/App/WorkbenchStore.swift) individually. Verify existing pause conditions. Stop invisible work, coalesce redundant redraws and wake only for pending saves where safe. Retest recovery, deadlines and active services.
- [ ] Compare [shared motion](#shared-timing) with frame traces and matched energy measurements. Preserve illustration quality, request flight and arrival feedback. Stop animation clocks when motion settles or the view disappears. Keep active status visible and avoid continuous decorative work in Low Power Mode.
- [ ] Review a slow send, immediate response, cancellation, hover, repeat clicks and fast direction changes at 60 Hz and 120 Hz where available. Check both appearances, keyboard, VoiceOver, Reduce Motion, increased contrast and reduced transparency. Follow the [motion checks](TESTING.md#request-and-illustration-motion). Report unavailable hardware separately.

## OpenAPI import and refresh

**P0 · [API-05](../BACKLOG.md#api-05--recover-when-a-spec-cannot-be-loaded).** In 1.4.1, the [loader](../Sources/RillCore/Specifications/APIDefinitions.swift) can throw inside the parameter loop before any preview appears. Reproduce offline with the [two-operation example](examples/openapi-parameter-warning.json).

```sh
rill openapi-review --source docs/examples/openapi-parameter-warning.json --json
```

The 1.4.1 CLI returned exit 2 for the entire document. Changing only `tags` from `pipeDelimited` to `form` returned both GETs and exit 0. This is a synthetic reproduction of the failure pattern. The original parameter is unknown.

The development [loader](../Sources/RillCore/Specifications/APIParameterReview.swift) keeps both GET requests from that file. The preview reports one ready and one with a warning. `tags` starts disabled and the original declaration stays in the snapshot. The CLI and MCP report counts without dumping example values. The [MCP loopback check](../scripts/verify-mcp.py) verifies that an optional warning allows preview, that the disabled parameter cannot be supplied as an override, and that only the two explicitly approved calls reach the original path. Explicit Apply still checks the current revision. A refresh preserves requests that have become unreadable until the spec is repaired.

The [regression suite](../Tests/RillCoreTests/Specifications/APIParameterRecoveryTests.swift) exercises Swagger 2 JSON, OpenAPI 3 JSON and YAML, overrides, unsupported optional and required fields, invalid examples, an external reference, all-invalid declarations, stale Apply, reopen and repair. A 2,000-operation input reports 1,880 warning cases and 120 skipped operations. The next operation exceeds the safety limit. The actual office file has not been supplied.

| Finding | Import behavior | Execution behavior |
| --- | --- | --- |
| Usable request with an unsupported optional parameter or bad example | Warn, retain the original declaration and let the user import the editable request. Identify any disabled field. | Allow valid requests. Never guess an encoding or silently change the values sent. |
| Missing required input or ambiguous local mapping | Show **Needs setup** on the affected operation. Save a repairable draft where safe. Otherwise show exactly what was skipped. Continue with the rest. | Block only the unresolved operation until corrected and revalidated. Never mark partial checks as passed. |
| Unreadable document, unsupported root, exceeded safety limit or unsafe access plan | Stop the unsafe action before writing. Preserve the source for correction. If nothing is importable, explain why and offer retry. | Keep trust, destination, credential and approval checks intact. |

- [x] Add structured, bounded findings in RillCore for known recoverable cases. Include operation, field location, reason, effect and fix. Isolate inherited path parameters to affected operations. Propagate cancellation, resource and security failures. Keep external references offline. Never log raw values.
- [x] Follow [Postman’s preview and explicit Apply pattern](../Sources/Rill/Workspace/ImportReview.swift) for single and bulk imports. Show ready, warning, setup and skipped counts even beyond the detail cap. Keep Import enabled for recoverable issues and show the result after applying.

  > **GET /items** · The optional query parameter “tags” uses an unsupported format. You can import both requests. Rill will leave “tags” disabled until you correct its format.

- [ ] Teach [APIImportPlan](../Sources/RillCore/Specifications/APIImportPlan.swift) to distinguish an unreadable operation from a removed one. Refresh must preserve local edits, links, IDs, auth scope and checks through reopen and repair. Recheck the revision on Apply. Verify cancellation and failed credential writes leave no partial changes.
- [ ] Extend [import tests](../Tests/RillCoreTests/Specifications/APIImportReviewTests.swift) for Swagger 2 and OpenAPI 3 JSON/YAML, file/drop/paste, approved URL, saved snapshots, single and bulk review. Test optional, required, missing-name, inherited, malformed, over-limit and all-invalid cases. Assert the fixture imports both requests, shows one affected operation and preserves `GET /health`. Repeat after fixing the spec.
- [ ] Verify desktop, CLI, MCP and runner behavior on the same findings. No API traffic, upload reads or credential hydration in offline preview. No extra lookups after an approved download. Recheck scope, required inputs and applicable one-use approvals before execution. Prove [contract checks](../Sources/RillCore/Specifications/APIContracts.swift) still reject an enabled unsupported value. Measure parse, review and Apply separately up to the existing 2,000-operation limit. Keep the UI responsive and cancellation effective.

## Code cleanup

**P1 · Required for 1.5.0.** A SwiftSyntax count at 1.4.1 found 96 class declarations across 448 Swift files under `Sources`, including nested and debug types. The Mac app has 58, RillCore 33, CLI 3 and the intelligence and provider targets one each. Thirteen source files exceed 800 lines and 13 types use `@unchecked Sendable`. Counts alone do not establish runtime cost.

### Local source inventory

Run the [advisory inventory](../scripts/swift-inventory.swift) using the selected Xcode toolchain from the repository root.

```sh
host="$(dirname "$(xcrun -f swiftc)")/../lib/swift/host"
xcrun swift -I "$host" -L "$host" -lSwiftParser -lSwiftSyntax scripts/swift-inventory.swift
```

The development tree has 458 source files, 98 classes, 12 files over 800 lines and six unchecked conformances. The report lists qualified declarations, locations, DEBUG guards and potential references in source and tests. The app has 61 classes, RillCore 32, the CLI three, and the intelligence and provider targets one each. Name matches need review for nested classes, dynamic callbacks and reused names such as `Coordinator`. Class count alone says little about allocation frequency.

| Responsibility | Decision and verification |
| --- | --- |
| Window state, shared writer and execution | Keep the store, window registry and execution owner. The store fell to 1,732 lines. [Library commands](../Sources/Rill/App/WorkbenchLibrary.swift), [import reviews](../Sources/Rill/App/WorkbenchImportExport.swift) and [preview seeding](../Sources/Rill/App/WorkbenchPreview.swift) have separate files. Exercise recovery and late completion on close. |
| Sidebar, tabs and native text | The workbench view fell to 549 lines. Use value types for lookup, layout and selection. Retain AppKit delegates, menu tracking, split controller and weak field focus target for their native lifetimes. Check the two viewports, search and keyboard paths. |
| Run, import and process state | Remove the enumeration error wrapper. Use checked state for seven former exceptions. Review [the other six](ARCHITECTURE.md#shared-state-and-sendable-review). [Concurrency tests](../Tests/RillCoreTests/HTTP/SharedExecutionTests.swift) exercise 128 parallel cache lookups, session reuse and retirement. |

| Mac source group | Count | State, lifetime and next check |
| --- | ---: | --- |
| App | 19 | Keep per-window task and focus owners on the main actor. Keep a weak registry per document. Isolate the eight DEBUG probe classes from shipping code. Check the store tests, installation and autosave fixtures. |
| Components | 18 | Keep AppKit panels, anchors, coordinators, menu targets and split views for their mounted controls or active menu sessions. Keep dropdown animation state local. Verify menu tracking, split resizing and disposal on close. |
| Requests | 3 | Method colors are preference state. Keep the text delegate and weak field target tied to the address bar. Verify rapid switches, ⌘L, ⌘K and first edit. |
| Tools | 7 | Keep approval and edit reviews scoped to the current operation, chat storage to its workspace and activity observers to their tasks. Review lifetime on cancellation separately from editor performance. |
| Workspace | 14 | Keep AppKit field, menu, message and web view callbacks bound to the window or sheet. Test rename cancellation, first responder and teardown. A selector or delegate can remain reachable without a direct Swift call. |

The remaining size exceptions are ControlPreview, ToolPreview, VisualPreview, WorkbenchStore, DesignSystem, AgentApplication, AgentChat, AgentChatView, MockWorkbenchView, RequestEngine, AgentConversation and DeviceSelection. Track their [ownership and coverage](../BACKLOG.md#maintenance-and-parity) separately. Further splits should narrow state access or isolate work.

- [ ] Inventory classes by user task, callers, state owner, lifetime, isolation, test and release/debug use. Start with the 58 app classes across App (18), Components (18), Workspace (13), Tools (7) and Requests (2). Mark keep, consolidate, convert to a value or remove. Verify dynamic AppKit callbacks before declaring a type unused. Record before/after counts, allocations and tests for each change.
- [ ] Keep one [WorkbenchStore](../Sources/Rill/App/WorkbenchStore.swift) facade. Move preview seeding and forced setup into DEBUG-only files. Separate selection/tabs, edits/checkpoints and task lifetime. Reuse [EditorSessionState](../Sources/RillCore/Workspace/EditorSession.swift), [WorkspaceWindows](../Sources/Rill/App/WorkspaceWindows.swift) and [WorkbenchExecution](../Sources/Rill/App/WorkbenchExecution.swift). Keep one serialized writer per workspace and per-window drafts and cancellation.
- [x] Split the 2,232-line store and 1,584-line workbench view along those responsibilities. Isolate sidebar, tabs and editor updates. Add an advisory 800-line report for first-party Swift. Record remaining exceptions and [follow-ups](../BACKLOG.md#maintenance-and-parity). Avoid pass-through classes or file splits that keep the same coupling.
- [x] For every unchecked type, remove the escape hatch where possible or document the lock, isolation or immutable state next to the declaration and in [Architecture](ARCHITECTURE.md). Stress the secret cache, connection pool, delegate cancellation and teardown under Thread Sanitizer. Run timing tests separately without sanitizer overhead. Twelve targeted tests passed under Thread Sanitizer, including cancellation, chunked-body teardown, concurrent secret reads, connection retirement, import recovery and the store cases.

## Release evidence

**[Published build 23](https://github.com/alby-raju/Rill/releases/tag/v1.5.0) · 2 January 2027.** The [release revision](https://github.com/alby-raju/Rill/commit/6b31b0fd1a0f109bc8f95add94f8108e01a80f3c) passed all four required checks. Apple accepted the signed app, disk image and standalone CLI. The app, helpers, compatibility library and disk image have secure timestamps. The [GitHub macOS 15 run](https://github.com/alby-raju/Rill/actions/runs/53320817262) verified the downloaded disk image and CLI, including the relocated app and mutual TLS. All 12 published files matched the reviewed [checksums](https://github.com/alby-raju/Rill/releases/download/v1.5.0/SHA256SUMS) or GitHub digests.

**Local checks.** The full rerun passed 1,004 Swift tests after two mock session timeouts. The 12 session tests also passed three times in isolation. All 151 Python and 26 web tests passed. The signed app passed three fresh launches with ⌘K as the first action on Home. Both window sizes passed sidebar rename, all four Search entry points and 1,008 split cases in total. An earlier run lost activation and another saw stale text after cancelling rename. Three focused repeats passed. Keep the [manual sidebar check](../BACKLOG.md#verify-sidebar-focus-and-confirmation-with-an-active-window) and [battery comparison](../BACKLOG.md#verify-battery-use-after-150) open.

**First action on Home · build 23.** The previous tests selected a request and manually refreshed the Workspace menu. With neither step, the first ⌘K failed while the window was key and the outline list had focus. The [Search button in the rail](../Sources/Rill/Workspace/WorkbenchRail.swift) now handles the shortcut from launch. The [installed check](../Sources/Rill/App/SearchInstallationCheck.swift) sends the shortcut with no tabs, types through AppKit and dismisses with Escape. [Packaging](../scripts/verify-installed-app.py) requires evidence for both Home and the editor. The [interactive checks](../Sources/Rill/App/ControlPreview.swift) also dispatch the shortcut without refreshing the menu.

**Earlier local build 23.** Three fresh macOS launches of the signed local app passed Home, editor typing, recovery after loss of focus and Escape. Both window sizes passed the shortcut, rail, toolbar and footer checks. The returning Home check opened the second match by keyboard and preserved the draft. All 1,004 Swift tests and 148 Python tests passed, along with formatting, documentation, relocated launch, missing Help rejection and CLI packaging. The app signature has a secure timestamp. The bundled Swift compatibility library lacks one. This unnotarized test copy stayed local.

**Local 1.5.0 build 22 · 2 January.** Three Launch Services launches of the optimized Developer ID app passed the [installed Search test](../Sources/Rill/App/SearchInstallationCheck.swift) with isolated data. All three typed through ⌘K, recovered after forced focus loss and dismissed Search while preserving the request. With 600 synthetic requests, median time through forced layout was 110.1 ms for three first opens and 77.3 ms across nine warm opens. This workload selects the request directly. It measures a different action from the 10,000-request click probe.

In separate final runs, both 1440 × 920 and 1050 × 700 passed the four Search entry points, rename, bulk actions, confirmation and 1,008 split cases in total. During diagnosis the synthetic app lost activation and an overlapping app launch coincided with a missing dropdown. Run GUI suites one at a time. The fixture-backed suite passed 1,004 Swift tests. All 148 Python tests, the dependency audit, Chromium checks, formatting, release docs and package checks passed.

**Build 22 signing.** The earlier app uses hardened runtime. Its main signature lacks a trusted timestamp after Apple timestamp failures. This copy has no notarization. Keep it local. Use the stable workflow on the approved revision for distribution.

**Development verification on 2 January.** Packaged app digest `297e98da1c66` and CLI `f44aadd5ce01`, still 1.4.1 build 21 and signed ad hoc. Relocated launch, missing-resource rejection, mock replay and the local MCP warning fixture passed with the packaged binaries. The full fixture run passed 1,004 Swift tests and the Python suite passed 148. Both viewport sizes passed search, sidebar actions and all 1,008 split cases across the verification runs. The request flight, cancellation, quick response, dropdown placement and dismissal checks passed. With 100 tabs open, 30 live changes produced a single native menu build and Close All succeeded. The first full-size attempt missed a double-click and the first compact attempt lost focus. Keep the [manual follow-up](../BACKLOG.md#verify-sidebar-focus-and-confirmation-with-an-active-window) open.


- [ ] Record one row per flow, size, device and power mode with revision, binary digest, conditions, sample count, baseline, candidate, ratio, budget, pass/fail and a redacted evidence link. Rerun unstable results. Explain any missed 10× goal. Record timing misses for follow-up. Resolve any loss of input, responsiveness or draft integrity before sign-off.
- [ ] Run the [native and compatibility checks](TESTING.md#local-native-and-compatibility-checks), [split-pane regressions](TESTING.md#split-pane-regression) and [Mac upgrade and rollback checks](../ROADMAP.md#next-mac-release). Verify 100-tab menu tracking, both layouts, every request/response tab and empty, failed and passing checks.
- [ ] Require zero wrong-target edits, lost drafts, secret leaks or unapproved sends. Verify unchanged RillCore execution, Keychain isolation, encrypted history, explicit consent, TLS, redaction and bounded resources. Keep pinned dependencies, all four required checks, signed and notarized distribution and separate verification.
- [ ] Publish a reproducible qualification record with measured gains, coverage by target, remaining exceptions and independent Mac observations. Keep simulations and untested configurations explicit. Return to the [quality review](../ROADMAP.md#evidence-for-a-9-out-of-10-review) before claiming a new score.
