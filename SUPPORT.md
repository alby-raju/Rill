# Getting help

## Find the right guide

Rill 1.0.0 targets macOS 15 and later on Apple silicon and Intel. Check [Releases](https://github.com/alby-raju/Rill/releases) for available files. Use [installation and discovery](docs/CLI.md#installation-and-discovery) for both the app and the standalone CLI.

| What happened? | Try this first |
| --- | --- |
| Terminal says `command not found` or rejects an option | Check [PATH and the active version](docs/CLI.md#troubleshooting). |
| A collection sends the wrong request | [Check selection](docs/CLI-SELECTION.md), then run `rill run FILE --dry-run --show-origins` locally. |
| The API returns 401 or 403 | Review [secret bindings](docs/CLI.md#bearer-tokens-and-api-keys) or [OAuth settings](docs/CLI-OAUTH.md). |
| A certificate or hostname check fails | Follow [TLS diagnostics](docs/CLI-TLS-DIAGNOSTICS.md) with verification enabled. |
| An edit failed to save | Keep the workspace open, resolve the reported problem and [retry the save](docs/WORKBENCH-TOOLS.md#automatic-saving). |
| Ask Rill cannot answer or prepare a test | Check Apple Intelligence availability in **Settings → AI agents**. If you chose IBM Bob, check its setup. See [Ask Rill troubleshooting](docs/ASK-RILL.md#troubleshooting). Keep private data out of chat. |
| A test fails or differs from a previous run | [Investigate the report](docs/RUN-INVESTIGATION.md) or reproduce it with the [local kit](verification/README.md). |

## Ask the community

Use [Q&A Discussions](https://github.com/alby-raju/Rill/discussions/categories/q-a) for usage questions and mark a helpful answer when your question is resolved. Explore larger proposals in [Ideas](https://github.com/alby-raju/Rill/discussions/categories/ideas), and share synthetic workflows in [Show and tell](https://github.com/alby-raju/Rill/discussions/categories/show-and-tell). Announcements contain maintainer updates; General and Polls are available for broader community conversations.

Use [GitHub Issues](https://github.com/alby-raju/Rill/issues) for reproducible bugs and focused feature requests. Search existing issues first. Security reports follow [SECURITY.md](SECURITY.md), not a public bug report.

## Report a bug

Include these details so others can reproduce the behavior.

- Rill version/commit, macOS version, CPU architecture and installation method.
- Exact steps, expected result and actual result, including whether it survives restart.
- A synthetic request or the named [verification-kit](verification/README.md) case that reproduces it.
- A screenshot or redacted report when useful. Remove credentials, private endpoints and personal data.

For CLI failures, run `echo $?` immediately after the failing command. Record that exit code, a sanitized command and whether output used `--json` or plain text. These commands identify the copy of Rill and the options it supports.

```sh
command -v rill
type -a rill
rill --version
rill doctor --json
rill help run
```

Summarize the relevant results. Remove usernames, local paths, hostnames and private URLs. Do not post environment dumps, terminal transcripts, raw HTTP bodies, comparison snapshots or private HTML diffs. For a slow interaction, describe when the delay occurs and how many tabs, requests or bytes are involved. Collect process samples only with explicit consent and keep raw samples private.

Check [features and limits](docs/FEATURES.md) before relying on import, protocol, script or schema compatibility. A feature request should describe the workflow and expected outcome rather than assume another tool's implementation can be reused.

Follow the [community conduct policy](docs/CODE_OF_CONDUCT.md). Maintainer availability varies; community channels do not provide a response-time or feature-delivery guarantee.
