# Architecture

On macOS, Rill is one Swift package with three production targets and a small test-only native bridge. SwiftPM discovers source files recursively; folders express ownership rather than separate frameworks.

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
  RillCLI/                 Argument parsing and headless command dispatch
Tests/
  RillCoreTests/            Tests grouped by the same behavior domains
  BrokerSupport/           Test-only mock-cluster ABI bridge; never app code
verification/              Synthetic endpoints, sample inputs and manual checklist
scripts/                   Formatting, checks, fixtures and packaging tools
```

## Execution and ownership

The app's `WorkbenchStore` owns selection, drafts, persistence coordination and task lifetimes. UI controls call explicit operations; constructing a request does not send traffic. Keep I/O and parsing off the main actor where applicable. Long operations must support cancellation, deadlines and explicit resource ownership.

HTTP, collection, matrix, load and CLI commands share RillCore preparation and workflow behavior. Changing auth, variable expansion, body semantics or checks in one UI must not create a second incompatible execution engine. Protocol sessions retain their own bounded timelines and cancellation rather than pretending every transport is HTTP.

## Persistence and credentials

`WorkspaceSession` coordinates revision-aware metadata and Keychain operations. `WorkspaceFile` validates portable documents and uses atomic writes. Stale revisions must fail without overwriting newer data. Workbench applies each edit to the in-memory request immediately. A single writer groups edits over 150 ms, starts a flush on tab close and drains pending changes before a workspace switch or quit. A completed write acknowledges only its own revision. Failures keep edits available for recovery. Editor checkpoints stay separate from the workspace. Legacy drafts require review, and conflicting recovered changes become copies. Imports still require preview and explicit application with regenerated identities.

A workspace save verifies its revision under the file lock before staging changed request credentials. Keychain denial prevents publication of the new metadata. A failed save attempts to restore each prior credential and reports a separate error if restoration fails. Keychain and the workspace file have independent durability. A crash between writes can still require manual credential verification.

Local chat history has its own bounded, authenticated archive and Keychain service per workspace account. The history reader cannot resume an old action. Workspace transfers, exports, recovery files and sync omit that archive.

URLSession handles the shared HTTP workflow except for payload-bearing GET and HEAD, which use a bounded HTTP/1.1 connection through Network.framework. Both paths use the same frozen request, trust profiles, cookie scope, contract checks, response limits and atomic download writer. The dedicated path requests identity response coding and rejects ambiguous framing. The [terminal sender](TERMINAL-INTEGRATION.md) remains separate.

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

`AgentApplication` builds the model's action catalog from the workspace tool groups, settings
sections and explicit Workbench operations. Each operation declares the arguments it needs.
`AgentConversation` supplies the selected model with a bounded workspace summary, recent
turns and the current context. The model chooses an operation and identifies its scope.
The active tab is one possible reference. Named items can be closed.

`AgentChat` resolves references on the Mac and separates files, pasted URLs, saved requests,
single collections and all saved collections. RillCore builds the run plan. Keep choices,
destination checks, local inventory results, revision checks and approval in the client.
Each application proposal either presents a local summary, previews one change or opens
a native tool. Register new actions with a typed argument shape, a local validation and
review path, and tests for stale proposals. The provider cannot apply a proposal.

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
