# Rill

Send a request, run a collection or check how an API handles repeated traffic. You can try a local server in **Workbench** or **Terminal** without an account. For help understanding, editing and testing requests, open **Ask Rill** in the Mac app.

## Install Rill 1.0

Requires **macOS 15 or later**. Open **Apple menu → About This Mac** and look for **Chip** or **Processor**.

| Your Mac | App with CLI | CLI alone |
| --- | --- | --- |
| Apple chip, such as M1 or M4 | [Download DMG](https://github.com/alby-raju/Rill/releases/download/v1.0.0/Rill-1.0.0-arm64.dmg) | [Download ZIP](https://github.com/alby-raju/Rill/releases/download/v1.0.0/RillCLI-1.0.0-arm64.zip) |
| Intel processor | [Download DMG](https://github.com/alby-raju/Rill/releases/download/v1.0.0/Rill-1.0.0-x86_64.dmg) | [Download ZIP](https://github.com/alby-raju/Rill/releases/download/v1.0.0/RillCLI-1.0.0-x86_64.zip) |

For the app, open the DMG, drag **Rill** to **Applications** and open it there. For Terminal, follow [CLI setup](docs/CLI.md#installation-and-discovery). The DMG already includes the command. [Release notes and checksums](https://github.com/alby-raju/Rill/releases/tag/v1.0.0)

## Send your first request

On the home screen, choose **New request** or **Import request**. **Library** opens saved collections and requests. **Browse all** opens the complete set of workspace tools.

1. Use a test URL you have permission to call, or [create a practice API on your Mac](docs/wiki/Workbench-Quick-Start.md).
2. Choose **New request → Blank request**. Keep **GET** and paste the URL.
3. Choose **Send**. Inspect the status and body. Add an expected status under **Checks**. Rill saves your changes automatically on this Mac.

![Rill showing a successful GET request, its status check and the JSON reply](docs/images/workbench-dark.png)

## Ask about an API

Open [Ask Rill](docs/ASK-RILL.md) from the home screen or request toolbar, or press **⇧⌘J**. The chat floats over Workbench. It defaults to on-device Apple Intelligence, which requires a compatible Mac running macOS 26 or later. To [connect IBM Bob](docs/ASK-RILL.md#connect-ibm-bob), open **Settings → AI agents** and choose **Use IBM Bob** after setup.

Try “What does this request do?” or “What should I check in the response?” Ask for a sample JSON body and review it before applying it. Rill saves an approved edit locally. Keep secrets out of chat. The clock opens [encrypted local history](docs/ASK-RILL.md#find-a-previous-answer). Turn off **Save chats** there to pause recording.

To send the open request, choose **Test with AI** and press **Return**. Check the destination and request count, then choose **Approve & Run**. Ask a follow-up like “Why might that check have failed?”

![Ask Rill chat with a welcome wave and a message box for instructions and attachments](docs/images/agent-chat.png)

## Use Terminal

After [installing the command](docs/CLI.md), try a request or preview a collection. Replace the address and filename with yours.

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
