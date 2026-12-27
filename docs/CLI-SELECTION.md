# Run one request from a Postman collection

Use `--request` with the full path from the collection root. For example, if the
**Accounts** folder contains **Get profile**, use `/Accounts/Get profile`. Omit
the collection name. A top-level request named **Health** uses `/Health`.

The first two commands check the selection offline. The last one sends it.
These examples assume the request URL uses `{{baseUrl}}` and a local
server is listening on port 8080.

```sh
rill preflight ./collection.json --request '/Accounts/Get profile' \
  --env-var baseUrl=http://127.0.0.1:8080 --json
rill run ./collection.json --request '/Accounts/Get profile' \
  --env-var baseUrl=http://127.0.0.1:8080 --dry-run --detail
rill run ./collection.json --request '/Accounts/Get profile' \
  --env-var baseUrl=http://127.0.0.1:8080 --report ./profile.html --report-format html
```

The request keeps its collection variables, inherited authentication and
ancestor settings. Siblings are excluded, including earlier login or token
extraction requests. Supply any required values for the selected request or
use `--folder /Accounts` to run the full subtree. The [CLI reference](CLI.md)
covers environments, TLS, authentication and [file attachments](CLI-COLLECTIONS.md#bind-postman-file-attachments).

## Choose an exact request

Names are case-sensitive. Escape a literal `~` as `~0` and a literal `/` as
`~1`. For example, `/Accounts~1Legacy/Get~0profile` selects **Get~profile**
in **Accounts/Legacy**. Each intermediate name must match one sibling folder
and the last must match one sibling request. Name paths allow up to 4,096
UTF-8 bytes and 32 folders followed by one request.

For duplicate names, use the original zero-based item positions. In this example
the second top-level item is a folder and its first child is the request.

```sh
rill run ./collection.json --request-pointer /item/1/item/0 \
  --env-var baseUrl=http://127.0.0.1:8080 --dry-run --json
```

The pointer ends at the item containing the request. Each index uses decimal
digits without signs or leading zeros. Check the source after inserting, moving
or reordering items. The dry run reports `selection: "request"` and the original
item pointer. Preflight checks and execution summaries mark `requestSelected`.
Attachment slots, diagnostics and request IDs use original positions. HTML
replay commands use `--request-pointer` so a private name stays out of the report.

Choose one of `--request`, `--request-pointer`, `--folder` or `--folder-pointer`.
A command-line selector overrides the selector in a [run configuration](https://github.com/alby-raju/Rill/blob/main/docs/RUN-INVESTIGATION.md).
For example, save this as `profile-config.json`.

```json
{
  "kind": "rill.run-config",
  "schemaVersion": 1,
  "options": {
    "request": "/Accounts/Get profile",
    "env-var": ["baseUrl=http://127.0.0.1:8080"]
  }
}
```

```sh
rill run ./collection.json --config ./profile-config.json --dry-run --detail
```

## What can run

The default is one attempt. Explicit retries, iterations and data rows can
repeat it. Foreign scripts block execution by default. With
[`--translate-scripts`](https://github.com/alby-raju/Rill/blob/main/docs/SCRIPT-SUBSET.md), Rill checks the selected request
and all inherited blocks. A non-null next-request target, including a reference
back to the same request, fails before traffic with `script.singleRequestBranch`.
Skip and stop operations remain available. Select a folder or the full
collection for workflows with branches.

These selectors apply to Postman v2.0 and v2.1 files. For a saved Rill request,
use `rill list --workspace ./workspace.json` to find its name or ID and
`rill run-request 'Get profile' --workspace ./workspace.json` to send it.
