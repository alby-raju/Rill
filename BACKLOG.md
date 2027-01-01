# Rill improvement backlog

## Open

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

Keep the original address or pasted text available for correction. Explain which operation or reference blocked import. Offer a safe subset when one unsupported operation prevents testing the others. Test a browser-only sign-in page, a custom docs path, an unavailable server and an external reference. Verify zero automatic credential reuse, redirects or external reference downloads.

## 1.3.1 · Verification pending

- OpenShift HTTPS confirmation, office certificates and mTLS, company sign-in and Keychain, pipeline certificates.
- IBM Bob and a second client — send approval and changes to a pending request.
- First-time teammate walkthrough.
- Managed Mac upgrade and recovery, where permitted.
