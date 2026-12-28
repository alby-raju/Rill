Rill development preview for Apple silicon Macs (`arm64`) running macOS 15 or later.

- The disk image includes the app and bundled CLI. The standalone CLI ZIP includes the required resources and shell completions.
- This preview uses ad hoc signatures. It has no Apple Developer ID signature or notarization. Gatekeeper may block installation. You can build from source without changing system security settings.
- After downloading all listed files, run `shasum -a 256 -c SHA256SUMS` in the download directory. To check the app or CLI build provenance, run `gh attestation verify FILE --repo alby-raju/Rill` with the downloaded DMG or CLI ZIP.
- See the README, feature limits and manual verification kit before relying on a protocol or import format.
- New Rill material uses the Rill Source-Available License. Earlier MIT material retains its terms. See the bundled `LICENSE`. Bundled dependencies retain their own licenses. The release includes `THIRD_PARTY_NOTICES.txt` and `Package.resolved`.

<!-- Before publishing, add the highlights and installed-artifact acceptance results for this build. Immutable releases freeze the assets and associated tag at publication. -->
