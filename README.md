# Rill

Send a request, run a collection or check how an API handles repeated traffic. Use the **Mac app**, describe the test in **Ask Rill**, or run it from **Terminal**. You can start with a local server and no account.

## Install Rill 1.0

Requires **macOS 15 or later**. Open **Apple menu → About This Mac** and look for **Chip** or **Processor**.

| Your Mac | App with CLI | CLI alone |
| --- | --- | --- |
| Apple chip, such as M1 or M4 | [Download DMG](https://github.com/alby-raju/Rill/releases/download/v1.0.0/Rill-1.0.0-arm64.dmg) | [Download ZIP](https://github.com/alby-raju/Rill/releases/download/v1.0.0/RillCLI-1.0.0-arm64.zip) |
| Intel processor | [Download DMG](https://github.com/alby-raju/Rill/releases/download/v1.0.0/Rill-1.0.0-x86_64.dmg) | [Download ZIP](https://github.com/alby-raju/Rill/releases/download/v1.0.0/RillCLI-1.0.0-x86_64.zip) |

For the app, open the DMG, drag **Rill** to **Applications** and open it there. For Terminal, follow [CLI setup](docs/CLI.md#installation-and-discovery). The DMG already includes the command. [Release notes and checksums](https://github.com/alby-raju/Rill/releases/tag/v1.0.0)

## Send your first request

1. Use a test URL you have permission to call, or [create a practice API on your Mac](docs/wiki/Workbench-Quick-Start.md).
2. Choose **New request → Blank request**. Keep **GET** and paste the URL.
3. Choose **Send**. Inspect the status and body. Add an expected status under **Checks** and press **⌘S** to save the request.

![Rill showing a successful GET request, its status check and the JSON reply](docs/images/workbench-dark.png)

## Run a test in chat

Open **Ask Rill** with **⇧⌘J**. Choose **Collection JSON**, attach a file and enter the test server. Try **Run this collection**. Review the destination and count, then choose **Approve & Run**.

Quick commands work offline. For more flexible wording, [connect IBM Bob, Apple Intelligence or Ollama](docs/ASK-RILL.md). Rill measures response times, counts passing checks and shows failures as part of the run.

![Ask Rill with a choice of sources and example prompts for one request or a load test](docs/images/agent-chat.png)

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
