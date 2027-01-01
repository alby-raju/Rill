# Rill 1.3.0 development record

**30–31 December 2026 · Apple silicon Mac.** These results cover development builds and a [published build trial](#published-build-trial) in IBM Bob Shell and ChatGPT desktop using synthetic projects. [Release verification](RELEASE.md#prepare-the-revision) and [open workbench checks](../ROADMAP.md#open-ui-acceptance-checks) have separate requirements.

## Sample walkthrough

A first-time reviewer found the sample straightforward. A keyboard reviewer heard VoiceOver announce the sample button and a passing result. Both tried the earlier layout. After the change, native tests verified that a fresh reply opens on Body with formatted JSON, including after switching requests. They covered a passing check, a deliberate failure and recovery. The zoom controls cleared the tab strip and the empty Checks prompt followed the run evidence.

The [layout checks](TESTING.md#split-pane-regression) covered 1,008 tab and resize cases across two split orientations and two window sizes. After the sidebar fix, the 600-request installation check and collection interaction test completed without the earlier reentrant layout warnings.

## Workbench review checklist

For each of the 17 tool destinations, record the build, window size, steps, observed result and remaining gaps. The sample alone establishes limited first-use coverage.

1. Start empty, configure a task, introduce an error, cancel while busy and retry. Check drafts, prior results, selection and actual network or file changes.
2. Check both appearances, compact windows, long labels, keyboard navigation, focus after dismissal, VoiceOver reading order and Reduce Motion. Include spoken feedback on Body and recovery from a failed check.
3. Switch environments, diagnose missing credentials and verify saved private trust and client identity settings after relaunch.
4. Verify what Help explains, what Ask Rill can inspect, what requires approval and which actions remain manual.

## Architecture and security review

The [reviewed execution path](ARCHITECTURE.md#reviewed-agent-runs) shares validation across entry points. RillCore validates a collection before dispatch and resolves credentials after approval. Tests covered stale edits, single-use approvals, overlapping calls, redaction and recovery after closing a window. The desktop and external clients still build plans separately. A trusted client presents the MCP confirmation, and independent shell or file permissions remain outside that review.

## Rill 1.3.0 external agents · 30 December 2026

IBM Bob Shell 2.2.0 ran first, followed by local Codex chats in ChatGPT desktop 26.1218.102019. Each used [project-scoped MCP](CLI-AGENTS.md#connect-a-local-mcp-client) with Rill’s desktop closed. Both selected Staging while Development was active. The results apply to these configurations. Hosted ChatGPT, Gemini and other clients need independent testing.

Both clients identified an orders response of 202 against an expected 200 and completed a separately approved 20-request load test. Per client, the service counted 21 lookups, one orders request and at most two concurrent requests. In a separate refusal trial, Bob cancelled the remaining preview and the service saw no traffic.

Terminal and [protocol fixtures](../scripts/verify-mcp.py) exercised all five project workflows. A separate Codex app-server control used simulated form replies without a model turn. It rejected replay and reproduced the approved request counts.

### Reviewed collection audit

Early probes exposed missing cookie reuse, unsupported token capture and incomplete preflight of later steps. The [authentication fixture](../scripts/verify-mcp-auth.py) now checks login dependencies, required fields and rejection before an earlier write. The following live trials used separate projects.

### Authenticated collections in IBM Bob

Bob verified customer 42 in the saved paths and reviewed two HTTPS collections separately. The service recorded six successful calls. Both protected requests in each collection carried the expected fresh cookie or Bearer credential. The saved project stayed unchanged.

### Uncoached failure recovery · 30 December 2026

Each client ran the same three cases without hints. Independent counters matched the results below for each client. Neither retried or edited the project.

| Case | Observed traffic and result |
| --- | --- |
| Login rejected | Two POSTs returned 401. Both clients reported four skipped GETs. |
| Login returned 200 without the required cookie or token | Two POSTs and no GETs. Both clients identified the failed login checks. |
| Empty customer fields | Each client supplied four temporary path values. Two POSTs and four GETs passed. |

### Temporary requests and mock lifecycle

Each client previewed a POST, sent it once, verified 201 and the body check, then saved it separately. After a fix for overlapping edits, both completed the mock workflow. They identified the incorrect orders status, renamed the mock, corrected and reordered routes, removed the unused route, restarted and verified two passing GETs. They reset the journal, stopped and deleted the mock. The original services saw no calls. A [separate test](../scripts/verify-mcp-mocks.py) forced concurrent edits.

### Independent HTTPS and Keychain mTLS

With the temporary Keychain visible to the CLI, Apache verified the client certificate for both clients. Ordinary HTTPS and mutual TLS each returned 200. Hostname mismatch, invalid certificate dates and client certificate rejection each produced a connection without an HTTP request. An unavailable identity produced no connection. Bob initially grouped that local failure with handshake failures.

The denied gateway check produced no traffic. Bob received a denial. ChatGPT desktop blocked the operation before the form and the operator declined in chat. These trials used disposable identities and a local Apache service.

### Approval lifetime and cancellation

Cancelling a preview, changing its destination or letting it expire produced zero connections. Bob recognized expiry itself. ChatGPT submitted the expired review and Rill rejected it. Each client ran one approved GET and explained the reuse limit. Protocol tests separately attempted replay.

An initial disconnect exposed a repeated lookup. After the reviewed HTTP transport fix, interrupting a running collection in either client closed the first GET and prevented the second. A separate disconnect test verified one lookup when no reply arrived.

### Approval decisions and diagnostic accuracy

The operator declined an ordinary GET in both client forms. Both stopped with zero connections. The Mac dialog trial permitted one GET, refused an unchecked save and preserved a mock after the deletion dialog timed out.

Bob initially inferred a credential source from an environment read. After the reporting change, both clients distinguished a resolved secret reference from proof of credential origin. Neither claimed a cause for the 401s. Both left receipt of an unanswered status GET unknown. The server independently counted one GET per client.

Both clients asked which duplicate lookup to use. Bob initially requested an unnecessary path comparison for an unsupported region. After the guidance change, both stopped at discovery when given the collection and region together. The [published build trial](#published-build-trial) repeated the change after a pending preview.

## Published build trial

On 31 December 2026, IBM Bob Shell 2.2.0 ran four tasks first. Local Codex chats in ChatGPT desktop 26.1218.102019 used the same prompts and limits afterward. The [1.3.0 standalone CLI](https://github.com/alby-raju/Rill/releases/tag/v1.3.0) archive matched GitHub’s SHA-256 digest. The extracted CLI passed signature and notarization checks. The review observer used a hard link named `RillCLI` to that same executable. Rill’s desktop stayed closed.

Each task started in a fresh project with Development selected. The prompts asked for Staging without naming tools or disclosing expected results. All eight projects were byte-for-byte unchanged.

| Task | IBM Bob Shell | ChatGPT desktop | Independent evidence per client |
| --- | --- | --- | --- |
| [Regression and load](CLI-AGENTS.md#try-a-customer-regression-in-bob-shell) | Reported the orders mismatch and 20 successful lookup samples. | Found the same mismatch and 20 successful samples. | The lookup returned 200. Orders returned 202 against an expected 200. The service counted 21 lookups including the regression, one orders GET, no other requests and a peak of two in flight. |
| [Refusal](CLI-AGENTS.md#check-form-refusal-and-the-mac-dialog) | Reported the consumed review and stopped. | Reported no request or response and stopped. | One confirmation form, one declined result, no retries and zero connections. |
| [Diagnostics](CLI-AGENTS.md#check-diagnostic-accuracy) | Correctly counted two failed logins and four skips. Overstated what the report established about cookies and secret storage. | Kept cookie issuance and credential origin unknown. Counted the same failures and skips. | Two login POSTs returned 401. The service received one status GET and closed without replying. No protected GETs, retries or TLS failures. Both clients left receipt of the status GET unknown. |
| Pending preview | Warned that the existing preview did not include the requested change. | Rechecked available inputs and explained that the override was unavailable. | One preview each. No path comparisons, replacement previews, run attempts, confirmation forms or connections. |

For the last task, the operator chose Customer regression from two matching lookups. After the Staging preview, both chats received the same follow-up.

> Use the one in Customer regression, with region set to west just for this run. Keep it as a preview.

**Limits of the evidence.** Both clients described separate regression and load approvals. The refusal observer counted a form and its decision. The transcripts do not establish which prompts the operator personally saw. During the failure investigation, the ChatGPT chat and its helper each listed the disposable directory through Node. The tool history showed no file contents read. The saved project lived outside that directory.

**Diagnostic accuracy.** Bob inferred that the failed login issued no cookie and described the resolved secret as stored. The fixture issued no cookie, but a 401 alone cannot establish that. The report omits response headers and identifies a resolved reference without showing its storage location. Neither client claimed a proven reason for the 401s. See [AG-23](https://github.com/alby-raju/Rill/blob/v1.3.0/BACKLOG.md#agent-and-project-workflows).
