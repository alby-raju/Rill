# Getting help

[Step-by-step handbook](docs/README.md) · [Ask a question](https://github.com/alby-raju/Rill/discussions/categories/q-a) · [Report a bug](https://github.com/alby-raju/Rill/issues/new?template=bug_report.yml) · [Request a feature](https://github.com/alby-raju/Rill/issues/new?template=feature_request.yml)

**Issues and discussions are public.** If you suspect a vulnerability, [report it privately](https://github.com/alby-raju/Rill/security/advisories/new). Follow the [security policy](SECURITY.md) and leave sensitive details out of public posts.

## Find the right guide

1. Choose **Rill → Copy Rill version** or run `rill --version`. [Rill for Mac](https://github.com/alby-raju/Rill/releases/latest) requires Apple silicon and macOS 15 or later.
2. Open **Help → Rill Offline Help** and search for your task, or use the [handbook](docs/README.md). For a Terminal command, try `rill help run` or `rill --help`.
3. Use **Contact & feedback** in offline help to open a GitHub form. You can read the steps offline. Opening GitHub requires a connection. You review and submit the form yourself.

| What happened? | Try this first |
| --- | --- |
| I can’t find **Send sample request** | Select the wave icon to go Home. If you see **Open Library**, [look beside Quick actions](docs/images/home-returning.png). In 1.0.0, [create a mock by hand](docs/WORKBENCH-TOOLS.md#set-up-a-mock-by-hand). |
| I see HTTP 200 and a failed check | Compare **Expected status** with the actual status in **Checks**. In the [sample](docs/WORKBENCH-TOOLS.md#send-a-first-request), choose **Use 200**, then **Send**. |
| My local API stopped responding | Open **Local Mocks**. Restart the project and copy the current address. Port `0` can select a new port on each start. |
| Terminal says `command not found` or rejects an option | Check [PATH and the active version](docs/CLI.md#troubleshooting). |
| A collection sends the wrong request | [Check selection](docs/CLI-SELECTION.md), then preview the file with `rill run FILE --dry-run --show-origins`. |
| The API returns 401 or 403 | Review [Mac authentication](docs/DESKTOP-EXCHANGE.md#add-authentication), [CLI secret bindings](docs/CLI.md#bearer-tokens-and-api-keys) or [OAuth](docs/CLI-OAUTH.md). |
| A certificate or hostname check fails | Follow [TLS diagnostics](docs/CLI-TLS-DIAGNOSTICS.md) with verification enabled. |
| An edit failed to save | Keep the workspace open, resolve the reported problem and [retry the save](docs/WORKBENCH-TOOLS.md#automatic-saving). |
| Ask Rill says **Inference off** | English chat is off by default each launch. [Enable the preview for this session](docs/ASK-RILL.md#enable-the-chat-preview), or use [local reviews](docs/ASK-RILL.md#try-one-request) and [offline Help](docs/ASK-RILL.md#find-instructions-offline). |
| Rill asks to share every message | Review [what the provider will receive](docs/ASK-RILL.md#choose-what-to-share). Choose **Share for this chat** to skip repeated prompts. **Stop sharing** restores them. |
| A follow-up repeats an offer or names the wrong item | Cancel any incorrect review. Try the full action and exact name, then [tell us what happened](#if-ask-rill-loses-the-thread). |
| A test fails or differs from a previous run | [Investigate the report](docs/RUN-INVESTIGATION.md) or reproduce it with the [local kit](verification/README.md). |

## Ask the community

Use [Q&A](https://github.com/alby-raju/Rill/discussions/categories/q-a) for help. Describe the task, where you got stuck and what you already tried. If a guide led you to the wrong step, include the link and step number. Mark a helpful answer when your question is resolved.

Use [Ideas](https://github.com/alby-raju/Rill/discussions/categories/ideas) for early proposals and [Show and tell](https://github.com/alby-raju/Rill/discussions/categories/show-and-tell) for examples with sample data.

### Request a private conversation

For sensitive community matters, [request a private conversation](https://github.com/alby-raju/Rill/issues/new?template=contact.yml). **The initial request is public.** Use a neutral title such as “Contact request” and select a topic. Wait for a private channel before sharing any names, personal details or screenshots. For a software vulnerability, use the [private security report](https://github.com/alby-raju/Rill/security/advisories/new) instead.

## Report a bug

1. [Search existing reports](https://github.com/alby-raju/Rill/issues?q=is%3Aissue%20label%3Abug). If the problem is new, open the [bug form](https://github.com/alby-raju/Rill/issues/new?template=bug_report.yml).
2. Pick the affected area. Include your Rill version, macOS version, chip and installation method, or the browser for Rill Web.
3. List the fewest steps that reproduce the problem. Use a [local mock](docs/LOCAL-MOCKS.md) or a named [verification kit](verification/README.md) case when possible.
4. Describe what you expected and what happened. For a delay, include the number of tabs, requests or bytes involved.
5. Review screenshots and text before submitting. Remove credentials, private addresses, local paths, personal information and real request data.

For example, “I set the expected status to 201 in the local health check and pressed Send. I expected the check to fail because the server returned 200. The result still said ‘1 check passed’.”

### If Ask Rill loses the thread

We’re working on follow-up questions for 1.3.0. If you can reproduce a problem with made-up names in a test workspace, please [report it](https://github.com/alby-raju/Rill/issues/new?template=bug_report.yml). A short example helps more than a full transcript.

- Include the provider and model, what was selected, and whether sharing recent turns was on.
- Show the request, the offer or result, and your follow-up in order. For example, “After I saved port 4000 for Sample Mock, Rill offered to open Local Mocks. I replied ‘Can we open that?’ and got the same offer again.”
- Say which review you expected, which one appeared, and whether you applied or cancelled it. Include the phase and outcome from [Last turn diagnostics](docs/ASK-RILL.md#read-last-turn-diagnostics) if available.

Leave out provider keys, cookies, private prompts, actual project names and server addresses.

### If a Terminal command failed

Run `echo $?` immediately after the failing command to capture its exit code. Include that code, a command with made-up values and whether you used `--json`. Use these commands to identify the active installation.

```sh
command -v rill
type -a rill
rill --version
rill doctor --json
rill help run
```

Summarize only the relevant results. Keep environment dumps, terminal transcripts, process samples, raw HTTP bodies, comparison snapshots and private HTML reports off public pages.

## Request an enhancement

Check [features and limits](docs/FEATURES.md) and [existing requests](https://github.com/alby-raju/Rill/issues?q=is%3Aissue%20label%3Aenhancement). In the [feature form](https://github.com/alby-raju/Rill/issues/new?template=feature_request.yml), explain what takes extra work today and how you would know the change helped.

For example, “I compare results across two test environments. I’d like to find the fields that changed without copying both responses into another tool.”

See [more feedback examples](CONTRIBUTING.md#what-makes-a-useful-report) and the [community conduct policy](docs/CODE_OF_CONDUCT.md). Response times vary, and a request does not guarantee a release date.
