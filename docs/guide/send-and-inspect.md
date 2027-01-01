<!-- Generated from Sources/Rill/Resources/Help.json by scripts/handbook.py -->

# Send and inspect

[← Handbook](../README.md) · [Request editor](../WORKBENCH-TOOLS.md) · [Authentication and certificates](../DESKTOP-EXCHANGE.md)

[Build a request](send-and-inspect.md#build-and-send-a-request) · [Headers](send-and-inspect.md#add-a-header) · [JSON](send-and-inspect.md#send-a-json-body) · [Checks and captures](send-and-inspect.md#add-a-check-or-capture-a-value) · [Variables](send-and-inspect.md#set-up-environment-variables) · [Authentication](send-and-inspect.md#use-a-token-or-authentication-profile) · [OAuth](send-and-inspect.md#set-up-oauth) · [Certificates](send-and-inspect.md#fix-certificate-and-mutual-tls-errors) · [Responses](send-and-inspect.md#read-and-search-a-response) · [Compare replies](send-and-inspect.md#compare-earlier-responses) · [Cookies](send-and-inspect.md#inspect-cookies)

## Build and send a request

A request tells a server what to do. Its method selects the operation, its URL points to a resource and its body can carry data.

1. Choose **New request**. If asked, select a collection or Unfiled, then choose **Blank request**.
2. Pick the method and press ⌘L to enter an authorized URL. For the sample, use the listening mock address followed by `/health`.
3. For a custom method, choose Custom method in the method menu, enter its name, pick a color and choose Apply. Rill remembers the color for that exact name on this Mac. Gray restores the default.
4. To change the color, choose Edit custom method. To remove the method from this request, choose Remove and use GET or pick another method in the menu.
5. Review parameters, **Headers**, Auth and **Body**. Use **Preview** to check the resolved destination.
6. **Send** matches the method color. Choose **Send** or press ⌘Return. Press ⌘. to cancel. Read the status and **Body** on the response side.
7. For an optional model draft, choose File → Draft from Description… or start a description with a question mark and a space in the URL field. Review the draft before using it.

> [!NOTE]
> Preview masks sensitive fields and defers file reads. GET and HEAD with a body can fail on some servers. Reselect an upload if its file changes.

<details>
<summary>Screenshot · Choose a template or a blank request</summary>

[![New request offers REST, JSON, bearer token and GraphQL templates and a Blank request button.](../images/request-templates-dark.png)](../images/request-templates-dark.png)

</details>

**Example for the chat preview**　“How do I add a status check?”

**Related**　[Add a header](send-and-inspect.md#add-a-header) · [Send a JSON body](send-and-inspect.md#send-a-json-body) · [Read and search a response](send-and-inspect.md#read-and-search-a-response) · [Add a check or capture a value](send-and-inspect.md#add-a-check-or-capture-a-value)

## Add a header

A header gives the server extra information about a request. For example, Accept tells it which response formats you prefer.

1. Open a request. Choose **Headers** on the request side, then **Add header**.
2. Start typing Accept under Key. Tab accepts the suggested ending and Escape dismisses it. Use the arrow to browse names and their meanings. Set Value to `application/json` and leave the row enabled.
3. Open **Preview** to check the request. Clear the row’s checkbox to leave out the header without deleting it.
4. **Send** to a server you control. Check **Headers** on the response side for the `Content-Type` the server returned.

> [!NOTE]
> For an access token, set up a secret and an authentication profile. Avoid storing credentials in plain text headers.

**Example for the chat preview**　“Where do I add a bearer token?”

**Related**　[Send a JSON body](send-and-inspect.md#send-a-json-body) · [Use a token or authentication profile](send-and-inspect.md#use-a-token-or-authentication-profile) · [Read and search a response](send-and-inspect.md#read-and-search-a-response)

## Send a JSON body

A request body carries data to an API. Use a test endpoint that accepts POST and JSON. The sample GET route on Home only reads data.

1. Choose **New request**, then JSON. Check the method and enter the URL of your test endpoint.
2. In **Body**, choose Raw text and JSON. Replace the example with `{"name":"Sandbox"}`.
3. Use − or + above the editor to change the text size from 70% to 200%. Click the number to type a zoom level. Click the % sign to reset to 100%. Payload editors share this setting. Responses have their own zoom.
4. Choose **Format JSON**. If it fails, check for missing quotes or braces.
5. Open **Preview**. Verify the destination, content type and body before choosing **Send**. Read the status and response body.

> [!NOTE]
> A 415 response means the server rejected the media type. Check which format the endpoint accepts. Formatting verifies JSON syntax. Check the required fields against your API documentation.

**Example for the chat preview**　“How do I add a request header?”

**Related**　[Add a header](send-and-inspect.md#add-a-header) · [Build and send a request](send-and-inspect.md#build-and-send-a-request) · [Add a check or capture a value](send-and-inspect.md#add-a-check-or-capture-a-value)

## Add a check or capture a value

A response can satisfy the expected HTTP status and still fail another check. A capture reads a response value for use later in the workflow.

1. Open **Checks** and set the expected status. For the sample use 200. After sending, inspect Run evidence on the response side.
2. To test a new rule locally, choose Verify a check in **Checks** or **Workflow**. For JSON equality, set the path to `$.ok` and the expected value to true.
3. Use status 200 with `{"ok":true}` as the passing body and {"ok":false} as the failing body. Choose Compare examples.
4. Review the rule and any added status requirement. Choose Apply to draft to keep the change. Check that your work saves before relying on it elsewhere.
5. For a capture, open **Workflow**. On the Home sample, use `$.status` and name the result healthStatus. Values stay in that run.

> [!NOTE]
> Comparing examples sends no requests. Examples are discarded when you close the sheet. Selectors and expected values can be saved in plain text. JSON equality requires a value in both examples.

<details>
<summary>Screenshot · Compare expected and actual status</summary>

[![The sample expects 200. The response confirms HTTP 200 and one passing check.](../images/sample-passing-light.png)](../images/sample-passing-light.png)

</details>

**Example for the chat preview**　“How do I run a collection?”

**Related**　[Run a collection](test-and-automate.md#run-a-collection) · [Read and search a response](send-and-inspect.md#read-and-search-a-response) · [Set up environment variables](send-and-inspect.md#set-up-environment-variables)

## Set up environment variables

An environment gives names to values that can change between servers. Change a base address once and reuse it across requests.

1. Open **Workspace tools** → Request setup → Environments. Choose New Environment, name it Local development and choose Create Environment.
2. Choose Add Variable. Enter `base_url` as the key, paste the mock server address without a trailing slash and choose Save Variable.
3. With Local development selected, choose Review Switch and check the impact before choosing Switch Environment. Set the request URL to `{{base_url}}/health` and confirm the server in **Preview**.
4. Use All variables to inspect overrides or rename a variable. No environment leaves out environment variables.

> [!NOTE]
> A missing value or circular reference can block sending. Masking hides text on screen but ordinary values can still be stored in plain text.

<details>
<summary>Screenshot · Check which environment is active</summary>

[![Local development is active and defines base_url and api_version.](../images/environment-editor.png)](../images/environment-editor.png)

</details>

**Example for the chat preview**　“Create an environment called Local”

**Related**　[Use a token or authentication profile](send-and-inspect.md#use-a-token-or-authentication-profile) · [Build a local mock API](test-and-automate.md#build-a-local-mock-api) · [Create or switch a workspace](organize-work.md#create-or-switch-a-workspace)

## Use a token or authentication profile

A reusable profile links a request to a credential in Keychain. A 401 usually calls for checking credentials. For 403 also check permissions.

1. Open **Workspace tools** → Request setup → **Authentication and Secrets** → Secrets.
2. Choose New secret. Enter a name such as testToken and its value, then Create secret.
3. In Profiles, choose New profile → Bearer token. Use testToken as the secret name, then close the window.
4. In Auth, turn off Use collection authentication if needed, choose the profile and check the HTTPS destination.
5. To remove the inherited profile, choose None in the collection overview. Requests with their own authentication keep it.

> [!NOTE]
> Enter credentials in the dedicated editor. Keep secrets out of chat, URLs and ordinary fields. A moved request may inherit a different collection profile.

**Example for the chat preview**　“Open Authentication and Secrets”

**Related**　[Set up OAuth](send-and-inspect.md#set-up-oauth) · [Fix certificate and mutual TLS errors](send-and-inspect.md#fix-certificate-and-mutual-tls-errors) · [Set up environment variables](send-and-inspect.md#set-up-environment-variables)

## Set up OAuth

OAuth lets a provider issue a token for an API. Choose the flow your provider supports.

1. In **Authentication and Secrets**, create a profile and enable Acquire tokens for this profile.
2. Select Client credentials for a service or Browser + PKCE for interactive sign-in.
3. Use the provider’s approved endpoints, client details and scopes. Enter secret values only in the protected controls.
4. Choose the profile in Auth. Check the intended origin and complete sign-in if requested.

> [!NOTE]
> The CLI supports client credentials for unattended use. Never paste a token, authorization code or client secret into chat.

**Example for the chat preview**　“Open Authentication and Secrets”

**Related**　[Use a token or authentication profile](send-and-inspect.md#use-a-token-or-authentication-profile) · [Fix certificate and mutual TLS errors](send-and-inspect.md#fix-certificate-and-mutual-tls-errors) · [Preview a CLI run](share-and-connect.md#preview-a-cli-run)

## Fix certificate and mutual TLS errors

TLS verifies the server’s identity. Mutual TLS also asks your Mac to present a client identity.

1. Check the hostname first. Ask the service owner for the approved CA certificate if the server uses private trust.
2. Open **Workspace tools** → Request setup → TLS Profiles → New profile. Choose Custom trust → Add DER/PEM certificate.
3. For mutual TLS, choose Load from Keychain and select your client identity. Import PKCS#12 adds an identity to Keychain.
4. Close TLS Profiles. In the request’s Auth tab, select the TLS profile and retry.
5. For a test server, assigning an insecure profile requires confirmation. Rill can ask again if the HTTPS destination changes or if this Mac has no matching approval. A one-time retry stays separate.

> [!NOTE]
> Keep verification enabled. A one-time insecure retry skips certificate and hostname checks for that server. Never attach a private key to chat.

**Example for the chat preview**　“Open TLS Profiles”

**Related**　[Use a token or authentication profile](send-and-inspect.md#use-a-token-or-authentication-profile) · [Build and send a request](send-and-inspect.md#build-and-send-a-request) · [Preview a CLI run](share-and-connect.md#preview-a-cli-run)

## Read and search a response

A response has an HTTP status, headers and usually a body. A 2xx status can accompany a failed check or a GraphQL error. Run evidence summarizes the checks recorded for the attempt. A missing trace limits what you can conclude.

1. Start on **Body**. For a 404 check the path and method. For a 415 compare `Content-Type` with the body format.
2. Use − and + above the response to zoom out or in. Click the number to type a zoom level. Click the % sign to reset to 100%. Rill remembers the zoom level for responses, including Response History. The request editor keeps its own text size.
3. Press ⌥⌘F and type to find text. Use the arrows to move between matches and Aa to match case. Choose Done to close Find. Search and filter offers regex, JSONPath and XPath for XML or HTML.
4. Choose Render for a complete HTML body up to 2 MiB. The offline view blocks scripts and external resources.
5. In Settings → Response limits, click the number between − and +. For a 1 MiB preview, enter 1024 in **Preview**. Press Return to apply or Escape to cancel. Download limits the amount available to preview.
6. To compare two replies, open Response History. A new edit can clear the response shown beside a request.

> [!NOTE]
> Open live page makes a separate request. Copies and exported bytes may contain private data.

**Example for the chat preview**　“How do I compare responses?”

**Related**　[Compare earlier responses](send-and-inspect.md#compare-earlier-responses) · [Add a check or capture a value](send-and-inspect.md#add-a-check-or-capture-a-value) · [Build and send a request](send-and-inspect.md#build-and-send-a-request)

## Compare earlier responses

Response history records API results separately from chat history. The default keeps responses for the session.

1. Choose the clock in the left rail to open Response History.
2. Find the two exchanges you want to compare. Check their method and destination.
3. Select one reply, choose Compare JSON with and select the second. Complete JSON bodies let you compare individual values.
4. Use Settings to configure bounded snapshots and decide whether to retain bodies.

> [!NOTE]
> Stored bodies may contain private information. To find an earlier conversation, use the clock inside Ask Rill instead.

**Example for the chat preview**　“Open Response History”

**Related**　[Read and search a response](send-and-inspect.md#read-and-search-a-response) · [Find or delete a saved chat](ask-rill.md#find-or-delete-a-saved-chat) · [Export results and reproduce failures](test-and-automate.md#export-results-and-reproduce-failures)

## Inspect cookies

Workbench reuses matching cookies during the current session. Approved Ask Rill runs of saved requests and collections can use and update them on the original HTTPS or loopback destinations.

1. Open **Workspace tools** → **Sessions and testing** → Cookie Manager or press ⌘K and type cookies. Search by domain or name. Choose Current request to see matching cookies, or All cookies to see the full list.
2. Check the domain, path, HTTPS requirement and expiry against the destination URL.
3. Remove unwanted cookies. Look for an explicit Cookie header if the result still differs.
4. For a collection login, turn on Use run-local cookies in **Collection Runner**.
5. On HTTP localhost, a Secure cookie received over HTTP can return to the same localhost port. A Secure cookie received over HTTPS still requires HTTPS. Check the cookie path too.

> [!NOTE]
> An explicit Cookie header takes precedence. Do not paste session values into chat or support reports.

**Example for the chat preview**　“How do I use cookies?”

**Related**　[Use a token or authentication profile](send-and-inspect.md#use-a-token-or-authentication-profile) · [Run a collection](test-and-automate.md#run-a-collection) · [Compare earlier responses](send-and-inspect.md#compare-earlier-responses)

---

[Back to chapter links](#send-and-inspect) · [All topics](../README.md)
