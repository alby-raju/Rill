# <img src="web/icon.svg" width="36" alt=""> Rill

**Send a request, inspect the reply and turn it into a repeatable API test.** Rill runs on your Mac. The app and command-line tool can use the same local workspace. You can try both without an account or a live API.

[Download](#download-rill-100) · [First request](#send-your-first-request) · [Step-by-step handbook](docs/README.md) · [Ask Rill](docs/ASK-RILL.md) · [Terminal](docs/CLI.md) · [Get help](#feedback-and-support)

## Download Rill 1.0.0

**[Download the Mac app and CLI](https://github.com/alby-raju/Rill/releases/download/v1.0.0/Rill-1.0.0-arm64.dmg)** · [Standalone CLI ZIP](https://github.com/alby-raju/Rill/releases/download/v1.0.0/RillCLI-1.0.0-arm64.zip) · [Checksums and release notes](https://github.com/alby-raju/Rill/releases/tag/v1.0.0)

1. Check **Apple menu → About This Mac** for **Apple silicon** and **macOS 15 or later**.
2. Open the signed and notarized disk image. Drag **Rill** to **Applications**.
3. Open **Rill** from Applications. macOS may ask you to [confirm the first launch](https://support.apple.com/en-us/102445). If macOS reports a security problem, stop and [check the download](docs/RELEASE.md). Keep Gatekeeper enabled.

The download is **1.0.0**. This branch also contains [changes planned for 1.1.0](CHANGELOG.md). Choose **Rill → Copy Rill version** to check your build.

## Send your first request

Try a health check that stays on your Mac. The practice server answers with `200 OK` and a short message.

1. In **1.0.0**, [create a local API and copy its address](docs/wiki/Workbench-Quick-Start.md#create-a-local-api). Leave the server running.
2. Choose **New request → Blank request**. Keep **GET**, paste the address and add `/health`.
3. Under **Checks**, set **Expected status** to `200`. Choose **Send**. Look for **1 check passed** and `{"ok":true}` in **Body**.
4. Change the expectation to `201` and send again. The server still replies `200`, so the check fails. Restore `200`, send again, then stop the server in **Local Mocks**.

**In the 1.1.0 preview**, choose **Home → Send sample request** to run the first three steps at once. Use **Try 201 → Send** and **Use 200 → Send** to try the same failure and recovery.

![Workbench showing the expected status on the left and a passing check above an example JSON response on the right](docs/images/workbench-dark.png)

## Choose your next task

| I want to… | Start here |
| --- | --- |
| Bring in a Postman collection, cURL command or other export | [Preview an import](docs/DESKTOP-EXCHANGE.md#commands-and-archive-imports) |
| Switch servers or sign in | [Environments](docs/DESKTOP-EXCHANGE.md#variables-and-paths) · [Credentials](docs/DESKTOP-EXCHANGE.md#add-authentication) · [Certificates](docs/DESKTOP-EXCHANGE.md#test-an-internal-https-server) |
| Run several tests together | [Mac collection runner](docs/WORKBENCH-TOOLS.md#run-a-saved-collection) · [CLI file runs](docs/CLI.md#run-your-first-collection) |
| Find out why a test failed | [Inspect a response](docs/WORKBENCH-TOOLS.md#inspect-and-transform-messages) · [Compare reports](docs/RUN-INVESTIGATION.md) |

Browse the [handbook](docs/README.md), [features and limits](docs/FEATURES.md) or [Wiki](https://github.com/alby-raju/Rill/wiki). In the app, open **Help → Rill Offline Help**.

## Ask Rill

Press **⇧⌘J** with a request open. Ask “What should I check in this response?” To run the request from chat, choose **Test with AI** and press **Return**. Check the destination and request count before choosing **Approve & Run**.

Chat uses [Apple Intelligence](docs/ASK-RILL.md#use-apple-intelligence) on compatible Macs with macOS 26 or later. You can also [connect IBM Bob](docs/ASK-RILL.md#connect-ibm-bob). Keep secrets out of chat.

**In the 1.1.0 preview**, try these two messages even without a model.

- “How do I create a workspace?” [Read the steps in chat](docs/ASK-RILL.md#find-instructions-offline) or choose **Read in Rill Help** to open the source topic.
- “Create a workspace called Sandbox.” [Review the name and switch](docs/ASK-RILL.md#create-a-workspace-and-a-collection) before moving to the new workspace.

## Use Terminal

With Rill in Applications, paste these commands into Terminal. The second prepares an example request offline. It sends no traffic.

```sh
/Applications/Rill.app/Contents/Helpers/rill --version
/Applications/Rill.app/Contents/Helpers/rill request GET https://example.test/health --offline
```

[Install the `rill` command](docs/CLI.md#installation-and-discovery) from the app or ZIP. Then [run a local practice server](docs/CLI.md#start-a-local-practice-server) and [test a collection](docs/CLI.md#run-your-first-collection) with sample data. For automation, see the [command reference](docs/CLI-REFERENCE.md).

## Feedback and support

[Ask a question](https://github.com/alby-raju/Rill/discussions/categories/q-a) · [Report a bug](https://github.com/alby-raju/Rill/issues/new?template=bug_report.yml) · [Request a feature](https://github.com/alby-raju/Rill/issues/new?template=feature_request.yml) · [Report a vulnerability privately](https://github.com/alby-raju/Rill/security/advisories/new)

Issues and discussions are public. Use sample data and remove credentials, private addresses and personal details. To [request a private conversation](https://github.com/alby-raju/Rill/issues/new?template=contact.yml), post only a neutral title and topic. The initial request is public.

See [troubleshooting and feedback](SUPPORT.md) for examples. Pull requests are open to [invited collaborators](CONTRIBUTING.md).

## License

Rill is free to use at home and at work. The [Rill Source-Available License](LICENSE) lets you inspect the source, make private changes and share unchanged official packages. Distributing modified or rebranded versions that include new Rill material requires written permission.

The published **1.0.0** downloads and earlier MIT material keep their MIT terms. See [licensing and dependencies](docs/DEPENDENCIES.md) for the exact boundary.

[Security](SECURITY.md) · [Roadmap](ROADMAP.md) · [Changelog](CHANGELOG.md) · [Third-party notices](THIRD_PARTY_NOTICES.txt)
