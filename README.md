# <img src="web/icon.svg" width="36" alt=""> Rill

**An API workbench for Mac and Terminal.** Build a request, inspect a response and run a collection from the same local workspace. Try a mock API on your Mac without an account.

[First request](docs/wiki/Workbench-Quick-Start.md) · [CLI walkthrough](docs/CLI.md) · [Ask Rill](docs/ASK-RILL.md) · [What's new](CHANGELOG.md) · [Wiki](https://github.com/alby-raju/Rill/wiki) · [Feedback](#feedback-and-support)

## Download Rill 1.0.0

Requires **Apple silicon and macOS 15 or later**. Check your chip in **Apple menu → About This Mac**.

**[Download the signed and notarized Mac app](https://github.com/alby-raju/Rill/releases/download/v1.0.0/Rill-1.0.0-arm64.dmg)** · [Standalone CLI ZIP](https://github.com/alby-raju/Rill/releases/download/v1.0.0/RillCLI-1.0.0-arm64.zip) · [Checksums and release notes](https://github.com/alby-raju/Rill/releases/tag/v1.0.0)

The disk image includes the app and CLI. Open the DMG, drag **Rill** to **Applications** and open it there. macOS may ask you to [confirm the first launch](https://support.apple.com/en-us/102445). Keep Gatekeeper enabled. If macOS reports a security problem, stop and [check the download](docs/RELEASE.md).

## Send your first request

Click the wave logo to go Home. In a build from this branch, choose **Send sample request**. Rill starts a local API and sends `GET /health`. In **Checks**, choose **Try 201 → Send**, then **Use 200 → Send** to see why the result changes.

In **1.0.0**, the grid below the logo opens **Workspace tools**. Use **Import request** for an existing command or follow these steps to start from scratch.

1. Use a test URL you have permission to call, or [create a practice API on your Mac](docs/wiki/Workbench-Quick-Start.md).
2. Choose **New request → Blank request**. Keep **GET** and paste the URL.
3. Choose **Send**. Inspect the status and body. Add an expected status under **Checks**. Rill saves your changes automatically on this Mac.

![Rill showing a successful GET request, its status check and the JSON reply](docs/images/workbench-dark.png)

## Ask Rill

Open [Ask Rill](docs/ASK-RILL.md) from the home screen or request toolbar, or press **⇧⌘J**. The chat floats over Workbench. It defaults to on-device Apple Intelligence, which requires a compatible Mac running macOS 26 or later. To [connect IBM Bob](docs/ASK-RILL.md#connect-ibm-bob), open **Settings → AI agents** and choose **Use IBM Bob** after setup.

With every tab closed, try “List my collections”, “Run all collections” or “Create a collection called Receipts”. You can [work across Rill](docs/ASK-RILL.md#work-across-rill) by naming a saved request, changing an environment or opening a tool. Review one action at a time.

Try “What does this request do?” or “What should I check in the response?” Ask for a sample JSON body and review it before applying it. Rill saves an approved edit locally. Keep secrets out of chat. The clock opens [encrypted local history](docs/ASK-RILL.md#find-a-previous-answer). Turn off **Save chats** there to pause recording.

For an open request, choose **Test with AI** and press **Return**. For a [saved collection](docs/ASK-RILL.md#run-a-saved-collection), choose **Test collection with Ask Rill** on its tab. Check the destinations and request count, then choose **Approve & Run**. Ask a follow-up like “Why might that check have failed?”

<details>
<summary>See the Ask Rill workspace</summary>

![Ask Rill chat with a paper plane above the message box for instructions and attachments](docs/images/agent-chat.png)

</details>

## Use Terminal

Follow the [CLI setup guide](docs/CLI.md#installation-and-discovery) for the app or ZIP. Replace the example address and filename with your own. The first command sends a request. The second previews a collection without sending it.

```sh
rill request GET https://api.example.com/health
rill run ./collection.json --server https://api.example.com --dry-run
```

Remove `--dry-run` when the destination and selection are correct. Watch progress in Terminal and check the final summary.

| I need to… | Guide |
| --- | --- |
| Set PATH, send a request or run a JSON file | [CLI step by step](docs/CLI.md) |
| Use variables, credentials or private certificates | [Mac app](docs/DESKTOP-EXCHANGE.md) · [CLI](docs/CLI.md#use-your-own-server) |
| Run one request from a collection | [Choose by name, path or ID](docs/CLI-SELECTION.md) |
| Automate a test or troubleshoot a failure | [Command reference](docs/CLI-REFERENCE.md) · [Troubleshooting](docs/CLI.md#troubleshooting) |
| Explore the rest of Rill | [Features and limits](docs/FEATURES.md) · [Wiki](https://github.com/alby-raju/Rill/wiki) |

## License

Rill is free to use at home and at work. The [Rill Source-Available License](LICENSE) lets you inspect the source and make private changes. You can share unchanged official packages. Distributing modified or rebranded versions that include new Rill material requires written permission.

The published **1.0.0** downloads above and earlier MIT material keep their MIT terms. See [licensing and dependencies](docs/DEPENDENCIES.md) for the exact boundary.

## Feedback and support

**[Report a bug](https://github.com/alby-raju/Rill/issues/new?template=bug_report.yml)** · **[Request an enhancement](https://github.com/alby-raju/Rill/issues/new?template=feature_request.yml)** · [Ask a question](https://github.com/alby-raju/Rill/discussions/categories/q-a)

Everyone can report problems and suggest improvements. Rill is independently maintained, and only invited collaborators can open pull requests. See [how to contribute](CONTRIBUTING.md) for examples.

Issues are public. Use sample data and [report security vulnerabilities privately](https://github.com/alby-raju/Rill/security/advisories/new).

---

[Support](SUPPORT.md) · [Security](SECURITY.md) · [Roadmap](ROADMAP.md) · [Rill license](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.txt)
