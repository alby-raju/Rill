#!/bin/zsh
set -euo pipefail
if [[ "$(uname -m)" != arm64 ]]; then
  echo 'Rill packaging requires an Apple silicon Mac.' >&2
  exit 1
fi
RILL_ROOT="${0:A:h:h}"
RILL_SOURCE="$RILL_ROOT/Sources/RillCore/Support/RillVersion.swift"
RILL_VERSION="$(sed -nE 's/^ +public static let number = "([0-9.]+)"$/\1/p' "$RILL_SOURCE")"
RILL_BUILD="$(sed -nE 's/^ +public static let build = "([0-9]+)"$/\1/p' "$RILL_SOURCE")"
RILL_PART='(0|[1-9][0-9]{0,8})'
RILL_VERSION_PATTERN="^${RILL_PART}[.]${RILL_PART}[.]${RILL_PART}$"
if [[ ! "$RILL_VERSION" =~ "$RILL_VERSION_PATTERN" || ! "$RILL_BUILD" =~ '^[1-9][0-9]*$' ]]; then
  echo 'Invalid version or build in RillVersion.swift.' >&2
  exit 1
fi
RILL_TAG_PATTERN="^v${RILL_VERSION//./[.]}(-dev[.][1-9][0-9]{0,8})?$"
if [[ -n "${RILL_RELEASE_TAG:-}" && ! "$RILL_RELEASE_TAG" =~ "$RILL_TAG_PATTERN" ]]; then
  echo 'Release tag does not match this build.' >&2
  exit 1
fi
swift build --package-path "$RILL_ROOT" -c release
swift build --package-path "$RILL_ROOT" -c release --product protoc
RILL_BIN="$(swift build --package-path "$RILL_ROOT" -c release --show-bin-path)"
RILL_PACKAGES="$(python3 "$RILL_ROOT/scripts/package_paths.py")"
mkdir -p "$RILL_PACKAGES"
RILL_OUTPUT="$RILL_PACKAGES/Rill.app"
RILL_STAGE="$(mktemp -d "$RILL_PACKAGES/.rill-package.XXXXXX")"
RILL_APP="$RILL_STAGE/Rill.app"
mkdir -p "$RILL_APP/Contents/MacOS" "$RILL_APP/Contents/Resources" "$RILL_APP/Contents/Helpers"
cp "$RILL_BIN/Rill" "$RILL_APP/Contents/MacOS/Rill"
cp "$RILL_BIN/RillCLI" "$RILL_APP/Contents/Helpers/rill"
codesign --force --sign - "$RILL_APP/Contents/Helpers/rill"
cp "$RILL_ROOT/Sources/Rill/Resources/Rill.icns" "$RILL_APP/Contents/Resources/Rill.icns"
cat > "$RILL_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Rill</string>
<key>CFBundleIdentifier</key><string>app.rill.workbench</string>
<key>CFBundleName</key><string>Rill</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$RILL_VERSION</string>
<key>CFBundleVersion</key><string>$RILL_BUILD</string>
<key>CFBundleIconFile</key><string>Rill.icns</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<!-- API clients must support explicit user-selected HTTP endpoints and custom trust.
     HTTPS verification and TLS minimums remain enforced by the native transport. -->
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict></plist>
PLIST
if [[ -n "${RILL_RELEASE_TAG:-}" ]]; then
  plutil -insert RillReleaseTag -string "$RILL_RELEASE_TAG" "$RILL_APP/Contents/Info.plist"
fi
for RILL_RESOURCE in "$RILL_BIN"/*.bundle(N); do
  ditto "$RILL_RESOURCE" "$RILL_APP/Contents/Resources/${RILL_RESOURCE:t}"
done
cp "$RILL_BIN/protoc" "$RILL_APP/Contents/Resources/protoc"
mkdir -p "$RILL_APP/Contents/Resources/protobuf-includes/google/protobuf"
for RILL_PROTO in "$RILL_ROOT"/.build/checkouts/swift-protobuf/Sources/protobuf/protobuf/src/google/protobuf/*.proto; do
  cp "$RILL_PROTO" "$RILL_APP/Contents/Resources/protobuf-includes/google/protobuf/"
done
codesign --force --sign - "$RILL_APP/Contents/Resources/protoc"
codesign --verify --strict "$RILL_APP/Contents/Resources/protoc"
cp "$RILL_ROOT/LICENSE" "$RILL_APP/Contents/Resources/LICENSE"
cp "$RILL_ROOT/THIRD_PARTY_NOTICES.txt" "$RILL_APP/Contents/Resources/THIRD_PARTY_NOTICES.txt"
mkdir -p "$RILL_APP/Contents/Frameworks"
xcrun swift-stdlib-tool --copy --scan-executable "$RILL_APP/Contents/MacOS/Rill" --scan-executable "$RILL_APP/Contents/Helpers/rill" --destination "$RILL_APP/Contents/Frameworks" --platform macosx
for RILL_DYLIB in "$RILL_APP"/Contents/Frameworks/*.dylib(N); do
  codesign --force --sign - "$RILL_DYLIB"
  codesign --verify --strict "$RILL_DYLIB"
done
plutil -lint "$RILL_APP/Contents/Info.plist"
[[ "$("$RILL_APP/Contents/Helpers/rill" --version)" == "$RILL_VERSION" ]]
"$RILL_APP/Contents/Helpers/rill" --help >/dev/null
codesign --verify --strict "$RILL_APP/Contents/Helpers/rill"
codesign --force --sign - "$RILL_APP"
codesign --verify --strict "$RILL_APP"
python3 "$RILL_ROOT/scripts/verify-installed-app.py" "$RILL_APP" "$RILL_BIN"
python3 - "$RILL_APP" "$RILL_OUTPUT" "$RILL_STAGE" <<'PY_INSTALL'
import plistlib
import shutil
import sys
from pathlib import Path

source, target, stage = map(Path, sys.argv[1:])
if target.is_symlink():
    raise SystemExit("Refusing to replace a symlink at the generated app output.")
if target.exists():
    with (target / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    if info.get("CFBundleIdentifier") != "app.rill.workbench":
        raise SystemExit("Existing output is not a generated Rill app.")
    shutil.rmtree(target)
shutil.move(source, target)
stage.rmdir()
PY_INSTALL
echo "Built $RILL_OUTPUT"
