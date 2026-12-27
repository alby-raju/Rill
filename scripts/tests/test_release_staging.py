"""Exercise the development workflow's Apple silicon staging without GitHub access."""

import hashlib
import os
import subprocess
import tempfile
import textwrap
import unittest
from pathlib import Path


class ReleaseStagingTests(unittest.TestCase):
    def test_exact_app_cli_and_kit_are_staged_with_their_sidecars(self):
        workflow = (
            Path(__file__).resolve().parents[2] / ".github/workflows/release.yml"
        ).read_text()
        start = workflow.index("          set -euo pipefail")
        end = workflow.index("          cp LICENSE", start)
        script = textwrap.dedent(workflow[start:end])
        with tempfile.TemporaryDirectory(prefix="rill-staging-") as temporary:
            root = Path(temporary)
            directory = root / "release-assets"
            directory.mkdir()
            app = "Rill-1.0.0-arm64-development"
            cli = "RillCLI-1.0.0-arm64-development"
            kit = "Rill-Verification-Kit.zip"
            expected = {
                f"{app}.dmg",
                f"{app}.sha256",
                f"{app}.provenance.json",
                f"{cli}.zip",
                f"{cli}.zip.sha256",
                f"{cli}.provenance.json",
                kit,
                f"{kit}.sha256",
            }
            for name in expected | {
                "RillCLI-0.4.5-arm64-development.zip",
                "installed-cli-tls.json",
            }:
                (directory / name).write_text(name)
            (directory / f"{kit}.sha256").write_text(
                f"{hashlib.sha256(kit.encode()).hexdigest()}  {kit}\n"
            )
            subprocess.run(
                ["bash", "-c", script],
                env={**os.environ, "RELEASE_TAG": "v1.0.0-dev.1"},
                cwd=root,
                check=True,
                timeout=10,
            )
            staged = root / "publish"
            self.assertEqual({path.name for path in staged.iterdir()}, expected)
            checksum = (staged / f"{kit}.sha256").read_text()
            self.assertEqual(
                checksum.split()[0], hashlib.sha256((staged / kit).read_bytes()).hexdigest()
            )


if __name__ == "__main__":
    unittest.main()
