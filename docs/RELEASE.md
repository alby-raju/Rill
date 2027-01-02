# Distribution and release preparation

[← Handbook](README.md) · [Download and install](../README.md#install-rill-on-mac) · [Verify a download](#verify-a-download) · [Prepare a release](#stable-distribution-for-the-updater)

## Verify a download

1. Open the [official releases](https://github.com/alby-raju/Rill/releases) and find the version you downloaded. Save the matching `.sha256` file beside the disk image or CLI ZIP. Keep both filenames unchanged.
2. In Terminal, open that folder and run the command for your file. These examples use the [1.5.0 release](https://github.com/alby-raju/Rill/releases/tag/v1.5.0).

   **Mac app and bundled CLI**

   ```sh
   shasum -a 256 -c Rill-1.5.0-arm64.dmg.sha256
   ```

   **Standalone CLI**

   ```sh
   shasum -a 256 -c RillCLI-1.5.0-arm64.zip.sha256
   ```

3. Look for the filename followed by `OK`. If the check fails, stop and download the file and checksum again from the same release. Keep Gatekeeper enabled. A [first-open confirmation](https://support.apple.com/en-us/102445) can appear on macOS. If you see a security warning, stop and [get help](../SUPPORT.md).

The [local setup guide](../verification/README.md) explains how to try the app with sample data from a source checkout.

## For release maintainers

The [stable workflow](#stable-distribution-for-the-updater) uses Developer ID signing. Development packages use ad hoc signatures. The app uses `RillReleaseTag` for [update comparisons](WORKBENCH-TOOLS.md#updates-and-recovery). Untagged builds fall back to the source version, so a local preview can display the same version as the stable app. Verify the actual distribution file before sharing it.

<a id="before-publishing-the-license-change"></a>

## Review licensing and release checks

For a licensing change, confirm ownership of the new code, documentation and artwork and have counsel review the [license and branding terms](../LICENSE). Record the first revision that includes them. Preserve existing MIT grants, notices and published downloads.

Check that [Validation](../.github/workflows/validation.yml), [Security](../.github/workflows/security.yml), the [default branch requirements](../SECURITY.md#automated-checks-and-maintenance) and the [release validator](../scripts/validate-release.py) agree on the four required check names. Review the [scanner coverage and limits](TESTING.md#security-scans) and tool licenses when changing a scanner or its rules.

Compare the signed app’s `Contents/Resources/LICENSE` and `THIRD_PARTY_NOTICES.txt` with the source revision. Verify both files at the root and in the resources of the extracted standalone CLI as well. Check the license and notices from **Rill → About Rill** offline.

## Set up Developer ID on a Mac

1. The Account Holder for an active Apple Developer Program team can create a [Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/). In [Xcode settings](https://developer.apple.com/documentation/xcode/sharing-your-teams-signing-certificates), open Accounts, sign in and select the enrolled team. Choose **Manage Certificates → + → Developer ID Application**. The Installer certificate is for installer packages. Rill ships a disk image. If another Mac already has the signing identity, use Xcode's secure export and import process to transfer the private key with its certificate.
2. At [account.apple.com](https://account.apple.com/), open **Sign-In and Security → App-Specific Passwords** and generate one for Rill notarization. [Apple's instructions](https://support.apple.com/en-us/102654) cover two-factor authentication and revocation.
3. In Terminal, from the repository root, run the following commands. Enter your Apple Account email during setup. Paste the app-specific password only into Apple's secure Terminal prompt. Keep passwords, exported identities and API keys out of chat, source control, shell history and build logs.

```sh
bash scripts/sign-and-notarize.sh setup
bash scripts/sign-and-notarize.sh check
```

Setup finds a valid local signing identity, reads its team ID and uses [notarytool](https://developer.apple.com/documentation/technotes/tn3147-migrating-to-the-latest-notarization-tool) to validate and store credentials in Keychain under `Rill-<TEAM_ID>`. If several identities are available, run `security find-identity -v -p codesigning` and export `RILL_SIGN_IDENTITY` with the full fingerprint of the desired Developer ID Application identity. Use `RILL_NOTARY_PROFILE` to select an existing Keychain profile and skip setup. The check contacts Apple to validate the profile without submitting software.

### If Xcode asks for the Account Holder

Check the [Apple Developer account](https://developer.apple.com/account/) with the Apple Account used to enroll. Confirm that the correct team has an active membership. The [person who completes enrollment](https://developer.apple.com/help/account/access/roles/) becomes the Account Holder. For an organization, ask that person to issue the local certificate. If a new enrollment is pending, check for Apple's membership confirmation and [contact Developer Support after 24 hours](https://developer.apple.com/help/account/membership/program-enrollment) if it hasn't arrived.

An Account Holder can also issue the certificate through [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/certificates/list). On the signing Mac, open Keychain Access and use Certificate Assistant to [save a signing request to disk](https://developer.apple.com/help/account/certificates/create-a-certificate-signing-request). Choose **+ → Developer ID Application** in the portal, upload only the request file, download the resulting `.cer` and double-click it on that same Mac. The private key stays in Keychain. If the portal also denies access for an active individual membership, [contact Apple Developer Support](https://developer.apple.com/support/).

## Sign a local preview

Run this from the reviewed source on the signing Mac. This command **submits the app and disk image to Apple** for [notarization](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow). It creates no GitHub release, tag or download.

```sh
bash scripts/sign-and-notarize.sh preview
```

The script rebuilds the app, signs a staged copy of the nested executables, libraries and app with hardened runtime and timestamps, verifies the team, and requires Apple to accept each submission. It staples tickets to the app and DMG, runs Gatekeeper assessments and checks the app on a read-only mount. The signed outputs are under `dist/developer-id/<short-commit>/`. Use the arm64 `-preview.dmg`, its relative SHA-256 checksum and provenance file. The normal `.build/development/Rill.app` remains a development build. Preserve previous results before rebuilding the same revision.

Use the printed submission ID with `xcrun notarytool log` and the same Keychain profile to investigate a rejection. Before any public release, test the downloaded image on a clean Mac, including offline opening and Keychain access after an upgrade. A local preview is separate from the stable updater workflow below.

## Build and verify

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
bash scripts/test.sh
python3 scripts/check-docs.py
python3 scripts/collect-dependency-notices.py --check
bash scripts/release-artifacts.sh
```

The packaging pipeline stages a clean `.build/development/Rill.app` with the app/CLI, official protobuf compiler/includes, first-party icon/offline help, Rill license with the historical MIT notice, third-party notices/resources and required Swift runtime compatibility libraries. Nested code and the app receive verified ad-hoc signatures. Packaging also launches a relocated optimized app with an isolated workspace, temporarily hides build-tree resource bundles, verifies its window/icon/offline help, and rejects a deliberately missing-help test copy. It creates a compressed arm64 DMG, SHA-256 checksum and provenance record containing source revision/dirty state and dependency/notice hashes. Development source additionally packages a CLI-only ZIP with its required resources/frameworks, completion files, license notices, SHA-256 sidecar and provenance. The CLI tree is checked after relocation using doctor, signature verification, a well-known protobuf import and a loopback HTTP request.

Build from a clean checkout of the reviewed revision on Apple silicon. Verify the arm64 binaries, version, signatures, checksums, resources and bundled CLI. Follow the [local compatibility checks](TESTING.md#local-native-and-compatibility-checks) for the mounted image, installed CLI and native test coverage. Keep generated output out of Git.

## Stable distribution for the updater

Check the [latest published release](https://github.com/alby-raju/Rill/releases/latest) and preserve all existing tags and downloads. For the next release, update the [source version and build](../Sources/RillCore/Support/RillVersion.swift) and set `TAG` to the matching unused tag in the form `vX.Y.Z`. Use the same Terminal session for the commands below.

Start with an offline plan and the [release tests](../scripts/tests/test_stable_release.py). These commands use no signing credentials.

```sh
python3 scripts/stable-release.py plan "${TAG:?Set TAG to the new release tag}"
python3 -m unittest discover -s scripts/tests -v
```

### Prepare the revision

For every stable release and development prerelease, finish the source and version changes first. Before selecting `COMMIT`, run the [documentation refresh](TESTING.md#documentation-screenshots) on the maintainer’s Mac. Codex does this during release preparation. For a manual release, use `python3 scripts/refresh_docs.py --prepare-release`. Review the instructions, screenshots and generated record together. Merge any updates before running release checks on the final revision.

1. Use the approved 40-character `COMMIT` at the tip of `main`. Check that `$TAG` is available. An existing tag or draft blocks preparation.
2. Check [Validation and Security](TESTING.md#ci-and-distribution) from the push to `main`. Both stable and development releases require **PR validation**, **Dependency vulnerability scan**, **Security scan / python** and **Security scan / swift**. For each check, the latest GitHub Actions run on the exact commit must finish with `success`. Missing, skipped, cancelled, pending and failed checks block release.
3. Record the [local native and compatibility checks](TESTING.md#local-native-and-compatibility-checks) on that commit. Include the actual Mac and toolchain versions, results and coverage gaps. GitHub no longer runs the hosted Swift release matrix. For a development prerelease, continue with [Development release](#github-development-prereleases).
4. For stable distribution, authenticate GitHub CLI on the signing Mac. The account needs access to checks on `github.com` and the [immutable releases setting](https://docs.github.com/en/rest/repos/repos#check-if-immutable-releases-are-enabled-for-a-repository). Immutability must be enabled. Draft creation requires release write access.
5. Use a fresh, clean `main` checkout on the Apple silicon signing Mac. Set `TEAM` to the reviewed 10-character Apple team ID. Export `RILL_SIGN_IDENTITY` and `RILL_NOTARY_PROFILE` for the [configured signing identity and Keychain profile](#set-up-developer-id-on-a-mac).

### Sign the disk image

With owner approval, run this on the signing Mac. It **submits the app and disk image to Apple**.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
python3 scripts/stable-release.py build "$TAG" --commit "$COMMIT" --team "$TEAM" \
  --sign-and-notarize
```

The [local build](../scripts/stable-release.py) checks the release revision and runs `scripts/check-docs.py`, `scripts/refresh_docs.py --check-release`, the dependency audit, `bash scripts/test.sh`, dependency notice verification and app packaging. It rechecks the revision before signing. It embeds the tag and commit and verifies the signed app and disk image, stapled tickets, Gatekeeper assessments and mounted contents. Keep the `.dmg`, `.dmg.sha256` and `.dmg.provenance.json` together in `dist/stable/$TAG/`. Preserve the signing and notarization logs.

If Apple returns a missing timestamp error, the signing script retries the same operation using up to three current IPv4 addresses for `timestamp.apple.com` in Apple's public 17/8 network. Every attempt requires a secure timestamp. If signing stops, resolve the connection or identity problem before resuming. Never distribute the local test bundle.

### Prepare the draft

Put the reviewed notes in `dist/stable-notes.md`. The following command **submits the standalone CLI ZIP to Apple** using `RILL_NOTARY_PROFILE` and creates an **unpublished GitHub draft**.

```sh
python3 scripts/stable-release.py draft "$TAG" --commit "$COMMIT" --team "$TEAM" \
  --assets "dist/stable/$TAG" --notes-file dist/stable-notes.md \
  --include-cli-and-kit --create-draft
```

The script rechecks the disk image and its sidecars. It assembles the standalone CLI from the signed app and includes its checksum and provenance, the verification kit, license, notices, dependency pins and `SHA256SUMS`. Keep `--include-cli-and-kit` for the full release. The script compares each uploaded digest with the local file. If interrupted, inspect the draft and preserve any partial outputs before retrying.

Review the exact revision, notes and downloads before publishing. Check that the draft contains `Rill-X.Y.Z-arm64.dmg` and `RillCLI-X.Y.Z-arm64.zip` for the new version. The [README](../README.md) download links follow the latest published stable release. The [documentation refresh](../scripts/docs_release.py) checks both uploads and reads the build and macOS requirement from the published tag. Run [Verify signed Mac app and CLI](../.github/workflows/verify-stable.yml) on the same `main` revision with the team ID, asset IDs and reviewed digests. If a verification-only repair has merged directly after the signed revision, set `source_commit` to that original SHA. Follow the [draft verification procedure](TESTING.md#verify-the-standalone-release) and require the check to pass for the exact signed build before publication.

Publication freezes the assets and tag. After a stable release is public, run `python3 scripts/refresh_docs.py --published` once as part of the publication check and submit any updated README links for review. This step reads GitHub and refreshes text without opening the app. Development releases leave stable download links unchanged. Confirm the release is immutable and test update discovery, installation and rollback on Apple silicon. The updater depends on stable filenames, GitHub SHA-256 digests and a consistent Apple team.

## Before a public release claim

Record the commit, artifact digest, OS, architecture, service versions and results for each of these checks.

- Fresh installed offline app/CLI/compiler/resource use and upgrade/recovery behavior.
- Actual Keychain permission/lock/denial and TLS/OAuth provider behavior.
- Keyboard-only navigation, VoiceOver, focus, contrast, reduced motion and supported window sizes.
- Independent real brokers/gRPC services and supported producer import/export round trips.
- Every relevant [capability acceptance criterion](CAPABILITIES.csv), with explicit owner-approved deviations where needed.
- Consistent version/help/docs/licenses/notices/checksums/provenance.

Use the [manual kit](../verification/README.md) and [testing guide](TESTING.md). Record real-service and fresh-machine evidence separately. Maintain release notes in [CHANGELOG.md](../CHANGELOG.md).

## GitHub development prereleases

For an ad hoc preview, dispatch [Development release](../.github/workflows/release.yml) on `main` after the [revision checks](#prepare-the-revision). Supply a new tag matching the source version in the form `vX.Y.Z-dev.N`, with a positive sequence number. The workflow runs `scripts/refresh_docs.py --check-release` during release preparation. The Apple silicon runner tests the native fixtures, packages the app and CLI, verifies the exact development CLI ZIP with the [installed mTLS check](TESTING.md#installed-cli-tls-acceptance) and generates GitHub attestations for the ZIP and DMG.

Review the draft prerelease, replace the placeholder notes and verify the arm64 DMG, CLI ZIP and verification kit before publication. To check the manifest and attestations for the 1.1.0 development build, put all assets in one folder and run these commands there.

```sh
shasum -a 256 -c SHA256SUMS
gh attestation verify Rill-1.1.0-arm64-development.dmg --repo alby-raju/Rill
gh attestation verify RillCLI-1.1.0-arm64-development.zip --repo alby-raju/Rill
```

Attestations identify the GitHub build and artifact digest. Apple signing and notarization apply separately to the stable distribution. Preserve the workflow run, revision and acceptance evidence with the notes.
