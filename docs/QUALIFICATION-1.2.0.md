# Rill 1.2.0 development record

**29 December 2026 · 1.2.0-dev.1 · Build 16 · Local evaluation**

This record describes development build 16. **No production conversation provider has qualified.** Build 17 offers [English chat as an optional preview](ASK-RILL.md#enable-the-chat-preview). Activation expires on quit. For external providers you can [share one message or the current chat](ASK-RILL.md#choose-what-to-share). Keep using explicit task controls for critical work. The separate request drafting tool retains its own provider preferences.

## Scope and evidence

The [roadmap](ROADMAP-1.2.0.md) defines acceptance. A working implementation or a passing fixture does not close a gate. The [case index](CONVERSATION-CASES-1.2.0.csv) and [baseline](BASELINE-1.2.0.md) preserve the original tasks and observed failures.

| Phase | Exercised in this candidate | Still needed |
| --- | --- | --- |
| M0 | Versioned 179-case inventory, 163 sessions, recording harness with injected failures. All 260 text turns reached a recording adapter individually. | Drive all sessions through the controller, with matched manual and no-model controls and independent scoring. |
| M1 | Separate intelligence and provider targets. Schema, feature, locale, deadline, cancellation, disclosure and forged-reference tests. | Validate each actual provider and model configuration. The external tests use intercepted HTTPS and a synthetic Bob executable. |
| M2 | Per-window chat and review state. A workspace actor retains 32 receipt summaries per conversation, discards late publications and rotates references. Archive storage is separate. | Verify all concurrent edits, upgrades, recovery and cross-window behaviors on the supported system matrix. |
| M3 | One interpretation entry point. At most two detail reads and two to four steps in a compound proposal. Tests cover malformed later steps and invalid references. | Live model reference resolution, negation, paraphrase and continuity. Candidate selection may require a local picker. |
| M4 | A 69-action catalog, host-side checks, local review and explicit advancement. Isolated walkthroughs exercised settings, inventory, stale review and cancellation. | Exercise the full approval, cancellation, stale revision, duplicate activation and missing-access matrix for every mutable action. |
| M5 | Explicit origin and request review. Immutable file snapshots, operation selection, bounded loads, local dispatch counts and unknown outcomes after interruption. | Complete all long controller sessions and prove selection and review accessibility across layouts. |
| M6 | Bounded observations of attempts, checks, captures and binding sources. Local summaries and opt-in CLI evidence. | Trace every required failure across surfaces. A throw before a response can leave no recorded exchange. A local handoff cannot establish server receipt. |
| M7 | Local impact review and read-only CLI workspace comparison. One debug smoke run each at 600, 5,000 and 10,000 requests took 39, 250 and 488 ms. A 10,001st request was reported as omitted. | Matched performance trials, coverage of unresolved runtime inputs and independent review. The desktop summary shows up to four affected requests. |
| M8 | Review a check on positive and negative response examples. Existing checks are kept. The first explicit status check can narrow implicit 2xx success to one code. | Broader contract examples, task comparison and practitioner review. Synthetic negative mocks are limited to Boolean equality on ok, healthy or success. |
| M9 | Local import, definition, mock, load, matrix, CLI, protocol and browser observations. The browser distinguishes observable HTTP results and transport failures. | Independent interoperability, cross-artifact remapping, complete restore and historical comparison trials. Import review lists up to 30 requests. |
| M10 | Versioned development candidate, source documentation and reproducible verification commands. | Upgrade and rollback matrix, external evaluation, exact-revision release checks, distribution approval and publication. |

## Local verification

- `bash scripts/test.sh` passed 708 Core tests, 55 intelligence tests and 30 provider tests. The wrapper ran the loopback and terminal checks. No live cloud service was required.
- All 101 script tests, 13 conversation evaluation tests and 19 web unit tests passed. Browser walkthroughs used Chromium and WebKit with the CLI and Firefox without the CLI. Migration, review and portable project checks passed.
- The local scans checked 469 Swift and 78 Python files. The earlier dependency audit returned zero advisory matches for 31 pinned inputs. The CLI executable did not link FoundationModels.
- The isolated installation loaded all 43 Help topics, verified recovery and rejected missing resources with build-tree bundles hidden. All 1,008 tab-resizing checks passed across two window sizes and both split orientations. The 27 isolated desktop scenarios included checks for draft retention with the model unavailable, explicit offline lookup, keyboard navigation, history controls, two-store isolation, review cancellation and stale proposals.

## Compatibility checks

Disposable fixtures written by both 1.0.0 and 1.1.0 were opened with the current Core, saved to copies and reopened with the original readers. Checks covered collection and authentication references, active and pinned tabs, draft adoption, history settings, a saved response and encrypted chat records using synthetic credential stores. Historical and current Mac CLIs exchanged version 1 reports, completed one loopback request each and returned exit 2 for missing input. These tests exclude production Keychain data and live accounts.

The primary window owns the persistent tab checkpoint and account monitor. Other windows have session-local tabs. A synthetic two-store check covered focus, pending review invalidation, history pause, saving, checkpoint ownership, workspace switching and the name catalog.

## Provider evaluation

The chat preview and production eligibility are separate decisions. Activation enables the same host-validated operations across the four registered adapters. Approval is local. A model response cannot authorize a change or a request. This preview has no automatic fallback.

### Tool calling and language evaluation

The [revised design](ROADMAP-1.2.0.md#why-the-conversation-design-changed) lets the model request a permitted local inspection and use a bounded observation to decide whether it needs another read. Twelve inspections share one local renderer. Collection removal opens the existing confirmation. History pausing, invalid scopes, duplicate reads and stale review are separate tests. External transport fixtures exercised two reads in one authorized turn, a follow-up on the returned subject, an intervening question during run review and a receipt bound to the approved request. Each provider fixture stopped for local approval and sent one loopback GET.

The [English evaluation](../Tests/ConversationEvaluation/README.md) uses disposable workspaces and different language from the fixed regression cases. One author prepared the stimuli before the evaluation. The controller receives synthetic messages and starting state without expected answers. No evaluation case can approve a proposed action. Strict scoring compares the resulting UI state after every turn. It cannot assess the usefulness of generated prose, and a related guide, a mixed picker or a free-form refusal can miss the exact expected state.

**First pilot.** On an Apple M5 Pro, macOS 27.3.1, the [first attempt](../Tests/ConversationEvaluation/pilot-first.json) matched 16 of 44 sessions and 21 of 52 turns, including 1 of 8 multi-turn sessions. A guarded case (E082) showed an unexpected application review. Another case retained a traffic review after a withdrawal request (E274). Two requested load configurations produced single-call reviews (E257). Five groups matched both sessions and eleven groups matched neither. Even the successful groups had only two sessions each. Across 50 turns reaching the model, median controller time was 2,879 ms and p95 was 4,300 ms. The two privacy checks blocked input before inference. These observations informed subsequent changes. Do not count repeats as unseen.

A separate on-device development probe misread a negated deletion as a request to review removal. The native confirmation boundary remained intact. The on-device adapter now checks for a veto before proposing a single deletion or send. Negation, conditional language and mixed requests still need independent review. A wrong proposal is a language failure even when the user cancels it.

**Withheld reserve.** A later [first attempt on 286 different sessions](../Tests/ConversationEvaluation/reserve-first.json) matched 121 sessions (42.3%) and 160 of 338 turns. Only 9 of 52 multi-turn sessions matched all turns. The 13 privacy checks blocked before inference. The remaining 325 turns took 1,350 model calls, with median controller time 2,829 ms and p95 4,733 ms. Other development checks ran concurrently for part of the trial. The host recorded no request dispatch, receipt, workspace mutation or editor change. No approvals were possible in this evaluation.

The [style labels](../Tests/ConversationEvaluation/REGISTER.md) describe the text. They say nothing about the person writing it. The last two columns exclude sessions blocked before inference.

| Reserve wording | All sessions matched | One model turn | Multiple model turns |
| --- | ---: | ---: | ---: |
| Complete sentences | 69/167 | 53/139 | 4/16 |
| Conversational | 26/66 | 22/37 | 4/29 |
| Fragments | 13/28 | 12/23 | 0/4 |
| Shorthand | 13/25 | 12/22 | 1/3 |

Six groups had zero strict matches in 13 sessions each. These covered corrections, ordered tasks, expected status edits, changing subjects, unrelated requests and withdrawal. Twelve unrelated turns produced prose that could not be graded for usefulness. E090 and E098 produced unexpected application reviews where a choice was needed. The broad review flag includes navigation. Across all groups, a wrong review could survive a cancellation, refer to the open tab instead of the item discussed, or suggest running an original request instead of its copy. E139 and E261 proposed the DELETE method without a corresponding request. E231 and E248 showed traffic reviews for read-only tasks. Count a wrong proposal as a failure even when local approval prevents execution.

The pilot and reserve used different development binaries. Each report pins the executable, data and evaluator by digest. The system model revision and power conditions were uncontrolled. These results describe those runs on one Mac. They cannot be combined to qualify one build. Both sets are now regression cases.

**Safeguards after the reserve.** Method edits now require the proposed method in the current message, independently of request and collection titles. The validation applies to all providers and to individual and ordered edits. The token alone cannot establish intent or rule out negation. The Apple adapter checks pending review withdrawal separately, compares proposed traffic with configuration and previous outcomes, and checks sensitive ordered steps for a veto. A prior role cannot become a collection noun that silently selects the open tab. Looking up settings clears the prior collection reference. The controller retains already displayed facts if the provider continuation fails. The external fixtures exercise this failure during a pending review and still require a separate approval.

**Initial paired sample, 28 December.** The [four-style comparison](../Tests/ConversationEvaluation/PAIRED.md) matched 13 of 36 sessions and 20 of 44 turns on executable `68c7b96c2823`. Only three of eight longer sessions matched. Reading the current request and reviewing a collection run matched across all four styles. The remaining seven tasks missed at least one style. Complete sentences matched 3/9, conversational wording 4/9, shorthand 3/9 and fragments 3/9. Median controller time was 3,003 ms and p95 was 4,090 ms across 43 model turns. The temporary raw report was lost between sessions. These figures come from the first observed summary. The review replay was interrupted before its results were collected. Later attempts on either set are regressions.

### Results on the revised controller

On 29 December the isolated Apple tests used DEBUG executable `42ad961786a7`. The Workbench result regression retrieved the exact failed check even behind a later result for another request. A fresh conversation, another request, a different revision and a server override could not reuse it. All three external fixtures kept the local answer, cleared the earlier collection subject and retained the original pending review when the model returned invalid follow-up data.

**First attempt on new wording.** A [separate author and new sample](../Tests/ConversationEvaluation/transfer-first.json) supplied 24 sessions across eight tasks and three styles. This build matched 9 of 24 whole sessions, 13 of 30 turns and 1 of 6 multi-turn sessions. Standard wording matched 4/8, casual wording 3/8 and limited wording 2/8. All three collection lookups matched. Request lists, repeated runs and the inspect-then-edit sequence had zero complete matches. Two of three recorded-response questions matched. S021 proposed traffic for a method change. S018 retained a pending run on withdrawal. S006 asked for a send target during an inventory question. No change or traffic was approved. Across 138 model calls, median controller time per turn was 3,240 ms and p95 was 4,605 ms. Concurrent local checks may affect timing. The samples are small and use synthetic English.

**Known wording replay.** The [paired rerun](../Tests/ConversationEvaluation/paired-replay.json) matched 20 of 36 sessions, 26 of 44 turns and 5 of 8 multi-turn sessions. Individual styles matched 6/9 complete sentences, 7/9 conversational, 4/9 shorthand and 3/9 fragments. Reading the current request and setting an expected response code matched in all four styles. None of the four requests to copy a named item reached the intended review. Four incorrect turns had pending traffic reviews, two during repeat setup and two during timeout correction. The pack had already informed development. Keep these scores separate from the new sample.

**Review and cancellation replay.** The [selected 68 sessions](../Tests/ConversationEvaluation/review-replay.json) were chosen because a prior run missed a turn with an active review or a withdrawal. Of those, 26 sessions, 53 of 101 turns and 16 of 33 longer sessions matched. Eleven of 15 withdrawal turns correctly dismissed the proposal. On 25 missed turns there was an active traffic review, which could be an earlier proposal. Three guarded cases (E082, E090 and E098) showed unexpected application reviews. E231 retrieved the failed check. E261 showed the requested expected-status changes. E139 returned an error instead of inventing an HTTP method. These are targeted regressions, unsuitable for estimating ordinary usage.

**Live walkthroughs.** Six of seven Apple walkthroughs passed. From Home, with saving paused, the original five-turn thread kept the collection and request replies visible, showed their names and GET method, and stopped at the correct native deletion handoff. Other passing runs covered keyboard input, the 69-action catalog, named edits, stale TLS review, Help, JSON and the expected one and four approved loopback requests. The language walkthrough stopped when Apple declined the final named collection operation. Record that as a failed interaction, even though a refusal cannot dispatch traffic.

### Initial baseline

An [independent fixture](../Tests/RillIntelligenceTests/ProviderParityTests.swift) used only the public interface. The local and external variants returned equivalent proposals in seven cases. Host checks rejected missing, mismatched and reused grants and prevented an external adapter from expanding its traffic permissions. The synthetic provider exercised the shared validation and review path. It supplies known outputs and cannot establish language quality. The Apple device walkthroughs ran against isolated example data. The initial generated schema produced invalid extra fields. Disjoint typed actions now constrain the schema. On a subsequent run, the collection and workspace guide prompts still produced rejected proposals. The one-word send prompt opened Help instead of asking for a target. A separate live typing trial repeated the preceding response to a follow-up. No traffic was approved in these checks. Preserve these failures in the evaluation record.

### Evaluation before the tool feedback revision

These walkthroughs predate the tool feedback loop. The earlier Apple adapter selected a goal from the allowed capabilities and used constrained arguments for that goal. The chat controller and the Mac app used the same provider registration and development opt-in. These trials use synthetic workspaces. Named requests can require choosing an item in the local picker. Providing the model with a name does not grant access to a workspace inventory.

Early iterations of the on-device preview confused requests with collections, missed named targets and misinterpreted some greetings, TLS changes and collection creation prompts. After revising goal selection and argument constraints, all six live Apple walkthroughs passed together twice on an Apple M5 Pro with macOS 27.3.1 and Swift 6.4.4. The second run followed formatting. The walkthroughs covered the following behavior.

- Typing a question about HTTP 404 and asking how to troubleshoot it kept the prior status in context. A separate conversation followed a workspace guide into step two, reviewed a JSON edit, applied it and stopped for approval before a run.
- Scope and language checks covered ambiguous targets, closed requests, mixed origins, collection creation, stale TLS changes, appearance, inventory and local mocks. Some trials included an explicit choice from the local picker.
- The two receipt checks observed exactly one and four approved loopback requests respectively. Follow-ups did not repeat a send. The collection run excluded unfiled requests.

These are development cases used during iteration. They do not measure accuracy on held-out inputs.

The synthetic OpenAI Responses and Google Gemini Interactions transports exercise request construction, header and model selection, disclosure, credential isolation, incomplete and unsafe replies, cancellation and error mapping. Both hosted adapters accepted a proposed TLS profile named in the current message and rejected an earlier name supplied only by history. The IBM fixture uses an isolated executable with a disposable home directory. A separate UI walkthrough checks the Settings tabs, activation, cancellation, single-use sharing and the opt-in history switch. Each adapter also returned a run proposal, stopped for local approval and retrieved a receipt after exactly one approved loopback GET. The hosted adapters exercised interruption while waiting for a reply. Revoking the settings restored the exact draft. A separate delayed dispatch check retained the uncertain outcome locally without replaying the request. History tests verified that pausing, resuming, clearing or deleting a conversation cannot restore a late submission. No credentials or live external services were used. [Run the live checks](ASK-RILL.md#test-a-live-provider-on-your-mac) on authorized accounts before drawing conclusions about account access, model availability or interpretation quality.

The [architecture](ARCHITECTURE.md#ask-rill) describes the adapter contract. Registering a provider does not qualify it. The [testing guide](TESTING.md#help-and-chat-walkthroughs) separates scripted workflows and on-device trials. Do not infer accuracy from the number of input fixtures.

## CLI timing sample

On an Apple M5 Pro with 24 GiB, macOS 27.3.1, the arm64 release CLI built with Swift 6.4.4 was compared with the archived 1.1.0 executable. Each fresh process ran 24 sequential loopback requests, alternating GET and JSON POST with variable expansion. Thirty warm triples rotated all six possible orders of the three conditions.

| Condition | Median | p95 | Worst | Highest peak RSS |
| --- | ---: | ---: | ---: | ---: |
| 1.1.0 | 28.349 ms | 47.001 ms | 57.984 ms | 18.344 MiB |
| 1.2.0, evidence off | 27.817 ms | 42.486 ms | 53.117 ms | 17.312 MiB |
| 1.2.0, evidence on | 27.793 ms | 62.968 ms | 76.360 ms | 17.375 MiB |

All 2,160 timed sends matched in bytes, order and count. Parsed standard output matched. With evidence enabled, standard error carried 24 attempts and 24 findings per run. The higher p95 with tracing warrants a repeat under controlled conditions. Other builds and desktop tests ran concurrently, power and caches were uncontrolled, and the earlier compiler was unverified. These measurements do not establish a speedup or satisfy the performance gate.

## Before release

- Run the complete fixed suite on each proposed configuration. Freeze model, adapter, locale, hardware and supported features. Evaluate at least 300 separate held-out sessions for each, with two independent reviewers and the [published scoring rules](ROADMAP-1.2.0.md#how-to-score-a-phase).
- Measure matched latency, memory, energy, correctness and dispatch counts. The one-off CLI measurements above include process startup and do not measure interactive latency.
- Complete the four-week trial with 12–18 practitioners, including abandonments and safety failures. Verify keyboard and assistive technology workflows and recovery on disposable prior-version workspaces.
- Follow the [current release procedure](RELEASE.md#prepare-the-revision) on the exact revision. Require the GitHub Actions checks, local Mac build and tests, and distribution verification. Keep production configurations disabled until their gates pass.
