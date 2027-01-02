# Architecture

On macOS, one Swift package defines six production targets, three test targets and a test-only native bridge. SwiftPM discovers source files recursively within each target.

```text
Sources/
  Rill/                    SwiftUI app and AppKit integration
    App/                   App entry, observable workspace store, isolated debug previews
    Components/            Shared controls, native editor and stable tab context menu
    Workspace/             Navigation, response inspection, environments and history
    Requests/              Request/body/workflow composition and interchange views
    Authentication/        Auth, OAuth and TLS profile UI
    Protocols/             gRPC, live streams and broker workbenches
    Tools/                 Runners, definitions, sharing/extensions and offline help
    Resources/             First-party icon and bundled help
  RillCore/                Shared behavior, no SwiftUI dependency
    Workspace/             Models, validated storage, drafts, recovery and imports
    HTTP/                  Preparation, encoding and replayable upload bodies
    Security/              Auth, named secrets, OAuth and trust profiles
    Execution/             Hooks, checks, runners, reports and console rendering
    Inspection/            Response comparison, previews and inspection rules
    Interchange/           Format adapters and frozen-request client generators
    Specifications/        OpenAPI, supported schema contracts and mocks
    Protocols/             Live, gRPC/protobuf, MQTT, Kafka, AMQP and event services
    Integrations/          Git, token-protected sharing and reviewed data extensions
    Support/               Bounded files/processes/parsers and version metadata
  RillIntelligence/        Task context, provider contracts and proposal validation
  RillProviders/           On-device, external and draft-generation adapters
  RillTransfer/            Native terminal transfer bridge
  RillCLI/                 Argument parsing and headless command dispatch
Tests/
  RillCoreTests/           Tests grouped by the same behavior domains
  RillIntelligenceTests/   Synthetic turns, provider boundaries and task isolation
  RillProvidersTests/      Adapter and local service fixtures
  ConversationFixtures/    Versioned scenarios and expected outcomes
  BrokerSupport/           Test-only mock-cluster ABI bridge; never app code
verification/              Synthetic endpoints, sample inputs and manual checklist
scripts/                   Formatting, checks, fixtures and packaging tools
```

## Execution and ownership

The app's `WorkbenchStore` owns selection, drafts, persistence coordination and task lifetimes. UI controls call explicit operations; constructing a request does not send traffic. Keep I/O and parsing off the main actor where applicable. Long operations must support cancellation, deadlines and explicit resource ownership.

HTTP, collection, matrix, load and CLI commands share RillCore preparation and workflow behavior. Changing auth, variable expansion, body semantics or checks in one UI must not create a second incompatible execution engine. Protocol sessions retain their own bounded timelines and cancellation rather than pretending every transport is HTTP.

### Workbench navigation and persistence

[WorkbenchStore](../Sources/Rill/App/WorkbenchStore.swift) coordinates a window. [Library commands](../Sources/Rill/App/WorkbenchLibrary.swift) change the workspace. The [request index](../Sources/Rill/App/RequestLibraryIndex.swift) addresses the saved array and grouped rows by ID. Rebuild it after membership or order changes. A field commit must still target the selected request. A filtered sidebar discards its result when a URL changes.

The [editor](../Sources/Rill/Workspace/RequestEditor.swift) keeps its native divider for the same layout, with request-specific field and section state. The first mount reserves space for the panes. The main queue installs the newest content at the actual size and drops pending work on dismantle. [Preview setup](../Sources/Rill/App/WorkbenchPreview.swift) is DEBUG-only.

[WorkspaceWindows](../Sources/Rill/App/WorkspaceWindows.swift) serializes document writes. Draft and tab checkpoints wait for the document revision and peer drafts. Loading, promotion, peer changes and save completion can resume a pending checkpoint. A clean window has no checkpoint timer. Closing cancels the scheduled task and preserves the explicit flush and recovery paths.

[Import and export](../Sources/Rill/App/WorkbenchImportExport.swift) handle review. Recoverable parameter findings preserve the canonical source, leave affected values disabled and identify skipped operations during refresh. [Contract validation](../Sources/RillCore/Specifications/APIContracts.swift) uses the same parameter declarations and rejects unresolved required input. A malformed declaration on refresh must never be interpreted as an intentional deletion.

### Shared state and Sendable review

Swift checks the secret cache, connection pool, seeded generator, process cancellation, directory traversal and import credential rollback through `Synchronization.Mutex`. Prepared uploads use checked immutable references. Session teardown closes the pool before invalidating its sessions. A child task cannot reopen that pool.

Six types still declare `@unchecked Sendable`. Review these assumptions with changes to their stored properties.

| Type | Owner and synchronization |
| --- | --- |
| [HTTPResponseStream](../Sources/RillCore/HTTP/AdHocHTTPTransport.swift) | One transfer. The lock covers task, continuation and cancellation. The serial delegate queue owns writes and counters. |
| [HTTPTransportDelegate](../Sources/RillCore/HTTP/RequestEngine.swift) | One transport. Request and Security handles are immutable. Rejection and redirect state have locks. |
| [SocketDelegate](../Sources/RillCore/Protocols/Live/WebSocketClient.swift) | One socket generation. The weak owner is assigned at initialization. Callbacks go to the actor with that generation. |
| [FileTLSConfiguration](../Sources/RillCore/Security/FileTLSConfiguration.swift) | Immutable Security framework objects scoped to a process. |
| [ReviewedIdentities](../Sources/RillCore/Execution/ReviewedNativeRun.swift) | Immutable identity handles pinned for a single reviewed run. |
| [ProviderPreviewProtocol](../Sources/Rill/App/ChatProviderPreview.swift) | DEBUG-only URLProtocol subclass. A mutex guards the isolated fixture and its counters. |

### Reviewed agent runs

The [MCP guide](guide/mcp.md) covers the client side. An external MCP client starts the CLI. Ask Rill runs inside the app. Their supported operations differ, so [cross-entry tests](../Tests/RillCoreTests/Execution/ReviewedEntryPointTests.swift) compare the decisions they share. Both validate expanded headers, required request inputs and the actual GET or HEAD transport before approving an earlier write. A desktop read without a body can use URLSession. A reviewed CLI or MCP read always uses the single-write HTTP/1.1 path. Both terminal and MCP adapters use the same redacted preflight guidance from Core. MCP can also identify a repairable field without showing its value.

The [catalog](../Sources/RillCore/Support/AgentWorkflow.swift) describes operations, inputs and limits. RillCLI translates those definitions into terminal arguments and MCP schemas. Both adapters construct a [ReviewedSelection](../Sources/RillCLI/ReviewedSelection.swift) bound to the project revision and the exact proposed traffic. Each host collects consent through its own user interface. A review can be consumed once. The host checks expiry and the file again after confirmation.

For native selections, [ReviewedNativeRun](../Sources/RillCore/Execution/ReviewedNativeRun.swift) and [ReviewedSessionPlan](../Sources/RillCore/Execution/ReviewedSessionPlan.swift) check the whole selection offline, then resolve local credentials and identities only after approval. They reuse the existing collection and load runners. [ReviewedLogin](../Sources/RillCore/Execution/ReviewedLogin.swift) limits session state to a single invocation and origin. Only the declared Bearer consumers receive a captured login value. The adapters render redacted findings from typed reports. Postman selections retain the file runner and its separate restrictions.

The MCP project actor owns one file revision, pending reviews, temporary requests and a local mock service. Detecting an external edit, including during confirmation, clears all pending reviews and temporary drafts. Reconnecting starts a session on the new revision. [ReviewedWorkspaceEdit](../Sources/RillCore/Workspace/ReviewedWorkspaceEdit.swift) protects separately approved edits from stale or lossy writes. [ReviewedMocks](../Sources/RillCore/Specifications/ReviewedMocks.swift) owns loopback listeners and their lifetimes. A stopped or replaced listener invalidates its old destination. Disconnect shuts down the session’s listeners.

[MCPTransport](../Sources/RillCLI/MCPTransport.swift) admits one tool call at a time, including time spent waiting for a person to confirm. An overlapping call receives a `busy` tool result. The transport neither queues it nor consumes its review. The original confirmation, cancellation and session remain available. A protocol error here can cause clients to reconnect and lose the listener.

The operation selects a [confirmation action](../Sources/RillCLI/ConfirmationAction.swift) independently of project text. The same action supplies the form label, Mac dialog and refusal wording. Form replies require the pending question’s ID and an explicit boolean. A late, invalid or negative answer ends that decision. The optional Mac dialog is available only when the client lacks form support. The result describes what Rill received from the host. It cannot prove a person saw a particular dialog.

Core resolves all required client identities before dispatch. Failure there identifies the affected request and proves zero sends for the entire plan. After dispatch, a missing reply leaves receipt and effects unknown. [Run evidence](../Sources/RillCore/Execution/RunEvidence.swift) records failed login prerequisites separately from the saved rule, while preserving the count of failed checks in that attempt. A template input category alone cannot establish where a credential came from.

### Execution evidence

[RunEvidence](../Sources/RillCore/Execution/RunEvidence.swift) is an optional, task-local observation of an existing execution. Workbench sends use `WorkflowEngine.execute(recordEvidence: true)`. The desktop collection runner, reviewed test samples and opt-in Mac CLI runs wrap `CollectionRunner` in `RunEvidence.recording`. [AttemptTrace](../Sources/RillCore/Execution/ExecutionTrace.swift) captures preparation, actual template reads, transport handoff, reply and rule decisions, including native assertion IDs before report renumbering. It does no additional credential lookup or traffic. A transport handoff cannot establish server receipt.

`EvidenceLedger` reduces those observations at the runner's commit boundary. It tracks skipped captures and subsequent reads by run-local slots. Temporary binding keys stay out of immutable attempt records. Hooks and translated scripts can invalidate attribution, and trace limits mark records incomplete or count omitted attempts. `RunFinding` uses the executed facts and falls back to available outcome metadata when a trace is missing. Editing the current draft cannot change the finding.

The store can retain the previous collection trace after dismissal. Ordinary reports, snapshots and exchange archives omit it. The [CLI diagnostic](RUN-INVESTIGATION.md#inspect-run-evidence) has a separate versioned encoding. `AgentRun` consumes one shared permit before scheduling, counts dispatches separately from completed responses and drains started samples on cancellation. Receipt samples retain reviewed order even when replies arrive out of order.

The matrix runner indexes terminal visits by request in each environment and checks visit counts and iteration before comparing. A runner window can compare two complete load samples with a fixed destination, matching request, method, workspace generation, environment, count, concurrency, ramp and HTTP status distribution. This comparison makes no trend claim. [StreamObservation](../Sources/RillCore/Protocols/Shared/StreamObservation.swift) projects protocol-specific facts locally. A broker confirmation establishes no downstream processing guarantee.

## Persistence and credentials

Deferring recovery protects the editor checkpoint across every open window for that workspace. [WorkspaceWindows](../Sources/Rill/App/WorkspaceWindows.swift) owns the decision. Closing the primary window leaves the copy protected when another window takes over. While recovery is deferred, checkpoint updates and backup restoration cannot replace the saved drafts or remove their credentials. Close the workspace in all windows and reopen it to review the copy.

`WorkspaceSession` coordinates revision-aware metadata and Keychain operations. `WorkspaceFile` validates portable documents and uses atomic writes. Stale revisions must fail without overwriting newer data. Workbench applies each edit to the in-memory request immediately. A single writer groups edits over 150 ms, starts a flush on tab close and drains pending changes before a workspace switch or quit. A completed write acknowledges only its own revision. Failures keep edits available for recovery. Editor checkpoints stay separate from the workspace. Legacy drafts require review, and conflicting recovered changes become copies. Imports still require preview and explicit application with regenerated identities.

A workspace save verifies its revision under the file lock before staging changed request credentials. Keychain denial prevents publication of the new metadata. A failed save attempts to restore each prior credential and reports a separate error if restoration fails. Keychain and the workspace file have independent durability. A crash between writes can still require manual credential verification.

Local chat history has its own bounded, authenticated archive and Keychain service per workspace account. The history reader cannot resume an old action. Workspace transfers, exports, recovery files and sync omit that archive.

URLSession handles most of the shared HTTP workflow. [PayloadReadTransport](../Sources/RillCore/HTTP/PayloadReadTransport.swift) uses a bounded HTTP/1.1 connection through Network.framework for GET and HEAD with payloads and for all GET and HEAD requests under a CLI or MCP review. A fresh connection and a single write of the request head prevent an early disconnect from producing duplicate reads under one dispatch permit. Both paths use the same frozen request, trust profiles, cookie scope, contract checks, response limits and atomic download writer. The dedicated path requests identity response coding and rejects ambiguous framing. The [terminal sender](TERMINAL-INTEGRATION.md) remains separate.

[Account sync](ACCOUNT-SYNC.md) and manual folder exchange share a portable selection, conflict plan and revision-aware local repository. Account transfers also check strong server revisions. Network providers cannot supply a local credential destination. Automatic sync requires a reviewed first transfer and explicit opt-in. The local suggestion providers and update checks use isolated sessions and do not reuse request state.

Credentials belong in Keychain, not exported workspaces. Entered URLs, bodies, field/environment values and schema examples can still be sensitive plain text. Reporting/sharing/diagnostic models are allowlisted separately from explicit raw exports. Preserve that distinction when adding fields.

## Native UI boundaries

Shared SwiftUI styles live in Components. The request ID scopes the editor. The exchange ID scopes the response inspector inside its fixed native host. A new response resets its tab and formatting while unrelated updates preserve selection and the divider. URL tokenization paints the original UTF-16 ranges without resolving variables or preparing a request. Request and response JSON use the same token colors. The native request editor skips syntax work on unrelated store updates. Native text editing retains selection, undo, completion and accessibility behavior. Request-tab context menus are AppKit snapshots: build once when opened and defer mutations until tracking ends. Do not bind an active native menu to continuous store updates; live reconciliation previously caused severe allocation/layout churn.

Debug preview/diagnostic states use synthetic stores, temporary directories and isolated preferences. Release builds ignore their command-line flags. Never use a real user workspace for screenshot generation.

## Dependencies and change boundaries

Production dependencies are exact-pinned. The native protobuf compiler and required resources/runtimes ship in the app; generated client programs are text until a user explicitly runs them elsewhere. Test SDKs and optional Python gRPC tooling are not app runtime dependencies.

See [DEPENDENCIES.md](DEPENDENCIES.md) for review and packaging policy, [FEATURES.md](FEATURES.md) for supported subsets, and [SECURITY.md](../SECURITY.md) for trust boundaries.

## Navigation and actions

The Workbench sidebar reserves its footer for request creation and the workspace tools browser.
Add workspace-wide tools to the ordered WorkspaceTool.groups catalog, which feeds both the
browser and the macOS Workspace menu. Keep request commands with the request editor or Request
menu, file-format interchange in File, and tool-specific actions with the section or result they affect.
Keep destructive collection-wide actions in a separate footer or menu group.

### Ask Rill

The Mac app composes `RillCore`, `RillIntelligence` and `RillProviders`. The CLI depends on `RillCore` and `RillTransfer` only. Request execution, response evidence and workspace impact analysis stay in Core. Neither an SDK nor a model is needed to inspect evidence, compare response examples or prepare a local review.

| Boundary | Responsibility |
| --- | --- |
| `AgentSettings` in Rill | Own registrations, check local setup and control session activation. Revoke pending decisions in every open window when permissions change. |
| `AgentChat` in Rill | Bind the selected request, attachment, environment and review to local state. Recheck the target before acting. Local buttons specify what to do directly. |
| `WorkspaceFacts` and `TaskContext` in RillIntelligence | Isolate records by workspace, window and thread. Keep up to 32 receipt summaries per live scope, reject delayed publications for discarded scopes and regenerate short references each turn. |
| `TaskAgent` in RillIntelligence | Limit inference, enforce one-turn disclosure, validate the returned proposal and reject unsupported capabilities or stale references. |
| `TaskProvider` implementations in RillProviders | Accept a bounded `ModelInput` and return a complete candidate, refusal or incomplete output. The contract carries no workspace or execution callback. |
| `AgentRun` in RillCore | Prepare traffic independently from interpretation. Execution requires explicit approval of the reviewed plan. |

All adapters use the same [provider contract](../Sources/RillIntelligence/TaskAgent.swift). A `ModelProfile` identifies schema, locales, byte limit, processing locality, cancellation support and available features. The host checks identity and locality against its own registration. `ProviderSelection` verifies that the adapter supports the host’s requested features, locale and schema. The optional request draft generator has a separate entry point.

All default provider feature sets are empty. In 1.2.0 the [English chat preview](ASK-RILL.md#enable-the-chat-preview) requires explicit activation for each app session. [Live evaluation](QUALIFICATION-1.2.0.md) remains incomplete. Selecting a setup tab checks local configuration without an automatic test request. Enabling a provider, changing the active connection, changing the recent-turn preference or turning off the preview replaces the shared session identifier. Each window cancels pending work, discards reviews and starts a new live context, even if chat is hidden. Rill persists the selected provider, Bob executable path and team ID. Chat activation and typed provider keys expire on quit. The OpenAI and Gemini adapters each supply their own fixed model ID. Settings shows the model name without accepting an override or requesting a remote model list.

Apple Intelligence uses constrained on-device generation. IBM Bob runs a selected executable with restricted tool access. [OpenAI and Google Gemini](../Sources/RillProviders/HostedModels.swift) use separate fixed HTTPS destinations through an [ephemeral transport](../Sources/RillProviders/ProviderTransport.swift). It rejects redirects and limits responses to 64 KiB. Each adapter translates its native result into the same proposal format. All proposals cross the shared validator before presentation.

The host controls [tool calling](ROADMAP-1.2.0.md#host-tools-and-feedback). The model selects an operation and supplies arguments. Apple uses constrained generation with a dynamic selection schema. Hosted adapters and Bob use the same tool descriptions and a structured JSON reply. The contract works without a vendor-specific function API. The host filters the [manifest](../Sources/RillIntelligence/AgentCapability.swift) by features and attachments, validates the response and resolves titles and references inside the current window. A provider has no executable tool or workspace handle.

The host runs [inspections](../Sources/Rill/Tools/AgentObservations.swift) against the checked workspace. It appends a persistent live reply before asking the provider to finish or request a second read. An ambiguous subject stops for clarification. The last allowed read ends the loop. Only the tool ID, optional count, subject kind and clarification flag cross the [result boundary](../Sources/RillIntelligence/ToolObservation.swift). A later refusal leaves already displayed facts visible. Post-read calls cannot introduce a write or send. A planned read followed by a change must declare both steps up front. Local titles and object identities stay in the window. A name explicitly included in the user's own message can still reach the provider.

The [on-device adapter](../Sources/RillProviders/DeviceIntent.swift) separates selecting a permitted tool from checking the purpose of proposed traffic. It can ask the model to distinguish configuration, previous results and new execution. Its answers remain proposals. All providers must ground method edits and profile references in the current instruction. Inspection retains the collection identity and revision, deferring member snapshots until an explanation or run needs them. A lookup without an identified item clears the earlier subject. A failed continuation leaves the local answer visible and records a diagnostic.

The shared `TaskAgent` admits one active turn. It allows up to two scoped reads across actions, Help topics, receipts and local inspections, with a monotonic deadline of 30 seconds for Gemini and eight seconds for other providers. Cancellation and timeout discard late results. A worker that ignores cancellation keeps the slot until it exits. No other provider receives the failed request.

An ordered plan contains two to four ordinary step objects. The decoder validates every step, its references and its required features before returning any proposals. A nested plan, control action, model-written success claim or stale receipt handle rejects the entire proposal. The [queue](../Sources/RillIntelligence/AgentPlanQueue.swift) holds suggestions only. The host checks current state again before presenting the next step and requires a separate approval for each change or run. Cancellation, failed validation and uncertain results stop progression.

External processing requires consent for the current message or an active **Share for this chat** choice in the same scope. The host checks the message, session, scope and workbench checkpoint before issuing a one-use `DisclosureGrant` for the chosen provider and turn. **Keep local** preserves the draft without invoking the adapter. **Share once** permits one bounded turn. **Stop sharing**, a new conversation or a change to the provider, attachments or recent-turn preference ends chat consent. Current summaries can include earlier results. Prior chat text is excluded by default. An explicit preference allows up to four recent turns, trimmed to fit. The live history is independent of the read-only archive.

The host resolves file selections, private values, targets and origins locally. A candidate can lead to a read-only result, a choice or a review. The user must explicitly approve each change or run. Use recorded execution evidence to determine what actually happened.

[TurnDiagnostics](../Sources/RillIntelligence/TurnDiagnostics.swift) records the phase, validated interpretation category, elapsed time, attempted model calls, model-requested local inspection count, context bytes and outcome category. The latest snapshot is local to the chat. Byte counts exclude instructions and framing. Diagnostics omit prompts, replies, destinations and raw service errors. See [privacy and limits](ASK-RILL.md#privacy-and-limits) and the [synthetic replay baseline](BASELINE-1.2.0.md).

#### Adding an adapter

1. Implement `TaskProvider` in [RillProviders](../Sources/RillProviders). Declare a stable identifier, exact wire schema, supported languages, feature set, processing location, byte limit and cancellation support. Translate the provider’s output to the same [proposal types](../Sources/RillIntelligence/AgentConversation.swift). A refusal or partial generation cannot be treated as a complete answer.
2. Add a host-owned registration in [AgentSettings](../Sources/Rill/Workspace/AgentSettings.swift). Supply a readiness check and factory. Set the expected identity and processing location independently. Leave the enabled feature set empty during development. The Settings chooser reads the registration list. Keep authentication in the adapter setup and keep arbitrary executable or endpoint discovery out of chat.
3. Bind an external model to a single approved destination. Refuse redirects and enforce transport limits and cancellation. Accept only the projected message, never a workspace object, command callback or approval token. Validate the disclosure scope and issue a single-use grant for each authorized turn.
4. Use the [public adapter example](../Tests/RillIntelligenceTests/ProviderParityTests.swift) to compare local and external proposals. Run the [contract tests](../Tests/RillIntelligenceTests/TaskAgentTests.swift) and adapter fixtures for malformed replies, unavailable service, timeout and cancellation. Repeat the [qualification process](QUALIFICATION-1.2.0.md) for that exact configuration before enabling any task family in production.

Provider implementations are trusted compiled code. Review their dependencies and permission boundaries before registering them. Other services require a compiled adapter, host registration and independent qualification.

### Control sizing

Rill's shared SwiftUI controls use points. Choose a size by where the control appears.

| Placement | Size rule |
| --- | --- |
| Forms, sheet actions, sidebar actions and request controls | Standard, 34 pt minimum height |
| Dense editor toolbars and tabs | Compact, 28 pt minimum height |
| Standalone icon actions | 34 × 34 pt, or 28 × 28 pt in compact toolbars, with help and accessibility labels |
| Selectable rows with a title and optional description | 48 pt minimum height, with room to wrap |

Use RillButtonStyle, RillTextFieldStyle, RillSelect and RillTabs for these roles. Button emphasis
sets color and surface independently of size. Let text controls size to their content or fill their
column. Use RillControlWidth for repeated numeric, method, selector and search widths.
Use an 8 pt gap in control rows, 16 pt section padding and 24 pt sheet padding through
RillSpacing. Native controls such as toggles, steppers and menus use the system regular size
in forms, and the system small size when embedded in a compact toolbar.

## Architecture decisions

- [ADR 0001: collection-script compatibility](adr/0001-collection-script-compatibility.md) selects bounded translation for the first future opt-in subset. Foreign JavaScript remains blocked; the ADR is not shipped syntax support.

## Portable project tooling

The package manifest selects a small Foundation-only graph on non-macOS hosts. It shares the bounded JSON parser, project audit and CLI presentation under `RillCore/Project` and `RillCLI/Project`. Only `project-inspect` and `project-diff` are exposed there. This path never reads credentials or starts network services. On a host with Swift 6.2.3 or later, build the RillCLI product and run `scripts/verify-project-tools.py --cli PATH_TO_BINARY` with Python 3. Use the executable with the platform's normal extension.

The full app still uses AppKit, SwiftUI, Security, Keychain, Network and Darwin. The HTTP engine, TLS identities and trust evaluation, local listeners, credential resolution, file locking, cancellation and optional protocol clients need separate platform adapters and behavior checks before the full runner can be offered elsewhere. Keep file discovery independent of those dependencies. Initial external test targets are Ubuntu and Windows. Native builds, path and signal behavior and binary distribution on those hosts require their own evidence.
