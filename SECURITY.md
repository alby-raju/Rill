# Security policy

Rill handles credentials and potentially sensitive API data. Never include real tokens, request/response bodies, private keys or personal workspaces in public issues, screenshots or logs.

## Report a vulnerability

Use GitHub's private vulnerability reporting option in this repository's Security tab when available. If it is unavailable, open an issue containing **only a request for a private contact channel**, without exploit details or sensitive data. Maintainers will arrange a private exchange. Do not post the vulnerability details publicly while arranging contact.

Include the affected version/commit, platform, impact and a minimal synthetic reproduction. There is no guaranteed response-time SLA or paid support contract. Older development builds may require updating to reproduce a fix.

## Security boundaries

### Requests, credentials and reports

- Saved Mac credentials can use Keychain. Named process-environment fallbacks are read-only. [File runs](docs/CLI-COLLECTIONS.md) use process secrets without prompting for Keychain access. Use `--secret-env token=API_TOKEN` to map a Postman variable to the **name** of a process variable. Native files use `RILL_SECRET_…` names. Keep actual values out of arguments, config files and shell history.
- Review collection contents, imported variables and the destination before sending. For file runs, `--dry-run --show-origins` helps check the plan offline. `--server` can send credentials, bodies and query parameters to a different server. Verify that the new server is authorized to receive all of them.
- TLS verifies certificates and hostnames by default. Scope private CA trust with `--ca-cert` and client identities to their exact HTTPS origin. Insecure profiles are explicit development choices. Never silently fall back to unverified TLS. See [certificate diagnostics](docs/CLI-TLS-DIAGNOSTICS.md).
- [OAuth client credentials](docs/CLI-OAUTH.md) have a separate token endpoint, trust option (`--oauth-ca-cert`) and secret namespace (`RILL_OAUTH_SECRET_…`). Check both the token endpoint and the exact HTTPS API origin that receives the bearer token.
- Workbench saves request edits automatically on this Mac. Entered URLs, fields, bodies, schemas and environment values can remain in plain text. Keep secrets in Keychain. If you enabled [automatic account sync](docs/ACCOUNT-SYNC.md), saved changes to selected items can also transfer to your server.
- Disk snapshots are optional. New snapshots hide addresses that use enabled path parameters, private or dynamic URL templates, templated parameter names or enabled pre-request hooks. Older snapshots are unchanged. Literal paths, request names and retained bodies may still be private. Review your settings and clear old history if needed.
- Ordinary reports restrict runtime values. Terminal progress can show request names, and `--show-origins` can disclose hostnames. Review raw HTTP output, exported environments, generated clients, [comparison snapshots and private HTML diffs](docs/RUN-INVESTIGATION.md#baseline-versus-current) before sharing. They can contain credentials or private data.
- Desktop HTTP decision traces stay in memory. [`--evidence`](docs/RUN-INVESTIGATION.md#inspect-run-evidence) writes a separate CLI diagnostic to stderr. Protect redirected files and CI logs. The diagnostic omits request and response content, variable names and values, but identifiers, HTTP statuses, check types, secret-reference use and dependencies between requests can reveal private workflow details. A dispatch without a reply leaves server state unknown. Verify it before repeating a write.

### Workspaces, automation and sharing

- Portable Git operations disable configured content filters, hooks, signing, fsmonitor and external diff/text conversion. Use your own trusted checkout; this is not an OS sandbox for a repository another process can modify concurrently.
- [Rill Web](docs/WEB.md) stores ordinary workspace text on the device. Use a dedicated trusted origin. The account key authenticates sync, and the server sees it. The encrypted database format protects stored snapshots. Keep the optional converter and the approved-destination relay behind access and rate controls. Both see the data explicitly submitted to them.
- Imports are bounded and validated before Apply. Foreign scripts stay disabled as source. Explicit Postman translation supports a limited set of operations without executing JavaScript. Rill hooks and data extensions have limited operations. The optional HTTPie plugin environment runs third-party code and requires separate trust.
- Local sharing is token-protected and loopback by default. Explicit LAN HTTP is plaintext.
- Native parsers and libraries have bounded entry points, but an in-process parser is not an OS sandbox or a promise of a hard memory/time ceiling for every dependency allocation.

### Local MCP clients

- In the 1.3.0 development CLI, [an external client](docs/CLI-AGENTS.md#connect-a-local-mcp-client) launches Rill over stdio with one project. Check the executable, arguments and project before trusting the folder. Use public test data for trials. A client with separate file or shell access can read beyond the MCP tools. Project labels, IDs, origins and editable input names may themselves be sensitive.
- Use a client that shows the [action review](docs/CLI-AGENTS.md#review-an-action) and waits for your decision. Rill receives the client’s answer and cannot independently verify who supplied it. Tool permission, a preview and a send are separate steps. A host that approves automatically defeats the human review. The optional Mac dialog is available only when the client lacks form support.
- Each send review has a five-minute lifetime and permits one attempt to use the review. Check the indicated traffic count for collections and load tests. Saving a temporary request or changing a saved mock requires a separate decision. A detected project change invalidates pending reviews and drafts. Reconnect and inspect the destination again.
- A cancelled run can leave a request in flight. A missing reply leaves service receipt and effects unknown. Check server state before repeating the operation. Keep secrets out of prompts, mock routes and client configuration.

### Ask Rill

- In Rill 1.2.0, the [English chat preview](docs/ASK-RILL.md#enable-the-chat-preview) is off by default each time you launch the app. Enabling a provider applies to all windows until you quit, turn it off or change the provider or its connection settings. Closing chat keeps the session active. See [earlier evaluation results](docs/QUALIFICATION-1.2.0.md) for known limitations. Local tools work independently. Draft from Description has separate settings.
- Apple Intelligence runs on this Mac. Google Gemini, OpenAI and IBM Bob process data externally. Check the named provider and message on the [sharing screen](docs/ASK-RILL.md#choose-what-to-share). **Keep local** declines the turn. **Share once** permits one turn, including up to two follow-up lookups. Rill never switches providers automatically. The provider’s data handling and billing terms apply.
- **Share for this chat** also permits later turns with the selected provider in the same live chat, window and workspace. Each message can include updated context. Closing and resuming the chat keeps this choice. **Stop sharing** restores the prompt. Starting a new chat, changing attachments, changing the provider or its settings, toggling recent turns or turning off chat clears this permission.
- Automatic context can include workspace counts, request and app settings, action descriptions, Help references, response status codes, failed rule types, recent results, the last offered action and pending review details such as scope, repeats and concurrency. It excludes raw request and response bodies, attachment contents, stored credentials and raw API destinations. Rill masks recognized HTTP addresses and bare JSON filenames in a message. Text you enter or a model repeats can still disclose private data. Keep secrets and personal information out of chat.
- External processing omits earlier chat text by default. **Include up to four recent conversation turns when sharing** can add previous questions and replies or action summaries. Apple Intelligence can use recent turns locally. Changing this preference or turning off the preview clears live model context, pending disclosures and reviews across windows. This cannot recall data already sent.
- OpenAI and Google Gemini use fixed HTTPS endpoints, with redirects, cookie storage and URL caching disabled. Rill sends the selected service its own API key. It requests `store: false` from these services. Check their retention policies before sharing. Typed keys clear on quit. Clearing an entered key can restore a key from `OPENAI_API_KEY` or `GEMINI_API_KEY` in the app’s launch environment. Turning off chat alone leaves typed keys in memory.
- [Last turn diagnostics](docs/ASK-RILL.md#read-last-turn-diagnostics) show the provider, processing phase, outcome, elapsed time, model call count and context byte count. The panel excludes prompts, credentials, response payloads and raw provider errors. Inspect screenshots before sharing them.
- Replies can propose a bounded sequence. The host validates every step before display, rechecks the target and requires separate review for each effect. Reply text, old transcripts and tool outputs never constitute an approval.
- [Local chat history](docs/ASK-RILL.md#find-a-previous-answer) starts enabled per workspace. Rill stores completed turns in a separate AES-GCM encrypted file with a workspace key in macOS Keychain. Saved transcripts can contain sensitive text you typed or the model returned. Viewing a saved transcript does not add it to the model context. Use **History** in Ask Rill to pause saving or delete saved chats. **New chat** clears the live conversation, leaving saved history intact.
- Select a trusted Bob Shell executable. It receives your IBM API key and the shared input. Rill remembers the executable path and team ID. It holds an entered key in memory until you clear it or quit. Blank fields fall back to `BOB_API_KEY` and `BOB_TEAM_ID` in the app environment. IBM policies, [task history and logs](https://bob.ibm.com/docs/shell/configuration/configuring) can apply independently of Rill.
- Rill runs Bob Shell for one turn in a temporary directory with [tool groups](https://bob.ibm.com/docs/shell/core-concepts/tools), MCP and subagents disabled. It checks for global [lifecycle hooks](https://bob.ibm.com/docs/shell/configuration/lifecycle-hooks) before launch. These controls depend on a trusted installation.
- Review proposed changes before applying them. Workbench saves approved edits automatically. Review the source, destination and traffic separately before **Approve & Run**. Rill pins test requests to the selected origin. Ask Rill performs no additional Keychain or shell secret lookups for tests. The approved destination can receive credentials already loaded into the current request and literal data from the request or attached files. Check the destination again after a server override.
- Approved runs of saved requests and collections can send matching [Workbench cookies](docs/ASK-RILL.md#check-session-cookies) to the original HTTPS or loopback destinations. Responses can change the session and affect subsequent steps. Explicit `Cookie` headers take precedence. Pasted URLs, attached files, server overrides and load tests do not use this cookie jar.

For exact supported behavior see [features and limits](docs/FEATURES.md). Dependency reviews are dated and can miss advisories.

## Release integrity

Use [GitHub Releases](https://github.com/alby-raju/Rill/releases) for published files. Select the app disk image or standalone CLI ZIP for Apple silicon and check its SHA-256 digest. Stop if the digest differs or macOS reports an unexpected publisher. Keep the CLI's adjacent libraries and resources with the executable.

The [stable release process](docs/RELEASE.md#stable-distribution-for-the-updater) uses Developer ID signing and Apple notarization. Keep signing keys and notary credentials out of Git and logs. Verify the Apple silicon build, Gatekeeper and continued Keychain access after upgrades. The [development workflow](.github/workflows/release.yml) produces ad hoc prerelease builds.

## Automated checks and maintenance

GitHub secret scanning and push protection are enabled, with private vulnerability reporting and Dependabot alerts/security updates. Actions are required by repository policy to use full-length commit SHAs. Weekly Dependabot PRs cover Swift, GitHub Actions and Python development requirements. Updates receive normal review and validation, with refreshed dependency notices when needed.

The [Security workflow](.github/workflows/security.yml) runs on every pull request to `main`, every push to `main`, weekly and on manual dispatch. Its read-only jobs scan all tracked Python and Swift code and audit dependencies. Python checks combine Ruff, syntax-tree analysis and Opengrep rules for selected data flows. Swift checks combine SwiftSyntax analysis with Opengrep text rules. See [local commands and limitations](docs/TESTING.md#security-scans).

`python3 scripts/security-audit.py` queries OSV for every locked Swift commit, browser test tool dependency and Python pin for development and the optional gRPC server. It sends public dependency names and revisions, fails on advisory matches and service errors, and prints affected identities. Commit matching depends on OSV coverage. Vendored native code and dynamically installed client-validation SDKs still need upstream advisory review. No advisory suppression or automatic merge is configured.

Review source findings in the workflow logs and dependency or secret alerts in the Security tab. A passing scan can miss issues outside its rules, including flows across files. Confirm impact, update pins and notices, test the fix and prepare a new version and tag for a published fix. Preserve earlier releases and their checksums.

Pull requests to `main` require **PR validation**, **Dependency vulnerability scan**, **Security scan / python** and **Security scan / swift**, one approving review and resolved review threads. The owner retains the administrator bypass. Version tags (`v*`) reject updates and deletion with the same bypass. Published immutable releases additionally lock their tags and assets.

Both stable and development releases require all four checks from [Validation](.github/workflows/validation.yml) and [Security](.github/workflows/security.yml) on the [exact release commit](docs/RELEASE.md#prepare-the-revision). Each latest result must be a completed GitHub Actions success. Swift syntax and security scans remain active. Run [native tests locally](docs/TESTING.md#local-native-and-compatibility-checks) to verify compilation and integration.

For a stable release, `scripts/stable-release.py build` runs native tests and package checks on the signing Mac before signing and notarization. Use [Verify signed Mac app and CLI](.github/workflows/verify-stable.yml) to check the uploaded draft by digest on a separate Mac. Keep signing credentials on the signing Mac.
