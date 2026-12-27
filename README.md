# <img src="web/icon.svg" width="36" alt=""> Rill

**An API workbench for Mac and Terminal.** Build a request, inspect a response and run a collection from the same local workspace. Try a mock API on your Mac without an account.

[First request](docs/wiki/Workbench-Quick-Start.md) · [CLI walkthrough](docs/CLI.md) · [Ask Rill](docs/ASK-RILL.md) · [What's new](CHANGELOG.md) · [Wiki](https://github.com/alby-raju/Rill/wiki)

## Download Rill 1.0.0

Requires **macOS 15 or later**. In **Apple menu → About This Mac**, look for **Chip** or **Processor**. The app includes the CLI.

| Your Mac | Signed and notarized app | Standalone CLI |
| --- | --- | --- |
| Apple silicon (M series) | [Download Apple silicon DMG](https://github.com/alby-raju/Rill/releases/download/v1.0.0/Rill-1.0.0-arm64.dmg) | [arm64 ZIP](https://github.com/alby-raju/Rill/releases/download/v1.0.0/RillCLI-1.0.0-arm64.zip) |
| Intel | [Download Intel DMG](https://github.com/alby-raju/Rill/releases/download/v1.0.0/Rill-1.0.0-x86_64.dmg) | [x86_64 ZIP](https://github.com/alby-raju/Rill/releases/download/v1.0.0/RillCLI-1.0.0-x86_64.zip) |

Open the disk image, drag **Rill** to **Applications**, then open it there. macOS may ask you to [confirm the first launch](https://support.apple.com/en-us/102445). Keep Gatekeeper enabled. If you see a security warning, check the [release and checksums](https://github.com/alby-raju/Rill/releases/tag/v1.0.0) before continuing.

## Send your first request

Click the wave logo to go Home. The grid below it opens **Workspace tools**. Use **Import request** for an existing command or follow these steps to start from scratch.

1. Use a test URL you have permission to call, or [create a practice API on your Mac](docs/wiki/Workbench-Quick-Start.md).
2. Choose **New request → Blank request**. Keep **GET** and paste the URL.
3. Choose **Send**. Inspect the status and body. Add an expected status under **Checks**. Rill saves your changes automatically on this Mac.

![Rill showing a successful GET request, its status check and the JSON reply](docs/images/workbench-dark.png)

## Ask about an API

Open [Ask Rill](docs/ASK-RILL.md) from the home screen or request toolbar, or press **⇧⌘J**. The chat floats over Workbench. It defaults to on-device Apple Intelligence, which requires a compatible Mac running macOS 26 or later. To [connect IBM Bob](docs/ASK-RILL.md#connect-ibm-bob), open **Settings → AI agents** and choose **Use IBM Bob** after setup.

Try “What does this request do?” or “What should I check in the response?” Ask for a sample JSON body and review it before applying it. Rill saves an approved edit locally. Keep secrets out of chat. The clock opens [encrypted local history](docs/ASK-RILL.md#find-a-previous-answer). Turn off **Save chats** there to pause recording.

To send the open request, choose **Test with AI** and press **Return**. Check the destination and request count, then choose **Approve & Run**. Ask a follow-up like “Why might that check have failed?”

<details>
<summary>See the Ask Rill workspace</summary>

![Ask Rill chat with a welcome wave and a message box for instructions and attachments](docs/images/agent-chat.png)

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

[Support](SUPPORT.md) · [Security](SECURITY.md) · [Contributing](CONTRIBUTING.md) · [Roadmap](ROADMAP.md) · [MIT license](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.txt)
