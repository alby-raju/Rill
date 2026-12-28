# Conversation replay baseline for 1.2.0

[Roadmap](ROADMAP-1.2.0.md) · [Human-readable cases](CONVERSATION-CASES-1.2.0.csv) · [Fixture revision 1](../Tests/ConversationFixtures/v1.jsonl) · [Recorder](../scripts/conversation_replay.py)

## Before routing changes

On 28 December 2026, a temporary XCTest probed [060e39c](https://github.com/alby-raju/Rill/commit/060e39c5d326cd16c87c82347f994460922591f2) with the checked-in Help data, Apple Silicon, macOS 27.3.1 and full Xcode. This deterministic run used literal synthetic case inputs, no randomization, no provider or network and no grants. It exercised the input and local Help layers only. It did not drive a window, grade answers or execute effects.

To reproduce against that revision, read the first two B01 inputs and each other row's single input in the table. Construct `AgentConversation(message:hasCollection:)` with the attachment flag set only for P25. Record thrown input errors first. Otherwise pass each turn to `GuideCreation.init` and its instruction to `HelpGuide.guidance(for:following:)`, carrying the prior Help topic only within B01. No local creation matched.

| Case | First observation | Consequence |
| --- | --- | --- |
| P24, P25, C5 | Input rejected as private or a file reference | Neither filename nor Cookie Manager reached interpretation. |
| T1.4 | Local Help selected Checks | A generic topic displaced the failed-check question. |
| T3.4 | Local Help selected Saving | A generic topic displaced the comparison. |
| B01 | Collection Help, then no local match | The follow-up did not reach the local name request. |
| P3–5, T3.5, C3, C8, C41, C52, C64–66 | No input failure or local match | Model selection and execution were unmeasured. The historical model results in the roadmap cannot be inferred from this control. |

## Replaying a recording

Run `python3 -m unittest discover -s scripts/tests -p test_conversation_replay.py -v`. The tests check the inventory of 179 rows in 163 independent sessions, including 43 multi-turn sessions. They inject faults and synthetic observations to check the harness. They do not constitute 179 successful product tests.

Use `replay_suite(make_host)` to validate the index and require an isolated callback for every session. To investigate one failure, pass a session from `sessions()` and a fresh host callback to `replay`. Only the harness sees the expected goals, targets, arguments, evidence, ordered steps, review state and effect counts. The host callback receives a stimulus and prior events. Build isolated synthetic state from its setup, inject only the listed observations and feed inputs in order. Never send fixture setup, expected outcomes or the recorder to a model. The host must supply actual UI, proposal, decision, evidence, review, reply and host-effect events. Navigation events record the tool in `detail`. Reviews record the target and exact arguments shown before approval. A later decision cannot substitute a different scope. Each thread starts a new recorder. Repeated T turns preserve the earlier observations. A proposal, a review and a reply are distinct from dispatch, completion and an unknown outcome.

Revision 1 records a single conservative reference outcome where alternatives are allowed, including a specific diagnosis on P15 and explanation alone on P35. Review the whole conversation separately for meaning. The host must use synthetic identifiers only. There is no ordinary log of inputs or responses.

## Input and proposal checks after migration

The [Swift boundary tests](../Tests/RillIntelligenceTests/TaskAgentTests.swift) parsed all 179 CSV rows and passed all 260 free-text inputs through `AgentConversation` and `TaskAgent` to a recording fake. Bracketed events were excluded. The projected messages preserved Cookie Manager and substituted `[file]` for JSON filenames. A separate test accepted eight fixed typed proposals for C3, C5, C8, C41, C52 and C64–66 with a synthetic action catalog. No approval or execution was involved.

Each input ran independently with a supplied reply. This checks input handling and proposal validation only. It gives no model accuracy score and does not establish session completion. For commands and local review checks see [Testing](TESTING.md#help-and-chat-walkthroughs).

## Open evidence

No end-to-end controller recording across the full suite, practitioner debugging sessions, matched resource baseline, independent review, held-out model qualification or field trial is claimed. Keep those gates open. Compare actual outcomes against the original index and investigate any disagreement with the reference before enabling an action.
