"""Offline Intel signing input tests with synthetic archives and command output."""

import hashlib
import importlib.util
import io
import json
import plistlib
import shutil
import subprocess
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location(
    "stage_intel", Path(__file__).resolve().parents[1] / "stage_intel.py"
)
stage = importlib.util.module_from_spec(spec)
spec.loader.exec_module(stage)
SHA = "a" * 40
IMAGE = "Rill-1.2.3-x86_64-development.dmg"


class IntelTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.app = Path(folder.name) / "dist/Rill.app"
        self.run_info = {
            "id": 11,
            "repository": {"full_name": stage.REPO},
            "head_repository": {"full_name": stage.REPO},
            "path": ".github/workflows/swift.yml",
            "event": "workflow_dispatch",
            "head_branch": "main",
            "head_sha": SHA,
            "status": "completed",
            "conclusion": "success",
        }
        self.provenance = {
            "artifact": IMAGE,
            "sourceCommit": SHA,
            "architecture": "x86_64",
            "dirtySource": False,
            "signing": "ad-hoc development; not notarized",
            "packageResolvedSHA256": stage.digest(stage.ROOT / "Package.resolved"),
            "noticesSHA256": stage.digest(stage.ROOT / "THIRD_PARTY_NOTICES.txt"),
        }
        self.installed = {
            **self.provenance,
            "sha256": hashlib.sha256(b"image").hexdigest(),
            "mountedSignature": "verified",
        }
        self.cli = {
            "sourceCommit": SHA,
            "architecture": "x86_64",
            "archiveSHA256": "a" * 64,
            "requests": 600,
            "result": "passed",
            "workflows": {"result": "passed"},
            "shells": {"bash": "1", "zsh": "2", "fish": "3"},
        }
        self.plist = {
            "CFBundleIdentifier": "app.rill.workbench",
            "CFBundleExecutable": "Rill",
            "CFBundleShortVersionString": "1.2.3",
            "CFBundleVersion": "4",
        }
        self.extra = {}
        self.arch = b"x86_64"
        self.signature = b"Signature=adhoc\n"
        self.symlink = False
        self.mounted = self.detached = False

    def command(self, command, **kwargs):
        tool, action, *args = command
        if tool == stage.CODESIGN and action == "--verify":
            self.assertIn("--strict", args)
        elif tool == stage.HDIUTIL and action == "attach":
            self.assertIn("-readonly", args)
            self.assertIn("-noautoopen", args)
            self.mounted = True
            contents = args[-2] / "Rill.app/Contents"
            for name in ("MacOS/Rill", "Helpers/rill", "Resources/protoc"):
                binary = contents / name
                binary.parent.mkdir(parents=True, exist_ok=True)
                binary.write_bytes(b"marker")
            for name in ("LICENSE", "THIRD_PARTY_NOTICES.txt"):
                shutil.copy(stage.ROOT / name, contents / "Resources")
            (contents / "Info.plist").write_bytes(plistlib.dumps(self.plist))
            if self.symlink:
                (contents / "link").symlink_to("../../outside")
        elif tool == stage.HDIUTIL and action == "detach":
            self.detached = True
            shutil.rmtree(args[-1] / "Rill.app")
        else:
            self.assertEqual((tool, action), (stage.HDIUTIL, "verify"))

    def check(self, **metadata):
        raw = io.BytesIO()
        with zipfile.ZipFile(raw, "w") as archive:
            archive.writestr(IMAGE, b"image")
            archive.writestr(IMAGE[:-4] + ".provenance.json", json.dumps(self.provenance))
            archive.writestr("installed-image.json", json.dumps(self.installed))
            archive.writestr("installed-cli-tls.json", json.dumps(self.cli))
            for name, data in self.extra.items():
                archive.writestr(name, data)
        data = raw.getvalue()
        item = {
            "id": 44,
            "name": stage.INPUT,
            "expired": False,
            "size_in_bytes": len(data),
            "digest": "sha256:" + hashlib.sha256(data).hexdigest(),
            **metadata,
        }

        def output(command, **kwargs):
            if command == stage.gh("runs/11"):
                return json.dumps(self.run_info)
            if command == stage.gh("runs/11/artifacts?per_page=100"):
                return json.dumps({"total_count": 1, "artifacts": [item]})
            if command[:2] == ["/usr/bin/lipo", "-archs"]:
                return self.arch
            self.assertEqual(command[:2], [stage.CODESIGN, "-dv"])
            return self.signature

        with (
            patch.object(subprocess, "check_output", side_effect=output),
            patch.object(subprocess, "run", side_effect=self.command),
            patch.object(subprocess, "Popen") as popen,
        ):
            process = popen.return_value.__enter__.return_value
            process.stdout = io.BytesIO(data)
            process.wait.return_value = 0
            stage.stage_intel(11, SHA, "1.2.3", "4", self.app)
            popen.assert_called_once_with(stage.gh("artifacts/44/zip"), stdout=subprocess.PIPE)

    def test_verified_bundle_only_and_no_replacement(self):
        self.check()
        self.assertTrue(self.detached)
        self.assertEqual(list(self.app.parent.iterdir()), [self.app])
        self.assertEqual((self.app / "Contents/Helpers/rill").read_bytes(), b"marker")
        with self.assertRaisesRegex(ValueError, "fresh"):
            self.check()

    def test_wrong_run_or_artifact_fails_before_mount(self):
        for field, value in (
            ("id", 9),
            ("path", "other"),
            ("event", "pull_request"),
            ("head_sha", "b" * 40),
            ("head_branch", "branch"),
            ("repository", {"full_name": "other/Rill"}),
            ("conclusion", "failure"),
        ):
            with (
                self.subTest(field=field),
                patch.dict(self.run_info, {field: value}),
                self.assertRaises(ValueError),
            ):
                self.check()
        for invalid in (
            {"name": "other"},
            {"expired": True},
            {"size_in_bytes": 1},
            {"size_in_bytes": stage.LIMIT + 1},
            {"digest": "sha256:" + "0" * 64},
        ):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                self.check(**invalid)
        self.assertFalse(self.mounted)

    def test_archive_bounds_and_mismatched_evidence_fail_before_mount(self):
        for target, bad in (
            (self.extra, {"../other": b""}),
            (self.cli, {"large": "a" * 65537}),
            (self.provenance, {"dirtySource": True}),
            (self.installed, {"sha256": "b" * 64}),
            (self.cli, {"requests": 0}),
            (self.cli, {"sourceCommit": "other"}),
        ):
            with patch.dict(target, bad), self.assertRaises(ValueError):
                self.check()
        self.assertFalse(self.mounted)

    def test_rejected_bundle_always_detaches_without_staging(self):
        for key, value in (
            ("symlink", True),
            ("arch", b"arm64 x86_64"),
            ("signature", b"Developer ID"),
            ("plist", {**self.plist, "CFBundleVersion": "9"}),
            ("plist", {**self.plist, "RillReleaseTag": "v1.2.3"}),
        ):
            self.detached = False
            with (
                self.subTest(key=key),
                patch.object(self, key, value),
                self.assertRaises(ValueError),
            ):
                self.check()
            self.assertTrue(self.detached)
            self.assertFalse(self.app.exists())
