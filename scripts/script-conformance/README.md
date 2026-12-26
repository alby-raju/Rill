# Recorded Newman reference corpus

The runner compares Rill with recorded results from stock Newman 6.2.3 on Node v26.12.1.
It runs only Python and the Rill CLI against a disposable loopback fixture.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build --product RillCLI
python3 scripts/script-conformance/run.py --cli "$(swift build --show-bin-path)/RillCLI"
```

Sixteen cases compare request order, selected headers, assertion and failure counts,
exported environment variables and exit status. The cases cover nested phase inheritance,
response extraction, scope reads and writes, unset, empty values, header edits, failed
callbacks and continuation, conditional skip, branches and stop. Rill uses exit 4 for
assertion failures where Newman uses exit 1. Two negative runs verify that unknown and
remote source block traffic. Eleven additional negative preflights verify exact CRLF and
UTF-8 byte coordinates and ensure a rejected plan cannot mark an earlier call translated.

On 26 December 2026, stock Newman 6.2.3 on Node 26.12.1 replayed the ten earlier scenarios
and supplied six new captures. The earlier unset marker can be absent or null in the
reference. Neither represents an empty string. Only the original seven records use the
historical lockfile identified in `reference.json`. A separately installed Esprima 4.0.1
parser supplied statement locations and call names for the positive corpus. Each
`statements` entry records the event pointer, one-based line and UTF-8 byte column and
kind. Block-level calls, branches and JSON declarations count once each. Assertions inside
a test callback belong to the grouped test. The harness checks 74 positions in default
recognition and explicit translation modes without sending any preflight traffic.

Input hashes bind each record to its case with the ephemeral port normalized. To refresh
an intentional change, run only the reviewed synthetic cases against the standalone oracle
and capture its JSON reporter, environment export and the loopback observer's requests.
Calculate positions from the separate syntax tree, using UTF-8 length for the column prefix.
Never derive expected traffic or positions from Rill. No external parser or JavaScript
runtime runs in CI. Coverage outside the recorded examples needs separate verification.

## Dependency remediation

The retired npm graph accounted for all 33 open repository advisories at review.
Candidate upgrades addressed 32 of those advisory ranges, but the current Postman SDK
still depends on a Faker API removed in the patched releases. The harness now reads
the independently captured results as data. It has no npm manifest, lockfile, install
step, or JavaScript reference process. Historical advisories and captures remain part of
the project record.
