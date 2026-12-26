# Security policy

Rill handles credentials and potentially sensitive API data. Never include real tokens, request/response bodies, private keys or personal workspaces in public issues, screenshots or logs.

## Report a vulnerability

Use GitHub's private vulnerability reporting option in this repository's Security tab when available. If it is unavailable, open an issue containing **only a request for a private contact channel**, without exploit details or sensitive data. Maintainers will arrange a private exchange. Do not post the vulnerability details publicly while arranging contact.

Include the affected version/commit, platform, impact and a minimal synthetic reproduction. There is no guaranteed response-time SLA or paid support contract. Older development builds may require updating to reproduce a fix.

## Security boundaries

- Credentials use macOS Keychain; named process-environment fallbacks are read-only. Entered URLs, fields, bodies, schemas and environment values can still contain secrets in plain-text workspace data.
- Portable reports, diagnostics and sanitized sharing omit disallowed runtime values. Explicit raw exports and generated client source need review before sharing.
- TLS verifies certificates/hostnames by default. Insecure profiles are explicit per-request development choices; no silent fallback is allowed.
- Portable Git operations disable configured content filters, hooks, signing, fsmonitor and external diff/text conversion. Use your own trusted checkout; this is not an OS sandbox for a repository another process can modify concurrently.
- [Rill Web](docs/WEB.md) stores ordinary workspace text on the device. Use a dedicated trusted origin. The account key authenticates sync, and the server sees it. The encrypted database format protects stored snapshots. Keep the optional converter and the approved-destination relay behind access and rate controls. Both see the data explicitly submitted to them.
- Imports are bounded and validated before Apply. Foreign script source is disabled review material. Rill hooks are a finite operation language; extensions are reviewed data services, not arbitrary executable plugins.
- Local sharing is token-protected and loopback by default. Explicit LAN HTTP is plaintext.
- Native parsers and libraries have bounded entry points, but an in-process parser is not an OS sandbox or a promise of a hard memory/time ceiling for every dependency allocation.

For exact supported behavior see [features and limits](docs/FEATURES.md). Dependency reviews are dated and can miss advisories.

The published preview and CI development builds use ad hoc signatures. The [release tools](docs/RELEASE.md) support Developer ID signing and notarization. Keep signing keys and notary credentials out of Git and logs. A signed, notarized release still needs verification on both Mac architectures, including Gatekeeper checks and continued Keychain access after upgrades.

## Automated checks and maintenance

GitHub secret scanning and push protection are enabled, with private vulnerability reporting and Dependabot alerts/security updates. Actions are required by repository policy to use full-length commit SHAs. Weekly Dependabot PRs cover Swift, GitHub Actions and Python development requirements; updates receive normal review and CI, with refreshed dependency notices when needed.

The Security workflow audits dependencies and analyzes Python on every PR/main push. Deep Swift CodeQL analysis runs weekly and on manual dispatch using a fresh first-party Debug build; upstream libraries are prepared before tracing and release compilation is checked separately. Swift extraction is intentionally outside the routine PR critical path. A release still requires successful Swift analysis on its exact source revision; a missing, skipped or failed scan cannot satisfy the release gate. `python3 scripts/security-audit.py` queries OSV for every locked Swift commit and the browser test tool lockfile and the Python pins for development and the optional gRPC server, fails on advisory matches and service errors, and prints affected identities without uploading workspace data. Only public dependency revisions/names are sent. Commit matching depends on OSV coverage; vendored native code and dynamically installed client-validation SDKs still need their upstream advisory review. No advisory suppression or automatic merge is configured.

Review findings in the Security tab and workflow logs. Confirm impact, update pins and notices, test the fix, and publish a new prerelease when appropriate. Scanner success is not a security certification. Version tags (`v*`) also reject updates/deletion, retaining the same administrator bypass; published immutable releases additionally lock their tags/assets. Default-branch PRs require **PR validation**, dependency vulnerability scan, Python CodeQL, one approving review and resolved review threads; the owner's administrator bypass is preserved. Native compilation and integration tests run nightly. Release preparation requires a successful full compatibility run and deep Swift analysis.
