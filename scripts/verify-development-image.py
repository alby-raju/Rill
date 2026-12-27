"""Check a locally built DMG and compare its mounted app with the packaged product."""

import argparse
import hashlib
import json
import platform
import plistlib
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def digest(file):
    value = hashlib.sha256()
    with file.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


def verify(image, source):
    provenance = json.loads(image.with_suffix(".provenance.json").read_text())
    arch = platform.machine()
    if arch != "arm64":
        raise SystemExit("Rill disk images require an Apple silicon Mac.")
    checksum = digest(image)
    if (
        provenance["sourceCommit"] != source
        or provenance["dirtySource"] is not False
        or provenance["artifact"] != image.name
        or provenance["architecture"] != arch
        or provenance["packageResolvedSHA256"] != digest(ROOT / "Package.resolved")
        or provenance["noticesSHA256"] != digest(ROOT / "THIRD_PARTY_NOTICES.txt")
        or image.with_suffix(".sha256").read_text().split()
        not in ([checksum, "dist/" + image.name], [checksum, image.name])
    ):
        raise SystemExit("Image checksum or provenance mismatch.")
    subprocess.run(["hdiutil", "verify", "-quiet", image], check=True, timeout=90)
    with tempfile.TemporaryDirectory(prefix="Rill image ") as directory:
        mount = Path(directory) / "mounted"
        mount.mkdir()
        subprocess.run(
            ["hdiutil", "attach", "-quiet", "-readonly", "-nobrowse", "-mountpoint", mount, image],
            check=True,
            timeout=60,
        )
        try:
            app = mount / "Rill.app"
            expected = image.parent / "Rill.app" / "Contents"
            subprocess.run(
                ["codesign", "--verify", "--deep", "--strict", app], check=True, timeout=30
            )
            for file in ("MacOS/Rill", "Helpers/rill", "Resources/protoc"):
                executable = app / "Contents" / file
                subprocess.run(["lipo", executable, "-verify_arch", arch], check=True, timeout=10)
                if digest(executable) != digest(expected / file):
                    raise SystemExit("Mounted binary differs from packaged app.")
            plist = plistlib.loads((app / "Contents/Info.plist").read_bytes())
            version = plist["CFBundleShortVersionString"]
            if image.name != f"Rill-{version}-{arch}-development.dmg":
                raise SystemExit("Mounted application version mismatch.")
            print(json.dumps({**provenance, "sha256": checksum, "mountedSignature": "verified"}))
        finally:
            subprocess.run(["hdiutil", "detach", "-quiet", mount], check=True, timeout=45)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("--source-commit", required=True)
    args = parser.parse_args()
    verify(args.image.resolve(strict=True), args.source_commit)
