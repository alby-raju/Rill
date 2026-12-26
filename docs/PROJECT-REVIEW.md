# Review and verify an API project migration

Use structural inspection to locate a request or variable in a local export before conversion. Compare two revisions of the same format to see which fields changed. After conversion, inspect the native file and verify its behavior against an authorized test service.

```sh
rill project-inspect './Shared examples.json' --json
rill project-diff ./before.har ./after.har --json
rill init --workspace ./review.json
rill collection-import './Shared examples.json' --format httpie --workspace ./review.json
# Review the source and preview before applying.
rill collection-import './Shared examples.json' --format httpie --workspace ./review.json --apply
rill project-inspect ./review.json
rill run ./review.json --format native --dry-run --json
```

Inspection and comparison read only the named files. They open no workspace session, evaluate no templates, access no Keychain items and send no requests. A structural match cannot establish executable compatibility. The import preview and offline plan perform additional checks. Applying a credential-bearing import can write credentials to Keychain. Review URLs, variables, bodies and ordinary headers for sensitive plaintext before sharing a file.

## Matching and locations

| JSON input | Report format | How entries match |
| --- | --- | --- |
| Rill v1 | `native` | Saved request UUID, including moves |
| Postman v2.0.0 or v2.1.0 collection | `postman` | Nested folder and item positions |
| Postman environment or globals | `postman.environment`, `postman.globals` | Variable positions in `values` |
| HTTPie Desktop 1.0.0 | `httpie.workspace`, `httpie.collection`, `httpie.request`, `httpie.environment` | Collections, requests, drafts, environments and variables by position |
| Insomnia v4 | `insomnia` | Resource ID, including moves and parent changes |
| HAR 1.2 | `har` | Capture order in `log.entries`, including response and timing changes |

A positional insertion can affect multiple records. For example, `/entry/collections/0/requests/1` locates the second request in the first HTTPie collection. Each location uses a one-based line and UTF-8 byte column at the start of the object. A UTF-8 BOM counts toward the first column offset. The JSON result includes both locations when a matched entry changes. Reports omit input values, IDs, custom keys and file paths. Unknown field names collapse to `other`. Object order, formatting and equivalent decimal spellings are ignored. Arrays retain order.

Exit 0 means inspection succeeded or comparison found no changes. Exit 4 signals changes. Invalid, oversized and mixed-format comparisons exit 2. Each input is limited to 8 MiB, 128 levels, 100,000 JSON values, one million lines and 12,002 indexed entries. Duplicate keys and ambiguous format markers reject. HAR requires 1–1,000 entries. The structural commands accept JSON only. YAML, Bruno files and archives still use their respective import previews. Postman globals are an input to file runs through `--globals`.

## Conversion boundaries

The Postman importer accepts literal HTTP(S) URL objects without a `raw` string from the collection SDK. These use a host-label array, optional decimal port, path segments and ordered query rows. Percent escapes, repeated keys and valueless flags survive when all query rows are active. Disabled rows require key/value pairs that round-trip through Rill's component encoding. Ambiguous delimiters, user info, dot segments, unsupported components and malformed ports reject. An existing raw URL remains authoritative except for the documented disabled-query reconstruction. Both forms support `url.variable` entries for whole `:name` path segments. Insomnia `pathParameters` also support `{name}` segments. Repeated segments reuse a single editable row. Duplicate definitions and mismatches on enabled rows block conversion. File and ZIP imports use the same conversion.

HTTPie Desktop exchange supports text, JSON, XML, YAML, URL-encoded forms, multipart, binary filenames, alternate bodies and GraphQL POST with variables. Whole-segment path parameters, workspace and collection icons, environment colors and inheritance, and collection auth survive supported transfers. Standalone requests carry no collection association. Workspace drafts stay unsaved in a separate checkpoint unless you explicitly select `--save-drafts` on CLI import. Use `--space-metadata name,icon,color` to choose which properties to merge into an existing space. Rill omits auth passwords and blanks recognized sensitive fields and fields matching a configured API-key name. Export rejects URLs containing user information or the configured API-key parameter. Other URLs and raw bodies can still contain confidential data.

Rill can project basic, bearer and API-key profiles, system TLS without custom trust and selected GraphQL operations. OAuth, custom TLS, unsupported part types, disabled environment variables, missing parent selections and mismatched active path parameters can block conversion. Deselect unsupported items to continue. File references require local reselection. The native file runner rejects multipart and binary modes. The ad-hoc CLI accepts explicit file and multipart arguments. See [desktop exchange](DESKTOP-EXCHANGE.md) for clipboard, ZIP selection, credential handling and conversion limits.

## Reproduce the checks

```sh
swift build --product RillCLI
python3 scripts/verify-migrations.py --cli "$(swift build --show-bin-path)/RillCLI"
# Optional live comparison with a separate HTTPie Terminal 3.2.4 installation.
python3 scripts/verify-migrations.py --cli "$(swift build --show-bin-path)/RillCLI" --httpie "$(command -v http)"
```

The [migration verifier](../scripts/verify-migrations.py) creates disposable workspaces under a path with spaces and Unicode. It checks seven input shapes, field-level drift, redaction, preview immutability, explicit Apply and read-only native runs. Nine loopback captures compare the migration examples, including an HTTPie `/catalog/:item` path with a space in the value. Four more compare Postman and Insomnia path values from JSON and selected ZIP members, including encoded slashes, spaces and reserved characters. Six additional captures verify omitted, explicitly empty and nonempty bodies on saved GET and HEAD requests. Five unsupported HTTPie imports, including an enabled path row without a matching segment, must fail before mutation or traffic. A 40-entry HAR preview checks that repeated identical warnings do not exhaust the preview budget. A separate browser conversion check runs `RillCLI web-tools` with these files and ZIP members. It checks selected items, credential redaction, collection authentication, draft round trips, upload placeholders and the absence of HTTP traffic. The [import regression tests](../Tests/RillCoreTests/Interchange/ForeignImportParityTests.swift) cover metadata combinations, tab limits, stale checkpoints and rollback after credential or workspace write failures.

The [synthetic collection](../scripts/migration/sdk-collection.json) was serialized by Postman Collection SDK 5.3.1. Stock Newman 6.2.3 on Node 26.12.1 sent the three reference requests to a loopback observer after substituting only the ephemeral port. The verifier binds the file by SHA-256 and compares method, target, one custom header, content type and body to the recorded observations. The HTTPie, Insomnia and HAR fixtures encode corresponding examples independently. No npm installation or external service is required to replay the observations.

The optional live check compares XML, YAML, nested JSON, repeated form fields, text multipart, a multipart file and a binary upload. JSON compares decoded values. Multipart compares ordered names, filenames and bytes across different boundaries. HTTPie includes a UTF-8 charset on URL-encoded forms and Rill sends the bare media type. The check verifies this distinction and the exact form bytes. Four conflicting or unsupported option sets must produce no traffic.

On 26 December 2026, four synthetic Rill exports and the four verifier inputs passed Draft 7 validation with `jsonschema` 4.25.1 against the [HTTPie 1.0.0 schema](https://github.com/httpie/schema/blob/main/versions/1.0.0/schema.json) at Git blob `86e8d3a635d42c08e0446de221f833445204eef4`. The exported examples included a text multipart body, GraphQL variables and API-key settings. Installed Desktop import, editing and re-export remain separate manual checks. These fixtures establish behavior only for the documented examples.
