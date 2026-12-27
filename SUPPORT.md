# Getting help

**[Report a bug](https://github.com/alby-raju/Rill/issues/new?template=bug_report.yml)** · **[Request an enhancement](https://github.com/alby-raju/Rill/issues/new?template=feature_request.yml)** · [Ask a question](https://github.com/alby-raju/Rill/discussions/categories/q-a)

Issues are public. [Report vulnerabilities privately](https://github.com/alby-raju/Rill/security/advisories/new) or follow the [security policy](SECURITY.md).

## Find the right guide

Rill 1.0.0 targets macOS 15 and later on Apple silicon. Check [Releases](https://github.com/alby-raju/Rill/releases) for available files. Use [installation and discovery](docs/CLI.md#installation-and-discovery) for both the app and the standalone CLI.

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

Use [Q&A](https://github.com/alby-raju/Rill/discussions/categories/q-a) for help, [Ideas](https://github.com/alby-raju/Rill/discussions/categories/ideas) for early proposals and [Show and tell](https://github.com/alby-raju/Rill/discussions/categories/show-and-tell) for examples with sample data. Mark a helpful answer when your question is resolved.

## Report a bug

[Search existing reports](https://github.com/alby-raju/Rill/issues?q=is%3Aissue%20label%3Abug) first. If the problem is new, include enough detail to reproduce it.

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

## Request an enhancement

Check [features and limits](docs/FEATURES.md) and [existing requests](https://github.com/alby-raju/Rill/issues?q=is%3Aissue%20label%3Aenhancement). Describe what takes extra work today and how the change would help. See the [feedback examples](CONTRIBUTING.md#what-makes-a-useful-report).

Please follow the [community conduct policy](docs/CODE_OF_CONDUCT.md). Response times vary, and a request does not guarantee a release date.
