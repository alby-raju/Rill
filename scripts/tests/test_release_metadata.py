"""Exercise packaging metadata without compiling or signing an application."""

import os
import plistlib
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = (ROOT / "Sources/RillCore/Support/RillVersion.swift").read_text()
VERSION = re.search(r'let number = "([0-9.]+)"', SOURCE).group(1)
BUILD = re.search(r'let build = "([0-9]+)"', SOURCE).group(1)


class ReleaseMetadataTests(unittest.TestCase):
    def test_web_client_and_offline_cache_track_native_build(self):
        model = (ROOT / "web/model.js").read_text()
        worker = (ROOT / "web/sw.js").read_text()
        self.assertIn(f'export const rillVersion = "{VERSION}"', model)
        self.assertIn(f'export const rillBuild = "{BUILD}"', model)
        self.assertIn(f'"rill-shell-build-{BUILD}"', worker)

    @unittest.skipUnless(sys.platform == "darwin", "Requires macOS plutil and zsh")
    def test_package_embeds_source_version_build_and_only_matching_release_tags(self):
        package = ROOT / "scripts/package.sh"
        script = package.read_text()
        # Run only the actual metadata validation and Info.plist creation blocks.
        metadata = script[: script.index("swift build")]
        plist = script[
            script.index('cat > "$RILL_APP/Contents/Info.plist"') : script.index(
                "for RILL_RESOURCE"
            )
        ]
        stable = "v" + VERSION
        for tag in (
            "",
            stable,
            stable + "-dev.42",
            stable.replace(".", "x"),
            stable + "-dev.0",
            stable + "-dev.01",
            stable + "-dev.1000000000",
            stable + "-dev.2/invalid",
            "v999999.0.0",
        ):
            with self.subTest(tag=tag), tempfile.TemporaryDirectory() as directory:
                contents = Path(directory) / "Contents"
                contents.mkdir()
                result = subprocess.run(
                    ["/bin/zsh", "-c", metadata + plist, str(package)],
                    env=dict(os.environ, RILL_APP=directory, RILL_RELEASE_TAG=tag),
                    capture_output=True,
                    text=True,
                    timeout=10,
                )
                path = contents / "Info.plist"
                if tag in ("", stable, stable + "-dev.42"):
                    self.assertEqual(result.returncode, 0, result.stderr)
                    info = plistlib.loads(path.read_bytes())
                    self.assertEqual(info["CFBundleShortVersionString"], VERSION)
                    self.assertEqual(info["CFBundleVersion"], BUILD)
                    self.assertEqual(info.get("RillReleaseTag"), tag or None)
                else:
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn("Release tag does not match", result.stderr)
                    self.assertFalse(path.exists())
