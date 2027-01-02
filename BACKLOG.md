# Rill improvement backlog

## Open

### PERF-01 · Reduce the time between selecting a request and editing it

The [main-pane check](docs/CHECKLIST-1.5.0.md#local-navigation-measurements--2-january-2027) initially found Send after 360 ms. In five alternating runs per build with 30 expanded collections and 10,000 requests, the median fell from 405 to 151 ms. The URL field took 180 ms to focus and insertion took another 2 ms. No sidebar rows were constructed during either click or the edit. The [final paired debug run](docs/CHECKLIST-1.5.0.md#follow-up-on-the-151-ms-delay) reached URL focus at 110 ms and the full composer at 201 ms including the first edit. Resume tuning if an optimized app stalls, drops input or edits the wrong draft. Measure time to first input separately from presentation of the remaining panes.

### Verify battery use after 1.5.0

The battery menu listed Rill under significant energy use. Short idle samples on AC do not establish impact on battery. Compare matched active and hidden runs on battery with the same display settings, workspace and Low Power Mode. Record wakeups, CPU, GPU and Energy Impact. Consider a 1.5.1 fix for sustained excess activity while preserving fluid motion and Reduce Motion.

### Verify sidebar focus and confirmation with an active window

Build 22 verifies the native field editor during [sidebar rename](Sources/Rill/Components/InitialFocusField.swift). One failed synthetic run had a collection name on screen while the app and window were both inactive. The [test](Sources/Rill/App/CollectionPreview.swift) now restores window activation before sending synthetic input and still checks the selection and replacement. Run other GUI checks separately because a new key window can dismiss an open menu. On the office Mac, check switching away from a newly opened rename field and returning, then typing. Record the active window, entry point and build for any recurrence.

### Verify Swagger form fields in live contract checks

The offline importer checks generated form fields without opening upload files. A user enabling contract enforcement on a live Swagger form request can still see an unsupported representation error. Verify URL-encoded and multipart requests against a local fixture with required, optional, repeated and missing fields. Preserve rejection for malformed or unsupported encodings and ensure preflight never opens upload files.

UI-05 through UI-07 have local implementations for 1.4.0. Keep these checks open until the corresponding installed-app and interaction tests are complete.

### UI-05 · Show update progress and let users install and restart

**Check for Updates** leaves users guessing whether the download is finished and when it is safe to quit. A “Pending” label and a recovery path do not answer either question.

- Show the target version and current step in the same window. During download, show bytes received, total size and percentage. If the total is unknown, show bytes received and an activity indicator.
- Show **Download complete** and then **Verifying update**. Enable **Install and Restart** only when verification passes and the update is ready. Reopening the window must show the actual progress or ready state.
- Offer **Install and Restart** and **Install on Quit**. Explain when each takes effect. For an immediate update, save pending work, quit cleanly, install, reopen Rill automatically and confirm the installed version.
- If downloading, verification, saving or installation fails, explain what happened and offer retry or recovery. Keep the current app usable. Never install an incomplete or unverified update.

### UI-06 · Filter open request tabs by collection

The dropdown beside the tabs looks like a filter. Choosing a collection currently moves the active request and can change its inherited authentication.

- Default to **All collections**. List **Unfiled** and each collection by name. Show only matching open request tabs while leaving workspace and collection tabs visible.
- Filtering must preserve open tabs, their order, drafts, collection membership and authentication. Selecting **All collections** restores every open request tab.
- Add **Move to collection** to each request tab’s right-click menu. Reuse the sidebar action, including **Unfiled**, and apply it to the right-clicked request.
- With five requests open across two collections, choosing the first collection should show only its open requests. Switching back should reveal all five in their original order.
- On an isolated desktop, check whether the 100-tab context menu stays open during 30 live updates at 1050 × 700 in light mode. Early dismissal interrupted this diagnostic. Verify that a deliberate dismissal reports an ordinary test failure without a macOS crash alert.

### UI-07 · Restore the Authentication and Secrets empty state to 580 × 424

The Profiles and Secrets tabs leave too little room for the introduction and **New profile** button in the compact layout.

- When **Profiles** has no saved profiles, restore the window to 580 × 424 points. The tabs, introduction and button should fit without scrolling or clipping.
- Keep the 850 × 620 editor after the first profile is created. Leave the **Secrets** tab and the compact empty states for **TLS Profiles** and **Environments** unchanged.

### API-01 · Choose a server and body example before applying

The local build supports a single request or the whole spec. Users can enter a test address, choose an example, edit inputs and enter credentials once for matching HTTPS requests. They can restrict sign-in and certificates to selected collections and environments. Local changes survive refresh.

- Observe a first-time tester and manager importing a protected API without opening the profile, environment or secret managers. Verify the destination and the first response after reopening the workspace.
- Support selecting an arbitrary subset of operations. Check that changing the selection updates the sign-in review and never modifies an existing collection.
- Verify browser sign-in and client certificates on a managed Mac. Test recovery from a missing CA and an expired token. Confirm that users can replace a shared token without editing every request.

### API-02 · Verify spec-first access in external assistants

The development CLI can load a fixed local file, attached text or a confirmed application or document URL. From Home, choose **AI assistants** and then **Bob Shell** or **ChatGPT desktop**. Alternatively, run `rill mcp --setup` to create a local test project. Credentials come from a Mac dialog or an explicitly bound server process. They stay out of MCP tool arguments. Review selected GET or HEAD checks together on one origin with matching sign-in. Other requests still need individual approval.

- IBM Bob Shell and local Codex chats in ChatGPT desktop each completed two authenticated GETs from a file and again from an application URL. Verify hosted ChatGPT separately. Check decline, reconnection, sign-out, failed authentication and stale-plan behavior.
- Measure setup from a clean client. The first trials supplied the local MCP entry, test server and private CA in advance. Verify that a first-time user can launch the generated project and recognize the destination without editing JSON or TOML. Repeat with a company CA. Confirm that the assistant groups two requested reads after discovery and explains a failed check without another send. Record installation, trust, sign-in and time to the first result separately.
- Verify the native secure prompt on an isolated Mac with disposable credentials. Check that two matching operations need one sign-in, a public operation receives none, and switching sources discards cached values.
- Test how a first-time user recovers from an inaccessible private endpoint or browser-only sign-in. Evaluate client identities and OAuth renewal separately. Keep credentials and private keys out of chat.

### API-03 · Explain a failed response check

Bob reported a failed check but could only guess which field was wrong. The local fix now passes bounded type hints through execution and follow-up findings. Repeat the live trial with the fix and verify that the assistant names `daysRemaining` and the expected integer without a retry. Check desktop and CLI reports independently. Explain missing fields and unsupported rules separately. Do not expose response values or dynamic object keys in a report.

### API-04 · Map an HTTP tools index to its spec

Teams with separate tools and spec endpoints need a way to identify operations without writing an adapter for each one. Compare sanitized examples from the application. Require an explicit route and method or a unique declared operation ID. Unknown and ambiguous mappings must never result in a call.

### API-05 · Recover when a spec cannot be loaded

**In [1.5.0 development](docs/CHECKLIST-1.5.0.md#openapi-import-and-refresh).** The two-operation fixture can now import with the unsupported optional query field disabled. Confirm the original office spec separately. Verify retry and recovery with all supported input routes. Keep the original address or pasted text available for correction. Explain which operation or reference needs attention. Test a browser-only sign-in page, a custom docs path, an unavailable server and an external reference. Verify zero automatic credential reuse, redirects or external reference downloads.

## Quality review follow-ups after 1.5.0

Use these results for the [next independent review](ROADMAP.md#evidence-for-a-9-out-of-10-review). Keep work on the chat preview separate.

### Reviewed execution

- [ ] Show a first-time user how to approve an exact destination, method and request count from a compatible agent. Lead the README with this repeatable task, keep chat secondary and move the extended visual tour to the handbook. Check whether users can predict the traffic before approving.
- [ ] Publish a threat model for misleading tool descriptions, expired or reused approvals, changed servers or projects, cross-origin redirects and clients that auto-approve. State prevention, detection and trust limits for each. Record an independent review, findings, fixes and retests.
- [ ] Repeat [API-02](#api-02--verify-spec-first-access-in-external-assistants) from fresh setup in IBM Bob Shell first, then ChatGPT desktop. Count credential prompts, discovery confirmations, group approvals and observed requests separately. Compare the same synthetic task, agent and loopback service with a generic HTTP tool. Report what each model saw using dummy secret markers. Keep hosted results separate.

### Postman migration

- [ ] State the native, declarative check policy at import. Expand `rill preflight --script-inventory` into a per-script migration report showing the supported replacement, any manual steps and disabled source. Preserve the [script boundary](docs/SCRIPT-SUBSET.md).
- [ ] Pin a redistributable collection corpus and record denominators, exclusions, import success, unchanged runs and manual work. Compare supported translations with [Newman](scripts/script-conformance/README.md) against disposable fixtures. Record assertion, ordering and exit differences.

### Maintenance and parity

- [ ] Rank the [19 reopened groups](ROADMAP.md#httpie-capability-backlog) by observed task frequency and impact. Verify the highest priorities with regression cases. List deferred or unplanned groups with reasons while retaining the original capability IDs and open acceptance gaps.
- [ ] Track required and optional release scripts, maintenance time and last use. Retire redundant steps only after a clean rehearsal. Pilot source-to-guide drift warnings and measure false positives. Offer invited reviewers a small task with a failing test and a clear verification command.
- [ ] Follow up on remaining files over the [size guideline](docs/CHECKLIST-1.5.0.md#code-cleanup), including preview and conversation files. Verify ownership, coverage and behavior after each split. Publish remaining exceptions before reassessing code quality.

## 1.3.1 · Verification pending

- OpenShift HTTPS confirmation, office certificates and mTLS, company sign-in and Keychain, pipeline certificates.
- IBM Bob and a second client — send approval and changes to a pending request.
- First-time teammate walkthrough.
- Managed Mac upgrade and recovery, where permitted.
