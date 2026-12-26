# Development builds and release preparation

The release workflow passes the validated tag to packaging as `RILL_RELEASE_TAG`. The app records it in `RillReleaseTag` for update comparisons. Untagged local builds use the development sequence in `RillVersion.swift`. This metadata grants no signing or install authority. See [updates and recovery](WORKBENCH-TOOLS.md#updates-and-recovery).

**The current published preview is [0.4.6-dev.1](https://github.com/alby-raju/Rill/releases/tag/v0.4.6-dev.1) (build 13), targeting macOS 15+.** Packages are architecture-specific. CI validates Apple Silicon and Intel source/toolchains; that is not a fresh-installed-artifact result on every supported OS.

Paid Developer ID signing/notarization are **deferred at the owner's request**. Do not describe an ad-hoc development package as a notarized public release. No membership purchase is needed to build/test locally, and publication is a deliberate maintainer step after successful CI and review.

## Build and verify

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
bash scripts/test.sh
python3 scripts/check-docs.py
python3 scripts/collect-dependency-notices.py --check
bash scripts/release-artifacts.sh
```

The packaging pipeline stages a clean `dist/Rill.app` with the app/CLI, official protobuf compiler/includes, first-party icon/offline help, MIT license, third-party notices/resources and required Swift runtime compatibility libraries. Nested code and the app receive verified ad-hoc signatures. Packaging also launches a relocated optimized app with an isolated workspace, temporarily hides build-tree resource bundles, verifies its window/icon/offline help, and rejects a deliberately missing-help test copy. It creates an architecture-specific compressed DMG, SHA-256 checksum and provenance record containing source revision/dirty state and dependency/notice hashes. Development source additionally packages a CLI-only ZIP with its required resources/frameworks, completion files, license notices, SHA-256 sidecar and provenance. The CLI tree is checked after relocation using doctor, signature verification, a well-known protobuf import and a loopback HTTP request.

Use only a clean expected revision for a reviewable artifact. Verify its version, signature, checksum, resources and bundled CLI. Build separately on Intel and Apple Silicon; do not label a single-architecture artifact universal. Keep generated output out of Git.

## Stable distribution for the updater

[Stable preparation](../scripts/stable-release.py) runs only on an owner's explicit request. The plan is offline and reads the source version. Its [synthetic tests](../scripts/tests/test_stable_release.py) exercise release gates, signed metadata requirements and draft asset checks without credentials, signing, mounts or publication.

```sh
python3 scripts/stable-release.py plan v0.4.6
python3 -m unittest discover -s scripts/tests -p test_stable_release.py -v
```

Once the owner authorizes paid distribution, use separate fresh, clean `main` checkouts on Apple Silicon and Intel. Use the same reviewed 40-character commit and 10-character Apple team ID on both. Configure the signing Macs with the same Developer ID Application identity and an existing notarytool Keychain profile. Export their names as `RILL_SIGN_IDENTITY` and `RILL_NOTARY_PROFILE`. Keep passwords, private keys and profiles out of Git. Authenticate GitHub CLI to `github.com` with access to checks, drafts and the repository's [immutable releases setting](https://docs.github.com/en/rest/repos/repos#check-if-immutable-releases-are-enabled-for-a-repository). Draft creation also needs release write access.

Set `COMMIT` and `TEAM` from the reviewed values. Use the exact stable source tag for each command. Both stages check for a new tag, no conflicting release or draft, enabled release immutability, a clean checkout at GitHub's current main commit and successful build, dependency scan and both CodeQL checks on that commit. Run **Swift CI** with the **release** tier and **Security** manually on that revision first. Wait for **Release compatibility**, **PR validation**, the dependency scan and both CodeQL results. The following build command requests actual signing and submits artifacts to Apple on each Mac.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
python3 scripts/stable-release.py build v0.4.6 --commit "$COMMIT" --team "$TEAM" --sign-and-notarize
```

The build runs the documentation, dependency, test and notice checks, packages the app with its stable tag, embeds the source revision and invokes [signing and notarization](../scripts/sign-and-notarize.sh). It checks the stapled tickets, signatures, Gatekeeper assessments, mounted app metadata and binary architectures. Each host produces its `Rill-0.4.6-arm64.dmg` or `Rill-0.4.6-x86_64.dmg`, relative checksum and provenance file in `dist/stable/v0.4.6/`. Preserve all three files per architecture. Move them over a trusted channel into that directory on one draft host. Keep the reviewed notes outside the checkout or under `dist/`.

```sh
python3 scripts/stable-release.py draft v0.4.6 --commit "$COMMIT" --team "$TEAM" \
  --assets dist/stable/v0.4.6 --notes-file dist/stable-notes.md --create-draft
```

This command rechecks both images, embedded revisions, team, architecture, notices, checksums and provenance before creating an **unpublished stable draft** at the exact commit. It includes the license, notices, dependency pins and combined `SHA256SUMS`, then verifies GitHub's uploaded digests. A failed upload can leave an incomplete draft. Inspect it before retrying. The script never publishes or replaces a tag.

Owner review, real Gatekeeper and Keychain upgrade tests, acceptance records and publication are separate steps. Verify the tag target, notes and every asset before publishing. Confirm the resulting release is immutable and verify discovery, installation and rollback on both architectures. The updater requires the stable filenames and GitHub SHA-256 asset digests. Keep the signing team stable across updates. Preserve the signing and notarization logs with the release evidence. The GitHub build attestations below apply to the development workflow.

## Before a public release claim

Record exact commit/hash, OS/CPU, service versions and results for:

- Fresh installed offline app/CLI/compiler/resource use and upgrade/recovery behavior.
- Actual Keychain permission/lock/denial and TLS/OAuth provider behavior.
- Keyboard-only navigation, VoiceOver, focus, contrast, reduced motion and supported window sizes.
- Independent real brokers/gRPC services and supported producer import/export round trips.
- Every relevant [capability acceptance criterion](CAPABILITIES.csv), with explicit owner-approved deviations where needed.
- Consistent version/help/docs/licenses/notices/checksums/provenance.

Use the [manual kit](../verification/README.md) and [testing guide](TESTING.md), then record separate real-service/fresh-machine evidence. Passing tests, screenshots or an MVP label cannot substitute for those gates. Release notes are maintained in [CHANGELOG.md](../CHANGELOG.md).

## GitHub development prereleases

Run **Development release** manually on `main`, supplying a new tag matching the source version, such as `v0.4.6-dev.2` for a later 0.4.6 preview. First dispatch **Swift CI** with the **release** tier and **Security** on the intended main revision. Wait for **Release compatibility**, **PR validation**, the dependency scan and both CodeQL results on that exact commit. Weekly compatibility checks alone cannot authorize a release. The release workflow rejects other branches, mismatched/reused tags and revisions without successful build, dependency scan and both CodeQL checks. Routine PR security checks do not substitute for deep Swift analysis. It tests and packages on separate Apple Silicon and Intel runners, audits dependencies, verifies notices, and attests each DMG and CLI-only ZIP using GitHub OIDC (no stored signing key).

Before attestation, each runner verifies its exact CLI ZIP with the [600-request installed mTLS check](TESTING.md#installed-cli-tls-acceptance). The workflow retains the evidence JSON alongside the build artifacts for review. Fresh-machine and independent service acceptance remain separate release evidence.

Only after both builds pass does it create a **draft prerelease** containing both installers, checksums, provenance, verification kit, MIT license, third-party notices and dependency pins. A failed build creates no release. A failed draft upload may leave an incomplete draft: inspect/delete that unpublished draft before retrying; never replace a published tag. Review all assets and replace the notes' maintainer placeholder with highlights, limitations and actual acceptance results, then publish explicitly:

```sh
gh release edit v0.4.6-dev.2 --draft=false --prerelease --repo alby-raju/Rill
```

Repository release immutability freezes published assets and their tag. Do not publish until every intended asset is attached. Use a new version/tag to correct a published release. This is a development preview, not a stable/notarized distribution claim.

Download the assets into one directory. Verify the combined manifest, and verify any separately attached kit checksum against the same archive. For 0.4.6-dev.1, Swift CI, deep Security, and the [Development release workflow](https://github.com/alby-raju/Rill/actions/runs/43907861189) passed on `77e323a6fabf5c8f2e8f143600d5bc91aeb0c273`. The release workflow verified the installed CLI on both architectures with the 600-request mTLS fixture.

```sh
shasum -a 256 -c SHA256SUMS
gh attestation verify Rill-0.4.6-arm64-development.dmg --repo alby-raju/Rill
```

New CLI-only ZIPs can be verified with the same command, using the ZIP filename. Staging copies architecture-specific DMG/CLI checksum files separately, then copies the verification kit and its checksum together from Apple Silicon; an Intel kit checksum must not replace the checksum for the published kit.

The attestation proves the GitHub build identity and artifact digest; it does not establish Apple trust or guarantee absence of vulnerabilities. Preserve the workflow run, exact source revision and acceptance evidence with release notes.
