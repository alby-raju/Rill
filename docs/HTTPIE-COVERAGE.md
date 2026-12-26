# HTTPie capability coverage

The [roadmap](../ROADMAP.md#httpie-capability-backlog) tracks 25 groups for the macOS development build. This inventory compares [HTTPie Terminal 3.2.4](https://httpie.io/docs/cli) and documented [Web and Desktop workflows](https://httpie.io/docs/desktop). A matching parser name alone cannot establish equivalent behavior. Checked groups have evidence for their stated scope. An unchecked group can include implemented functionality alongside a remaining difference or outstanding acceptance.

## Requests and transport

Use [`rill http` and `rill https`](CLI.md#httpie-style-terminal-commands) for terminal behavior. They use system libcurl and zlib. The desktop, saved runs and masked `rill request` workflow keep their URLSession policies. The [terminal fixture](../scripts/test-http-terminal.py) covers these options with disposable profiles and loopback servers. With the reference client installed, it also compares ten requests sent by both implementations.

| Group | Implemented behavior and evidence | Limits and follow-up |
| --- | --- | --- |
| HTTP-01 | [Custom method persistence](../Tests/RillCoreTests/HTTP/HTTPMethodAndHeaderTests.swift), method picker, command conversion, CLI and loopback PROPFIND, GET and HEAD uploads. | GET and HEAD payloads require the terminal sender. Desktop and saved runs reject them. HTTPie command export requires alphabetic verbs. |
| HTTP-02 | Distinct wire headers, [ordered desktop merging](../Tests/RillCoreTests/HTTP/HTTPMethodAndHeaderTests.swift), UTF-8 file input, empty values, removals and a configurable count limit. | Framing and duplicate credential fields are rejected. The terminal count has a separate byte ceiling. |
| HTTP-03 | Default schemes, short URLs, literal paths, repeated query items, file values and escapes. [Path tests](../Tests/RillCoreTests/Interchange/DesktopExchangeTests.swift) cover segment encoding, rename and persistence. | The command importer and the terminal parser have different accepted grammars. Unsupported shell and file operations must be reviewed before sending. |
| HTTP-04 | Array roots, sparse nested values, numeric and escaped object keys, typed fields, raw bodies, binary pipes and live chunked stdin. The terminal fixture checks input order and decoded bytes. | Conflicting assignments fail. Streaming a pipe requires `--chunked`. Compression and offline transcripts buffer input. See [input bounds](CLI.md#building-requests). |
| HTTP-05 | Form encoding, file and multipart bodies, boundary selection, MIME inference, part type and filename overrides, deflate and chunked transfer. [Migration fixtures](../scripts/verify-migrations.py) also compare body encodings. | Files must be regular files. Boundaries are validated and conflicting body sources fail. |
| HTTP-06 | Basic and Bearer headers, Digest challenge and body replay, .netrc, password prompting, [collection inheritance](DESKTOP-EXCHANGE.md#keep-projects-separate) and [external auth hooks](TERMINAL-INTEGRATION.md). | Prompt paths require a controlling terminal. Plugin auth runs only in the chosen HTTPie runtime. Automatic .netrc lookup requires verified HTTPS. |
| HTTP-07 | Local CA, protocol and cipher controls, mTLS with combined or split PEM, encrypted keys and passphrase options. Verification defaults on. | The system TLS backend determines protocol and cipher availability. Verify interactive prompts and the intended external CA and service separately. |
| HTTP-08 | Proxy selection by scheme, environment, bypass, HTTP proxy authentication, private proxy CA and SOCKS routing. | HTTPS proxy support depends on the installed backend. A system-trusted deployment proxy still needs independent verification. |
| HTTP-09 | Named, explicit and read-only encrypted sessions, scoped cookies, HTTPS headers, [native import and edits](../Tests/RillCoreTests/CLI/TerminalSessionEditorTests.swift) and [HTTPie upgrades](../scripts/verify-httpie-runtime.py). | Native import is restricted to permitted 3.2.4 records. No Digest passwords or plugin credentials are imported. Older files require the explicit runtime. |
| HTTP-10 | Desktop same-origin preference, terminal hop and time limits, redirect history, POST rewriting and fresh cross-origin reads. The two-server fixture checks the destination headers. | Sensitive state or a TLS downgrade stops forwarding. File workflows retain their own redirect policy. |

## Terminal output and tooling

| Group | Implemented behavior and evidence | Limits and follow-up |
| --- | --- | --- |
| TERM-01 | Offline request headers and bytes, section selection, history, metadata, verbosity, quiet modes and TTY or pipe defaults. | Prepared transcripts omit transport-generated fields such as negotiated auth. Live stdin is shown as a marker. Offline mode does not open sessions. |
| TERM-02 | Color and format controls, MIME and charset overrides, insertion order or sorting, indentation, binary detection, line streaming and SSE. | Rill provides its own color palettes and format options. HTTPie-specific styles and converters require the external runtime. |
| TERM-03 | [Download fixtures](../scripts/test-http-terminal.py) exercise redirected bytes, progress, collision-safe automatic names, ETag and prefix validation, atomic replacement, corrupt partials and cancellation with backpressure. | Continuation requires a regular file, a strong validator and a GET without redirects. Size limits apply. |
| TERM-04 | HTTP class exits, aliases, configuration and resets, help, manual, version, debug and stack output, parser export and [release checks](TERMINAL-INTEGRATION.md#checking-for-a-rill-release). | The parser export describes native options. General runtime errors and diagnostic output use Rill conventions. Check scripts that parse human-readable output. |
| TERM-05 | [Runtime tests](../Tests/RillCoreTests/CLI/TerminalIntegrationTests.swift) cover trust checks and process forwarding. [Isolated HTTPie tests](../scripts/verify-httpie-runtime.py) exercise install, list, upgrade, all four hook types and removal using two synthetic wheels. | The external manager needs an explicitly trusted HTTPie installation. Real third-party plugins require their own compatibility and trust review. No automatic plugin execution from imports. |

## Workbench and file exchange

| Group | Implemented behavior and evidence | Limits and follow-up |
| --- | --- | --- |
| DESK-01 | Saved body alternatives, [GraphQL formatting, type-aware suggestions and schema checks](../Tests/RillCoreTests/Protocols/GraphQLEditingTests.swift), opt-in introspection and offline loading. | [Advisory validation](WORKBENCH-TOOLS.md#graphql) leaves custom directives, scalar coercion and field merging to the server. |
| DESK-02 | [Live raw and client previews](../Tests/RillCoreTests/Interchange/LiveRequestRepresentationTests.swift), redaction, message copying, export, relative links, browser, duplication and draft actions. | Live previews never open uploads or read Keychain. File placeholders, dynamic values and transport headers can differ from a send. |
| DESK-03 | [Inspection tests](../Tests/RillCoreTests/Inspection/MessageToolsTests.swift) cover HTML and source, regex search and replacement, JSONPath, XPath, link actions and byte copying. | Offline HTML excludes active content, styling and remote resources. Search and query languages are bounded. Replacements never rewrite received bytes. |
| DESK-04 | Shared table, inheritance, local-only flags, masking, recursive references, [rename, inline and escaping](../Tests/RillCoreTests/Workspace/VariableRefactoringTests.swift) and navigation. | Masking protects display and selected exports. Local storage may contain plaintext. Foreign scripts and history stay unchanged. |
| DESK-05 | [Local spaces](DESKTOP-EXCHANGE.md#keep-projects-separate), saved drafts, independent tabs, duplication and collection authentication with override or opt-out. | Verify switching, focus, recovery and accessibility on an installed app with the intended operator. Application preferences are shared. |
| DESK-06 | [File and clipboard exchange](DESKTOP-EXCHANGE.md#httpie-desktop-100) with selection, metadata, environments, drafts, alternate bodies, paths, profile references and file placeholders. | One portable form slot, selected GraphQL operations, unsupported native profiles, credential omission and local file reselection limit round trips. Repeat in installed HTTPie Desktop. |
| DESK-07 | URL-bar cURL paste and import review, ANSI-C escapes, selected Postman and Insomnia dump archives. [Conversion tests](../Tests/RillCoreTests/Interchange/DesktopExchangeTests.swift) include traversal rejection. | No shell execution. Supported command flags, export versions and ZIP limits are listed in the [exchange guide](DESKTOP-EXCHANGE.md#commands-and-archive-imports). |

## Services and distribution

| Group | Implemented behavior and evidence | Limits and follow-up |
| --- | --- | --- |
| SERVICE-01 | Offline workspaces and [manual folder sync](../Tests/RillCoreTests/Integrations/FolderSyncTests.swift) with selection, revision checks, status, exclusion and recovery. | Hosted account onboarding, real-time replication, web and mobile clients remain open. An external storage provider controls any transfer between Macs. |
| SERVICE-02 | [Prompt-only loopback integration](../Tests/RillCoreTests/Support/OptionalServiceTests.swift), review, regenerate, edit and save to a separate draft. | A separately configured provider implementing the [request contract](WORKBENCH-TOOLS.md#draft-from-a-description) is required. No model is bundled. Model quality and installed editor flow need independent evaluation. |
| SERVICE-03 | Version discovery, opt-in polling, signed image validation and [staged exchange and rollback tests](../Tests/RillCoreTests/Support/SignedUpgradeTests.swift). | [Automatic installation](WORKBENCH-TOOLS.md#updates-and-recovery) requires an eligible Developer ID build and immutable notarized release. A real publisher-signed upgrade and recovery remain unverified. |

See [testing and validation](TESTING.md) for commands. The [122 original acceptance criteria](CAPABILITIES.csv) retain their separate status. Windows and Linux remain on the portability track.
