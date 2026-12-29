<!-- Generated from Sources/Rill/Resources/Help.json by scripts/handbook.py -->

# Test and automate

[← Handbook](../README.md) · [Local Mocks](../LOCAL-MOCKS.md) · [Investigate a run](../RUN-INVESTIGATION.md)

[Run a collection](test-and-automate.md#run-a-collection) · [Export results](test-and-automate.md#export-results-and-reproduce-failures) · [Local mocks](test-and-automate.md#build-a-local-mock-api) · [API definitions](test-and-automate.md#check-an-api-definition)

## Run a collection

The runner sends saved requests in sequence and reports checks. A run can reach more than one server.

1. Resolve save errors. Open **Workspace tools** → **Sessions and testing** → **Collection Runner**.
2. In the Collection tab, use the Collection menu to select a group by name. Check your environment, targets and request count.
3. Choose **Run selected targets**. Review failures by step or choose **Export results**.
4. Use Environment matrix to compare environments or Load test to repeat requests against an authorized server.

> [!NOTE]
> All requests can include Unfiled. The local review for a saved collection includes all its members, even hidden rows. An unchecked load sample needs HTTP 2xx to pass.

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

1. Open **Workspace tools** → **Sessions and testing** → **Local Mocks** → **New project**. Leave Port at 0.
2. Choose **Add route**. Set `GET /health`, status 200 and response body `{"ok":true}`.
3. Choose Start → **Copy URL** → Done. In a GET request, paste the address, append `/health` and send.
4. Return to **Local Mocks** → Calls to inspect the request. Choose Stop when finished.

> [!NOTE]
> Closing the editor keeps the listener running. Choose Restart after edits and copy the current address again. From HAR creates synthetic routes. Review them before use.

**Example for the chat preview**　“Open Local Mocks”

**Related**　[Send your first request](start-here.md#send-your-first-request) · [Build and send a request](send-and-inspect.md#build-and-send-a-request) · [Set up environment variables](send-and-inspect.md#set-up-environment-variables)

## Check an API definition

An API definition describes operations and response shapes. A linked contract checks a prepared request and its reply against that description.

1. Open **Workspace tools** → **Sessions and testing** → **API Definitions and Tools**. Load an OpenAPI 3.x or Swagger 2 JSON or YAML file with local references.
2. Review operations and warnings. Generate editable examples or mock routes, then inspect the generated values.
3. Link the intended operation and check the response against its schema. Review unsupported assertions separately.
4. When the definition changes, preview the differences before applying a refresh.

> [!NOTE]
> Passive inspection sends no traffic. Active checks require a target and use limited GET or HEAD requests. Confirm authorization first.

**Example for the chat preview**　“Open API Definitions and Tools”

**Related**　[Build a local mock API](test-and-automate.md#build-a-local-mock-api) · [Add a check or capture a value](send-and-inspect.md#add-a-check-or-capture-a-value) · [Export results and reproduce failures](test-and-automate.md#export-results-and-reproduce-failures)

---

[Back to chapter links](#test-and-automate) · [All topics](../README.md)
