# <img src="web/icon.svg" width="36" alt=""> Rill

**An AI-first API workbench for macOS.** Ask Rill to help plan a test, investigate a response or draft a change. Review what will run, then save a check you can repeat from the Mac app or Terminal. [AI chat is an optional preview](#ask-rill).

<!-- BEGIN published release -->

**[Download for Mac](https://github.com/alby-raju/Rill/releases/download/v1.4.1/Rill-1.4.1-arm64.dmg)** · [Standalone CLI](https://github.com/alby-raju/Rill/releases/download/v1.4.1/RillCLI-1.4.1-arm64.zip) · [Handbook](docs/README.md) · [Release notes](https://github.com/alby-raju/Rill/releases/tag/v1.4.1)

**Rill 1.4.1 · Build 21**　Apple silicon · macOS 15 or later

<!-- END published release -->

See [what’s new in 1.4.1](docs/FEATURES.md#new-in-141) and [what’s next](ROADMAP.md).

[Install](#install-rill-on-mac) · [First request](#send-your-first-request) · [Visual tour](#build-and-organize-requests) · [Ask Rill](#ask-rill) · [Terminal](#use-terminal) · [MCP](#connect-a-coding-agent-over-mcp) · [Support](#feedback-and-support)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/welcome-dark.png">
  <img src="docs/images/welcome-light.png" alt="Rill Home. Send sample request starts a local API. The first two cards open Test an API spec and Ask Rill.">
</picture>

## Install Rill on Mac

1. Check the chip and macOS version in **Apple menu → About This Mac**.
2. Open the downloaded disk image, drag **Rill** to **Applications** and launch it there. The app includes the CLI.
3. Choose **Rill → About Rill** to confirm the version. If macOS reports a security problem, stop and [verify the download](docs/RELEASE.md#verify-a-download).

**Terminal only?** Unzip the standalone download, keep the folder intact and [install the command](docs/CLI.md#installation-and-discovery).

<details>
<summary>Earlier release · Rill 1.0.0</summary>

<a id="download-rill-100"></a>

[Mac app and CLI](https://github.com/alby-raju/Rill/releases/download/v1.0.0/Rill-1.0.0-arm64.dmg) · [Standalone CLI](https://github.com/alby-raju/Rill/releases/download/v1.0.0/RillCLI-1.0.0-arm64.zip) · [Checksums and notes](https://github.com/alby-raju/Rill/releases/tag/v1.0.0)

The one-click sample arrived in 1.1.0. In 1.0.0, [set up a local health check by hand](docs/WORKBENCH-TOOLS.md#set-up-a-mock-by-hand).

</details>

## Send your first request

Choose **Send sample request** on Home. If you see **Open Library**, [look below the action cards](docs/images/home-returning.png).

Rill starts a server on this Mac, saves **Local health check** under **Unfiled** and sends `GET /health`. No account, token or external API is needed.

[![Local health check in Rill. Expected status is 200 in the request. The response shows HTTP 200 and one passing check.](docs/images/sample-passing-light.png)](docs/images/sample-passing-light.png)

**Read the result.** The response opens on **Body** with the JSON reply `{"status":"ok","message":"Hello from Rill!"}`. Choose **Checks** in the response pane to see that the server returned the expected status of `200`.

<details>
<summary>Try a failing check and fix it</summary>

Choose **Try 201**, then **Send**. Open **Checks** in the response pane. The server still returns `200`. Only your expectation changed.

[![The same local request now expects 201. Rill shows Expected 201, received 200 and offers Use 200.](docs/images/sample-failure-dark.png)](docs/images/sample-failure-dark.png)

Choose **Use 200**, then **Send**. Open **Checks** in the response pane to see the passing result.

Inspect [Run evidence](docs/WORKBENCH-TOOLS.md#read-the-run-evidence) for the recorded attempt. You can also [verify a new check against two examples](docs/WORKBENCH-TOOLS.md#verify-a-check-before-applying-it) before changing the request.

</details>

Keep the server running for another test or choose **Local Mocks → Stop**.

## Build and organize requests

Press **⌘K** from Home and type a name or URL. Use the arrow keys and Return to open a match. In a collection, click a request once to open it. To [rename it](docs/guide/organize-work.md#rename-move-or-copy-requests), double-click its name in the sidebar.

[![The workspace Library lists Store API with two requests and a separate unfiled Service health request.](docs/images/library-light.png)](docs/images/library-light.png)

*Choose Open Library on Home to see which requests belong to a collection. In this example, running Store API leaves Service health out.*

| What you have | Where to start |
| --- | --- |
| A Swagger or OpenAPI definition | Choose **Test an API spec** on Home. [Review warnings and import usable requests](docs/guide/test-and-automate.md#check-an-api-definition). Fix required inputs before sending. |
| A URL and a method | Choose **New request**. [Start from a template](docs/images/request-templates-dark.png) or [build a blank request](docs/guide/send-and-inspect.md#build-and-send-a-request). |
| A cURL command or an existing collection | [Preview the import](docs/DESKTOP-EXCHANGE.md#commands-and-archive-imports). Review omitted settings before applying it. The Mac Postman importer omits scripts and tests. |
| Different test servers | [Set up an environment](docs/DESKTOP-EXCHANGE.md#variables-and-paths) and reuse `{{base_url}}`. Keep credentials in [authentication profiles](docs/DESKTOP-EXCHANGE.md#add-authentication). |
| A response to check | [Inspect the JSON](docs/WORKBENCH-TOOLS.md#read-the-url-and-response), then [add an assertion or capture a value](docs/guide/send-and-inspect.md#add-a-check-or-capture-a-value). |
| Several related requests | [Group them in a collection](docs/guide/organize-work.md#create-a-collection), [run the group](docs/WORKBENCH-TOOLS.md#run-a-saved-collection) and [investigate failures](docs/RUN-INVESTIGATION.md). |

<details>
<summary>See how a collection becomes a test run</summary>

[![Store API contains List customers and List orders. The collection header offers Test collection with Ask Rill.](docs/images/collection-dark.png)](docs/images/collection-dark.png)

**Check the scope.** Review the requests and any inherited authentication. **Test collection with Ask Rill** prepares a review of the whole collection, including requests hidden by the filter.

[![The review lists the requests and their destinations before approval.](docs/images/collection-review.png)](docs/images/collection-review.png)

**Check the destination.** Review each method, server and request count before choosing **Approve & Run**. [How collection reviews work](docs/ASK-RILL.md#run-a-saved-collection)

</details>

## Ask Rill

Press **⇧⌘J** with a request open. Choose **Explain request** to check its method, body type and checks. Use **Local tools** beside the message field to [look up recent results](docs/ASK-RILL.md#repeat-a-test-and-read-the-results) or search **Offline Help**. These controls work without a model.

**Try the chat preview.** AI chat is off by default. Open **AI settings** beside **History** below the message box to [enable English conversation](docs/ASK-RILL.md#enable-the-chat-preview). Choose Apple Intelligence on a compatible Mac running macOS 26 or later, [OpenAI or Google Gemini](docs/ASK-RILL.md#connect-google-gemini-or-openai) with an API key, or [IBM Bob](docs/ASK-RILL.md#connect-ibm-bob). The preview stays on across windows until you quit, turn it off or change the provider configuration.

Try “Create a local mock called Sample.” Review the name and apply the change, then ask “Can we set it to port 4000?” Check the project and port before applying. If Rill offers to open Local Mocks, “yes please” can bring up that review. The server starts only when you choose **Start** in Local Mocks.

[![Chat history showing a saved sample conversation with distinct You and Rill messages.](docs/images/agent-transcript.png)](docs/images/agent-transcript.png)

**Choose what to share.** For external providers, review the message and [included context](docs/ASK-RILL.md#privacy-and-limits). Choose **Keep local**, **Share once** or **Share for this chat**. The last option covers future messages in this conversation and window. Choose **Stop sharing** to restore the prompt before each message. A new chat resets permission. Including up to four recent turns is optional and separate from saving chat history.

Reopen Ask Rill to **Resume chat** or **Resume review**. Models can still lose track of a follow-up. [Check the last turn’s diagnostics](docs/ASK-RILL.md#read-last-turn-diagnostics) and review each proposal. Sharing a message or typing “yes” never approves a workspace change or API run.

To [try one request](docs/ASK-RILL.md#try-one-request), choose **Test with AI** on the request. For a file, choose **Attach JSON** and [select an operation](docs/ASK-RILL.md#use-your-own-api). Review the destination, credentials and count before **Approve & Run**. **Cancel** sends nothing.

The separate [Draft from Description](docs/WORKBENCH-TOOLS.md#draft-from-a-description) tool can use Apple Intelligence or a configured loopback service. Keep secrets out of chat and descriptions.

## Use Terminal

With the app in Applications, preview a request without sending traffic.

```sh
/Applications/Rill.app/Contents/Helpers/rill request GET https://example.test/health --offline
```

Look for `sendsRequests` set to `false`. To make a real call on your Mac, [start the practice server](docs/CLI.md#start-a-local-practice-server) and [run a collection](docs/CLI.md#run-your-first-collection). For scripts and CI, see the [command reference](docs/CLI-REFERENCE.md).

## Connect a coding agent over MCP

The **Rill CLI for Mac** lets [IBM Bob Shell](docs/CLI-AGENTS.md#ibm-bob-shell) or [ChatGPT desktop in a local Codex project](docs/CLI-AGENTS.md#chatgpt-desktop-with-a-local-codex-project) work with one project while Rill stays closed. For the executable path, use `/Applications/Rill.app/Contents/Helpers/rill` or run `command -v rill` if you installed the command.

[Check the connection offline](docs/CLI-AGENTS.md#verify-the-connection-offline), then [try a preview, a login regression or a local mock](docs/CLI-AGENTS.md#mcp-use-cases). In the Mac app, choose **Help → Rill Offline Help → MCP** for [setup and troubleshooting](docs/guide/mcp.md).

## Choose your next task

**[Browse the handbook](docs/README.md)** for every Help topic and the detailed guides. In the Mac app, choose **Help → Rill Offline Help**.

[Local mock servers](docs/LOCAL-MOCKS.md) · [GraphQL and live protocols](docs/guide/protocols.md) · [Rill Web](docs/WEB.md) · [Account sync](docs/ACCOUNT-SYNC.md) · [Features and limits](docs/FEATURES.md) · [Roadmap](ROADMAP.md)

## Feedback and support

**Help improve [Ask Rill follow-ups](ROADMAP.md#reliable-ask-rill-follow-ups).** If a follow-up went wrong, [report it](https://github.com/alby-raju/Rill/issues/new?template=bug_report.yml) with your Rill version, provider and a short exchange using made-up names. Include what you expected and what Rill did. We also welcome [ideas for chat](https://github.com/alby-raju/Rill/discussions/categories/ideas).

[Get help](SUPPORT.md) · [Ask a question](https://github.com/alby-raju/Rill/discussions/categories/q-a) · [Report a bug](https://github.com/alby-raju/Rill/issues/new?template=bug_report.yml) · [Request a feature](https://github.com/alby-raju/Rill/issues/new?template=feature_request.yml) · [Report a vulnerability privately](https://github.com/alby-raju/Rill/security/advisories/new)

Issues and discussions are public. Share only sample data. A [request for a private conversation](SUPPORT.md#request-a-private-conversation) also starts with a public post. Pull requests are open to [invited collaborators](CONTRIBUTING.md).

## License

Rill is free to use at home and at work. You can inspect the source and make private changes.

- **Share Rill as Rill.** You can mirror unchanged published source and official packages. Keep the Rill name, branding, license and notices. Label your own builds from unchanged source as unofficial and include the source revision.
- **Get written permission first** to distribute modified versions of covered material or offer it under a different product or project name. This includes listing the unchanged app under another name on a download page or in a store.

See the [Rill Source-Available License 1.1](LICENSE) and [request permission](https://github.com/alby-raju/Rill/discussions). Material previously released under MIT, including Rill 1.0.0, keeps its MIT terms. See [licensing and dependencies](docs/DEPENDENCIES.md) for the exact boundary.

[Security](SECURITY.md) · [Roadmap](ROADMAP.md) · [Changelog](CHANGELOG.md) · [Third-party notices](THIRD_PARTY_NOTICES.txt)
