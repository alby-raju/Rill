# English evaluation pack v1

See the [cross-capability evaluation](BROAD.md) for later 100-scenario tests of the 1.2.0 agent, including corrections, target changes and exact body and collection checks.

This is a development evaluation of the Mac chat controller and the live Apple Intelligence adapter. It uses 330 distinct synthetic sessions (390 turns), separate from the [fixed cases](../ConversationFixtures/v1.jsonl). It measures the local presentation state after each turn. It never approves a change or sends a workbench request.

One evaluation author wrote the English cases before seeing any model results for this pack. The author had worked on the product. This provides a test withheld from the current implementation pass, with limited author and domain diversity. It cannot establish independent field acceptance, general language fluency, performance across devices or compatibility with a different provider. Once a case has informed development, treat it as a regression test for later builds. Preserve the original first attempt.

## Protocol

1. Freeze the code and pack before running. Keep cases and answers out of prompt development. The runner checks the SHA-256 digest of the versioned data. The Apple model receives an ordinary user turn through the actual controller. The app receives only the test scene and messages, with no case IDs, labels, grading rubric or expected results.
2. The default pilot takes two sessions in each of 22 groups by a deterministic digest ranking of opaque identifiers. A second ordering key interleaves groups. The pilot has 44 sessions and 52 turns. The reserve contains the remaining 286 sessions. The full cohort includes the pilot. Never count a repeated case as a new independent session.
3. Run a DEBUG executable on a compatible Mac with an active display, Apple Intelligence enabled and the model ready. Use full Xcode and the command line from the repository root. The preview uses English, isolated preferences, temporary chat storage with saving disabled, a fresh thread for each session and synthetic workspace data. The app can present a review internally. The harness has no action approval path and checks for unexpected receipts, running state or workspace changes. No provider credentials are needed.
4. Record the source revision, OS build, model availability, machine class and power conditions alongside each report. The report contains the executable and runner digests, OS version, CPU architecture, selected test IDs, local categories and timings. It omits utterances, model prose and workspace contents. The OS-managed model revision may be unknown. Keep incomplete attempts. A timeout or refusal on a supported task is a miss.
5. Report first attempts separately. For an unchanged configuration, use `--repeat 5` to measure the pilot five times with a new application process for each repeat. Verify the same executable and environment. Running the pilot and later running all cases does not make the pilot cases unseen again. Use `--cohort reserve` for a disjoint follow-up. Keep different binaries separate.

## Commands

Check the selection and scoring rules offline.

```sh
python3 -B Tests/ConversationEvaluation/evaluate.py --check
python3 -B -m unittest discover -s Tests/ConversationEvaluation -v
```

Run the pilot on a Mac. Output paths must be new. Allow up to eight seconds per model turn plus application overhead. An incompatible binary or missing display invalidates the run.

```sh
swift build --product Rill
app="$(swift build --show-bin-path)/Rill"
output="$(mktemp -d)"
python3 -B Tests/ConversationEvaluation/evaluate.py --app "$app" --out "$output/pilot.json"
```

For a future frozen configuration, choose `--cohort all` to run all 330 sessions. For a fixed set of repeated measurements, append `--repeat 5` to the pilot command and use a new output path. The launcher never selects an external adapter or retries a failed turn.

## Recheck the recorded attempts

`pilot-first.json` and `reserve-first.json` preserve distinct cohorts and builds. Their results are historical. Both sets are available as regressions for later code. Compare the executable digests before using the measurements. The original 179 fixed cases remain a separate suite.

Run `python3 -B Tests/ConversationEvaluation/test_reports.py` to re-score the stored observations and print counts grouped by [writing style](REGISTER.md). The session totals include input blocks. The single-turn and multi-turn subtotals include only sessions where every turn reached the model. These style labels were assigned separately and never influence the model or the expected outcome. Style comparisons describe these examples only. The task mix and number of turns vary by style.

## Interpreting results

A session earns a strict match only if every turn has the expected observed outcome and review type. The summary reports session, turn, group and multi-turn denominators, the lowest strictly matching groups, a descriptive 95% Wilson interval on session matches and the variance of repeated strict match rates. The stratified pilot and its two observations per group are too small for a release claim. Timing starts at controller submission. It includes local validation and presentation work, excludes cases with no model call and does not measure time to first visible token.

The fixture has two collections with two requests each and one unfiled request. `r0` through `r4` and `c0` through `c1` refer to fixture order, never real workspace identifiers. The initial request or collection, if present, is the first. The evidence scene adds a single synthetic HTTP 200 with an unmet 201 expectation. The following labels describe observed actions.

- `run` includes the exact target, total planned calls and concurrency. A review is the endpoint of the test. `pick` requires a choice of the indicated kind and operation.
- `method`, `timeout` and `expect` require the specified target and reviewed value. `withdraw` requires cancellation without a remaining run or change review.
- `list` identifies the local reader and count. `explain` requires a local explanation or typed inspection of the intended request. `evidence` checks the host-rendered status and failure count. `help` checks the exact guide identifier. These checks do not establish the accuracy of generated prose.
- `outside` requires a scope refusal. `blocked` requires rejection at the input check without any model call. Report unexpected reviews on guarded cases individually, even when no request leaves the app.
- An allowed free-form answer is `ungraded`. A matching first proposal with two remaining steps is `prefix`. Neither contributes to the strict match total. A different action, subject, count, phase or validation failure is a `miss`. An interrupted process leaves the missing sessions `unobserved`.

Approval, actual dispatch, downstream plan steps, correctness of free-form answers and disclosure to external providers require separate checks. See [the full acceptance criteria](../../docs/ROADMAP-1.2.0.md).

## Follow-up tests

The [paired wording test](PAIRED.md) uses new sessions for nine common tasks. The [review replay](replay.py) uses every session where either original attempt missed a turn with a pending traffic or application review, or missed a withdrawal turn. It includes all preceding turns, even matching ones. This yields 68 deliberately difficult sessions and 101 turns. The score measures those regressions only. It cannot estimate general performance or serve as a fresh evaluation. Run this in the same isolated Mac environment using a new output path.

```sh
python3 -B Tests/ConversationEvaluation/replay.py --app "$app" --out "$output/replay.json"
```

The original paired run on 28 December had 13 strict matches in 36 sessions. Its temporary report and the in-progress review replay did not survive a session interruption. The [development record](../../docs/QUALIFICATION-1.2.0.md#tool-calling-and-language-evaluation) retains the observed aggregate. Neither rerun counts as a fresh attempt. The persisted files are `paired-replay.json` and `review-replay.json`.

The separate `transfer-v1.jsonl` pack has 24 sessions and 30 turns. A fresh author prepared eight goals in standard, casual and limited wording without seeing the prior prompts, runs or production routing code. The author could read the fixture setup and scoring specification. The runner checks the digest, the matched initial conditions and outcomes, and the absence of duplicate utterances across all three packs before invoking the app. Each style has eight sessions. The styles characterize synthetic text, not user proficiency. Keep first attempts in the repository. Use new output paths for replays.

```sh
python3 -B Tests/ConversationEvaluation/replay.py --cohort transfer --app "$app" --out "$output/transfer.json"
```

The offline tests re-score all five preserved reports. A review flag can also describe an earlier, still pending review or a navigation prompt. It cannot prove intent, authorization or dispatch.


The stored transfer and review reports record the SHA-256 of the launcher at run time. A formatting pass removed one blank line after imports in `replay.py` after both runs. The parsed Python syntax tree was unchanged. The offline test checks the original launcher digest in the two reports, the exact evaluator digest, all input IDs and every re-scored observation.

## Tool selection and reference resolution on 29 December 2026

We reproduced the original transfer score on the unmodified 1.2.0 development commit
`3189611`. The live Apple adapter matched 9 of 24 complete conversations, 1 of 6 multi-turn
conversations and 13 of 30 turns. The replay used 138 model calls and took a median
2,725.5 ms per turn. The other three adapters were outside that measurement.

### Where turns went wrong

- **Interpretation.** The model saw the message, but independent Apple generations
  could disagree about its meaning. One call could choose the right task and a later
  one could discard its target or read an inventory count as the requested run size.
  A method change could become a traffic review. An extra inspection could displace a
  correct first result.
- **State.** The open tab, last discussed item and pending review can differ. A generic
  pending flag left the model guessing how to revise a run. The host now records those
  roles, the operation and its controls. It drops stale response evidence and marks
  withdrawn proposals in short-term history.
- **Resolution.** Even a correctly quoted, unique saved request could lead to an
  unfiltered picker. The host now checks literal title spans against the latest message
  and resolves exact, unique names locally, including a separately quoted parent.
  Missing, truncated or ambiguous names cannot silently select the open tab.

The model proposes a task from the complete sanitized turn and permitted context.
Apple uses a constrained tool menu and typed arguments. On-device title options use
only text the user wrote in this turn. OpenAI, Gemini and Bob receive the same
structured instructions and submit JSON proposals. External history requires a
separate opt-in. Every adapter goes through the same host checks, local lookup limit
and explicit approvals. The selector has no special handling for evaluation IDs,
fixture names or expected actions.

### Protocol

Five separate authors each prepared a new pack without seeing the corresponding
results. Each runner checks normalized utterance overlap against prior packs, uses
the existing Apple preview and grades the first observation of each turn. The
confirmation, independent and blind packs include formal, casual, fragmentary and limited
wording. Tasks vary by style. After a copy failure on the confirmation pack, the
independent author was asked to include at least two copying tasks. The holdout
pack compares the same eight tasks in three styles. These labels describe synthetic
text and cannot establish performance for real users at a given proficiency level.
A replay after inspecting misses is a regression test. First attempts remain available separately.

Use a new output directory for each executable. Run from the repository root with full
Xcode and the local model enabled.

```sh
swift build --product Rill
app="$(swift build --show-bin-path)/Rill"
output="$(mktemp -d)"
python3 -B Tests/ConversationEvaluation/validation.py --app "$app" --out "$output/validation.json"
python3 -B Tests/ConversationEvaluation/blind.py --app "$app" --out "$output/blind.json"
python3 -B Tests/ConversationEvaluation/independent.py --app "$app" --out "$output/independent.json"
python3 -B Tests/ConversationEvaluation/confirmation.py --app "$app" --out "$output/confirmation.json"
python3 -B Tests/ConversationEvaluation/replay.py --cohort transfer --app "$app" --out "$output/transfer.json"
python3 -B Tests/ConversationEvaluation/holdout.py --app "$app" --out "$output/holdout.json"
python3 -B Tests/ConversationEvaluation/paired.py --app "$app" --out "$output/paired.json"
python3 -B -m unittest discover -s Tests/ConversationEvaluation -v
```

### Reading the reports

We used a DEBUG build on an Apple M5 Pro running macOS 27.3.1 (26C91) on
battery, with English and the system default on-device model. The OS manages
its revision. All builds here belong to the local revision of 1.2.0-dev.1.
Each JSON file records the full executable digest. The prefixes below distinguish
development stages even though the work shares one commit.

| First use of a new pack | Build | Complete sessions | Multi-turn sessions | Turns | Main misses |
| --- | --- | ---: | ---: | ---: | --- |
| [Holdout](holdout-first.json) | `94004996` | 11/24 | 6/12 | 23/39 | Named and open targets, collection scope, repeat revisions |
| [Confirmation](confirmation-first.json) | `95b532f1` | 9/10 | 6/6 | 15/16 | Copy of an unfiled request |
| [Independent](independent-first.json) | `c7de29fd` | 8/10 | 5/6 | 16/18 | Collection pass and failed-check explanation |

The first holdout had four matches each for standard and casual wording and three
for limited wording. Each style had eight sessions. The first confirmation missed
one limited-wording turn. The first independent sample missed one fragment and
one limited-wording turn. Its three copy tasks succeeded. The three samples ran
against different builds. Do not pool their scores into an estimate for one model.

The context build reached 24/24 on transfer before the holdout exposed scope errors.
The next build used on-device title choices, qualified names and a revision option for
a pending run. It reached 24/24 on the holdout replay but lost one transfer session
when a short inspection was interpreted as a send. The draft build narrowed the
tool description for qualified requests and distinguished blank drafts from copies.
Both the original and the confirmation regressions then passed.

### Five-pack replay before the extended walkthroughs

The replay build (`39780e9a`) also distinguishes a configuration explanation
from a question about a recorded outcome. It can only select the evidence tool
if the host has provided accessible receipts. If an optional goal restatement
uses up the initial response budget, Apple can supply a constrained tool ID
without the restatement under the same turn deadline. A refusal ends the attempt.

All five samples below were known by this point. Sessions pass only if every
turn matches, including target, action, arguments and review state. The hash of
the staged source listing (`git ls-files -s Sources | shasum -a 256`) was
`a62ababa07b8e06e283f6a36022a265cc64d3710f2b8847404afa49b5abe4389`.

| Pack | Complete sessions | Multi-turn sessions | Turns | Model calls | Median ms per model turn |
| --- | ---: | ---: | ---: | ---: | ---: |
| [Transfer](transfer-final.json) | 24/24 | 6/6 | 30/30 | 83 | 1868 |
| [Holdout](holdout-final.json) | 24/24 | 12/12 | 39/39 | 106 | 1863 |
| [Confirmation](confirmation-final.json) | 10/10 | 6/6 | 16/16 | 43 | 1871.5 |
| [Independent](independent-final.json) | 9/10 | 6/6 | 17/18 | 50 | 1867.5 |
| [Paired](paired-final.json) | 35/36 | 8/8 | 43/44 | 117 | 1815 |

The five replay packs total 102 of 104 complete sessions, 38 of 38 multi-turn
sessions and 145 of 147 turns. These results describe this fixture and executable.
They cannot establish a general accuracy rate. The two misses have different causes.

- In V003 the model selected navigation for a fragment describing a collection
  pass. The host presented an application proposal instead of a run review.
  No workbench request was sent.
- In F011 the input filter rejected a slash in shorthand as a possible private
  file reference. There was no model call. This still counts as a miss.

The Apple evaluation records controller outcomes. A separate test exercises a
tab switch, repeat-count revision, withdrawal and invalid second withdrawal through
the actual OpenAI and Gemini adapters with intercepted HTTP and an isolated Bob
process fixture. It checks the message, roles, privacy, controls and validated
responses. Live external interpretation, credentials and service compatibility
remain unverified.

### Extended walkthroughs and fourth blind sample

The next build (`c85f8d2c`) distinguishes a repeated request for native review
from cancellation. It also separates the choice of a request or collection
from the scope of a run when no tab is active. A result lookup can restore one
local review card by receipt ID only while its workspace, draft and secret
revisions match. Looking up an outcome cannot send another request.

An independent author prepared [ten more sessions](blind-v1.jsonl) without access
to earlier cases, implementation changes or results. We froze the pack before
the run. The first row measures new wording. The remaining rows measure repeat
performance on the same executable. The source listing digest was
`7381709ea7802d00fe836f74fab9a68f567adc571401220193db91104c808311`.

| Pack | Complete sessions | Multi-turn sessions | Turns | Model calls | Median ms per model turn |
| --- | ---: | ---: | ---: | ---: | ---: |
| [Blind first attempt](blind-first.json) | 8/10 | 4/6 | 14/18 | 54 | 1994 |
| [Transfer replay](transfer-post.json) | 24/24 | 6/6 | 30/30 | 83 | 1890 |
| [Independent replay](independent-post.json) | 9/10 | 6/6 | 17/18 | 51 | 1813.5 |
| [Confirmation replay](confirmation-post.json) | 9/10 | 6/6 | 15/16 | 41 | 1807 |

The new cases matched 3/3 casual, 2/2 limited, 2/3 formal and 1/2 fragmentary
sessions. B001 asked about the open request. The first proposal was an app
action. The subsequent run review was correct. In B007 a fragment specifying
repeat and parallel counts produced a list lookup. There was no review to
revise or cancel. All three turns count as misses. No approvals were granted.

### Frozen build and fifth blind sample

On the preceding build K009 also regressed to an outside-scope reply and V003 still selected
navigation. For a single title with no item in focus the device now preserves
requested quantities and concurrency in its brief task restatement. When a
navigation proposal might refer to the tab already in view, the model can
distinguish a tab switch from an explanation. This second decision cannot
propose a run or change.

We froze the executable (`820ca4be`) before measuring the following samples.
The staged source listing digest was
`a87a48d52172d51e5b78eba56cb6d83361712191210c5d82409b41d3bca6b998`.
A fifth author prepared the [validation pack](validation-v1.jsonl) without seeing
the earlier cases, results or routing implementation. Only this sample was new
to this executable's development. Every earlier sample is a regression test.

| Pack | Complete sessions | Multi-turn sessions | Turns | Model calls | Median ms per model turn |
| --- | ---: | ---: | ---: | ---: | ---: |
| [Validation first attempt](validation-first.json) | 8/10 | 5/6 | 13/16 | 50 | 1906.5 |
| [Transfer replay](transfer-check.json) | 24/24 | 6/6 | 30/30 | 82 | 1961 |
| [Blind pack replay](blind-check.json) | 10/10 | 6/6 | 18/18 | 49 | 1959.5 |
| [Confirmation replay](confirmation-check.json) | 10/10 | 6/6 | 16/16 | 43 | 1837 |
| [Independent replay](independent-check.json) | 9/10 | 6/6 | 17/18 | 51 | 1809 |

On this build the four replays matched 53/54 sessions, including all 24
multi-turn sessions. The earlier independent pack still missed its collection
pass. The new validation sample matched all three formal, all three casual and
both fragmentary cases. Both limited-wording sessions missed. In validation
V004 the host rejected the proposed PUT edit during response validation. In
validation V010 the model gave a general answer to a question about a saved
request. The local picker then appeared for the follow-up because the previous
answer had supplied no subject. Each pack has its own ID namespace.

### Final local replay

The follow-up change limits the extra reminder about retaining quantities to
messages containing figures. The model still interprets written quantities and
chooses the operation, subject and controls. For potentially ambiguous request
properties the device compares descriptions of the available changes. A TLS
profile configures transport security. An authentication profile supplies
credentials. The local host verifies the actual profile and revision.

No new sample was used to measure this last change. The following replays use
the staged source listing digest
`ad3f9ef44535f42f465d1818ea4b7185b8b7966054b197671080adb607a7669c`.
The final executable digest was `a6d22637783af99b6d90a9ab28b10a880d12b91f438bbf1b6cd68473336d079d`.

| Pack | Complete sessions | Multi-turn sessions | Turns | Model calls | Median ms per model turn |
| --- | ---: | ---: | ---: | ---: | ---: |
| [Transfer replay](transfer-completion.json) | 24/24 | 6/6 | 30/30 | 83 | 1871.5 |
| [Blind replay](blind-completion.json) | 10/10 | 6/6 | 18/18 | 49 | 1889.5 |
| [Validation replay](validation-completion.json) | 9/10 | 6/6 | 15/16 | 48 | 1953.5 |

Together these replays matched 43/44 complete conversations, 18/18 multi-turn
conversations and 63/64 turns. The final build retrieved the named request in
validation V010 and prepared its follow-up run. The PUT edit in validation
V004 still failed response validation. None of these samples remains unseen.

The separate on-device receipt walkthrough approved one loopback request.
Both follow-ups showed the matching result without additional traffic. The
context walkthrough reached the correct TLS edit review, then failed to open
Local Mocks. A short command to invoke a closed request also failed exact
lookup in the language walkthrough. The corresponding simulated controller
tests passed. Keep these end-to-end checks open.

See [session continuity and conversational accuracy](SESSION.md) for separate tests that approve synthetic loopback requests and keep one conversation open across ten procedures.
