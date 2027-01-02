<!-- Generated from Sources/Rill/Resources/Help.json by scripts/handbook.py -->

# Test and automate

[← Handbook](../README.md) · [Local Mocks](../LOCAL-MOCKS.md) · [Investigate a run](../RUN-INVESTIGATION.md)

[Run a collection](test-and-automate.md#run-a-collection) · [Export results](test-and-automate.md#export-results-and-reproduce-failures) · [Local mocks](test-and-automate.md#build-a-local-mock-api) · [API definitions](test-and-automate.md#check-an-api-definition)

## Run a collection

The runner sends saved requests in sequence and reports checks. A run can reach more than one server.

1. Resolve save errors. Open **Workspace tools** → **Sessions and testing** → **Collection Runner**.
2. In the Collection tab, use the Collection menu to select a group by name. Check your environment, targets and request count.
3. Use run-local cookies if a login sets a cookie the next request needs. Each environment starts with no cookies and discards them when the run ends.
4. Stop on failure skips the remaining steps and iterations in that environment if a request still fails after its retries.
5. Choose Run collection. In Results, expand a row to inspect an attempt. Choose Failed only to narrow down failures. **Export results** applies to the current report.
6. When you reopen the runner, Previous run shows evidence from this session. Run again to test the current settings.
7. Use Environment matrix to compare environments or Load test to repeat requests against an authorized server.

> [!NOTE]
> All requests can include Unfiled. The local review for a saved collection includes all its members, even hidden rows. Native collection, matrix and load steps require HTTP 2xx unless you explicitly test the status. Other checks still have to pass.

<details>
<summary>Screenshot · Check the Collection menu before starting</summary>

[![Run and compare shows All requests selected. Choose a specific collection to limit the run.](../images/collection-runner.png)](../images/collection-runner.png)

</details>

**Example for the chat preview**　“List my collections”

**Related**　[Create a collection](organize-work.md#create-a-collection) · [Add a check or capture a value](send-and-inspect.md#add-a-check-or-capture-a-value) · [Export results and reproduce failures](test-and-automate.md#export-results-and-reproduce-failures)

## Export results and reproduce failures

Use the report to locate the failed step, then confirm its inputs and destination before repeating the run.

1. Choose **Export results** in the runner. Use HTML for local review or a machine-readable format such as JSON or JUnit for CI.
2. In the offline HTML report, use Copy command where available. Supply missing files and secrets locally.
3. **Preview** the selection with --dry-run. Check the server, then rerun when authorized.
4. For comparisons, use report-diff. Treat missing data as unknown.

> [!NOTE]
> Ordinary reports omit payloads and runtime values. Explicit raw comparisons may retain bodies and headers. Check files before sharing.

**Example for the chat preview**　“How do I preview a CLI run?”

**Related**　[Run a collection](test-and-automate.md#run-a-collection) · [Preview a CLI run](share-and-connect.md#preview-a-cli-run) · [Add a check or capture a value](send-and-inspect.md#add-a-check-or-capture-a-value)

## Build a local mock API

A mock is a server on your Mac that returns a reply you choose. Use it to try requests without contacting a real service.

1. Open **Workspace tools** → **Sessions and testing** → **Local Mocks** → **New project**. Leave Port set to Automatic, or choose Custom, enter a port number from 1 to 65535 and choose Apply.
2. Choose **Add route**. Set `GET /health`, status 200 and response body `{"ok":true}`.
3. Choose Start, then **Copy URL**. Close **Local Mocks**. In a GET request, paste the address, append `/health` and send.
4. Return to **Local Mocks** → Calls to inspect the request. Choose Stop when finished.

> [!NOTE]
> Closing the editor keeps the listener running. Choose Restart after edits and copy the current address again. From HAR creates synthetic routes. Review them before use.

**Example for the chat preview**　“Open Local Mocks”

**Related**　[Send your first request](start-here.md#send-your-first-request) · [Build and send a request](send-and-inspect.md#build-and-send-a-request) · [Set up environment variables](send-and-inspect.md#set-up-environment-variables)

## Check an API definition

An API definition describes operations and response shapes. A linked contract checks a prepared request and its reply against that description.

1. Choose Test an API spec on Home. Open a Swagger 2.0 or OpenAPI 3.x file with local references, paste text or enter an application or spec URL.
2. Choose Check example to try one operation offline. To import the available requests, choose Set up all requests, review the server and sign-in settings, then choose Review and save.
3. Check the counts for warnings, setup and skipped operations. You can continue with usable requests. Affected optional parameters start disabled. Correct an invalid example before enabling it, or fix the specification and refresh.
4. Resolve required inputs before sending. If an operation was skipped, check its parameter names and path placeholders in the source. If no requests can be imported, fix the source and open it again.
5. Review generated values and setup notes before importing. Only **Send** contacts the API to run the request. Check the response against its schema.
6. When the definition changes, choose Review full refresh. Check the changes before applying them. Rill keeps linked requests for skipped operations so you can repair the source and refresh again.

> [!NOTE]
> Passive inspection sends no traffic. Active checks require a target and use limited GET or HEAD requests. Confirm authorization first.

**Example for the chat preview**　“Open API Definitions and Tools”

**Related**　[Build a local mock API](test-and-automate.md#build-a-local-mock-api) · [Add a check or capture a value](send-and-inspect.md#add-a-check-or-capture-a-value) · [Export results and reproduce failures](test-and-automate.md#export-results-and-reproduce-failures)

---

[Back to chapter links](#test-and-automate) · [All topics](../README.md)
