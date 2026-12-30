<!-- Generated from Sources/Rill/Resources/Help.json by scripts/handbook.py -->

# Share and connect

[← Handbook](../README.md) · [Terminal](../CLI.md) · [Account Sync](../ACCOUNT-SYNC.md) · [Web](../WEB.md)

[Account sync](share-and-connect.md#sync-two-workspaces) · [Files and Git](share-and-connect.md#share-files-git-changes-or-extensions) · [Install the CLI](share-and-connect.md#install-the-cli-in-terminal) · [Preview a run](share-and-connect.md#preview-a-cli-run) · [Rill Web](share-and-connect.md#use-rill-web)

## Sync two workspaces

Account Sync is optional. It connects the workspace to a server you choose. You can use Rill locally without an account.

1. Back up your workspace. Choose File → Account Sync and enter the approved server address.
2. Sign in with your account key or use an invitation to create an account.
3. Review the first transfer and selection. Keep both copies when changes conflict.
4. Only enable automatic transfers if locally saved edits to selected items should also be published.

> [!NOTE]
> Dedicated credentials and local-only environments stay local. Ordinary fields can contain sensitive data. Review them before publishing.

**Example for the chat preview**　“How do I make a backup?”

**Related**　[Back up and restore a workspace](organize-work.md#back-up-and-restore-a-workspace) · [Share files, Git changes or extensions](share-and-connect.md#share-files-git-changes-or-extensions) · [Use Rill Web](share-and-connect.md#use-rill-web)

## Share files, Git changes or extensions

Workspace Integrations offers a reviewed folder exchange, a separate local Git export and read-only sharing.

1. Open **Workspace tools** → Files and integrations → Workspace Integrations.
2. For folder sync, choose a dedicated folder, inspect the selection and resolve conflicts before publishing.
3. For Git, inspect workspace.json before Commit. The export omits Keychain values and history. Rill performs no remote Git operations.
4. For extensions, inspect the data-only template or route manifest and trust its exact hash. Review every edit again.

> [!NOTE]
> Keep sharing on loopback unless you understand the risks. LAN HTTP and token traffic are plain text. Share labels and URL paths can still identify a project.

**Example for the chat preview**　“Open Workspace Integrations”

**Related**　[Sync two workspaces](share-and-connect.md#sync-two-workspaces) · [Back up and restore a workspace](organize-work.md#back-up-and-restore-a-workspace) · [Import a Postman collection](organize-work.md#import-a-postman-collection)

## Install the CLI in Terminal

The CLI is the rill command. The Mac app includes it, or you can use the standalone Apple silicon ZIP.

1. With Rill in Applications, run `/Applications/Rill.app/Contents/Helpers/rill install` in Terminal.
2. For the standalone ZIP instead, keep its extracted folder together and run `./bin/rill install` from that folder.
3. Follow the printed PATH instructions. Open a new Terminal window and run `rill doctor`.
4. Run `rill --version` to check the command on your path, then `rill help run` for collection options.

> [!NOTE]
> If the shell cannot find rill, check the PATH step and confirm that you have not moved the extracted folder. Raw http and https output can include credentials.

**Example for the chat preview**　“How do I preview a CLI run?”

**Related**　[Preview a CLI run](share-and-connect.md#preview-a-cli-run) · [Install Rill on a Mac](start-here.md#install-rill-on-a-mac) · [Export results and reproduce failures](test-and-automate.md#export-results-and-reproduce-failures) · [Connect a local MCP client](mcp.md#connect-a-local-mcp-client)

## Preview a CLI run

Check a file and its destinations without sending traffic. In Terminal, change to the folder containing your collection.json first.

1. Run `rill preflight ./collection.json` to check compatibility.
2. Run `rill run ./collection.json --dry-run --show-origins` and review the selected destinations.
3. For one Postman request add --request '/Folder/Name' with its actual path. Use --secret-env token=API_TOKEN to refer to a local environment variable by name.
4. Remove --dry-run and --show-origins only when ready to send. Watch the final summary.

> [!NOTE]
> Exit codes are 0 for success, 2 for configuration, 3 for runtime errors, 4 for failed checks and 130 for cancellation. Scripts are blocked by default in Postman file runs. Saved CLI commands use the default Mac workspace unless you specify a file.

**Example for the chat preview**　“How do I export a report?”

**Related**　[Install the CLI in Terminal](share-and-connect.md#install-the-cli-in-terminal) · [Export results and reproduce failures](test-and-automate.md#export-results-and-reproduce-failures) · [Import a Postman collection](organize-work.md#import-a-postman-collection)

## Use Rill Web

Open the private HTTPS address your team provides. There is no public Rill Web account service. Browser data lives separately from the Mac app.

1. Choose **New request**. On a phone, open ☰ to see the library.
2. Choose GET and enter a test URL. **Preview** it locally. Check authentication and destination before **Send**.
3. Choose Save and name your request. Use Export → Local backup before clearing site data.
4. Check the Browser or Server relay label. A missing reply leaves the outcome uncertain. A relay refusal does not describe the target’s response.

> [!NOTE]
> A server sender receives request data including credentials. Optional web model settings such as Ollama are separate from Mac chat settings.

<details>
<summary>Screenshot · See the phone layout</summary>

[![Rill Web shows the request editor above the response on a narrow screen.](../images/rill-web-narrow.png)](../images/rill-web-narrow.png)

</details>

**Example for the chat preview**　“How do I sync my workspace?”

**Related**　[Sync two workspaces](share-and-connect.md#sync-two-workspaces) · [Back up and restore a workspace](organize-work.md#back-up-and-restore-a-workspace) · [Build and send a request](send-and-inspect.md#build-and-send-a-request)

---

[Back to chapter links](#share-and-connect) · [All topics](../README.md)
