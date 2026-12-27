"""Check trusted CLI ZIP metadata and signature requirements without running a binary."""

import importlib.util
import json
import subprocess
import sys
import tempfile
import unittest
from contextlib import ExitStack
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location(
    "verify_installed_cli", ROOT / "scripts/verify-installed-cli-tls.py"
)
verify = importlib.util.module_from_spec(spec)
with patch.object(sys, "path", [str(ROOT / "scripts"), *sys.path]):
    spec.loader.exec_module(verify)

TEAM = "TEST123456"
SHA = "a" * 40


class InstalledArchiveTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        self.archive = self.root / "RillCLI-1.2.3-arm64.zip"
        self.info = {
            "tag": "v1.2.3",
            "team": TEAM,
            "architecture": "arm64",
            "dirtySource": False,
            "sourceCommit": SHA,
            "packageResolvedSHA256": verify.digest(ROOT / "Package.resolved"),
            "noticesSHA256": verify.digest(ROOT / "THIRD_PARTY_NOTICES.txt"),
        }
        stack = ExitStack()
        self.addCleanup(stack.close)
        stack.enter_context(patch("platform.machine", return_value="arm64"))
        self.tools = stack.enter_context(patch("subprocess.run"))
        self.check_output = stack.enter_context(
            patch("subprocess.check_output", side_effect=["1.2.3", '{"passed":true}'])
        )

    def prepare(self, development=False):
        if development:
            self.archive = self.root / "RillCLI-1.2.3-arm64-development.zip"
            self.info.pop("team")
            self.info.pop("tag")
        self.archive.write_bytes(b"synthetic")
        installation = self.root / self.archive.stem
        for name in ("bin/rill", "Resources/protoc", "Frameworks/Test.dylib"):
            marker = installation / name
            marker.parent.mkdir(parents=True)
            marker.write_bytes(b"marker")
        for name in ("Package.resolved", "THIRD_PARTY_NOTICES.txt"):
            (installation / name).write_bytes((ROOT / name).read_bytes())
        self.info["artifact"] = self.archive.name
        checksum = verify.digest(self.archive)
        if not development:
            self.info["sha256"] = checksum
        self.archive.with_suffix(".zip.sha256").write_text(f"{checksum}  {self.archive.name}\n")

    def check(self, team=None):
        self.archive.with_suffix(".provenance.json").write_text(json.dumps(self.info))
        return verify.check_archive(self.archive, self.root, SHA, team)

    def test_stable_checks_developer_id_team_on_cli_compiler_and_libraries(self):
        self.prepare()
        binary, source, checksum = self.check(TEAM)
        self.assertEqual((source, checksum), (SHA, verify.digest(self.archive)))
        self.assertEqual(binary, self.root / self.archive.stem / "bin/rill")
        checks = [
            c.args[0] for c in self.tools.call_args_list if c.args[0][0] == "/usr/bin/codesign"
        ]
        self.assertEqual({c[-1].name for c in checks}, {"rill", "protoc", "Test.dylib"})
        for command in checks:
            self.assertIn("--strict", command)
            self.assertIn("--all-architectures", command)
            self.assertIn("anchor apple generic", command[-2])
            self.assertIn(f'subject.OU] = "{TEAM}"', command[-2])

    def test_rejects_wrong_provenance_before_extraction(self):
        self.prepare()
        for field, invalid in (
            ("tag", "v1.2.3-dev.1"),
            ("sha256", "0" * 64),
            ("team", "WRONG12345"),
            ("team", 'TEST" or true'),
            ("architecture", "other"),
            ("dirtySource", True),
            ("sourceCommit", "b" * 40),
        ):
            with (
                self.subTest(field=field),
                patch.dict(self.info, {field: invalid}),
                self.assertRaises(SystemExit),
            ):
                self.check(TEAM)
        self.tools.assert_not_called()
        self.check_output.assert_not_called()

    def test_unsupported_host_rejected_before_extraction(self):
        self.prepare()
        with patch("platform.machine", return_value="other"), self.assertRaises(SystemExit):
            self.check(TEAM)
        self.tools.assert_not_called()
        self.check_output.assert_not_called()

    def test_signature_failure_never_launches_the_cli(self):
        self.prepare()
        self.tools.side_effect = [None, subprocess.CalledProcessError(1, "codesign")]
        with self.assertRaises(subprocess.CalledProcessError):
            self.check()
        self.check_output.assert_not_called()

    def test_development_remains_supported_but_cannot_meet_team_requirement(self):
        self.prepare(development=True)
        with self.assertRaisesRegex(SystemExit, "stable CLI ZIP"):
            self.check(TEAM)
        self.tools.assert_not_called()
        self.assertEqual(self.check()[1], SHA)
        self.assertNotIn("-R=", str(self.tools.call_args_list))
