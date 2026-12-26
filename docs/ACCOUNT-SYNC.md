# Account sync

Rill saves workspaces locally. **File → Account Sync** is optional, independent of [manual folder sync](DESKTOP-EXCHANGE.md#manual-folder-sync). Each local workspace has its own connection and selection. There is no default server, registration on launch or public Rill hosting.

![Account setup in a synthetic workspace](images/account-sync.png)

## Connect two Macs

1. Use an HTTPS origin controlled by your organization or a local test instance. Enter a space name with 1–64 ASCII letters, digits, underscores or hyphens. Choose **Create with invitation**, enter the server operator’s invitation and create the account. Store the one-time account key in a password manager. The key grants access to **every space in the account**, including deletion. There is no password reset.
2. Choose saved collections, individual unfiled requests and shareable environments. Save pending drafts, **Check for changes** and review the JSON. **Publish selection** replaces the entire remote selection. No content transfers during sign-in.
3. On the other Mac, choose **Sign in** and use the same server, space name and account key. Check for changes and inspect the preview before importing. Rill adds items with new identities and links that selection. Requests never run on receipt.
4. Sync again manually or opt in to automatic sync after the first transfer. While the workspace is active outside review, the Mac listens for revision changes with a conditional wait of up to 12 seconds. Server writes wake the listener. A saved local change interrupts the wait. It uses a conditional request when the last check matched the current local version. It can publish future saved edits, including new requests in selected collections, and receive unambiguous updates. It waits during unsaved edits, sends or unavailable storage. A change in the linked collections or environments requires manual review. Editing the selection pauses automatic sync. Review the status in **Account Sync**. If offline, continue saving locally. Reconnect and check again.
5. Simultaneous edits pause replacement. **Keep both copies** retains local items and links the incoming copies. Compare them and choose which to publish. The app also keeps both when replacing a selection would drop private settings. **Show recovery copies** opens the local backups taken before replacing local or server data. Use **Restore Backup** in a separate workspace to inspect a backup.
6. **Sign out** removes this connection and its local Keychain record. It leaves local and server data intact. **Delete account** removes every space on that account and invalidates the key for all devices. This operation does not erase local copies or operator backups.

The client encrypts snapshots before upload. Only use a trusted server because the operator receives the account key at authentication. Drafts, credentials in Keychain, auth and TLS profiles, history, hooks, schema snapshots and marked values stay local. An environment must have **Local only** explicitly turned off. Select its parent to transfer inherited definitions. Review ordinary URLs, fields, bodies, tests and alternate values for secrets. File parts travel as placeholders. Reselect files on the receiving device. Embedded URL credentials and secret references can block publication. Changing local visibility does not retract earlier uploads. Reselect and publish a reduced set or delete the account as needed.

## Private service

The optional [Python service](../scripts/sync_service.py) uses the standard library and SQLite. It binds only to IPv4 loopback. For a temporary single-Mac trial, use a private directory and a fresh invitation. Run these commands in a local terminal where you can safely read the invitation.

```sh
umask 077
directory="$(mktemp -d)"
export RILL_SYNC_INVITE="$(python3 -c 'import secrets; print(secrets.token_urlsafe(32))')"
printf '%s\n' "$RILL_SYNC_INVITE"
python3 scripts/sync_service.py --database "$directory/accounts.sqlite" --port 18765
```

Use `http://127.0.0.1:18765` and two separate local workspaces for a trial. Stop with Control-C and unset `RILL_SYNC_INVITE`. For shared deployment, provision durable private storage, a strong invitation via the service environment and an authenticated HTTPS origin with a trusted certificate. Route only the service paths through a local TLS reverse proxy. Preserve the Authorization and conditional request headers, enforce request and rate limits, and disable caching, body logging and credential logging. Rotation of the invitation affects new accounts only. The operator controls access, retention, backups and availability.

The client accepts plaintext only for numeric loopback origins with an explicit port. It refuses redirects. Server, space and token are bound together in Keychain. Preferences hold a local identifier, selection and revision receipt. The service stores an account-key digest and one encrypted snapshot per space. Clients derive a space-specific key with HKDF-SHA256 and authenticate each AES-GCM snapshot against the space. This protects stored payloads from standalone database disclosure. Names, sizes and revision metadata remain visible. Older plaintext snapshots are migrated by a current Mac on first successful validation, subject to a revision match. Protect old backups separately. Writes require a matching strong ETag or first-write precondition, checked inside a database transaction. Snapshots are limited to 32 MiB. A stale receipt, missing linked copy, unexpected document or invalid revision stops transfer.

[Integration tests](../Tests/RillCoreTests/Integrations/AccountSyncTests.swift) start a disposable server and exercise two clients, isolation, revision races, private fields, backup and deletion. Use [Rill Web](WEB.md) for browser access from desktop or mobile. The service also accepts `--minimum-build N` to return HTTP 426 to older clients. The Mac flags the update in Account Sync and the Rill menu. Local editing remains available. After upgrading, check again. Browser users can update from Settings. A server update never grants permission to install code.
