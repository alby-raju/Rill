# Recorded Newman reference corpus

[Rill handbook](../../docs/README.md) · [Supported script subset](../../docs/SCRIPT-SUBSET.md) · [Compatibility](../../docs/COMPATIBILITY.md) · [Testing](../../docs/TESTING.md)

Use this check when changing how Rill recognizes or translates Postman scripts.
The [runner](run.py) compares Rill’s output with [recorded Newman results](reference.json)
from synthetic collections. Passing establishes agreement only for the cases below.

## Run the comparison

From the repository root on a [configured Mac](../../CONTRIBUTING.md#for-invited-collaborators),
build the CLI and run the Python harness. It starts a temporary server on `127.0.0.1`,
uses disposable files and shuts down the server automatically. No Node.js or npm installation
is required.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build --product RillCLI
python3 scripts/script-conformance/run.py --cli "$(swift build --show-bin-path)/RillCLI"
```

Look for `PASS` for each recorded case and a final `PASS fail-closed source cases and recorded Newman 6.2.3 corpus`.
Some scenarios deliberately fail assertions. The harness succeeds when those failures
match the recording.

## What the runner checks

| Cases | Expected behavior |
| --- | --- |
| 16 recorded scenarios | Request order, selected headers, assertion and failure counts, exported environment values and exit status agree. An assertion failure exits 4 in Rill and 1 in Newman. |
| 74 statement positions | Both recognition and explicit translation preserve the source locations. Preflight sends no traffic. |
| 11 unsupported constructs | Diagnostics locate the construct across CRLF line endings and UTF-8 byte offsets. A rejected plan leaves earlier calls untranslated. |
| 2 blocked runs | Unknown calls and remote script sources prevent even the first request. Diagnostics omit the private source text. |

The scenarios cover nested phase inheritance, response extraction, scope reads and writes,
unset and empty values, header edits, failed callbacks and continuation, conditional skips,
branches and stopping a run.

## How the reference was recorded

On 26 December 2026, stock Newman 6.2.3 on Node 26.12.1 replayed the ten earlier scenarios
and supplied six new captures. The earlier unset marker can be absent or null in the
reference. Neither represents an empty string. Only the original seven records use the
historical lockfile identified in `reference.json`. A separately installed Esprima 4.0.1
parser supplied statement locations and call names for the positive corpus. Each
`statements` entry records the event pointer, one-based line and UTF-8 byte column and
kind. Block-level calls, branches and JSON declarations count once each. Assertions inside
a test callback belong to the grouped test.

Input hashes bind each record to its case with the temporary port normalized. If a hash
changes, check whether the scenario changed intentionally before refreshing the recording.

1. Run only the reviewed synthetic cases with a separate stock Newman installation.
2. Capture its JSON report, exported environment and the requests observed by the local server.
3. Calculate positions from the independent syntax tree. Use the UTF-8 byte length of
   the text preceding each statement to determine the column.

Never derive expected traffic or positions from Rill. The CI comparison reads the recorded
data directly.

## Dependency remediation

At the time of review, the retired npm dependency tree accounted for all 33 open repository
advisories. Candidate upgrades addressed 32 of those advisory ranges, but the Postman SDK
version under review depended on a Faker API removed in the patched releases. The harness
has no npm manifest, lockfile, install step or JavaScript reference process. Historical
advisories and captures remain part of the project record.
