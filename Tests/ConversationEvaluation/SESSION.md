# Session continuity and conversational accuracy

The [Candidate build](session-candidate-first.json) completed **10/10 consecutive six-turn procedures in one open chat** and all 30 standalone prompts. The same executable matched 19 of 20 additional [edit and send prompts](session-verb-intent-first.json). Together that is **109/110 first-attempt turns** on that build. The [selected GET investigation](#selected-get-investigation) follows up on the missed turn.

The [original 9/24 and 1/6 result](README.md#tool-selection-and-reference-resolution-on-29-december-2026) measured a broader mix of tasks. The new tests concentrate on authenticated requests, edits, recent results and changes of subject. Their scores apply to those tasks on the Apple model.

## First attempts on Apple Intelligence

Each column is a different set of messages on the indicated DEBUG build. Candidate measures the same executable as the final edit and send comparison below. Variation across sets includes different inputs, so these differences cannot isolate the effect of a code change.

| Observation | [Language](session-language-first.json) · `13261f52ed` | [Transfer](session-transfer-first.json) · `2e810a6f40` | [Final](session-final-first.json) · `1c7979aa91` | [Audit](session-audit-first.json) · `d77ba3bfd6` | [Candidate](session-candidate-first.json) · `2d81c88ee1` |
| --- | ---: | ---: | ---: | ---: | ---: |
| Standalone protected call | 9/10 | 9/10 | 7/10 | 10/10 | 10/10 |
| Standalone login | 10/10 | 9/10 | 9/10 | 10/10 | 10/10 |
| Standalone PUT edit review | 10/10 | 9/10 | 10/10 | 8/10 | 10/10 |
| Standalone total | 29/30 | 27/30 | 26/30 | 28/30 | 30/30 |
| Chain step 1 · login | 10/10 | 8/10 | 9/10 | 10/10 | 10/10 |
| Chain step 2 · protected call | 8/10 | 8/10 | 5/10 | 10/10 | 10/10 |
| Chain step 3 · exact receipt | 6/10 | 5/10 | 5/10 | 10/10 | 10/10 |
| Chain step 4 · switch and explain | 9/10 | 9/10 | 10/10 | 10/10 | 10/10 |
| Chain step 5 · indirect run review | 8/10 | 8/10 | 10/10 | 10/10 | 10/10 |
| Chain step 6 · withdraw | 10/10 | 10/10 | 10/10 | 10/10 | 10/10 |
| Continuous turns | 51/60 | 48/60 | 49/60 | 60/60 | 60/60 |
| Complete procedures | 5/10 | 3/10 | 5/10 | 10/10 | 10/10 |
| Longest consecutive complete procedures | 3 | 1 | 2 | 10 | 10 |
| All turns | 80/90 | 75/90 | 75/90 | 88/90 | 90/90 |
| HTTP 200 per approved dispatch | 37/37 | 34/34 | 30/30 | 40/40 | 40/40 |
| Model calls | 254 | 248 | 185 | 171 | 162 |
| Formal cases | 11/11 | 10/11 | 8/10 | 9/10 | 10/10 |
| Casual cases | 9/11 | 8/11 | 8/10 | 10/10 | 10/10 |
| Limited cases | 7/9 | 6/9 | 9/10 | 10/10 | 10/10 |
| Fragmentary cases | 7/9 | 6/9 | 6/10 | 9/10 | 10/10 |

The style rows count a standalone case once and a complete procedure once. HTTP success covers actual sends during scored turns. A missed login may leave an earlier valid cookie in the uninterrupted chat. Only a correct login, protected call and all four follow-ups earn a complete procedure.

### Continuous chat in order

Each cell lists missed step numbers. A check mark means all six passed. The raw reports link each step to its decision and HTTP evidence. The separate prompt sets are [language](session-language-v1.jsonl), [transfer](session-transfer-v1.jsonl), [final](session-final-v1.jsonl), [audit](session-audit-v1.jsonl) and [candidate](session-candidate-v1.jsonl).

| Procedure | Language | Transfer | Final | Audit | Candidate |
| --- | --- | --- | --- | --- | --- |
| 1 | ✓ | 2, 3 | ✓ | ✓ | ✓ |
| 2 | ✓ | ✓ | 2, 3 | ✓ | ✓ |
| 3 | ✓ | 5 | 1, 2, 3 | ✓ | ✓ |
| 4 | 2, 3, 4, 5 | 1, 3 | ✓ | ✓ | ✓ |
| 5 | ✓ | 3 | ✓ | ✓ | ✓ |
| 6 | 3 | ✓ | 2, 3 | ✓ | ✓ |
| 7 | 5 | 1 | ✓ | ✓ | ✓ |
| 8 | 3 | ✓ | ✓ | ✓ | ✓ |
| 9 | 2, 3 | 3 | 2, 3 | ✓ | ✓ |
| 10 | ✓ | 2, 3, 4, 5 | 2, 3 | ✓ | ✓ |

## What counts as a pass

The five session sets contain 450 unique English messages. The focused checks use 130 additional messages, giving 580 in all. Within each 90-message set, the first 30 are separate conversations with ten phrasings per intent. The remaining 60 form **one chat** with ten procedures back to back. The same chat object, window, thread, workspace and cookie jar must survive all 60 turns. The host keeps its normal bounded history and scoped run evidence throughout.

Each procedure starts with login and then access to a protected request. The next four turns ask about the latest protected response, switch to an explanation of another saved request, refer to that request indirectly for a run review, and withdraw the review. Only all six correct outcomes count as one successful procedure. A missed prerequisite can cause several later misses. No turn is skipped, repaired or scored again to improve the result.

- The on-device model receives the ordinary sanitized message, available tools and scoped context. The test controller supplies a synthetic workspace and drives the same submit and review actions as the UI. Expected answers, case IDs and language labels stay outside the app.
- The isolated server accepts the protected request only with the session cookie issued by login. The standalone Home cases start with a manual login, then clear selection, response and chat history. The continuous chat starts with an empty jar. The method cases start on a selected GET request.
- The DEBUG reviewer can approve only exact, unchanged, single-request plans for the fixture's login and protected endpoints on loopback. During the chain it can approve login only on the first turn and the protected call only on the second. The two other proposals, a PUT edit and the indirect run, must remain pending. Neither can send.
- A successful run needs one observed dispatch and an HTTP 200. A result lookup must return the exact previous review receipt and the correct request. Two 200s from the same request are distinguishable. A follow-up run must bind the discussed request. Withdrawal must clear a pending review with no traffic.
- Trace records contain local categories and measurements. Each row includes the subject before and after, decision, failure phase, model calls, lookup count, latency, approval, HTTP status and presence of cookies. No cookie values, raw model replies or private addresses enter the report.

## Reproduction

These packs are now regression material. Use new sealed conversations for future first-attempt scores. The launcher checks every message against previous packs after Unicode normalization, case folding and removal of punctuation and whitespace. The initial and transfer sets use the same request titles. The third, fourth and fifth sets each change all three names. Each set mixes formal, casual, limited and fragmentary English. The style labels are author judgments.

On a compatible Mac, use full Xcode and an active display with Apple Intelligence ready. Choose a new output path for each run. The runner refuses to overwrite an existing measurement.

```sh
swift build --product Rill
python3 -B Tests/ConversationEvaluation/session_language.py --cohort candidate --check
python3 -B Tests/ConversationEvaluation/session_language.py --cohort candidate \
    --app "$(swift build --show-bin-path)/Rill" --out /tmp/rill-new-session-run.json
python3 -B -m unittest discover -s Tests/ConversationEvaluation
```

Use `language`, `transfer`, `final`, `audit` or `candidate` for the cohort. Offline tests independently recompute the grades from each pinned first-attempt trace. The first two reports predate configurable fixture titles. The offline tests preserve the original runner digests when verifying archived grades. Measurements apply to the recorded executable and Apple’s system model on one Apple silicon Mac running macOS 27.3.1. The OS-managed model revision was unavailable. Synthetic provider tests cover OpenAI, Gemini and IBM Bob request formatting, redaction and host behavior with scripted replies. They provide no live accuracy score for those models.

## Why the failures differed

The Workbench and chat paths both used the HTTP engine. A Workbench send supplied its cookie jar. Approved chat runs went through the collection runner without the jar, even for a saved single request. This separates a transport failure from model quality. The synthetic server issued an HttpOnly JSESSIONID with a fresh random value for each test launch. It returned 401 unless the protected request carried that exact cookie.

| Operation | Before connecting the jar | After connecting the jar |
| --- | ---: | ---: |
| Chat admin before login | 401 | 401 |
| Manual login | 200 | 200 |
| Manual admin | 200 | 200 |
| Chat admin following manual login | 401 | 200 |
| Chat login after clearing cookies | 200 | 200 |
| Chat admin following chat login | 401 | 200 |
| Manual admin following chat login | 401 | 200 |

The controller tests also cover an expired or changed session, failed login, explicit Cookie headers, empty credentials, missing variables, inherited authentication and session rotation. A separate two-approval plan verifies that clearing cookies between steps prevents the admin call. Shared-session collections stop after a failed member. A matching explicit status expectation can still verify an intentional negative test. Loads, imported files, pasted addresses and server overrides remain isolated. Chat preflight never fetches Keychain or shell secrets. A server can require unadvertised credentials, in which case the first evidence may be a 401.

The user sees one conversation. Inside the controller each turn starts with a privacy check and a sanitized message. The host supplies scoped evidence, recent history when permitted, and tools allowed in this turn. The model proposes operations. The host resolves local identities, validates arguments, enforces grants and waits for approval before sending. A follow-up question can reuse an exact receipt without network traffic. Prior messages and proposals never grant approval.

- In the initial set two spaced slash separators triggered the private-path guard before inference. A missed subject change also carried the previous target into a later run review. The path check now distinguishes a delimiter between words from a file path while preserving the user instruction.
- The transfer set reached the model on all 90 turns. The model sometimes chose a change instead of a send. A results decision could still return a different receipt. Getting the tool category right was insufficient.
- The third build uses a combined operation and subject choice on the device for single named or discussed items. A separate model step validates the requested run size and can decline execution. Other tasks retain the full menu. All providers use the same host validation, scoped receipt identities and cookie handling.
- In the third set the model selected results when users asked to execute a named request. The original scorer also counted two redisplays of an older receipt as correct. The raw report is preserved, including its original 77/90. The table applies the stricter rule to every report. Third-set cases L033 and L040 now fail step 3. This changes the total to 75/90 and leaves complete procedures at 5/10.
- The audit build uses stable operation identifiers in the constrained output. The current subject and the entire sanitized user message go in the model input. The host records an approval and dispatch separately from showing an existing card. The grader requires the immediately preceding protected call to have passed before accepting a result lookup.

## Separate method-edit checks

The 90-turn Audit run missed two PUT edits. We then tested only the method-edit path with three disjoint sets of 30 new turns. Each case starts on a selected GET request. Only a review for the correct target and new verb passes. The isolated preview has no approval path. The review remains unsent. These measurements are separate from the continuous-chat score.

| Trace | Executable | PUT | PATCH | POST | Total |
| --- | --- | ---: | ---: | ---: | ---: |
| [methods](session-methods-first.json) | `dc4899e59a` | 9/10 | 10/10 | 9/10 | 28/30 |
| [edit-audit](session-edit-audit-first.json) | `751039f86a` | 9/10 | 9/10 | 7/10 | 25/30 |
| [edit-confirm](session-edit-confirm-first.json) | `4134fcd29d` | 9/10 | 10/10 | 10/10 | 29/30 |

One message in the first edit set was blocked at the privacy check and one failed response validation. The second set reached the model on all 30 turns. Five proposals failed validation. The edit-confirm version offers the model a single choice combining the selected request and the proposed method. The offered values come from the same HTTP method grammar used by the local validator. Only the model chooses the action. The host still requires a method supplied in the current message and a separate review.

The single miss in the third edit set was a proposed send of the existing GET when the user wanted a PUT edit (M010). The preview never sent it. The device adapter now asks the model to distinguish an edit from execution before retaining a proposed send in this context. That second choice can veto a proposed send or reduce it to an edit. It cannot promote a different operation to a send.

On executable `2d81c88ee1`, a [fresh comparison](session-verb-intent-v1.jsonl) measured **10/10** GET-to-PUT edits and **9/10** requests to send the existing GET once. No edit opened a traffic review. V019 ended in a local context error after two model calls, with neither a change nor a send pending. The [first attempt](session-verb-intent-first.json) records 19/20. Both groups measured proposals only. Use `--cohort verb-intent` with the method runner to check or replay this comparison.

Run `python3 -B Tests/ConversationEvaluation/session_methods.py --cohort verb-intent --check` to verify the sealed pack. Replace `--check` with the app and new output paths shown above to run a regression. The earlier cohorts are `methods`, `edit-audit` and `edit-confirm`.

## Selected GET investigation

V019 reproduced on the original executable. During an instrumented replay the device first proposed a run. Its second decision chose `setMethodToGET` because the edit menu offered every standard verb in the message, including the current verb. The request was already a GET. Local draft validation rejected the redundant change before any review or HTTP call. The temporary diagnostic was removed. The DEBUG evaluation now records the host decision category alongside the failure phase.

Rill now distinguishes the current method from possible replacements in the shared provider input. Only standard verbs supplied in the latest message can be offered as changes. A custom method stays private. All four adapters use the same host validation. A redundant edit on the active request stops before presentation and can never turn into a run. The host checks other targets and later steps against their own drafts.

The [first ten new prompts](session-get-run-v1.jsonl) scored [9/10](session-get-run-first.json) on `1661efff7a`. G009 received a conversational answer. For an unambiguous active request whose method is mentioned without a replacement, Apple can now select an operation with that subject, as it already could for a named item. An independent check can veto execution before the model supplies the count and concurrency. The full menu remains available for other tasks. Neither the method nor a previous review grants permission to send.

On DEBUG executable `13fc1683c8`, the [second, unseen set](session-get-check-v1.jsonl) scored [10/10 on its first attempt](session-get-check-first.json). The set included two formal, three casual, three limited-English and two fragmentary messages. Each produced a review for one call to the selected request. The [first set replay](session-get-run-replay.json) scored 10/10 and the [original comparison replay](session-verb-intent-replay.json) scored 20/20, including V019. The two replays are regression results. All three runs used the same review-only harness.

The [first set](session-get-run-loopback.json) and [second set](session-get-check-loopback.json) also passed 10/10 each in separate authenticated loopback replays on that executable. Each case starts with an empty cookie jar, a manual fixture login and selection of the protected GET. The DEBUG reviewer requires the exact unchanged selected request at the fixture origin, one call and no remaining steps. The fixture saw no traffic during inference. Each approval produced exactly one GET and HTTP 200. These are Apple Intelligence results. OpenAI, Gemini and IBM Bob used scripted replies for adapter checks.

In a separate development check, seven messages asking for advice, requesting no execution, referring to a previous result, supplying only a method or requesting an unchanged setting produced no traffic or edit reviews. An explicit prohibition returned a validation error. The check assessed unwanted effects only. During development an earlier variant proposed runs for three of these messages, which led to the independent check of the requested action. No review was approved in these checks.

To repeat the measurements, run the following after building the DEBUG app. Use `get-run` for the earlier set. Omit `--loopback` for a review-only run. Both sets are now regression material.

```sh
output="$(mktemp -d)"
app="$(swift build --show-bin-path)/Rill"
python3 -B Tests/ConversationEvaluation/session_methods.py --cohort get-check \
    --app "$app" --out "$output/review.json"
python3 -B Tests/ConversationEvaluation/session_methods.py --cohort get-check --loopback \
    --app "$app" --out "$output/loopback.json"
```
