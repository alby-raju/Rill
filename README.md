# <img src="web/icon.svg" width="36" alt=""> Rill

**An API client for macOS.** Send a request, inspect the reply and save a check you can run again from the Mac app or Terminal. Try it with a local API before connecting to your own server.

<!-- BEGIN published release -->

**[Download for Mac](https://github.com/alby-raju/Rill/releases/download/v1.1.0/Rill-1.1.0-arm64.dmg)** · [Standalone CLI](https://github.com/alby-raju/Rill/releases/download/v1.1.0/RillCLI-1.1.0-arm64.zip) · [Handbook](docs/README.md) · [Release notes](https://github.com/alby-raju/Rill/releases/tag/v1.1.0)

**Rill 1.1.0 · Build 15**　Apple silicon · macOS 15 or later

<!-- END published release -->

[Install](#install-rill-on-mac) · [First request](#send-your-first-request) · [Visual tour](#build-and-organize-requests) · [Ask Rill](#ask-rill) · [Terminal](#use-terminal) · [Support](#feedback-and-support)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/welcome-dark.png">
  <img src="docs/images/welcome-light.png" alt="Rill Home. Send sample request starts a local API. The three shortcuts below create a request, import a command or open Ask Rill.">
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

Choose **Send sample request** on Home. If you see **Open Library**, [look beside Quick actions](docs/images/home-returning.png).

Rill starts a server on this Mac, saves **Local health check** under **Unfiled** and sends `GET /health`. No account, token or external API is needed.

[![Local health check in Rill. Expected status is 200 in the request. The response shows HTTP 200 and one passing check.](docs/images/sample-passing-light.png)](docs/images/sample-passing-light.png)

**Read the result.** The server returned `200`, which matches the expected status. Choose **View reply** to see `{"status":"ok","message":"Hello from Rill!"}`, then return to **Checks** in the response pane.

<details>
<summary>Try a failing check and fix it</summary>

Choose **Try 201**, then **Send**. The server still returns `200`. Only your expectation changed.

[![The same local request now expects 201. Rill shows Expected 201, received 200 and offers Use 200.](docs/images/sample-failure-dark.png)](docs/images/sample-failure-dark.png)

Choose **Use 200**, then **Send**. The check passes again.

</details>

Keep the server running for another test or choose **Local Mocks → Stop**.

## Build and organize requests

[![The workspace Library lists Store API with two requests and a separate unfiled Service health request.](docs/images/library-light.png)](docs/images/library-light.png)

*Choose Open Library on Home to see which requests belong to a collection. In this example, running Store API leaves Service health out.*

| What you have | Where to start |
| --- | --- |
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

Press **⇧⌘J** and ask *How do I create a workspace?* Rill can answer from the offline handbook. Choose **Read in Rill Help** to open the source.

[![Ask Rill answers a workspace question with four steps, a link to the Help topic and a suggested action.](docs/images/agent-guide.png)](docs/images/agent-guide.png)

To make a change, try *Create a workspace called Sandbox*. Review the name before choosing **Create and switch**. [Guide answers and simple creation requests](docs/ASK-RILL.md#create-a-workspace-and-a-collection) work without a model.

For model-assisted tasks, [check what your provider receives](docs/ASK-RILL.md#privacy-and-limits) and choose [Apple Intelligence](docs/ASK-RILL.md#use-apple-intelligence) or [IBM Bob](docs/ASK-RILL.md#connect-ibm-bob). Leave credentials out of chat.

## Use Terminal

With the app in Applications, preview a request without sending traffic.

```sh
/Applications/Rill.app/Contents/Helpers/rill request GET https://example.test/health --offline
```

Look for `sendsRequests` set to `false`. To make a real call on your Mac, [start the practice server](docs/CLI.md#start-a-local-practice-server) and [run a collection](docs/CLI.md#run-your-first-collection). For scripts and CI, see the [command reference](docs/CLI-REFERENCE.md).

## Choose your next task

**[Browse the handbook](docs/README.md)** for every Help topic and the detailed guides. In the Mac app, choose **Help → Rill Offline Help**.

[Local mock servers](docs/LOCAL-MOCKS.md) · [GraphQL and live protocols](docs/guide/protocols.md) · [Rill Web](docs/WEB.md) · [Account sync](docs/ACCOUNT-SYNC.md) · [Features and limits](docs/FEATURES.md) · [Roadmap](ROADMAP.md)

## Feedback and support

[Get help](SUPPORT.md) · [Ask a question](https://github.com/alby-raju/Rill/discussions/categories/q-a) · [Report a bug](https://github.com/alby-raju/Rill/issues/new?template=bug_report.yml) · [Request a feature](https://github.com/alby-raju/Rill/issues/new?template=feature_request.yml) · [Report a vulnerability privately](https://github.com/alby-raju/Rill/security/advisories/new)

Issues and discussions are public. Share only sample data. A [request for a private conversation](SUPPORT.md#request-a-private-conversation) also starts with a public post. Pull requests are open to [invited collaborators](CONTRIBUTING.md).

## License

Rill is free to use at home and at work. You can inspect the source and make private changes.

- **Share Rill as Rill.** You can mirror unchanged published source and official packages. Keep the Rill name, branding, license and notices. Label your own builds from unchanged source as unofficial and include the source revision.
- **Get written permission first** to distribute modified versions of covered material or offer it under a different product or project name. This includes listing the unchanged app under another name on a download page or in a store.

See the [Rill Source-Available License 1.1](LICENSE) and [request permission](https://github.com/alby-raju/Rill/discussions). Material previously released under MIT, including Rill 1.0.0, keeps its MIT terms. See [licensing and dependencies](docs/DEPENDENCIES.md) for the exact boundary.

[Security](SECURITY.md) · [Roadmap](ROADMAP.md) · [Changelog](CHANGELOG.md) · [Third-party notices](THIRD_PARTY_NOTICES.txt)
