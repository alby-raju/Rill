# Local mock servers

[← Handbook](README.md) · [Build a mock](#make-a-working-example) · [Simulate a failure](#test-a-failure) · [Import](#use-an-existing-example) · [Terminal](#run-the-same-project-in-terminal) · [Limits](#limits-and-privacy)

A mock server returns replies you choose. You can test a successful request, a failure or a slow connection without using a real service. Rill listens on this Mac only.

```mermaid
sequenceDiagram
    participant R as Rill request
    participant M as Local Mocks on this Mac
    R->>M: GET /health
    M-->>R: 200 OK
    R->>M: GET /missing
    M-->>R: 404 No matching route
```

## Make a working example

<details>
<summary>Find the route editor in Local Mocks</summary>

[![Local Mocks shows the port selector, saved routes and the Start button.](images/mock-routes.png)](images/mock-routes.png)

Select a project, then **Routes**. Choose a route to edit its path and response. **Automatic** chooses a free port each time you start the server. For a fixed port, choose **Custom**, enter a number from 1 to 65535 and choose **Apply**. **Cancel** restores the saved setting.

</details>

You can [set up a mock by hand](WORKBENCH-TOOLS.md#set-up-a-mock-by-hand) in the Mac app. To use a file instead, save this as `health.json` in a plain-text editor.

```json
{
  "kind": "rill.mock-project",
  "version": 1,
  "name": "Local health check",
  "port": 0,
  "routes": [{
    "method": "GET",
    "path": "/health",
    "status": 200,
    "headers": {"Content-Type": "application/json"},
    "body": "{\"ok\":true}"
  }]
}
```

1. Open **Workspace tools → Sessions and testing → Local Mocks**.
2. Choose **Import → Import project**, select the file and click **Start**. The file’s `0` means **Automatic**.
3. Choose **Copy URL**, then close Local Mocks. Create a blank GET request, paste the URL and append `/health`. **Send** should return **200** and `{"ok":true}`.
4. Back in **Local Mocks**, open **Calls** to see the request. **Stop** shuts down that server. Closing the editor leaves it running until you stop it, delete the project, switch workspaces or quit Rill.

The **JSON** tab edits only the array inside `routes`. **Apply JSON** replaces the routes. **Restart** applies route or port changes to a running server. Copy the address again after restarting. Rill saves unapplied drafts locally. **Export project** includes only applied settings. Servers never start automatically.

## Test a failure

- Change **Status** to `503` to simulate an unavailable service. **Restart** and send again. Change it back when finished.
- Set **Delay (ms)** to simulate a slow server or enable **Disconnect without a response** to test a dropped connection.
- For a sequence, put two routes in the same named scenario. Require `start` on the first and advance to `created`. Require `created` on the second. State advances before the response delay. **Calls → Reset scenarios and calls** starts over.

Routes match in order. Put specific cases before a fallback. `/orders/{id}` matches one nonempty segment after `/orders/`. Required query values, header values and UTF-8 body bytes match exactly. Header names ignore case. Extra headers and query parameters are allowed. A missed match returns **404**.

## Use an existing example

| Source | Where to start | Review before sharing |
| --- | --- | --- |
| Current response | **Import → From response** | Creates `/recorded-response` without the original URL or headers. JSON keys remain, scalar values change. |
| Browser recording | **Import → From HAR** | Converts supported HAR 1.2 entries to paths such as `/recordings/1`. JSON keys and values change. Methods, status codes and structure can still reveal details. |
| OpenAPI or Swagger | **Workspace tools → Sessions and testing → API Definitions and Tools → Definitions → Generate editable mock routes** | Examples may contain real values. Inspect them before export. |

Keep the original recordings private. Non-JSON recordings use placeholder content. Exported projects are plain text.

## Run the same project in Terminal

With the [CLI installed](CLI.md#installation-and-discovery), run this from the folder containing `health.json`.

```sh
rill mock-serve --project ./health.json --port 0 --json
```

Find `baseURL` in the ready message. Leave that Terminal open while sending requests to the address plus `/health`. Press Control-C to stop. To generate a project offline from your own files, use one of these commands.

```sh
rill mock-generate ./openapi.yaml --output ./api-project.json --seed 42
rill mock-generate ./session.har --from-har --output ./recording-project.json
```

The seed makes generated fallback values repeatable. The generator reads local input without fetching references or starting a server. For automation, route arrays and `--control-stdin`, see the [CLI reference](CLI-REFERENCE.md#saved-mock-projects).

## Limits and privacy

Rill supports 16 projects, 1,000 routes in total and four running servers. Project files can be up to 2 MiB. Each listener allows 32 active connections, 16 KiB of request headers and 1 MiB per body. Status codes range from 200 to 599 and delays from 0 to 10 seconds. HEAD, 204 and 304 omit response bodies.

The in-memory journal keeps up to 1,000 calls. It omits query strings, headers and payloads. Paths can still contain identifiers. Stopping or restarting clears the journal and scenario state. There is no TLS listener, proxy recording or route scripting.

[Step-by-step handbook](README.md) · [Get help or send feedback](../SUPPORT.md)
