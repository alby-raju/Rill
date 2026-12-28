# Dependencies and licensing

Check the license included with your copy. Development builds can have the same app version and different terms.

| Material | Terms |
| --- | --- |
| Rill material released through [cc7d536](https://github.com/alby-raju/Rill/blob/cc7d536003906d3d6f2791dbcd1215cdb3e8413f/LICENSE), including [Rill 1.0.0](https://github.com/alby-raju/Rill/releases/tag/v1.0.0) | The original MIT permissions and notice still apply. |
| Additions distributed under [Rill Source-Available License 1.0](https://github.com/alby-raju/Rill/blob/915db74f5b8ffdb54354b832eb99fbf3c70b7860/LICENSE) starting at [47c8847](https://github.com/alby-raju/Rill/commit/47c884779fa7908a2e5cbdcc674151b835067378) | Rights already granted under that version remain in place. |
| Covered material in the Rill 1.1.0 release | [Rill Source-Available License 1.1](../LICENSE) applies beginning with the first revision containing it after `915db74`. |

You can use Rill commercially and make private changes. You may mirror unchanged source or official packages with the Rill name, branding, license and notices. Mark your own builds from unchanged source as unofficial and include the revision.

A mirror may identify its operator. Offering the same download as your own product requires prior written permission, even if the binary is unchanged. [Request permission](https://github.com/alby-raju/Rill/discussions) before redistributing modified or rebranded covered material. Public forks retain the rights granted by [GitHub's terms](https://docs.github.com/en/site-policy/github-terms/github-terms-of-service#5-license-grant-to-other-users). See [contribution terms](../CONTRIBUTING.md#contribution-terms) for invited changes.

Third-party libraries, vendored components, compiler resources and runtime compatibility libraries retain their own terms. The authoritative collected texts are [THIRD_PARTY_NOTICES.txt](../THIRD_PARTY_NOTICES.txt), generated from clean checkouts at the exact revisions in [Package.resolved](../Package.resolved). The app bundles both its own LICENSE and third-party notices.

## System libraries

On macOS 15 and newer the terminal sender links the system libcurl and zlib through [RillTransfer](../Sources/RillTransfer/include/RillTransfer.h). The SDK supplies the headers and macOS supplies both libraries on Apple silicon. No new SwiftPM dependency or redistributed third-party binary is added. macOS updates determine supported TLS versions, cipher configuration, CA handling and network library fixes. The sender restricts protocols to HTTP(S) and handles redirects itself. See [limits and verification](CLI.md#httpie-style-terminal-commands). The optional [external HTTPie runtime](TERMINAL-INTEGRATION.md) remains outside Rill's process and package dependency graph.

## Production selections

| Dependency | Exact selection | Purpose / license |
|---|---|---|
| [Yams](https://github.com/jpsim/Yams) | 6.3.0 | YAML plus bundled libyaml; MIT |
| [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) | 0.9.21 | Bounded archive adapter; MIT, privacy manifest retained |
| [gRPC Swift](https://github.com/grpc/grpc-swift-2) | 2.4.4 | Native gRPC; Apache-2.0 |
| [gRPC NIO transport](https://github.com/grpc/grpc-swift-nio-transport) | 2.13.3 | Native transport; Apache-2.0 and transitive notices |
| [SwiftProtobuf](https://github.com/apple/swift-protobuf) | 1.43.0 | Models/compiler; Apache-2.0 with runtime exception |
| [Swift Kafka client](https://github.com/swift-server/swift-kafka-client) | 1.0.0 | Native librdkafka wrapper; retain its graph's native/TLS/compression notices |
| [Swift Log](https://github.com/apple/swift-log) | 1.18.0 | Logging interface; Apache-2.0 |

SwiftPM resolves 26 pinned packages. Not every transitive source component is linked into every artifact. Kafka uses the stable 1.0 API and is isolated behind an adapter. No office/reference runtime or Java bundle is shipped. MQTT/AMQP use first-party bounded codecs and Apple's Network framework; HTTP and native UI use Apple platform APIs.

## Security tools

The [security checks](TESTING.md#security-scans) run separately from Rill. None of these tools, their runtimes or the test cases for security rules ship with the app or CLI.

| Tool | Use and license |
| --- | --- |
| [Opengrep 2.2.0](https://github.com/opengrep/opengrep/releases/tag/v2.2.0) | [LGPL 2.1](https://github.com/opengrep/opengrep/blob/v2.2.0/LICENSE). The [runner](../scripts/security-scan.py) pins the SHA-256 digest for each supported release binary. It uses [Rill’s own rules](../scripts/security-rules) and local files. It never requests an external rule registry. |
| [SwiftSyntax](https://github.com/swiftlang/swift-syntax) | [Apache 2.0 with Swift runtime library exception](https://github.com/swiftlang/swift-syntax/blob/main/LICENSE.txt). The active Swift toolchain supplies SwiftParser, SwiftParserDiagnostics and SwiftSyntax. Missing modules, parser errors and incomplete source round trips fail the check. |
| [Ruff](https://github.com/astral-sh/ruff) | [MIT](https://github.com/astral-sh/ruff/blob/main/LICENSE). The Python job uses the existing [development pin](../requirements-dev.txt) for its security rules. The OSV audit covers that pin. |

Before changing the Opengrep version, review upstream security advisories, the binary license and release digests for each supported platform. Test the local controls and the full inventory on macOS and Linux. The OSV package audit does not cover standalone scanner binaries or the compiler toolchain. Keep each check required when replacing a scanner. Verify the replacement on the proposed revision before switching the branch rule and keep both language checks in the release validator.

## Parser and transport review boundaries

- YAML uses a bounded event preflight before constructing a tree: duplicate/tag/multi-document/recursive/oversized inputs reject. Workspace imports disallow aliases; API definitions allow bounded prior anchors/aliases but not merge keys. Upgrades must preserve that separation and the CYaml module integration.
- ZIP metadata is checked before decompression: safe normalized paths, no symlinks/special files, collision/CRC/overlap validation, size/count/depth bounds and cancellation. No archive is extracted to disk by import. ZIP64/encrypted/nested/unsupported representations reject.
- JSON preserves exact decimal and UTF-8-key semantics through bounded parsing. Schema support is explicit; external reference loading is not automatic.
- The official protobuf compiler is built/bundled for the target CPU, invoked without a shell and bounded by time/output/import rules. Never run a user-specified plugin implicitly.
- Native protocol adapters preserve TLS/hostname checks, deadlines, ownership and no hidden credential-bearing diagnostics. Kafka library allocation/decompression precedes Swift inspection in some paths; independently test real compressed batches and services.
- Generated client programs are text templates, not app dependencies. CI installs pinned SDKs in isolated test environments. Review generated source before execution, especially URLs/bodies/uncommon headers.

## Dependency review on 24 December 2026

The five Swift upgrades below keep the existing licenses and add no packages to the resolved graph. The manifests support Rill's Swift 6.2.3 and macOS 15 baseline. The app and compiler built from source for arm64. The combined arm64 run passed all 440 fixture-backed tests.

[SwiftProtobuf 1.43.0](https://github.com/apple/swift-protobuf/releases/tag/1.43.0) uses revision `0c8bd809d31c7322762454fbc2395ce25d1e661f`. Since 1.41, the decoder rejects duplicate JSON fields and the runtime reduces work on deeply nested FieldMask and Any values. The Swift 6.2 package still builds the bundled compiler for the target CPU. Rill retains its import, time and output limits.

[gRPC NIO transport 2.13.3](https://github.com/grpc/grpc-swift-nio-transport/releases/tag/2.13.3) uses revision `0895a88fdaaa549548ebab9c6a0571d5d499df5d`. The 2.13 patch series fails calls on already-cancelled tasks, clears inactive connection timers and retries resolution when all addresses fail. The Swift 6.1 manifest supports macOS 15. Rill keeps its TLS, hostname and deadline checks.

[ZIPFoundation 0.9.21](https://github.com/weichsel/ZIPFoundation/releases/tag/0.9.21) uses revision `e7048f0569f0ba37df26f8357f560b9d25e9a284`. This patch fixes malformed-archive loops and crashes, symlink containment and buffer lifetimes. Rill still rejects symlinks and ZIP64 before import. The Swift 5.9 and 6.4 manifests support macOS 15 and retain the privacy resource. The MIT notice now carries the 2026 copyright.

[Yams 6.3.0](https://github.com/jpsim/Yams/releases/tag/6.3.0) uses revision `a2bfbce1e81b25c497111762e8082d1062c9cee0`. The encoder avoids anchor collisions and clears alias state after errors. The Swift 6 manifest retains the bundled CYaml target. Rill keeps separate alias policies for workspaces and API definitions.

[Swift Log 1.18.0](https://github.com/apple/swift-log/releases/tag/1.18.0) uses revision `a8e21d20ba39cdcbd148faf0ea78c7c28206449c`. StreamLogHandler escapes control characters and uses thread-safe timestamps. Its Swift 6.2.3 minimum matches Rill. Application redaction still happens before logging.

These upgrades require no workspace migration. To revert one, restore its matching manifest and lockfile entries, regenerate the notices and rerun the adapter tests. Rebuild the bundled compiler and includes together with the SwiftProtobuf runtime.

The [dated dependency audit](dependency-audit.json) found no OSV matches for the 26 exact Swift revisions. It is not a continuing monitoring service or proof of vulnerability absence; vendored components need separate review.

## Previous reviews

[SwiftProtobuf 1.41.0](https://github.com/apple/swift-protobuf/releases/tag/1.41.0) was reviewed on 23 November 2026 at revision `fed2f76413026cb0ae90999a8c9116949dfe6aa6`. The release rejects duplicate singular TextFormat fields, fixes `Any` depth budgeting, and expands accepted JSON Timestamp offsets. Regenerated notices accompany the exact pin.

[gRPC NIO transport 2.13.0](https://github.com/grpc/grpc-swift-nio-transport/releases/tag/2.13.0) was reviewed on 23 November 2026 at revision `ab9fd93b1352f0cb720573ac03acf3ba997df017`. The release adds listener address reporting and POSIX peer credentials for Unix-domain and virtual sockets. Regenerated notices accompany the exact pin.

[Swift Log 1.17.2](https://github.com/apple/swift-log/releases/tag/1.17.2) was reviewed on 23 November 2026 at revision `c7413d967b97aae67c46452bf7645bdb7b200e8e`. The patch fixes replacement of an initializer metadata provider through the multiplex handler setter. Regenerated notices accompany the exact pin.

## Upgrade process

1. Inspect official upstream release/support/security information and record the date, version and revision.
2. Review license changes, transitive/vendored notices, privacy resources and runtime packaging.
3. Keep production pins exact and update Package.resolved deliberately.
4. Preserve parser/transport bounds, TLS/redaction and explicit unsupported cases. Re-run success/failure/cancellation/adversarial tests and both supported Xcode versions on Apple silicon.
5. Regenerate and verify notices; validate the packaged app/CLI/compiler offline. Document migration/removal implications before changing stored representations.

```sh
python3 scripts/collect-dependency-notices.py
python3 scripts/collect-dependency-notices.py --check
```

## Developer-only tools

Swift formatting and C formatting use the selected Xcode toolchain. Python formatting uses the Ruff version pinned in `requirements-dev.txt`; Bash formatting uses [shfmt 3.14.1](https://github.com/mvdan/sh/releases/tag/v3.14.1). These are not bundled runtime dependencies. The optional verification gRPC server uses the separately installed [grpcio pin](../verification/grpc-requirements.txt). Client-validation SDK versions are pinned in CI and the validation harness; their libraries are not copied into the app.

Kafka 1.0.0 reviewed 1 November 2026 at revision `f457437e3c5ba4bb0bd501201e7dac2278a6c4d2`. Upstream changes include producer byte APIs and consumer shutdown/metrics fixes. Rill release compilation passed in PR CI; regenerated exact-source notices accompany this update. Runtime, packaging and architecture acceptance remain subject to the updated-head checks.

## Optional synthetic script reference

`scripts/script-conformance` replays captured synthetic Newman 6.2.3 results using Python and the Rill CLI. The [corpus documentation](../scripts/script-conformance/README.md) records capture provenance and why the npm dependency graph was retired.
