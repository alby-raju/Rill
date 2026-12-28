# <img src="web/icon.svg" width="36" alt=""> Rill

**Build and test APIs on your Mac.** Send a request, inspect the JSON and turn a response into a repeatable check. Run saved tests from the native app or Terminal. You can start with a local sample API without an account or credentials.

**[Download for Mac](https://github.com/alby-raju/Rill/releases/download/v1.1.0/Rill-1.1.0-arm64.dmg)** · [First request](#send-your-first-request) · [Visual tour](#build-and-organize-requests) · [Ask Rill](#ask-rill) · [Terminal](#use-terminal) · [Handbook](docs/README.md) · [Get help](#feedback-and-support)

[![Rill Home with a paper boat, Send sample request and shortcuts for creating and importing requests](docs/images/welcome-light.png)](docs/images/welcome-light.png)

*Home in Rill 1.1.0. Start a local API with one click, paste a cURL command or open Ask Rill.*

## Install Rill on Mac

**Apple silicon · macOS 15 or later** · Check both in **Apple menu → About This Mac**.

**Rill 1.1.0 (build 15)** · [Release notes and checksums](https://github.com/alby-raju/Rill/releases/tag/v1.1.0) · [Previous release](#download-rill-100)

| Choose one | File in the 1.1.0 release | Installation |
| --- | --- | --- |
| **Mac app and bundled CLI** | [`Rill-1.1.0-arm64.dmg`](https://github.com/alby-raju/Rill/releases/download/v1.1.0/Rill-1.1.0-arm64.dmg) | Open the disk image. Drag **Rill** to **Applications**, then launch it from there. |
| **Standalone CLI** | [`RillCLI-1.1.0-arm64.zip`](https://github.com/alby-raju/Rill/releases/download/v1.1.0/RillCLI-1.1.0-arm64.zip) | Unzip the archive, keep the folder intact and [install the command](docs/CLI.md#installation-and-discovery). |

Choose **Rill → About Rill** to check the version and build. macOS may ask you to [confirm the first launch](https://support.apple.com/en-us/102445). If you see a security warning, stop and [verify the download](docs/RELEASE.md). Keep Gatekeeper enabled.

<a id="download-rill-100"></a>
**Previous release · 1.0.0** &nbsp; [Mac app and CLI](https://github.com/alby-raju/Rill/releases/download/v1.0.0/Rill-1.0.0-arm64.dmg) · [Standalone CLI](https://github.com/alby-raju/Rill/releases/download/v1.0.0/RillCLI-1.0.0-arm64.zip) · [Checksums and notes](https://github.com/alby-raju/Rill/releases/tag/v1.0.0)

## Send your first request

1. Choose **Send sample request** on Home. Rill starts a server on your Mac, sends `GET /health` and saves the request under **Unfiled**.
2. Open **Checks** to compare the expected and actual status. Choose **View reply** for the JSON.
3. Choose **Try 201 → Send**. The server still replies `200`, so the check fails. Choose **Use 200 → Send** to make it pass again.

| A passing check | A deliberate failure |
| --- | --- |
| [![The sample returns HTTP 200 and the status check passes](docs/images/sample-passing-light.png)](docs/images/sample-passing-light.png) | [![The sample reports Expected 201, received 200 and offers Use 200](docs/images/sample-failure-dark.png)](docs/images/sample-failure-dark.png) |
| **200 expected, 200 received.** The local API is working. | **201 expected, 200 received.** Only the expectation changed. |

Stop the server in **Local Mocks** or quit Rill. Using 1.0.0? [Set up the same health check by hand](docs/WORKBENCH-TOOLS.md#set-up-a-mock-by-hand).

## Build and organize requests

Choose **New request** to start from a template. You can also [preview an import](docs/DESKTOP-EXCHANGE.md#commands-and-archive-imports) from Postman, cURL or HTTPie. The Mac importer omits Postman scripts and tests. Review the import notes before applying changes.

These screenshots use sample workspaces. Select any image to see it at full size.

| Request templates | Environments |
| --- | --- |
| [![New request offers REST, JSON, bearer token, GraphQL and blank requests](docs/images/request-templates-dark.png)](docs/images/request-templates-dark.png) | [![Local development and Staging environments with base_url and api_version variables](docs/images/environment-editor.png)](docs/images/environment-editor.png) |
| Start with a GET, a JSON body or a [GraphQL query](docs/guide/protocols.md#write-a-graphql-query). | Define `{{base_url}}` once and [switch servers](docs/DESKTOP-EXCHANGE.md#variables-and-paths) without editing each request. |

| Workspace library | Collection |
| --- | --- |
| [![Library with the Store API collection and an unfiled health check](docs/images/library-light.png)](docs/images/library-light.png) | [![Store API with two requests, inherited authentication and a collection test button](docs/images/collection-dark.png)](docs/images/collection-dark.png) |
| Find a saved request or [select several in the sidebar](docs/images/sidebar-selection.png) to move or copy them together. | Set shared authentication, filter by name or method, then [review a run](docs/ASK-RILL.md#run-a-saved-collection) of the whole collection. |

## Ask Rill

Press **⇧⌘J**. In 1.1.0, you can look up instructions and [create a workspace or collection](docs/ASK-RILL.md#create-a-workspace-and-a-collection) without a model. Try “How do I create a workspace?” for instructions, then “Create a workspace called Sandbox” for a change you can review.

| Offline help | A guide answer in chat |
| --- | --- |
| [![Rill Help shows searchable topics and numbered steps for the sample request](docs/images/offline-guide-dark.png)](docs/images/offline-guide-dark.png) | [![Ask Rill answers a workspace question with four steps and a link to the source](docs/images/agent-guide.png)](docs/images/agent-guide.png) |
| Search **Help → Rill Offline Help** or browse the [handbook](docs/README.md). | Choose **Read in Rill Help** to open the source. Ask “What next?” for a related topic. |

For model-assisted actions, use [Apple Intelligence](docs/ASK-RILL.md#use-apple-intelligence) on a compatible Mac with macOS 26 or later, or [connect IBM Bob](docs/ASK-RILL.md#connect-ibm-bob). Check [what your provider receives](docs/ASK-RILL.md#privacy-and-limits) and leave secrets out of chat.

| Review a change | Review a test run |
| --- | --- |
| [![Ask Rill proposes changing the active environment from None to Staging](docs/images/agent-environment-light.png)](docs/images/agent-environment-light.png) | [![Ask Rill previews four requests across two servers before approval](docs/images/agent-collections-dark.png)](docs/images/agent-collections-dark.png) |
| “Switch to Staging” shows which environment future requests will use. Choose **Apply change** to confirm. | “Run all collections” lists the requests and destinations. Check each server before **Approve & Run**. |

## Choose your next task

| I want to… | Start here |
| --- | --- |
| Inspect a response and add a test | [Read the response](docs/WORKBENCH-TOOLS.md#read-the-url-and-response) · [Add a check](docs/guide/send-and-inspect.md#add-a-check-or-capture-a-value) |
| Sign in to an API | [Credentials](docs/DESKTOP-EXCHANGE.md#add-authentication) · [Certificates](docs/DESKTOP-EXCHANGE.md#test-an-internal-https-server) |
| Run several tests together | [Mac collection runner](docs/WORKBENCH-TOOLS.md#run-a-saved-collection) · [CLI file runs](docs/CLI.md#run-your-first-collection) |
| Find out why a test failed | [Inspect a response](docs/WORKBENCH-TOOLS.md#inspect-and-transform-messages) · [Compare reports](docs/RUN-INVESTIGATION.md) |

Browse [features and limits](docs/FEATURES.md), [Ask Rill examples](docs/ASK-RILL.md) or the [Wiki](https://github.com/alby-raju/Rill/wiki).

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

Rill is free to use at home and at work. You can inspect the source and make private changes.

- **Share Rill as Rill.** You can mirror unchanged published source and official packages. Keep the Rill name, branding, license and notices. Label your own builds from unchanged source as unofficial and include the source revision.
- **Get written permission first** to distribute modified versions of covered material or offer it under a different product or project name. This includes listing the unchanged app under another name on a download page or in a store.

See the [Rill Source-Available License 1.1](LICENSE) and [request permission](https://github.com/alby-raju/Rill/discussions). Material previously released under MIT, including Rill 1.0.0, keeps its MIT terms. See [licensing and dependencies](docs/DEPENDENCIES.md) for the exact boundary.

[Security](SECURITY.md) · [Roadmap](ROADMAP.md) · [Changelog](CHANGELOG.md) · [Third-party notices](THIRD_PARTY_NOTICES.txt)
