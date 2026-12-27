# Distribution and release preparation

Rill 1.0.0 (build 14) targets macOS 15 or later. Use the [stable 1.0.0 downloads](https://github.com/alby-raju/Rill/releases/tag/v1.0.0) for installation and checksums. Choose `arm64` for Apple silicon or `x86_64` for Intel.

| Package | Apple silicon example | Installation |
|---|---|---|
| App and bundled CLI | `Rill-1.0.0-arm64.dmg` | Drag Rill to Applications. |
| Standalone CLI | `RillCLI-1.0.0-arm64.zip` | Keep the extracted directory intact and follow the [CLI setup guide](CLI.md#installation-and-discovery). |

Verify the downloaded file against its matching checksum from the same release. For example, from the download folder run `shasum -a 256 -c Rill-1.0.0-arm64.dmg.sha256`. A first-open confirmation is [normal macOS behavior](https://support.apple.com/en-us/102445). Keep Gatekeeper enabled.

The [stable workflow](#stable-distribution-for-the-updater) uses Developer ID signing. Development packages use ad hoc signatures. The app uses `RillReleaseTag` for [update comparisons](WORKBENCH-TOOLS.md#updates-and-recovery). Untagged builds fall back to the source version, so a local preview can display the same version as the stable app. Verify the actual distribution file before sharing it.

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

The script rebuilds the app, signs a staged copy of the nested executables, libraries and app with hardened runtime and timestamps, verifies the team, and requires Apple to accept each submission. It staples tickets to the app and DMG, runs Gatekeeper assessments and checks the app on a read-only mount. The signed outputs are under `dist/developer-id/<short-commit>/`. Use the architecture-specific `-preview.dmg`, its relative SHA-256 checksum and provenance file. The normal `dist/Rill.app` remains a development build. Preserve previous results before rebuilding the same revision.

Use the printed submission ID with `xcrun notarytool log` and the same Keychain profile to investigate a rejection. Before any public release, test the downloaded image on a clean Mac, including offline opening and Keychain access after an upgrade. A local preview is separate from the stable updater workflow below.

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

Start with an offline plan and the [release tests](../scripts/tests/test_stable_release.py). These commands use no signing credentials.

```sh
python3 scripts/stable-release.py plan v1.0.0
python3 -m unittest discover -s scripts/tests -v
```

### Prepare the revision

1. Use the approved 40-character `COMMIT` at the tip of `main`. Leave `v1.0.0` available. An existing tag or draft blocks preparation.
2. Dispatch **Swift CI** with the **release** tier and **Security** on that revision. Wait for **PR validation**, **Release compatibility**, **Dependency vulnerability scan**, **CodeQL / swift** and **CodeQL / python** to pass.
3. On the signing Mac, authenticate GitHub CLI to `github.com` with access to checks, workflow artifacts and the [immutable releases setting](https://docs.github.com/en/rest/repos/repos#check-if-immutable-releases-are-enabled-for-a-repository). Immutability must be enabled. Draft creation requires release write access.
4. Use one fresh, clean `main` checkout per architecture. Set `TEAM` to the reviewed 10-character Apple team ID. Export `RILL_SIGN_IDENTITY` and `RILL_NOTARY_PROFILE` for the [configured signing identity and Keychain profile](#set-up-developer-id-on-a-mac).

### Sign both disk images

With owner approval, run this on each native build host. It **submits the app and disk image to Apple**. Both architectures must use the same revision and team.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
python3 scripts/stable-release.py build v1.0.0 --commit "$COMMIT" --team "$TEAM" \
  --sign-and-notarize
```

To sign the tested Intel build on the Apple silicon Mac, use the second checkout and set `INTEL_RUN` to the numeric **Swift CI** release run ID. The Intel runner retains the signing input for seven days.

```sh
python3 scripts/stable-release.py build v1.0.0 --commit "$COMMIT" --team "$TEAM" \
  --intel-run "$INTEL_RUN" --sign-and-notarize
```

The [Intel staging step](../scripts/stage_intel.py) verifies the successful main-branch run, GitHub artifact digest, image provenance, installed test results, ad hoc signatures, versions and architectures. It copies only the verified app into a fresh `dist/Rill.app` without running the transferred code. Signing credentials stay on the owner's Mac.

Both routes run local tests and audits, embed the tag and commit, and check the signed app and disk image, stapled tickets, Gatekeeper assessments and mounted contents. Collect each `.dmg`, `.dmg.sha256` and `.dmg.provenance.json` in `dist/stable/v1.0.0/` on the draft host using a trusted transfer. Preserve the signing and notarization logs.

### Prepare the draft

Put the reviewed notes in `dist/stable-notes.md`. The following command **submits both standalone CLI ZIPs to Apple** using `RILL_NOTARY_PROFILE` and creates an **unpublished GitHub draft**.

```sh
python3 scripts/stable-release.py draft v1.0.0 --commit "$COMMIT" --team "$TEAM" \
  --assets dist/stable/v1.0.0 --notes-file dist/stable-notes.md \
  --include-cli-and-kit --create-draft
```

The script rechecks both images and their sidecars. It assembles the standalone CLIs from the signed apps and includes their checksums and provenance, the verification kit, license, notices, dependency pins and `SHA256SUMS`. Omitting `--include-cli-and-kit` skips both CLI ZIPs and the kit. It verifies each uploaded digest against the local file. If interrupted, inspect the draft and preserve any partial outputs before retrying.

Review the exact revision, notes, downloads and [standalone CLI results](TESTING.md#verify-the-standalone-release) before publishing. Match both DMG and CLI filenames with the links in the [README](../README.md). Launch [Verify signed standalone CLI](../.github/workflows/verify-stable.yml) on the same main revision. Supply the team ID and, for each architecture, the ZIP, checksum and provenance asset IDs in that order, plus the reviewed ZIP SHA-256. Require both jobs to pass.

Publication freezes the assets and tag. Confirm the release is immutable and test update discovery, installation and rollback on both architectures. The updater depends on stable filenames, GitHub SHA-256 digests and a consistent Apple team.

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

For an ad hoc preview, run **Development release** on `main` after the [revision checks](#prepare-the-revision). Supply a new tag matching the source version in the form `vX.Y.Z-dev.N`, with a positive sequence number. Both runners verify the exact development CLI ZIP with the [installed mTLS check](TESTING.md#installed-cli-tls-acceptance) and generate GitHub attestations for the ZIP and DMG.

Review the draft prerelease, replace the placeholder notes and verify the architecture-specific downloads and verification kit before publication. With all assets in one folder, check the manifest and each attestation. For example, for the Apple silicon development image built from 1.0.0 run the following.

```sh
shasum -a 256 -c SHA256SUMS
gh attestation verify Rill-1.0.0-arm64-development.dmg --repo alby-raju/Rill
gh attestation verify RillCLI-1.0.0-arm64-development.zip --repo alby-raju/Rill
```

Attestations identify the GitHub build and artifact digest. Apple signing and notarization apply separately to the stable distribution. Preserve the workflow run, revision and acceptance evidence with the notes.
