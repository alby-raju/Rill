# Share a workspace with account sync

[← Handbook](README.md) · [Connect two Macs](#connect-two-macs) · [What sync includes](#what-gets-shared) · [Resolve conflicts](#update-and-recover-safely) · [Server setup](#for-server-operators)

Rill saves your work on this device. Account sync is optional. Use it to share selected saved requests between Macs or with [Rill Web](WEB.md) through a private server. If you already have a shared folder and want manual transfers, use [folder sync](DESKTOP-EXCHANGE.md#manual-folder-sync).

## Before you connect

Ask the server operator for a trusted HTTPS address and invitation. Rill has no public sync service. To try both sides on one Mac, [start a temporary server](WEB.md#start-a-private-instance) and create two [local workspaces](DESKTOP-EXCHANGE.md#keep-projects-separate). Use the same printed address in each workspace.

Start with a small test collection. The server operator receives the account key when you sign in. Use only a trusted server. Save your key in a password manager as soon as it appears. **The key grants access to every space in the account, including deletion. There is no password reset.**

![Account setup with example data](images/account-sync.png)

## Connect two Macs

1. On the first Mac choose **File → Account Sync…**. Enter the server address and a space name such as `team-demo`. Use 1–64 ASCII letters, digits, underscores or hyphens.
2. Choose **Create with invitation**, enter the invitation and create the account. Save the one-time key. Signing in leaves workspace content on your Mac.
3. Select one test collection. Choose **Check for changes**, review the JSON and confirm **Publish selection**. This replaces the entire selection in that remote space.
4. On the second Mac open **File → Account Sync…**. Choose **Sign in** with the same server address, space and account key. Use the key you saved in step 2. The invitation creates new accounts.
5. **Check for changes** and review the incoming request names. Import the selection. Rill adds linked copies with new local identifiers. Open a copied request and check the URL. Nothing runs when you import.

Each local workspace keeps its own connection and selection. In a browser, open **Sync** and choose the matching space. Re-enter the key after reloading or switching spaces.

## What gets shared

| Included when selected | Stays on the device |
| --- | --- |
| Saved collections and individual unfiled requests | Recovery checkpoints, pending edits, response history, hooks and schema snapshots |
| Environments with **Local only** off. Include parents for inherited definitions. | Local-only environments, marked values, Keychain credentials, authentication and TLS profiles |
| File placeholders | File bytes. Select the files again on the other device. |

Review ordinary URLs, fields, tests, bodies and alternate values for private text. Embedded URL credentials and secret references can block transfer. Turning on **Local only** leaves earlier uploads in place. To remove an item from the server, review and publish a smaller selection.

## Update and recover safely

- **Manual transfer.** Workbench saves request edits automatically on your Mac. Resolve any save errors, choose **Check for changes** and review which copy will change. Continue editing locally if the server is offline.
- **Automatic transfer.** Enable this after a first transfer. Once enabled, the active workspace can publish automatically saved changes, including new requests in selected collections, and receive unambiguous updates. Pending drafts, active sends, unavailable storage or a changed selection can pause it. Review the status in **Account Sync**.
- **Conflicts.** If both sides changed, choose **Keep both copies** to retain local items and link the incoming copy. Compare them before publishing again. Rill also protects private settings that replacement would discard.
- **Recovery.** On Mac, **Show recovery copies** opens local backups made before replacement. Use **Restore Backup** in a separate space to inspect one safely.
- **Disconnect.** **Sign out** removes the local connection and its Keychain entry. Local and server copies remain. **Delete account** erases every remote space and invalidates the key on every device. Local copies and operator backups remain.

## For server operators

Follow the [private service setup](WEB.md#operator-checklist). The service stores an account-key digest and one encrypted snapshot per space, up to 32 MiB. Space names, sizes and revision metadata remain visible. Clients derive a space-specific key using HKDF-SHA256 and encrypt with AES-GCM. Protect database backups, including legacy plaintext snapshots. A current Mac migrates older snapshots after validation if the revision still matches.

The Mac accepts HTTP only on numeric loopback with an explicit port and refuses redirects. It keeps the connection credentials in Keychain and the selection and revision receipt in local preferences. Conditional writes check the expected revision in one database transaction. A mismatched revision stops replacement. Automatic sync waits up to 12 seconds for changes and can wake early on a local save or server write.

Rotating the invitation affects new accounts only. The `--minimum-build N` option returns HTTP 426 to older clients. Users can keep working locally, update Rill and check again. See the [integration tests](../Tests/RillCoreTests/Integrations/AccountSyncTests.swift) for two-client behavior and recovery checks.
