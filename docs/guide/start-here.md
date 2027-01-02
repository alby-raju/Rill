<!-- Generated from Sources/Rill/Resources/Help.json by scripts/handbook.py -->

# Start here

[← Handbook](../README.md) · [Mac walkthrough](../WORKBENCH-TOOLS.md#send-a-first-request) · [Release notes](../../CHANGELOG.md)

[First request](start-here.md#send-your-first-request) · [Installation](start-here.md#install-rill-on-a-mac) · [API basics](start-here.md#what-is-rill) · [What’s new in 1.5.0](start-here.md#whats-new-in-150)

## Send your first request

Run a local API on your Mac. A check compares the HTTP status you expect with the one the server returns.

1. Go Home with the wave icon. Choose **Send sample request**. If you have saved requests, look below the action cards.
2. Rill sends `GET /health`. The response opens on **Body** with the JSON reply. Choose **Checks** in the response pane to see that the server returned the expected status of 200.
3. Choose **Try 201**, then **Send**. In the response pane, open **Checks** to see why the check failed. The server still returned 200.
4. Choose **Use 200**, then **Send**. Open **Checks** in the response pane to see the passing result.

> [!NOTE]
> Stop the server in Local Mocks. Quitting or switching workspaces also stops it. To try again, open Local health check and choose Restart sample.

<details>
<summary>Screenshot · Find the sample in an existing workspace</summary>

[![Home shows Open Library at the top and Send sample request below the action cards.](../images/home-returning.png)](../images/home-returning.png)

</details>

**Example for the chat preview**　“How do I make my own local mock?”

**Related**　[Add a check or capture a value](send-and-inspect.md#add-a-check-or-capture-a-value) · [Build a local mock API](test-and-automate.md#build-a-local-mock-api) · [Build and send a request](send-and-inspect.md#build-and-send-a-request)

## Install Rill on a Mac

You need an Apple silicon Mac running macOS 15 or later. The app includes the command-line tools. No Rill account is required.

[Official releases and checksums](https://github.com/alby-raju/Rill/releases) · [Verify a download](../RELEASE.md#verify-a-download)

1. Open Apple menu → About This Mac. Check the chip and macOS version.
2. From the Rill GitHub Releases page, download the signed arm64 DMG and its matching checksum.
3. Open the disk image. Drag Rill to Applications, then open it from Applications.
4. Choose **Send sample request** on Home. To use Terminal, open the related CLI installation guide.

> [!NOTE]
> If macOS reports a security problem, stop and check the download and signature. Keep Gatekeeper enabled.

**Example for the chat preview**　“How do I install the CLI?”

**Related**　[Send your first request](start-here.md#send-your-first-request) · [Install the CLI in Terminal](share-and-connect.md#install-the-cli-in-terminal) · [Check your version and updates](help-and-support.md#check-your-version-and-updates)

## What is Rill?

Rill is an API workbench. An API is a way for two programs to exchange data. Use Rill to try a request, inspect what the server returns and check whether it behaves as expected.

1. On Home, choose **Send sample request** to start a local API. This server is a mock, which means you control its replies.
2. Look at `GET /health`. GET asks for data and `/health` is the path on this server.
3. Check the response. The status 200 means OK. The body contains the data that came back.
4. Add a check for the status you expect. Group requests in a collection to run those checks together.

> [!NOTE]
> A workspace keeps one project separate from another. A collection organizes requests inside a workspace.

**Example for the chat preview**　“How do I get started?”

**Related**　[Send your first request](start-here.md#send-your-first-request) · [Create or switch a workspace](organize-work.md#create-or-switch-a-workspace) · [Create a collection](organize-work.md#create-a-collection)

## What’s new in 1.5.0

Rill 1.5.0 (build 23) opens requests faster in large collections and keeps typing and navigation responsive as views change.

1. Click a request in a collection to open it immediately. To rename it, double-click its name in the sidebar or right-click and choose Rename request.
2. Press ⌘K from Home or any request and start typing in Search Rill. Press Escape to dismiss it without changing the current request.
3. Use Command-click or Shift-click to select several sidebar rows. Right-click the selection for group actions.
4. When an API definition has a parameter warning, review the affected field before importing. Unsupported optional fields start disabled. Resolve required inputs before sending.

> [!NOTE]
> Choose Check for Updates in the Rill menu to see the installed build, check progress and review installation options.

**Example for the chat preview**　“What’s new in this release?”

**Related**　[Check an API definition](test-and-automate.md#check-an-api-definition) · [Build a local mock API](test-and-automate.md#build-a-local-mock-api) · [Rename, move or copy requests](organize-work.md#rename-move-or-copy-requests)

---

[Back to chapter links](#start-here) · [All topics](../README.md)
