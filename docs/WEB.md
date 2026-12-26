# Rill Web

Use a desktop or mobile browser to work in a private space. The editor runs without an account. [Account sync](ACCOUNT-SYNC.md), sharing data with the Mac conversion helper, sending through the server and model access are separate choices.

![A synthetic request and response in Rill Web](images/rill-web.png)

[View the same request at a mobile width](images/rill-web-narrow.png)

## Start a private instance

From the source checkout on a Mac with full Xcode and Python 3, build the shared converter once. There are no runtime npm dependencies.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build -c release --product RillCLI
umask 077
directory="$(mktemp -d)"
export RILL_SYNC_INVITE="$(python3 -c 'import secrets; print(secrets.token_urlsafe(32))')"
printf '%s\n' "$RILL_SYNC_INVITE"
python3 scripts/sync_service.py --database "$directory/accounts.sqlite" --port 18765 \
  --tools "$(swift build -c release --show-bin-path)/RillCLI"
```

Open <http://127.0.0.1:18765/> on that Mac. The invitation printed in the terminal creates accounts. Keep it private. Stop with Control-C and unset `RILL_SYNC_INVITE`. Keep the same database and origin to reuse server and local storage. A browser on a phone needs its own trusted HTTPS connection to the service. Loopback on the phone refers to the phone.

Serve the app at the root of a dedicated, private HTTPS origin. Keep the service loopback-only behind a TLS reverse proxy. Forward only the [listed assets and routes](../scripts/sync_service.py), preserve origin, fetch metadata, authorization, build and conditional headers, allow 12-second event waits, disable caching and request logging, and restrict access and request rates. Keep the database, tools and repository outside the document root. Run as an unprivileged user. Back up the database separately. This is a single-process service with 64 connection slots and four concurrent conversion or relay slots. Installing or operating a public deployment is a separate decision.

## Work locally

- Choose **New request**. Edit the verb, URL, query, path placeholders such as `/:id`, headers and authentication. **Save** files the request in a collection or leaves it unfiled. The space tab manages drafts, closed tabs and environments. You can duplicate a space or move a collection and its saved requests between spaces.
- Enter `{{name}}` to complete a variable reference. A local environment can inherit from another environment. The mask applies to the name across environments. Choose **No environment** to stop resolving values. Review a reference before inlining a value.
- Switch among text, form fields, multipart uploads, binary files and GraphQL. Consent to schema fetch applies to the current session and connection settings. Rebind stored schemas after reopening. A local file or credential needs reselection when the browser no longer holds it.
- **Preview** masks recognized fields. **Complete request** explicitly reads local values and uploads into one snapshot, with whole-message and body downloads. A snapshot can contain secrets. The limit is 16 MiB, with shell commands up to 1 MiB. Browser-added headers and the boundary of a later send may differ.
- Click **Send** or press Command-Enter or Ctrl-Enter. **Cancel** aborts the client wait. Inspect time, status, size, headers, links and body. Download the original body, or edit a copy with regular expression search and replacement. A rendered HTML copy runs inside a sandbox. **Review live page** starts a fresh GET in an ordinary tab which can use browser cookies. Review the destination and optional query first.
- **Settings** controls layout, appearance, request routing and updates. Use Command or Ctrl with J for a request, K for library search, S to save or I for a description. Some browsers reserve shortcuts. The same actions are available through buttons.
- Set a numeric loopback model endpoint with an explicit port. Enable CORS for this origin on your model server. Set an Ollama model or use the [custom contract](WORKBENCH-TOOLS.md#draft-from-a-description). Review a description in the address bar or choose AI. Edit, regenerate and create a draft or update the current tab. Generation never submits the suggested request.

After the first online load and worker installation, the static editor reopens offline. IndexedDB stores ordinary workspace data, including drafts, masked text and local recovery copies, in the browser profile. Clearing site data loses unsynced work. Save a private **Local backup** first. A second tab cannot overwrite a newer local revision. If storage fills or a save conflicts, export your edits before reloading. Responses, selected files, the account key and dedicated authentication secrets stay in memory. A URL, request body or hand-entered header can contain plaintext. Site storage and unencrypted exports need protection.

## Choose the network path

Direct sends use Fetch, omit browser cookies and enforce normal TLS, CORS, browser-managed headers, mixed-content and method restrictions. Browsers prohibit GET and HEAD payloads. Optional redirects apply to simple, bodyless reads without custom headers or query strings. Use the Mac client for custom trust, client identities or native network access.

An operator can add repeated `--allow-origin https://api.example.test` options for exact destinations. An explicit numeric IPv4 loopback origin with a port is supported for tests. Nothing is enabled by default. Signed-in users select **Use server sending** in Settings and confirm each transfer. The operator sees the entire outgoing request, including credentials and files. This path uses the server's network and trust roots, blocks redirects, transport headers and cookie forwarding, and never forwards the account key. Response bodies and relay uploads are limited to 8 MiB. Cancellation cannot undo work an origin has already received.

## Conversion and exchange

Use `--tools` with a trusted RillCLI for command paste, Postman and Insomnia files and ZIP member selection, selective HTTPie JSON import and export, GraphQL tooling, additional language snippets, JSONPath and XPath. Review data before **Apply**. [Exchange limits](DESKTOP-EXCHANGE.md) apply. The converter receives the selected input on this server after per-tab approval. Files or pasted text may contain sensitive data. The fixed helper reads JSON on standard input, never executes a pasted command and never follows local attachment paths. Omit `--tools` to disable these operations. Local backups and local previews remain available. Offline editing does not provide a disconnected server converter.

## Share saved work

Use **Sync** to create an account or sign in. Store the one-time key safely. Choose a remote space, review both selections and choose which to publish or receive. **Keep both** places the remote snapshot in its own local space. Restoring a recovery copy also creates a new space. The browser publishes saved collections, unfiled requests and shareable environments in the active space. Drafts, local-only environments, credentials and attachment bytes stay local. Inspect ordinary fields before sharing. Automatic transfer must be explicitly enabled after review. Conflicts and sensitive local settings require a fresh review. Re-enter the account key after reloading or switching spaces. The Mac can migrate legacy snapshots. See [account storage and updates](ACCOUNT-SYNC.md) and [browser regression tests](TESTING.md#browser-workbench).
