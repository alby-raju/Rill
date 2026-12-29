# Use Rill in a browser

[← Handbook](README.md) · [Try a request](#try-a-first-request) · [Network options](#choose-the-network-path) · [Start a server](#start-a-private-instance) · [Operator checklist](#operator-checklist)

Rill Web is a private web app for desktop and mobile browsers. Open the HTTPS address your team provides, or [start a temporary copy](#start-a-private-instance) on your own computer. There is no public Rill server to sign up for. You can edit and send requests without an account.

## Try a first request

1. Open **New request**. On a small screen, tap **☰** to show the library.
2. Select **GET**. Copy the address of this Rill Web page up to and including the first slash after the host and port. Paste it into the request URL. This requests the app's own home page.
3. Choose **Preview** to inspect the request locally. Leave authentication empty and use the default direct connection.
4. Choose **Send**. On the included server, expect **200**, a `Content-Type` containing `text/html` and the page source in the body. **Cancel** stops waiting for a reply.
5. Choose **Save**. Give the request a name and leave it unfiled or select a collection. Find it again in the library.

[![A separate POST example in Rill Web shows the request body on the left and a 200 OK JSON response on the right.](images/rill-web.png)](images/rill-web.png)

*The home page test returns HTML. This second example posts form data to a local test API and shows its JSON reply.*

[See the phone layout](images/rill-web-narrow.png)

## Work with your API

| Task | What to do |
| --- | --- |
| Change servers | In the space tab, create an environment with a `base` variable. Use `{{base}}/health` in a URL. Choose **No environment** to disable substitution. |
| Add parameters or credentials | Use **Params**, **Path** for placeholders such as `:id`, **Headers** and **Auth**. Use dedicated authentication controls for secrets. |
| Send data | In **Body**, choose text, form fields, multipart, binary or GraphQL. Reselect files or credentials after the browser forgets them. Schema fetch consent applies to the current session and settings. |
| Inspect the result | Review status, duration, size and headers. Download the original body or search and replace in a copy. **Review live page** makes a fresh GET in an ordinary browser tab that can use browser cookies. Check the destination and query first. |
| Organize work | Use the space tab to manage drafts, closed tabs and environments. Duplicate a space or move a saved collection between spaces. |
| Use shortcuts | Use Command on Mac or Ctrl elsewhere with Enter to send, J for a new request, K to search, S to save or I for a description. Some browsers reserve shortcuts. |

**Preview** masks recognized credentials and masked variables. Ordinary fields remain visible. **Complete request…** reads local values and selected files for a single snapshot. Treat copies and downloads as confidential. The snapshot limit is 16 MiB, with shell snippets up to 1 MiB. Browser-added headers and multipart boundaries may differ on send.

## Protect local work

After the first online visit and service worker installation, the editor can reopen offline. Saved data, drafts, masked values and recovery copies live in this browser profile at this site's address. A different browser, port or device has separate storage. Responses, selected files, the account key and dedicated authentication secrets stay in memory.

Choose **Export → Local backup** before clearing site data. Keep the file private. URLs, headers, bodies and masked values can contain plain text. If a newer tab saved first or storage fills up, export pending edits before reloading.

## Choose the network path

**Direct sending** uses the browser's connection. It omits browser cookies and enforces normal certificate checks, browser-controlled headers and cross-origin access rules (CORS). Browsers block GET and HEAD bodies. Redirect support is limited to simple, bodyless reads without custom headers or query strings.

The response pane labels the path used for each attempt. An HTTP error from the target is different from a relay refusal. If the browser has no observable reply, delivery and cause can be unknown. Verify the server state before retrying a change. A previous response is marked **Earlier response**. The browser does not run saved assertions or retry through another sender.

If a request fails in the browser, check whether the API allows this web origin and whether an HTTPS page is calling an HTTP API. The [Mac app](DESKTOP-EXCHANGE.md#test-an-internal-https-server) supports private certificate authorities and client certificates.

**Server sending** requires a signed-in account and an operator-approved destination. In **Settings**, enable **Use server sending** and review each transfer. The operator receives the outgoing request, including credentials and files. The relay uses its own network and trust settings, blocks redirects, transport headers and cookies, and keeps your account key separate. Uploads and replies are limited to 8 MiB. Canceling cannot undo a request the API already received.

## Choose optional services

- **Convert files.** If the operator enables `--tools`, approve transfer of the selected data to the server for command paste, Postman, Insomnia, ZIP selection, HTTPie exchange, GraphQL tools, client snippets, JSONPath or XPath. Review the [conversion limits](DESKTOP-EXCHANGE.md) and preview before **Apply**. The helper reads JSON on standard input. It never executes pasted commands or opens attachment paths. Local backup and preview work without it.
- **Draft with a model.** In **Settings**, configure an Ollama model or [custom provider](WORKBENCH-TOOLS.md#draft-from-a-description) on numeric loopback with an explicit port. Allow this origin on the model server. Choose **AI** or start with `? ` in the address field. Enter a description without secrets and review the generated draft. Ordinary text in the address field stays in the URL draft. Sending is a separate step.
- **Share saved work.** In **Sync**, use an invitation or account key. Review the local and remote spaces before publishing or receiving. **Keep both** puts the incoming copy in a separate space. Drafts, local-only environments, dedicated credentials and file bytes stay local. Check ordinary text for secrets. Automatic transfer requires opt-in after review. Re-enter the key after reloading or switching spaces. See [account sync](ACCOUNT-SYNC.md).

## Start a private instance

For a temporary trial, install Python 3 and open Terminal in the [source checkout](../README.md). Use a private terminal because these commands display an invitation that can create accounts. The editor itself requires no invitation. The included server uses the Python standard library and SQLite.

```sh
umask 077
directory="$(mktemp -d)"
export RILL_SYNC_INVITE="$(python3 -c 'import secrets; print(secrets.token_urlsafe(32))')"
printf 'Private invitation: %s\n' "$RILL_SYNC_INVITE"
python3 scripts/sync_service.py --database "$directory/accounts.sqlite" --port 0
```

Open the exact address printed after **Listening on** on the same computer. Port `0` picks a free port. On a phone, `127.0.0.1` refers to the phone itself. Other devices need a trusted HTTPS address. Press Control-C to stop and run `unset RILL_SYNC_INVITE` when finished. For reuse, keep a private permanent database and a stable site address.

## Operator checklist

- To enable conversion on a Mac with the app installed, append `--tools /Applications/Rill.app/Contents/Helpers/rill` to the Python command. Use a trusted executable from the matching release.
- To enable server sending, append `--allow-origin https://api.example.test` with your actual destination. Repeat for each exact origin. Numeric IPv4 loopback with a port is available for tests. The default allows none.
- Keep the [service](../scripts/sync_service.py) on loopback as an unprivileged user. For a team, use a dedicated private HTTPS origin and reverse proxy at the site root. Forward only the listed assets and routes. Preserve origin, fetch metadata, authorization, build and conditional headers. Allow 12-second event waits.
- Restrict access and request rates. Disable caching and request logging. Keep the repository, tools and database outside the document root. Back up the database separately. The service has 64 connection slots and four shared conversion or relay slots.

See the [browser tests](TESTING.md#browser-workbench) for coverage and limitations.
