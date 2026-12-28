<!-- Generated from Sources/Rill/Resources/Help.json by scripts/handbook.py -->

[← Rill handbook](../README.md)

# Start here

<details>
<summary>Browse all 4 topics in this chapter</summary>

- [Send your first request](start-here.md#send-your-first-request)
- [Install Rill on a Mac](start-here.md#install-rill-on-a-mac)
- [What is Rill?](start-here.md#what-is-rill)
- [What changed in 1.1](start-here.md#what-changed-in-11)

</details>

## Send your first request

Try a real API on your Mac. The sample returns 200 OK. A check compares that response with the status you expected.

![Home with the sample request and shortcuts](../images/welcome-light.png)

1. Choose the wave icon to go Home, then **Send sample request**. Rill starts a local API and sends `GET /health`.
2. In **Checks**, compare expected 200 with actual 200. Choose **View reply** to see the JSON.
3. Choose **Try 201**, then **Send**. The server still returns 200, so the check fails.
4. Choose **Use 200** → **Send** to see it pass again.

> [!NOTE]
> The sample stops when you quit or switch workspaces. Restart sample starts it again. For the published 1.0.0 app, create the health route in Local Mocks.

**Try in Ask Rill**　“How do I make my own local mock?”

**Related**　[Add a check or capture a value](send-and-inspect.md#add-a-check-or-capture-a-value) · [Build a local mock API](test-and-automate.md#build-a-local-mock-api) · [Build and send a request](send-and-inspect.md#build-and-send-a-request)

## Install Rill on a Mac

You need an Apple silicon Mac running macOS 15 or later. The app includes the command-line tools. No Rill account is required.

[Official releases and checksums](https://github.com/alby-raju/Rill/releases)

1. Open Apple menu → About This Mac. Check the chip and macOS version.
2. From the Rill GitHub Releases page, download the signed arm64 DMG and its matching checksum.
3. Open the disk image. Drag Rill to Applications, then open it from Applications.
4. Choose **Send sample request** on Home if available. For Terminal, follow the CLI setup guide.

> [!NOTE]
> If macOS reports a security problem, stop and check the download and signature. Keep Gatekeeper enabled.

**Try in Ask Rill**　“How do I install the CLI?”

**Related**　[Send your first request](start-here.md#send-your-first-request) · [Install the CLI in Terminal](share-and-connect.md#install-the-cli-in-terminal) · [Check your version and updates](help-and-support.md#check-your-version-and-updates)

## What is Rill?

Rill is an API workbench. An API is a way for two programs to exchange data. Use Rill to try a request, inspect what the server returns and check whether it behaves as expected.

1. Open Home to start a sample API on this Mac. A mock is a server whose replies you control.
2. Look at `GET /health`. GET asks for data and `/health` is the path on this server.
3. Check the response. The status 200 means OK. The body contains the data that came back.
4. Add a check for the status you expect. Group requests in a collection to run those checks together.

> [!NOTE]
> A workspace keeps one project separate from another. A collection organizes requests inside a workspace.

**Try in Ask Rill**　“How do I get started?”

**Related**　[Send your first request](start-here.md#send-your-first-request) · [Create or switch a workspace](organize-work.md#create-or-switch-a-workspace) · [Create a collection](organize-work.md#create-a-collection)

## What changed in 1.1

Look for the sample on Home, a searchable offline guide, expanded Ask Rill actions and a compact About window.

1. On Home, use **Send sample request**. Once you have saved work, **Open Library** takes the main spot.
2. Select several requests in the sidebar to move or copy them together. Double-click a name to rename it.
3. Ask Rill how to use a feature or request a new workspace. Review changes before applying them.
4. Open Rill → **About Rill** for the version, license and third-party notices.

> [!NOTE]
> Looking for Save? Mac request edits already save automatically in 1.0.0. The Mac chat offers Apple Intelligence and IBM Bob. Ollama is a separate web option.

**Try in Ask Rill**　“What can you do?”

**Related**　[Save changes and recover drafts](organize-work.md#save-changes-and-recover-drafts) · [Get help or ask for an action](ask-rill.md#get-help-or-ask-for-an-action) · [Read the license and notices](help-and-support.md#read-the-license-and-notices)

---

[All topics](../README.md) · [Mac walkthrough](../WORKBENCH-TOOLS.md#send-a-first-request) · [Release notes](../../CHANGELOG.md)
