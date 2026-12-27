# Distribution and client scope for the macOS workbench

Evaluation on 26 December 2026. This records the development decision for each workflow. It does not authorize a release, a Homebrew submission or an upload of user data.

The development branch now adds [reviewed manual folder sync](../DESKTOP-EXCHANGE.md#manual-folder-sync), an [explicit external runtime](../TERMINAL-INTEGRATION.md) and [opt-in update checks](../WORKBENCH-TOOLS.md#updates-and-recovery). The later [account service](../ACCOUNT-SYNC.md) and [browser workbench](../WEB.md) supersede the original browser and sync decisions below. Both are opt-in. The optional relay requires an operator-approved destination, sign-in and user confirmation. The original evaluation follows.

## Standalone CLI and Homebrew

Keep the standalone ZIP for the current development preview. A private Homebrew tap is viable for future immutable, versioned CLI builds. The app and CLI have separate installation needs. Installing the entire app to obtain one terminal command adds an unnecessary dependency on the GUI package.

For the 1.0 distribution, use a formula named `rill-cli` with the arm64 ZIP URL and SHA-256 from the same release. Keep the entire extracted directory in `libexec`. Use `bin.install_symlink` for `bin/rill` inside that directory and install the three completion files into the shell-specific destinations. The private compiler and includes stay together under `Resources`. This follows the [Homebrew formula layout](https://docs.brew.sh/Formula-Cookbook#variables-for-directory-locations).

The [installed shell check](../../scripts/installed_shells.py) tests the ZIP in a path with spaces, compares packaged completions with generated source, invokes Bash completion and Fish candidates, and checks Zsh registration and the autoloaded argument specification. It switches a stable command link between two staged copies in a disposable prefix. The first trial exposed a lost compiler when invoked through the link. Resource lookup now resolves the real executable first. A compiler beside the link must not mask a missing bundled copy.

This verifies the filesystem layout. A tap installation and upgrades between published versions have separate acceptance criteria. Before publishing a formula, test installation, upgrade, rollback and removal on Apple silicon with the exact published artifacts. Verify compiler imports and shell activation without changing user startup files or disabling quarantine. The ad-hoc preview has no Developer ID notarization.

## Client options

| Option | Evidence and decision |
| --- | --- |
| Other desktop clients | Retain the macOS workbench and CLI as the supported execution surfaces. Exchange reviewed JSON files with other clients. The [migration checks](../PROJECT-REVIEW.md) cover selected fields and actual HTTP captures. Native profiles, drafts, history and Keychain state do not form a portable desktop runtime. |
| Browser | Use the self-contained offline report for inspection. The [HTTPie client guide](https://httpie.io/docs/desktop) describes handing local and firewall-protected requests to Desktop. Running Rill requests through a hosted relay would expose request content and cannot reproduce local mTLS identity selection or loopback services. No relay or local control port is proposed. |
| Optional sync | HTTPie documents [account-based synchronization](https://httpie.io/docs/desktop#real-time-sync). Rill's file exchange, explicit Git export and token-protected read-only sharing cover review and handoff. They cannot resolve two simultaneous writers. Keep sync out of the 1.0 execution path. Any future implementation needs opt-in per workspace, explicit field selection, revision conflicts, deletion and recovery tests. Credentials and session cookies should stay local. |
| Extensions | [HTTPie Terminal plugins](https://httpie.io/docs/cli/plugins) are a separate ecosystem. Rill already has a reviewed, hash-bound local registry for request templates and mock data. Keep those data services and re-approve changed files. Loading executable third-party modules would expand the current permission model. No client plugin is installed or executed during migration. |

The installed Desktop comparison still needs an operator to repeat the same local tasks in both apps using a disposable profile. Compare request selection, inherited credentials, GraphQL variables, repeated query fields, multipart text and a rejected file upload. Compare the received HTTP messages and exported files. Check keyboard navigation, focus restoration and VoiceOver announcements separately. Record app versions and safe observations only.
