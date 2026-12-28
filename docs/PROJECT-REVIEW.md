# Check an API project before importing

[← Handbook](README.md) · [Mac import guide](DESKTOP-EXCHANGE.md#commands-and-archive-imports) · [Practice migration](#try-a-migration-in-terminal) · [Compare versions](#compare-two-versions) · [Limits](#conversion-boundaries)

Use this guide to move an export into Rill without sending a request. Keep the original file private. It can contain plain-text URLs, headers, bodies and credentials.

**Using the Mac app?** Create a separate workspace, choose **File → Import Requests and Collections**, select your format and preview the result. Check the destination, saved requests, drafts, warnings and missing attachments before applying. See [desktop import steps](DESKTOP-EXCHANGE.md).

## Try a migration in Terminal

[Install the CLI](CLI.md). Download the [sample Postman collection](../scripts/migration/sdk-collection.json) as raw JSON and open Terminal in its folder. Run the commands in the same Terminal window so the temporary directory remains available.

### 1. Inspect and preview

```sh
review="$(mktemp -d)"
rill project-inspect ./sdk-collection.json --json
rill init --workspace "$review/workspace.json"
rill collection-import ./sdk-collection.json --format postman --workspace "$review/workspace.json"
```

Look for the Postman format and three requests. The last command previews changes without applying them. Stop here if you see unexpected items.

### 2. Apply to the temporary workspace

```sh
rill collection-import ./sdk-collection.json --format postman --workspace "$review/workspace.json" --apply
rill project-inspect "$review/workspace.json"
rill run "$review/workspace.json" --format native --dry-run --json
```

The workspace should now contain three saved requests. The dry run checks the plan without contacting the placeholder server. Keep `--dry-run` for this sample. For your own project, select an authorized test server before a [live run](CLI-COLLECTIONS.md).

`--apply` writes to the named workspace and can store imported credentials in Keychain. For HTTPie Desktop, use `--format httpie`. Drafts remain in a separate checkpoint unless you choose `--save-drafts` for both preview and Apply. Use `--space-metadata name,icon,color` to choose metadata to merge.

## Compare two versions

With two exports in the same format, run `rill project-diff ./before.har ./after.har --json`. Substitute your filenames.

| Exit code | Meaning |
| --- | --- |
| `0` | Inspection succeeded or the comparison found no changes. |
| `4` | The comparison found differences. Read the reported locations. |
| `2` | Check file type, size and validity. Both files must use the same format. |

`project-inspect` and `project-diff` read only the named files. They skip template expansion, workspace sessions, Keychain access and network traffic. Structural agreement alone cannot verify execution. Use import preview, dry run and a controlled live test for that.

## Matching and locations

| JSON input | Report format | How entries match |
| --- | --- | --- |
| Rill v1 | `native` | Saved request UUID, including moves |
| Postman v2.0.0 or v2.1.0 collection | `postman` | Nested folder and item positions |
| Postman environment or globals | `postman.environment`, `postman.globals` | Variable positions in `values` |
| HTTPie Desktop 1.0.0 | `httpie.workspace`, `httpie.collection`, `httpie.request`, `httpie.environment` | Collections, requests, drafts, environments and variables by position |
| Insomnia v4 | `insomnia` | Resource ID, including moves and parent changes |
| HAR 1.2 | `har` | Capture order in `log.entries`, including response and timing changes |

In formats matched by position, inserting one item can change later rows. For example, `/entry/collections/0/requests/1` points to request two in the first HTTPie collection. Lines and UTF-8 byte columns count from one. A leading UTF-8 byte order mark counts toward the first column offset.

Reports include both locations for changed entries. They omit input values, IDs, custom keys and file paths. Unknown fields appear as `other`. Arrays retain order. Object order, whitespace and equivalent decimal spellings are ignored.

These commands accept JSON up to 8 MiB per file, 128 levels, 100,000 values, one million lines and 12,002 indexed entries. HAR requires 1–1,000 entries. Duplicate keys and ambiguous formats are rejected. Use import preview for YAML, Bruno files and archives.

## Conversion boundaries

- **Postman.** A raw URL normally takes precedence. Literal HTTP or HTTPS URL objects can use host labels, a decimal port, path segments and ordered query rows. Repeated keys, percent escapes and valueless flags survive supported active rows. Disabled rows must round-trip through component encoding. Ambiguous delimiters, user information, dot segments and malformed ports can block conversion.
- **Path variables.** Postman accepts whole `:name` segments. Insomnia also accepts `{name}`. Repeated segments share an editable row. Duplicate definitions and unmatched enabled rows block conversion. These checks also apply inside ZIP files.
- **HTTPie Desktop.** Review grouping, environment parents, alternate bodies, GraphQL operations, authentication, uploads and drafts. Passwords are omitted and recognized sensitive fields blanked. Other fields can still contain private text. OAuth, custom TLS, unsupported parts and disabled variables may block export. See the [exchange table](DESKTOP-EXCHANGE.md#httpie-desktop-100).
- **Attachments.** Select files again after importing. A native file run rejects multipart and binary modes. Use [explicit Postman attachment bindings](CLI-COLLECTIONS.md#bind-postman-file-attachments) or a [single CLI request](CLI-REQUESTS.md) for those cases.

## Reproduce the checks

For contributors with the [build prerequisites](../CONTRIBUTING.md), run these commands from the source checkout.

```sh
swift build --product RillCLI
python3 scripts/verify-migrations.py --cli "$(swift build --show-bin-path)/RillCLI"
```

The [migration verifier](../scripts/verify-migrations.py) uses disposable workspaces and local captures. It checks field changes, redaction, preview behavior, imports, paths, request bodies and rejected inputs. The [import regression tests](../Tests/RillCoreTests/Interchange/ForeignImportParityTests.swift) cover metadata, tab limits, stale checkpoints and rollback.

The sample came from Postman Collection SDK 5.3.1. The verifier checks its digest and compares the three requests with observations recorded using Newman 6.2.3 and Node 26.12.1. This replay requires no external service or npm installation. To compare live examples with a separately installed HTTPie Terminal 3.2.4, append `--httpie "$(command -v http)"` to the Python command.

Eight sample inputs and exports passed Draft 7 validation with jsonschema 4.25.1 against the [HTTPie 1.0.0 schema](https://github.com/httpie/schema/blob/main/versions/1.0.0/schema.json) at Git blob `86e8d3a635d42c08e0446de221f833445204eef4`. Importing, editing and re-exporting in the installed Desktop app remains a separate manual check.
