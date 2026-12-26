# Performance baselines

The macOS harness measures native workbench interactions, file discovery, script translation
and execution. It uses temporary workspaces and ephemeral loopback endpoints. Run the two
commands separately on each architecture with no other builds or benchmarks active.

## Run the harness

Build with full Xcode, then choose new output filenames. The desktop check needs a logged-in
WindowServer session. Keep its windows unobstructed until the automatic menu check finishes.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
zsh scripts/package.sh
python3 scripts/benchmark-cli.py --cli dist/Rill.app/Contents/Helpers/rill \
  --include-runs --include-allure --include-isolation --repetitions 5 \
  --output /tmp/rill-cli-baseline.json
python3 scripts/benchmark-desktop.py --app dist/Rill.app --repetitions 5 \
  --output /tmp/rill-desktop-baseline.json
```

For metadata alone, omit the three `--include-*` options. To investigate a noisy result,
use `--requests 600`, `--requests 5000` or `--requests 10000` on both binaries. The isolation
experiment always uses 600 requests. All CLI measurements include process
startup. The first invocation is recorded separately. Repeated processes benefit from OS
caches. No cache flush or thermal control is attempted. macOS `/usr/bin/time -l` supplies
peak resident bytes for each client, excluding the Python fixture. Each JSON record includes
the checkout revision and dirty state, binary digest, version, hardware, OS, samples, median,
nearest-rank p95, throughput and maximum peak RSS. A binary supplied from a separate checkout
can differ from the recorded source. Keep its provenance with the result.

### File and transport workloads

- Native lists, searches and Postman preflight use 600, 5,000 and 10,000 requests. A separate
  600-script input exercises inventory and translation.
- `--include-runs` compares no report, JSON and NDJSON. A pre-request script sets a required
  header. A post-response script checks the JSON body. The server checks order and counts TCP
  connections. Responses are 64 KiB at 600 requests and 1 KiB at 5,000 and 10,000.
- `--include-allure` compares no report with one result file per request on the same workload.
  Outside the timed interval the harness verifies file counts, UUIDs, unique request identities
  and passing status. The CLI encodes and publishes one allowlisted result at a time. Each
  write is atomic. An I/O failure can leave earlier results in place. The desktop in-memory
  exporter collects the same results. The 20,000-file and 32 MiB budgets still apply.
- `--include-isolation` runs four independent files of 150 ordered GETs, each with its own
  loopback origin and 1 KiB responses. Compare four serial processes with four simultaneous
  processes. System curl makes the same requests with its config disabled and proxies bypassed.
  Curl omits collection parsing, Rill checks and summaries. The fixture verifies every path,
  header and per-origin order. Serial memory is the largest child peak. Parallel memory is
  the sum of child peaks, an upper bound that can double-count shared pages. This experiment
  assumes independent inputs. Production execution remains serial within each collection,
  preserving script, variable and cookie dependencies.

Eligible plain HTTP GET/HEAD sessions are reused across up to four origins per file run.
The task delegate enforces same-origin redirects. HTTPS, proxy and streaming requests,
cookie jars, URL credentials and explicit authorization or cookie headers stay isolated.

### Installed workbench

The benchmark relocates and verifies the packaged app, then launches an unmodified copy via
Launch Services for each repetition. The existing installation check verifies resources and
mock replay before loading 600 synthetic POST requests with 1 KiB payloads and disabled script
sources. Its final phase runs in memory, with save and draft checkpoint scheduling disabled.
The first interaction sequence in each process is cold. Three more sequences reuse the same
window. One complete warmup process is excluded from the summaries. Startup measures the
interval to observing the loaded workspace and a visible main window, including Launch Services
and up to 50 ms polling delay. Editor opening, filtering, clearing, opening the remaining
99 tabs, cycling from last to first and closing all 100 use the real store and layout.

Wall and main-thread CPU time run through the first forced layout after yielding to the UI.
A separate settling interval verifies state, including visibility of the selected edge tab.
These timings exclude final compositing and human input latency. RSS is the process high-water
mark through the interaction. Interactions/s is the inverse median before settling. A separate
DEBUG-only run exercises the native tab menu during 30 live updates after collecting all
release measurements.

### Compare runs

```sh
python3 scripts/performance.py /tmp/rill-cli-baseline.json /tmp/rill-cli-candidate.json
```

Repeat for the desktop records. The comparator rejects different hardware descriptions, OS,
viewport, curl version, conditions, operations or sample counts. Ensure power, thermal state
and background load are comparable yourself. Exit 1 flags a median increase over 20% for
elapsed time, peak memory or main-thread CPU when both series have at least five samples and
sample standard deviation at most 10% of the mean. Inspect entries marked unstable separately.
Exit 2 means the records cannot be compared. Each benchmark also reports provisional p95 targets
of 200 ms for listing 600 requests and 100 ms of main-thread CPU for search and Close All.
At five samples, nearest-rank p95 equals the maximum. Warm interactions in one window are
correlated. Use repeated runs before deciding that a change regressed performance.

## Initial local measurement: 5 November 2026

Apple M5 Pro, 24 GiB RAM, 15 logical CPUs, arm64, macOS 27.2. Optimized packaged CLI;
three repeated samples after the first invocation. Working tree based on `d9e1be2` plus
the CLI discovery/packaging increment. This is local development evidence, not an
exact-source release gate or installed Intel result. Raw JSON is generated under ignored
`dist`; the harness can regenerate it and records the binary digest.

| Requests | Operation | Median ms | Sample p95 ms | Maximum RSS MiB |
| ---: | --- | ---: | ---: | ---: |
| 600 | List native workspace | 19.5 | 19.7 | 11.3 |
| 600 | Search native workspace | 22.2 | 22.4 | 12.3 |
| 600 | Postman preflight | 24.3 | 24.7 | 11.6 |
| 5,000 | List native workspace | 62.2 | 63.4 | 27.5 |
| 5,000 | Search native workspace | 65.4 | 65.9 | 26.3 |
| 5,000 | Postman preflight | 107.5 | 107.8 | 22.2 |
| 10,000 | List native workspace | 111.8 | 111.9 | 44.0 |
| 10,000 | Search native workspace | 116.2 | 116.8 | 39.7 |
| 10,000 | Postman preflight | 198.1 | 199.2 | 34.0 |

No speed claim against Postman, Newman or HTTPie follows from these measurements. Their
equivalent workloads, setup and distributions have not been measured. CLI metadata timings
also do not measure native search interaction or frame/main-thread latency.

## Scripted loopback runs: 10 November 2026

Apple M5 Pro, 24 GiB RAM, 15 logical CPUs, arm64, macOS 27.2.1. Optimized CLI built from
`bdbf252` with the connection and reporting changes in the working tree. Three repeated
samples followed the first invocation for each row. All 36 runs passed, and 35 used one TCP
connection. The first 5,000-request NDJSON run used two. The harness includes CLI startup,
plan preparation, HTTP traffic, checks, summary and any report write in elapsed time.

| Requests | Export | Median s | Sample p95 s | Maximum RSS MiB |
| ---: | --- | ---: | ---: | ---: |
| 600 | None | 0.616 | 0.622 | 52.8 |
| 600 | JSON | 0.622 | 0.628 | 55.9 |
| 600 | NDJSON | 0.619 | 0.628 | 53.6 |
| 5,000 | None | 1.709 | 1.710 | 48.1 |
| 5,000 | JSON | 1.744 | 1.745 | 66.0 |
| 5,000 | NDJSON | 1.752 | 1.772 | 51.8 |
| 10,000 | None | 3.389 | 3.391 | 77.0 |
| 10,000 | JSON | 3.460 | 3.469 | 114.7 |
| 10,000 | NDJSON | 3.619 | 3.621 | 84.8 |

The 10,000-request reports occupied approximately 6.6 MiB in JSON and 5.6 MiB in NDJSON.
These local samples characterize one scripted workload per size. TLS, remote latency and
independent hardware results require separate measurements.

## Local arm64 measurements, 26 December 2026

Apple M5 Pro, 24 GiB RAM, 15 logical CPUs, macOS 27.3.1. Optimized development builds
from the working tree based on `4bc8d9b`. CLI SHA-256 prefix `fe3b7a74e371`,
packaged app executable prefix `74696174a8a6`. Five repetitions after warmup.
The installed workbench measurements include the compact tab height fix. Earlier CLI
samples overlapped other checks. Confirm on a clean package before using these as
release baselines.

### CLI and loopback

Each row includes startup and the complete operation. Requests/s counts entries processed
for offline operations. The four-process rows give an upper bound on resident memory.

| Requests | Operation | Median ms | p95 ms | Requests/s | Peak MiB |
| ---: | --- | ---: | ---: | ---: | ---: |
| 600 | List | 13.9 | 17.2 | 43,223 | 9.7 |
| 600 | Search | 14.7 | 15.1 | 40,905 | 10.5 |
| 600 | Preflight | 16.8 | 17.3 | 35,816 | 10.0 |
| 600 | Inventory and translate scripts | 28.8 | 28.8 | 20,818 | 12.6 |
| 600 | Scripted run | 619.0 | 636.7 | 969 | 50.6 |
| 600 | With JSON | 648.5 | 711.7 | 925 | 51.8 |
| 600 | With NDJSON | 747.1 | 912.2 | 803 | 51.6 |
| 600 | With Allure | 858.4 | 1,296.4 | 699 | 51.9 |
| 600 | curl 8.14.1, serial files | 93.8 | 94.5 | 6,394 | 3.2 |
| 600 | curl 8.14.1, four processes | 36.7 | 37.1 | 16,347 | 12.7 |
| 600 | Rill, serial files | 303.4 | 307.6 | 1,978 | 16.1 |
| 600 | Rill, four processes | 86.7 | 87.3 | 6,920 | 64.5 |
| 5,000 | List | 44.7 | 45.4 | 111,854 | 25.1 |
| 5,000 | Search | 47.2 | 48.0 | 105,891 | 24.5 |
| 5,000 | Preflight | 77.8 | 79.2 | 64,266 | 20.6 |
| 5,000 | Scripted run | 1,715.4 | 1,816.5 | 2,915 | 44.5 |
| 5,000 | With JSON | 1,728.5 | 1,737.2 | 2,893 | 45.2 |
| 5,000 | With NDJSON | 1,766.7 | 2,875.4 | 2,830 | 46.8 |
| 5,000 | With Allure | 2,413.9 | 3,029.8 | 2,071 | 47.9 |
| 10,000 | List | 77.4 | 78.4 | 129,175 | 40.5 |
| 10,000 | Search | 81.8 | 83.3 | 122,178 | 37.9 |
| 10,000 | Preflight | 145.9 | 192.4 | 68,519 | 32.5 |
| 10,000 | Scripted run | 3,544.8 | 3,911.3 | 2,821 | 76.0 |
| 10,000 | With JSON | 3,665.9 | 3,745.2 | 2,728 | 76.2 |
| 10,000 | With NDJSON | 3,596.3 | 3,854.9 | 2,781 | 75.0 |
| 10,000 | With Allure | 4,957.0 | 5,289.9 | 2,017 | 75.1 |

The four independent Rill processes completed the workload 3.5 times as fast as serial
invocations on this host, with a higher memory budget. Keep dependent requests together.
For 10,000 Allure files the previous packaged CLI (`4bc8d9b`) peaked at 132.6 MiB and
the streaming exporter at 75.1 MiB. Both runs produced and validated every result.
The 600-entry list met the 200 ms target.

Across 26 operations, 42 of the 52 elapsed-time and memory comparisons met the stability
criterion and none of those 42 increased by more than 20%. Ten timing comparisons were
noisy. The largest apparent slowdown was the 600-request Allure median, up 20.2%. Repeating
`--requests 600 --include-allure` on the previous and newly packaged CLIs gave stable
medians of 715.4 ms and 705.4 ms, respectively, with peak RSS of 54.0 and 50.3 MiB.
A preliminary pass during compilation also flagged parallel curl and Rill times, search
and preflight. Those increases did not recur in the full repeat above.

### Installed workbench

The main window opened at 1440 × 889 pt in 413.3 ms median and 431.6 ms p95. Each interaction has five cold and fifteen warm samples.
The final native menu exercise passed.

| Interaction | Cold median ms | Cold p95 CPU ms | Warm median ms | Warm p95 ms | Warm p95 CPU ms | Warm interactions/s | Peak MiB |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Open editor | 97.5 | 106.6 | 70.7 | 76.9 | 76.9 | 14.1 | 195.2 |
| Filter to one result | 27.6 | 34.0 | 28.7 | 34.3 | 34.2 | 34.8 | 195.2 |
| Clear filter | 55.4 | 59.1 | 54.8 | 62.5 | 62.1 | 18.3 | 195.2 |
| Expand to 100 tabs | 102.7 | 109.3 | 101.6 | 107.5 | 107.4 | 9.8 | 195.2 |
| Cycle last to first | 86.5 | 94.1 | 88.6 | 94.7 | 94.6 | 11.3 | 195.2 |
| Close all 100 | 61.9 | 65.6 | 63.3 | 67.4 | 67.4 | 15.8 | 195.2 |

Search and Close All met both cold and warm main-thread targets on this machine. Opening
100 tabs still exceeded 100 ms of CPU time. The tab strip builds buttons and native menu
overlays lazily while reserving one row. The installation check confirms that the selected
last tab and the first tab after wrapping are visible.

Native Intel measurements, controlled repeat runs on independent hardware and owner
workloads remain open on the [roadmap](../ROADMAP.md).
