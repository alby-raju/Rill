# <img src="web/icon.svg" width="36" alt=""> Contributing to Rill

Everyone can report a bug, suggest an improvement or ask a question. **Only invited collaborators can open pull requests.**

| Get in touch | What to share |
| --- | --- |
| **[Report a bug](https://github.com/alby-raju/Rill/issues/new?template=bug_report.yml)** | Steps we can repeat, what you expected and what happened. |
| **[Request an enhancement](https://github.com/alby-raju/Rill/issues/new?template=feature_request.yml)** | A task you'd like to simplify or something you can't do yet. |
| [Ask a question](https://github.com/alby-raju/Rill/discussions/categories/q-a) | What you're trying to do and where you got stuck. |
| [Discuss an idea](https://github.com/alby-raju/Rill/discussions/categories/ideas) | An early proposal you'd like to explore with other users. |

[Search existing issues](https://github.com/alby-raju/Rill/issues?q=is%3Aissue) first. If someone has reported the same problem, add a new example or a missing detail to that thread.

> [!IMPORTANT]
> Issues and discussions are public. Use made-up data and remove tokens, private URLs and personal details from screenshots. [Report a vulnerability privately](https://github.com/alby-raju/Rill/security/advisories/new) or follow the [security policy](SECURITY.md).

## What makes a useful report?

**Bug example** · *The response search skips the first match*

> In the Mac app, open a response with two lines containing `apple`. Search for `apple` from the top. I expected the first match to be selected, but the second one was selected.

**Enhancement example** · *Compare the same request across two environments*

> When I test a change, I switch between two tabs to compare staging and production. I'd like to see which response fields changed without copying either response into another tool.

For a bug, choose **Rill → Copy Rill version** or run `rill --version`. Paste the version into the form. The [support guide](SUPPORT.md) explains how to share diagnostics safely.

[Community conduct](docs/CODE_OF_CONDUCT.md) · [Roadmap](ROADMAP.md) · [Features and limits](docs/FEATURES.md)

---

## For invited collaborators

Start from the latest `main` on a focused branch. Link the issue if there is one. Describe the change, its limits and how you checked it. Include a screenshot with sample data for visible changes. Follow the repository's required checks and review rules before merging.

<details>
<summary><strong>Set up your Mac</strong></summary>

Use an Apple silicon Mac with macOS 15 or later, full Xcode 26.2 or later, Swift 6.2.3 or later, Python 3, Git and OpenSSL for local TLS tests. Leave room for SwiftPM's native dependencies.

Open `Package.swift` in Xcode or run the app from the repository root.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build
swift run Rill
```

For the CLI, use the output directory reported by SwiftPM.

```sh
swift build --product RillCLI
products="$(swift build --show-bin-path)"
"$products/RillCLI" doctor --json
RILL_BIN="$products/RillCLI" bash scripts/demo-cli.sh
python3 scripts/verify-cli-team.py --cli "$products/RillCLI"
```

The [demo](scripts/demo-cli.sh) ends with a deliberate authentication failure. The [team workflow checks](scripts/verify-cli-team.py) use temporary files and a local server. Keep [CLI examples](docs/CLI.md), built-in help and option validation in sync.

</details>

<details>
<summary><strong>Code style and architecture</strong></summary>

Keep shared app and CLI behavior in RillCore. Keep SwiftUI and AppKit in the app target. Read the [architecture guide](docs/ARCHITECTURE.md) before changing a shared engine or protocol adapter.

Use four spaces and a 100-column target for Swift. Prefer descriptive names, focused types and explicit error handling. Follow `.swift-format` and `.editorconfig`.

Install shfmt 3.14.1 for Bash. The formatting script also uses Ruff for Python and clang-format for C test support. It checks the zsh packaging script separately.

```sh
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements-dev.txt
export PATH="$PWD/.venv/bin:$PATH"
bash scripts/format.sh
bash scripts/format.sh --check
```

Format only first-party code. Leave dependency checkouts and third-party license text untouched.

</details>

<details>
<summary><strong>Test and document a change</strong></summary>

| Change | Checks |
| --- | --- |
| Documentation | `python3 scripts/check-docs.py` |
| App, CLI or shared behavior | `bash scripts/test.sh` and focused regression tests |
| Dependencies | `python3 scripts/collect-dependency-notices.py --check` |
| Resources, native dependencies or packaging | `bash scripts/release-artifacts.sh` and [relocated app and CLI checks](docs/TESTING.md#verify-the-standalone-release) |

Pull requests to `main` and pushes to `main` run [Validation](.github/workflows/validation.yml) and [Security](.github/workflows/security.yml). The [four required checks](SECURITY.md#automated-checks-and-maintenance) cover the repository, browser and security checks described in [Testing](docs/TESTING.md#ci-and-distribution). Swift syntax parsing and source scans alone cannot confirm a successful native build.

For app or CLI changes, run [native checks on an Apple silicon Mac](docs/TESTING.md#local-native-and-compatibility-checks). Include the tested revision, macOS and Xcode versions, results and any gaps in the PR. The test script starts local services that a bare `swift test` can skip. Cover success, failure, cancellation and resource limits where relevant. Protocol changes also need independent evidence from a real service. Record any manual checks still outstanding. See [testing and validation](docs/TESTING.md).

Keep each walkthrough in one place. Link to it from the [handbook](docs/README.md) and related guides. Use [synthetic screenshots](docs/TESTING.md#documentation-screenshots) to show where to act or how to recognize the result.

For changes to [handbook](docs/README.md) topics, edit [Help.json](Sources/Rill/Resources/Help.json) and run `python3 scripts/refresh_docs.py` before checking the docs. This rebuilds the handbook, updates source build examples and checks command coverage. It works offline. The Mac Help window and Ask Rill read the same topics. Include a short task description, numbered steps, a useful caution and links to related topics. Use only fictional names and values.

Update user guidance when behavior changes. Preserve the 122 original IDs and historical evidence in [the capability checklist](docs/CAPABILITIES.csv).

</details>

<details>
<summary><strong>Source, dependencies and release safety</strong></summary>

- Author code, tests, fixtures and assets independently. Use public specifications. Never copy or translate proprietary implementations or assets.
- Keep credentials, signing keys, certificates, personal workspaces, build products and raw process samples out of Git. Use synthetic fixtures.
- Preserve TLS verification, redaction, resource limits and trust boundaries. Keep imported foreign scripts disabled. Document unsupported behavior explicitly.
- Before changing a dependency, record its source, revision, license, platform support, advisory review, failure behavior, resource limits, packaging and removal implications in [the dependency review](docs/DEPENDENCIES.md). Update exact production pins, `Package.resolved` and generated notices together.

For a release, follow the [release guide](docs/RELEASE.md#stable-distribution-for-the-updater). Run checks on the exact `main` revision. Release packaging checks generated documentation and screenshot inputs with `python3 scripts/refresh_docs.py --check-release`. Keep signing credentials on the signing Mac. Verify notarization, the app image, standalone CLI, verification kit and digests before publishing. Published assets are immutable.

</details>

### Contribution terms

Submit only work you have authority to contribute, including any necessary employer permission. You keep ownership of your original contributions. By submitting them for inclusion, you grant the maintainers the rights in section 4 of the [Rill Source-Available License](LICENSE), including permission to modify them and ship Rill releases under those terms. Invited collaborators may share proposed changes for review in the official project.

Identify third-party material and retain its license and attribution. Earlier MIT material stays under MIT. Check [the licensing boundary](docs/DEPENDENCIES.md) before submitting.
