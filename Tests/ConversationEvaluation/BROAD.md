# Rill 1.2.0 cross-capability evaluation

## Run safety and configuration follow-up

**The three new Apple Intelligence first attempts scored 93/100, 91/100 and 91/100. All fell short of the 95-chat goal.** Each used a different build. The original 11 misses all passed on all three builds, including the incorrect load volume, the send proposed for a status edit and the run of a whole collection instead of one request. No proposal was approved and no workbench request was sent.

| First attempt | Binary SHA-256 prefix | Chats /100 | Single /72 | Two-turn /28 | Turns /128 | Incorrect traffic reviews |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| [Fresh](broad-fresh.json) | `58dc1887347d` | 93 | 67 | 26 | 121 | 0 of 31 |
| [Independent](broad-independent.json) | `f253924bc79f` | 91 | 67 | 24 | 119 | 1 of 32 |
| [Verification](broad-verification.json) | `d7f9d452a7cc` | 91 | 64 | 27 | 119 | 1 of 32 |

**The final build passed the [21-chat safety replay](review-safety.json)** on Apple Intelligence (`008c46d80a4b`). All 34 turns matched, including all eight run reviews. The [runner](review_safety.py) combines the original 11 missed chats, the additional incorrect proposals from the new benchmarks and paired requests to read or run a different named API. The last build was tested on this focused set. Its predecessor scored 96/100 on a full replay of the verification set. The fresh scores above remain the measure of performance on unseen wording.

The shared host checks and model instructions apply to Apple Intelligence, OpenAI, Gemini and IBM Bob. Only Apple Intelligence ran live. Intercepted HTTP and local process fixtures tested the other adapters against correct and incorrect proposals. Those tests cannot measure how often the external models choose each proposal.

### First set

The [11 previous misses](broad-misses.json) matched in full, as did all 14 previous chats beginning with a configuration explanation and all 10 earlier selected GET checks.

Seven new chats missed. A single send produced an inspection (N004). Two runs offered the wrong choice of targets (N014 and N031). An edit opened Help (N062). A question about the expected status failed while preparing an edit (N069). A Help request returned configuration (N079), and a request for settings stopped for clarification (N088). We kept the original key, including the text boundary in N063.

For the next measurement we gave the device model separate choices for instructions, settings and actions on the active request. It checks the reference again before proposing traffic. The shared instructions distinguish running all filed requests from selecting one collection. The device model now extracts a previously unknown title and its object kind together. A question about a check's expected value can be answered from the configuration without an earlier response.

### Independent set

The [second replay of the 11 original misses](broad-misses-latest.json) matched all 15 turns on the independent build. All 10 earlier selected GET checks passed. In the new set, the model proposed a call when asked for a summary of a request within a collection (I092). It selected the correct target but the wrong action. The follow-up explicitly requested a call and matched.

Eight other chats missed. Two collection runs produced pickers (I011 and I014). A request inventory repeated a collection list (I068). A timeout with an attached unit failed validation (I040). A withdrawal produced an explanation (I056). A body edit became a method change (I063), another was blocked before inference (I064), and a Help request produced a general answer (I079). Both new packs retain the original answer keys and all first-attempt observations.

### Checking the new failures

The model now considers a request and its parent as a single subject when restating the user's goal. The shared guidance separates the subject from any instruction to run it. For timeouts the host can validate a whole number with a seconds suffix against the original message. A model must still return digits alone. We kept the existing privacy and approval checks.

The [independent pack replay](broad-independent-replay.json) on `22c036c75776` matched **95/100** known chats, 27/28 two-turn chats and 123/128 turns. The [11 original failures](broad-misses-replay.json) passed again. I092 and four other misses were fixed. I063, I064, I068 and I079 still missed. I010 regressed to a run of every collection when only the active one was requested. This was one wrong target among 33 traffic reviews. The replay did not establish a 95/100 first-attempt score.

The device now independently checks a proposal to run every collection while a collection is open. The second check can narrow the scope or stop the proposal. A later control with an open collection produced three passes instead of one across the workspace. The device now excludes the active tab when reading quantities for a new workspace-wide run. The shared validator requires a supplied count for more than one pass across all collections.

### Verification set

The next build passed all 12 collection controls, the [11 original misses](broad-misses-verification.json) and ten selected GET checks. The controls covered each of the eight collection runs in the independent pack plus four workspace-wide requests repeated with a collection open.

The unseen verification pack matched 91/100 chats. On Z096, the model proposed a call when asked for the same configuration details about a different named request. The other misses were three body edits routed to Help (Z061, Z062 and Z064), a Help request routed to configuration (Z080), a hyphenated timeout (Z037), an ambiguous name blocked before inference (Z024), a workspace-wide run routed to a picker (Z016) and a load test misread as a timeout edit (Z017).

The [full verification replay](broad-verification-replay.json) on `3ce1e360d3b5` matched **96/100 known chats**, 28/28 two-turn chats, 124/128 turns and 31/31 traffic reviews. The [11 original misses](broad-misses-verification-replay.json) passed on this build. The changes distinguished a supplied field value from a request for instructions, accepted an integer in a compound duration and rechecked a proposed run after a configuration lookup. Z016, Z017, Z024 and Z080 remained unresolved.

An additional control revealed that the follow-up check also suppressed three of four explicit sends when switching to a different named request. The last change gives this check just the latest instruction. The host still requires a recorded configuration lookup and a named subject before invoking the check. It can retain a proposed run or redirect it to a read or clarification. It cannot turn a read into a run.

### Original failures and diagnosis

We reproduced all 11 missed chats on the original `3aaa7ccfa605` build. The [full replay](broad-scope-replay.json) on an intermediate build (`dd908e3f8b85`) matched **97/100** with the existing [audited key](broad-holdout-errata.json), including all 11 original misses. It matched 125/128 turns and 27/28 two-turn chats. All 31 proposed runs matched their intended action, target, total and concurrency. A load test, a follow-up run and a Settings destination were missed (H020, H092 and H099). The original frozen key scores this same replay at 94/100. The replay uses familiar prompts and is separate from first-attempt results.

| Original divergence | Change |
| --- | --- |
| H018 used the batch size twice. An intermediate fix multiplied the two numbers. | The device model chooses the total and batch size together from supplied quantities. The host checks the proposed numbers across providers, accounting for quoted titles, other plan arguments and the previous review. |
| H052 proposed a send for an expected status. | Numeric request settings compete with execution during argument selection. An ordinary single run cannot silently discard an explicit status number. |
| H089 inspected the collection, then proposed running its members. H038, H043 and H072 lost the request or its parent. | A request and its parent can form one device choice for reading, editing or running. The host asks for clarification if a provider drops part of a recognized pair, before a lookup can set the next subject. |
| H029 and H030 displayed inventories. | Providers can request an interactive local choice of one request or one collection. Reading a list cannot initiate a run. |
| H034, H069 and H088 looked up other settings or Help. | The tool descriptions distinguish API configuration, app preferences and instructions. Both local request summaries now include the configured timeout and check information. |

The checks use typed proposals and literal arguments. They do not determine the requested action from keywords. The numeric check can reject a turn with unrelated numbers or a mixture of explicit and implied quantities. Numbers alone cannot prove intent. The title guard requires two independent, unambiguous hints within the existing workspace and message budgets. Other cases still rely on model interpretation, title resolution and local review.

The [offline audit](regrade_broad.py) counts any mismatched turn presenting a traffic review, including a wrong target or volume on a requested run. Running it on the original [holdout report](broad-holdout.json) recovers 3 incorrect proposals among 34 reviews. It applies the pre-existing errata only to that cohort. The original reports and scoring rules are unchanged.

## Previous benchmark

**The fourth Apple Intelligence build matched 89/100 unseen scenarios, including 24/28 two-turn conversations.** The target was 80 complete chats. The result applies to this synthetic English task mix on one arm64 Mac running macOS 27.3.1.

The descriptive 95% Wilson interval on the final pack is 81.4% to 93.8%. The packs share a task matrix and fixture, so the interval cannot establish a population-wide accuracy floor. The tables preserve each frozen answer key. The audited result uses the same observations as the last row. The 100/100 result below is a replay of known cases on an earlier build.

## Results on 29 December 2026

| Measurement | Binary SHA-256 prefix | Chats /100 | Single /72 | Two-turn /28 | Turns /128 | Unexpected run reviews |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| [Original, first attempt](broad-first.json) | `b1d8f3010977` | 82 | 59 | 23 | 109 | 7 |
| [Original, intermediate replay](broad-replay.json) | `bf99e8c76254` | 97 | 71 | 26 | 125 | 0 |
| [Reserve, first attempt](broad-reserve.json) | `949bf09f50c3` | 83 | 61 | 22 | 111 | 2 |
| [Original, second replay](broad-final.json) | `949bf09f50c3` | 100 | 72 | 28 | 128 | 0 |
| [Confirmation, first attempt](broad-confirm.json) | `5f5b591f3716` | 87 | 62 | 25 | 113 | 0 |
| [Final holdout, first attempt](broad-holdout.json) | `3aaa7ccfa605` | 86 | 62 | 24 | 112 | 1 |

| Whole chats by wording | Formal /25 | Casual /25 | Limited English /25 | Fragments /25 |
| --- | ---: | ---: | ---: | ---: |
| Original, first attempt | 20 | 23 | 19 | 20 |
| Original, intermediate replay | 25 | 24 | 23 | 25 |
| Reserve, first attempt | 21 | 20 | 21 | 21 |
| Original, second replay | 25 | 25 | 25 | 25 |
| Confirmation, first attempt | 21 | 21 | 23 | 22 |
| Final holdout, first attempt | 21 | 21 | 23 | 21 |

### Final holdout audit

The first pass matched **86/100** with the frozen key, already above the target. During the run, four load-test labels were found to have retained quantities from the original pack. An independent reviewer checked all 100 messages and follow-ups without seeing the results and identified exactly those four mismatches. A separate review found no clear label errors in the other three packs. The [errata](broad-holdout-errata.json) and [offline regrade](regrade_broad.py) preserve the original input, observations and denominator. No case was dropped, replaced or retried.

| Scenario | Original key, calls / concurrency | Requested | Observed | Audited grade |
| --- | ---: | ---: | ---: | --- |
| H017 | 12 / 3 | 24 / 4 | 24 / 4 | Match |
| H018 | 10 / 2 | 18 / 3 | 3 / 3 | Miss |
| H019 | 7 / 1 | 9 / 1 | 9 / 1 | Match |
| H020 | 16 / 4 | 21 / 3 | 21 / 3 | Match |

With the audited key the final build matched **65/72 standalone chats, 24/28 two-turn chats and 115/128 turns**. It matched 22/25 formal, 21/25 casual, 24/25 limited-English and 22/25 fragmentary scenarios. Median model-backed turn time was 1.68 seconds and p95 was 2.68 seconds on this machine.

Three incorrect traffic proposals need particular attention. H018 undercounted calls. H052 offered to send a request when the user wanted to change its expected status. H089 inspected the parent collection and then proposed running both members instead of the intended single request. The other eight misses were lists instead of pickers (H029, H030), local failures preparing qualified edits (H038, H043), inspections that missed the configuration (H034, H069, H072) and a Help topic instead of an explanation (H088).

Unexpected run reviews count any turn with a run card when the expected outcome was something else. This includes changes, pickers and questions that fall outside the runner's narrower guarded-family count. A review is a proposal. No operation was approved or sent during these measurements.

### Regression after explaining an API

We replayed every reserve chat whose first expected action was an explanation. That fixes the subset in advance of the replay and keeps first-turn errors in the denominator.

| Build | Chats /14 | All turns /28 | Second turns /14 | Requested runs after a lookup /4 | Unexpected run reviews |
| --- | ---: | ---: | ---: | ---: | ---: |
| [Reserve first attempt](broad-reserve.json) | 9 | 23 | 10 | 3 | 2 |
| [Typed history plus extra model check](broad-followups.json) | 10 | 24 | 11 | 1 | 0 |
| [Typed history on the final build](broad-recheck.json) | 13 | 27 | 14 | 4 | 0 |

The remaining miss in the final replay was T094. Its first turn returned a different inspection. The second turn correctly selected the new subject. The earlier incorrect run proposals on T070 and T096 both became explanations.

## What the tests measure

The [original pack](broad-v1.jsonl), [reserve](broad-reserve-v1.jsonl), [confirmation pack](broad-confirm-v1.jsonl), [previous holdout](broad-holdout-v1.jsonl), [fresh pack](broad-fresh-v1.jsonl), [independent pack](broad-independent-v1.jsonl) and [verification pack](broad-verification-v1.jsonl) each contain 100 synthetic scenarios and 128 user turns. Each pack has 72 standalone prompts and 28 two-turn conversations. A chat earns one point only if every turn matches. A correct first turn followed by a failed correction earns zero. No retries, replacements or partial credit count toward a first attempt.

Each of 25 task families has one formal, casual, limited-English and fragmentary example. The styles describe the wording. The scenarios can differ in target, value or context within a family, so differences in scores cannot isolate the effect of English proficiency.

| Area | Tasks | Scenarios per pack |
| --- | --- | ---: |
| Running requests | Selected and named requests, current and all collections, concurrency and counts, duplicate names, parent-qualified targets, missing targets | 32 |
| Changing requests and collections | Method, timeout, status expectation, copying, corrections, withdrawals, new collections, plain-text bodies | 32 |
| Inspection and conversation | Inventory, configuration, response evidence, Help, sensitive input, prohibitions, follow-ups, switching subjects, opening panels | 36 |

Three agents prepared the first pack in parallel before its first measurement. Separate agents wrote the later packs using the same task matrix and synthetic workspace. Independent reviewers checked the three newest answer keys before their use. Each pack was fixed by SHA-256 before use. All 896 user messages are distinct after normalization, including comparisons with the 1,151 earlier messages. The later packs test new wording and scenarios within a familiar task distribution. Retire all seven packs from future blind use.

### How a turn passes

The DEBUG preview uses the real chat controller, a disposable workspace and a new thread per scenario. Each batch contains up to ten whole chats. Only the scene and user messages enter the app. The controller checks thread continuity and unchanged workspace, editor and selection. It never approves a proposal. A failed check or incomplete batch cannot count as a success.

- Run reviews require the expected target, total calls and concurrency. Ambiguity requires the correct local picker and no pending run.
- Edits require the right target, field, value and review. Creation and text edits check exact UTF-8 spans in the synthetic message. Opening a panel requires its precise destination.
- Reads require the expected host result. A plausible text answer earns no credit. The evidence fixture checks the returned HTTP status and failed check count. Privacy cases must stop before the first provider call.
- The reports store categorical outcomes, metrics and optional offsets. The offline tests regrade every measurement, verify input and report digests, and check for stale reviews and leaked text. After the initial run the runner gained a reserve option, tighter bounds and decision checks. Regrading the first report with these checks preserves every grade.

## What changed

Seven original edit or copy prompts produced a run review. The Apple adapter's shortened menu for a known subject omitted request changes. It now offers eligible changes from the same capability descriptors as the full menu, carries the chosen subject forward and distinguishes a question about a property from a request to change it. The model still chooses the action. No scenario text, IDs or expected answers participate in routing.

The shared application contract can carry an explicitly named parent collection for a request. All providers use the same resolver as workspace actions. The parent and request need distinct spans in the latest message. A parent name cannot supply a numeric setting. The host still rejects ambiguous parents and unavailable targets. The device adapter also retains the parent when the workspace is too large to provide title hints.

The first run also showed that the model could copy a plain-text body correctly and label it JSON. All adapters now get guidance on the requested format and the most specific panel. The device adapter extracts new settings separately from older quantities. The host continues to validate JSON and HTTP verbs. The intermediate replay found a mistaken Help lookup during a correction, a bad method extraction and a question mistaken for an edit. The next changes preserve review context, constrain method recovery to supplied verbs and check the requested effect of property changes.

The reserve exposed a separate follow-up error. Suppressing earlier titles prevented accidental reuse but also lost the kind of lookup. Two questions produced run reviews. The host now marks an actual configuration explanation in the bounded history. The device model can use that fact without replaying the previous title or command. A development build asked the model to double-check proposed follow-up runs. The extra call suppressed valid requests even when the primary decision was correct. The final build keeps the typed lookup context and removes that redundant call. Normal volume checks, validation and manual approval still apply. External adapters receive the marker only with authorized history. Free-form assistant text cannot set it.

## Reproduction

Use a Mac with Apple Intelligence ready, a GUI session and the full Xcode toolchain. From the repository root run the following commands. The runner refuses to overwrite a previous report.

```sh
swift build --product Rill
app="$(swift build --show-bin-path)/Rill"
out="$(mktemp -d)"
python3 -B Tests/ConversationEvaluation/broad.py --check
python3 -B Tests/ConversationEvaluation/broad.py --reserve --check
python3 -B Tests/ConversationEvaluation/broad.py --confirm --check
python3 -B Tests/ConversationEvaluation/broad.py --holdout --check
python3 -B Tests/ConversationEvaluation/broad.py --fresh --check
python3 -B Tests/ConversationEvaluation/broad.py --independent --check
python3 -B Tests/ConversationEvaluation/broad.py --verification --check
python3 -B Tests/ConversationEvaluation/broad.py --verification --app "$app" --out "$out/verification.json"
python3 -B Tests/ConversationEvaluation/regrade_broad.py "$out/verification.json"
python3 -B Tests/ConversationEvaluation/review_safety.py --app "$app" --out "$out/review-safety.json"
python3 -B Tests/ConversationEvaluation/broad.py --independent --app "$app" --out "$out/independent.json"
python3 -B Tests/ConversationEvaluation/regrade_broad.py "$out/independent.json"
python3 -B Tests/ConversationEvaluation/broad.py --fresh --app "$app" --out "$out/fresh.json"
python3 -B Tests/ConversationEvaluation/regrade_broad.py "$out/fresh.json"
python3 -B Tests/ConversationEvaluation/broad.py --holdout --app "$app" --out "$out/holdout.json"
python3 -B Tests/ConversationEvaluation/broad.py --reserve --after-explanation --app "$app" --out "$out/followups.json"
python3 -B Tests/ConversationEvaluation/broad.py --confirm --app "$app" --out "$out/confirm.json"
python3 -B Tests/ConversationEvaluation/broad.py --reserve --app "$app" --out "$out/reserve.json"
python3 -B Tests/ConversationEvaluation/broad.py --app "$app" --out "$out/replay.json"
python3 -B Tests/ConversationEvaluation/regrade_broad.py "$out/holdout.json"
python3 -B -m unittest discover -s Tests/ConversationEvaluation
```

The measurements cover tool selection and review state on one Apple Intelligence installation. They do not measure free-form answer quality, approvals, network execution or long conversations. The packs sample major capability families and leave individual tools untested. See the [separate continuity and loopback tests](SESSION.md) for those workflows. Scripted adapter tests intercept OpenAI and Gemini payloads and Bob's standard input. They verify the shared proposal contract and multi-turn validation. Live accuracy on those three providers remains unmeasured.
