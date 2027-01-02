<!-- Generated from Sources/Rill/Resources/Help.json by scripts/handbook.py -->

# Organize work

[← Handbook](../README.md) · [Import formats and limits](../DESKTOP-EXCHANGE.md) · [Workbench](../WORKBENCH-TOOLS.md)

[Workspaces](organize-work.md#create-or-switch-a-workspace) · [Collections](organize-work.md#create-a-collection) · [Move or copy](organize-work.md#rename-move-or-copy-requests) · [Recover edits](organize-work.md#save-changes-and-recover-drafts) · [Postman import](organize-work.md#import-a-postman-collection) · [Export](organize-work.md#export-a-collection) · [Backups](organize-work.md#back-up-and-restore-a-workspace)

## Create or switch a workspace

A workspace separates a project’s requests, collections, tabs, cookies and history on this Mac. App preferences can apply across workspaces.

1. Finish active sends and resolve any save errors.
2. Open the workspace name in the sidebar and choose **New workspace**.
3. Name it, for example Sandbox, then choose Create. You’ll switch to the empty workspace.
4. Use the same menu to switch back. Default workspace opens your original space.

> [!NOTE]
> Switching closes the active chat and stops local mock servers. Create a collection instead to group requests in the current project.

**Example for the chat preview**　“Create a workspace called Sandbox”

**Related**　[Create a collection](organize-work.md#create-a-collection) · [Save changes and recover drafts](organize-work.md#save-changes-and-recover-drafts) · [Back up and restore a workspace](organize-work.md#back-up-and-restore-a-workspace)

## Create a collection

A collection groups requests inside one workspace. You can run them together or share an authentication profile.

1. Choose File → **New Collection**. Give it a name such as Practice.
2. Choose **New request**, select Practice as the destination and choose **Blank request**.
3. For an existing request, drag its sidebar row onto Practice.
4. Open the collection to review its members. Choose **Test collection with Ask Rill** to prepare a run.

> [!NOTE]
> Moving a request can change inherited authentication. Review Local impact where shown and check Auth and the destination before sending.

<details>
<summary>Screenshot · Review the requests in a collection</summary>

[![Store API lists two requests under its shared authentication settings.](../images/collection-dark.png)](../images/collection-dark.png)

</details>

**Example for the chat preview**　“Create a collection called Practice”

**Related**　[Rename, move or copy requests](organize-work.md#rename-move-or-copy-requests) · [Run a collection](test-and-automate.md#run-a-collection) · [Create or switch a workspace](organize-work.md#create-or-switch-a-workspace)

## Rename, move or copy requests

Use the sidebar to organize several requests at once, even across collections.

1. In the Library or an open collection, click a row once to open it. A double-click opens it only once.
2. To rename a request or collection, double-click its name in the sidebar or select one sidebar row and press Return. You can also right-click a request there and choose Rename request. Return saves the name and Escape cancels.
3. Command-click individual requests or Shift-click a range. To remove collections, select collection rows the same way, right-click the selection and choose Delete collections… Review the total before confirming.
4. Drag a selected row onto a collection or Unfiled to move the group.
5. Right-click a highlighted request and choose Move to collection… or Copy to collection… You can create a destination there.

> [!NOTE]
> Select all visible requests only includes rows that match the current filter. Press Escape to clear a multi-selection.

<details>
<summary>Screenshot · Check your selection before moving requests</summary>

[![Three highlighted requests have checkmarks in the sidebar.](../images/sidebar-selection.png)](../images/sidebar-selection.png)

</details>

**Example for the chat preview**　“How do I create a collection?”

**Related**　[Create a collection](organize-work.md#create-a-collection) · [Use a token or authentication profile](send-and-inspect.md#use-a-token-or-authentication-profile)

## Save changes and recover drafts

Rill saves request edits automatically on this Mac. Closing a tab or quitting finishes pending writes. Saving alone sends no API requests.

1. Press ⌘K on Home or in a request and type a name or URL. Use the arrow keys and Return to open a result, or Escape to return to your draft.
2. If Save failed appears, keep the workspace open. Fix the reported problem and choose **Retry Saving**.
3. For a conflict, preserve your edits privately before comparing versions. Rill pauses saving to protect newer work.
4. Review recovered drafts when prompted. Conflicting edits are kept as separate copies.

> [!NOTE]
> Automatic account sync can transfer selected items after local edits. Credentials belong in Authentication and Secrets.

**Example for the chat preview**　“How do I back up a workspace?”

**Related**　[Back up and restore a workspace](organize-work.md#back-up-and-restore-a-workspace) · [Sync two workspaces](share-and-connect.md#sync-two-workspaces) · [Use a token or authentication profile](send-and-inspect.md#use-a-token-or-authentication-profile)

## Import a Postman collection

Preview an export before adding it to a workspace. The Mac Postman importer omits scripts and tests. Keep your original file.

1. Choose File → Import Requests and Collections and select the format. For Postman use a v2 JSON export.
2. Choose the current workspace or a new one if offered. Check the destination, request list and import notes.
3. Choose **Apply Import** when ready. For Postman, recreate checks and hooks in Rill. Review omitted proxy, certificate and protocol settings.
4. Open one request. Reselect files, verify the environment, Auth and **Preview**, then decide whether to send.

> [!NOTE]
> For a pasted cURL or HTTPie command use Import request on Home. Any foreign script source retained by other importers stays disabled.

**Example for the chat preview**　“How do I add a status check?”

**Related**　[Add a check or capture a value](send-and-inspect.md#add-a-check-or-capture-a-value) · [Set up environment variables](send-and-inspect.md#set-up-environment-variables) · [Back up and restore a workspace](organize-work.md#back-up-and-restore-a-workspace) · [Export a collection](organize-work.md#export-a-collection)

## Export a collection

Choose the format your teammate can open. A Postman collection export includes the workspace’s requests, even when you have just one collection open.

1. Check the active workspace and wait for pending saves. Review URLs, bodies, file paths and variables for private data.
2. Choose File → Export Requests and Collections. For Postman, choose Postman Collection…
3. Choose **Export Masked**, then save the JSON file in a private location.
4. Inspect the file before sharing. For a subset of requests, HTTPie Desktop JSON… offers a selection screen.

> [!NOTE]
> Masking cannot identify every secret in plain text. Foreign scripts are omitted. Configure credentials and reselect local files in the destination app.

**Example for the chat preview**　“How do I back up a workspace?”

**Related**　[Import a Postman collection](organize-work.md#import-a-postman-collection) · [Back up and restore a workspace](organize-work.md#back-up-and-restore-a-workspace) · [Share files, Git changes or extensions](share-and-connect.md#share-files-git-changes-or-extensions)

## Back up and restore a workspace

Use a private backup before a large import or other changes you may need to undo.

1. Open the grid below Search for **Workspace tools** → Files and integrations → Create Backup.
2. Save the file in a private location. Keep your original export too.
3. To recover, choose Restore Backup and review the selection. Rill keeps a copy of the previous workspace.
4. Verify your collections and reconfigure credentials locally before sending.

> [!NOTE]
> A backup omits credentials and response history. URLs, headers, bodies and masked environment values may still contain private text.

**Example for the chat preview**　“How do I import a Postman collection?”

**Related**　[Save changes and recover drafts](organize-work.md#save-changes-and-recover-drafts) · [Share files, Git changes or extensions](share-and-connect.md#share-files-git-changes-or-extensions) · [Sync two workspaces](share-and-connect.md#sync-two-workspaces)

---

[Back to chapter links](#organize-work) · [All topics](../README.md)
